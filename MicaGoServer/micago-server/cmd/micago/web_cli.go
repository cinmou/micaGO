package main

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"strings"
	"time"

	"golang.org/x/sys/unix"

	"micagoserver/internal/config"
	"micagoserver/internal/relaydb"
)

func runWebCLI(args []string, stdin io.Reader, stdout, stderr io.Writer) error {
	if len(args) == 0 || args[0] == "-h" || args[0] == "--help" || args[0] == "help" {
		printWebCLIUsage(stdout)
		return nil
	}

	subcmd := args[0]
	fs := flag.NewFlagSet("web "+subcmd, flag.ContinueOnError)
	fs.SetOutput(stderr)
	passwordStdin := fs.Bool("password-stdin", false, "read web UI password from stdin")
	revokeSessions := fs.Bool("revoke-sessions", false, "also revoke all active browser sessions")
	addrOverride := fs.String("addr", "", "override local server address when notifying a running instance")
	if err := fs.Parse(args[1:]); err != nil {
		return err
	}

	cfg, err := config.Load(config.Options{Addr: *addrOverride})
	if err != nil {
		return fmt.Errorf("load config: %w", err)
	}

	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()

	switch subcmd {
	case "status":
		status, err := fetchWebStatus(ctx, cfg)
		if err != nil {
			return err
		}
		printWebStatus(stdout, status, cfg)
		return nil

	case "enable":
		cur, err := fetchWebStatus(ctx, cfg)
		if err != nil {
			return err
		}
		var pwPtr *string
		if !cur.HasPassword || *passwordStdin || strings.TrimSpace(os.Getenv("MICAGO_WEB_PASSWORD")) != "" {
			pw, err := readWebPassword(*passwordStdin, stdin, stderr, true)
			if err != nil {
				return err
			}
			pwPtr = &pw
		}
		en := true
		status, liveApplied, err := applyWebConfig(ctx, cfg, &en, pwPtr, *revokeSessions)
		if err != nil {
			return err
		}
		fmt.Fprintln(stdout, "Web UI enabled.")
		if !liveApplied {
			fmt.Fprintln(stdout, "Start the server with: micago-server (or micago-server --local-only)")
		}
		printWebStatus(stdout, status, cfg)
		return nil

	case "passwd":
		pw, err := readWebPassword(*passwordStdin, stdin, stderr, true)
		if err != nil {
			return err
		}
		status, liveApplied, err := applyWebConfig(ctx, cfg, nil, &pw, true)
		if err != nil {
			return err
		}
		fmt.Fprintln(stdout, "Web UI password updated (existing browser sessions revoked).")
		if !liveApplied {
			fmt.Fprintln(stdout, "Note: no running local server was detected; updated relay.db directly.")
		}
		printWebStatus(stdout, status, cfg)
		return nil

	case "disable":
		en := false
		status, liveApplied, err := applyWebConfig(ctx, cfg, &en, nil, *revokeSessions)
		if err != nil {
			return err
		}
		fmt.Fprintln(stdout, "Web UI disabled.")
		if !liveApplied {
			fmt.Fprintln(stdout, "Note: no running local server was detected; updated relay.db directly.")
		}
		printWebStatus(stdout, status, cfg)
		return nil

	case "revoke-all":
		status, liveApplied, err := revokeAllWebCLI(ctx, cfg)
		if err != nil {
			return err
		}
		fmt.Fprintln(stdout, "All Web UI browser sessions revoked.")
		if !liveApplied {
			fmt.Fprintln(stdout, "Note: no running local server was detected; updated relay.db directly.")
		}
		printWebStatus(stdout, status, cfg)
		return nil

	default:
		printWebCLIUsage(stderr)
		return fmt.Errorf("unknown web subcommand %q", subcmd)
	}
}

func printWebCLIUsage(w io.Writer) {
	fmt.Fprintln(w, "Usage: micago-server web <command> [flags]")
	fmt.Fprintln(w, "")
	fmt.Fprintln(w, "Commands:")
	fmt.Fprintln(w, "  enable      Set a password (if needed) and enable the embedded Web UI")
	fmt.Fprintln(w, "  passwd      Change the Web UI access password and revoke existing browser sessions")
	fmt.Fprintln(w, "  disable     Disable the Web UI (use --revoke-sessions to also clear saved browser sessions)")
	fmt.Fprintln(w, "  status      Show Web UI status, local URL, and active browser session count")
	fmt.Fprintln(w, "  revoke-all  Sign out all active Web UI browser sessions")
	fmt.Fprintln(w, "")
	fmt.Fprintln(w, "Flags:")
	fmt.Fprintln(w, "  --password-stdin   Read password from stdin instead of prompting interactively")
	fmt.Fprintln(w, "  --revoke-sessions  Revoke all browser sessions when enabling/disabling")
	fmt.Fprintln(w, "  --addr             Override local server address (default from config.yaml)")
	fmt.Fprintln(w, "")
	fmt.Fprintln(w, "Environment:")
	fmt.Fprintln(w, "  MICAGO_WEB_PASSWORD  Optional non-interactive password input for enable/passwd")
}

func printWebStatus(w io.Writer, status relaydb.WebAuthStatus, cfg config.Config) {
	_, port, err := net.SplitHostPort(cfg.HTTPAddr)
	if err != nil || port == "" {
		port = "3000"
	}
	fmt.Fprintf(w, "  enabled:         %v\n", status.Enabled)
	fmt.Fprintf(w, "  password set:    %v\n", status.HasPassword)
	fmt.Fprintf(w, "  active sessions: %d\n", status.ActiveSessions)
	fmt.Fprintf(w, "  local URL:       http://127.0.0.1:%s\n", port)
	fmt.Fprintf(w, "  relay.db:        %s\n", cfg.RelayDBPath)
}

func localAdminBaseURL(cfg config.Config) string {
	_, port, err := net.SplitHostPort(cfg.HTTPAddr)
	if err != nil || port == "" {
		port = "3000"
	}
	return "http://" + net.JoinHostPort("127.0.0.1", port)
}

func callLocalWebAPI(ctx context.Context, cfg config.Config, method, path string, body any) (relaydb.WebAuthStatus, bool, error) {
	if strings.TrimSpace(cfg.AuthToken) == "" {
		return relaydb.WebAuthStatus{}, false, nil
	}
	var reader io.Reader
	if body != nil {
		raw, err := json.Marshal(body)
		if err != nil {
			return relaydb.WebAuthStatus{}, false, err
		}
		reader = bytes.NewReader(raw)
	}
	req, err := http.NewRequestWithContext(ctx, method, localAdminBaseURL(cfg)+path, reader)
	if err != nil {
		return relaydb.WebAuthStatus{}, false, nil
	}
	req.Header.Set("Authorization", "Bearer "+cfg.AuthToken)
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	client := &http.Client{Timeout: 2 * time.Second}
	resp, err := client.Do(req)
	if err != nil {
		// Server is not running locally; caller falls back to relay.db directly.
		return relaydb.WebAuthStatus{}, false, nil
	}
	defer resp.Body.Close()

	if resp.StatusCode == http.StatusOK {
		var status relaydb.WebAuthStatus
		if err := json.NewDecoder(resp.Body).Decode(&status); err != nil {
			return relaydb.WebAuthStatus{}, true, err
		}
		return status, true, nil
	}
	if resp.StatusCode == http.StatusUnauthorized || resp.StatusCode == http.StatusNotFound {
		return relaydb.WebAuthStatus{}, false, nil
	}
	var errPayload struct {
		Error struct {
			Message string `json:"message"`
		} `json:"error"`
	}
	_ = json.NewDecoder(resp.Body).Decode(&errPayload)
	if errPayload.Error.Message != "" {
		return relaydb.WebAuthStatus{}, true, errors.New(errPayload.Error.Message)
	}
	return relaydb.WebAuthStatus{}, true, fmt.Errorf("local server returned HTTP %d", resp.StatusCode)
}

func fetchWebStatus(ctx context.Context, cfg config.Config) (relaydb.WebAuthStatus, error) {
	if status, ok, err := callLocalWebAPI(ctx, cfg, http.MethodGet, "/api/server/web-ui", nil); ok || err != nil {
		return status, err
	}
	db, err := relaydb.Open(cfg.RelayDBPath)
	if err != nil {
		return relaydb.WebAuthStatus{}, fmt.Errorf("open relay.db: %w", err)
	}
	defer db.Close()
	return db.GetWebAuthStatus(ctx)
}

func applyWebConfig(ctx context.Context, cfg config.Config, enabled *bool, password *string, revokeSessions bool) (relaydb.WebAuthStatus, bool, error) {
	payload := map[string]any{"revokeSessions": revokeSessions}
	if enabled != nil {
		payload["enabled"] = *enabled
	}
	if password != nil {
		payload["password"] = *password
	}
	if status, ok, err := callLocalWebAPI(ctx, cfg, http.MethodPut, "/api/server/web-ui", payload); ok || err != nil {
		return status, ok, err
	}
	db, err := relaydb.Open(cfg.RelayDBPath)
	if err != nil {
		return relaydb.WebAuthStatus{}, false, fmt.Errorf("open relay.db: %w", err)
	}
	defer db.Close()
	status, _, err := db.UpdateWebAuthConfig(ctx, enabled, password, revokeSessions || password != nil)
	return status, false, err
}

func revokeAllWebCLI(ctx context.Context, cfg config.Config) (relaydb.WebAuthStatus, bool, error) {
	if status, ok, err := callLocalWebAPI(ctx, cfg, http.MethodPost, "/api/server/web-ui/revoke-all", nil); ok || err != nil {
		return status, ok, err
	}
	db, err := relaydb.Open(cfg.RelayDBPath)
	if err != nil {
		return relaydb.WebAuthStatus{}, false, fmt.Errorf("open relay.db: %w", err)
	}
	defer db.Close()
	if _, err := db.RevokeAllWebSessions(ctx); err != nil {
		return relaydb.WebAuthStatus{}, false, err
	}
	status, err := db.GetWebAuthStatus(ctx)
	return status, false, err
}

func readWebPassword(fromStdin bool, stdin io.Reader, promptOut io.Writer, confirm bool) (string, error) {
	if fromStdin {
		line, err := bufio.NewReader(stdin).ReadString('\n')
		if err != nil && !errors.Is(err, io.EOF) {
			return "", err
		}
		pw := strings.TrimRight(line, "\r\n")
		if len(pw) < 6 {
			return "", relaydb.ErrWebPasswordTooShort
		}
		return pw, nil
	}
	if envPw := os.Getenv("MICAGO_WEB_PASSWORD"); envPw != "" {
		if len(envPw) < 6 {
			return "", relaydb.ErrWebPasswordTooShort
		}
		return envPw, nil
	}
	pw, err := readHiddenPrompt(stdin, promptOut, "Web UI password (min 6 chars): ")
	if err != nil {
		return "", err
	}
	if len(pw) < 6 {
		return "", relaydb.ErrWebPasswordTooShort
	}
	if confirm {
		pw2, err := readHiddenPrompt(stdin, promptOut, "Confirm password: ")
		if err != nil {
			return "", err
		}
		if pw != pw2 {
			return "", errors.New("passwords do not match")
		}
	}
	return pw, nil
}

func readHiddenPrompt(stdin io.Reader, promptOut io.Writer, prompt string) (string, error) {
	fmt.Fprint(promptOut, prompt)
	f, isFile := stdin.(*os.File)
	if isFile {
		fd := int(f.Fd())
		if termios, err := unix.IoctlGetTermios(fd, unix.TIOCGETA); err == nil {
			noEcho := *termios
			noEcho.Lflag &^= unix.ECHO
			if setErr := unix.IoctlSetTermios(fd, unix.TIOCSETA, &noEcho); setErr == nil {
				defer func() {
					_ = unix.IoctlSetTermios(fd, unix.TIOCSETA, termios)
					fmt.Fprintln(promptOut)
				}()
			}
		}
	}
	line, err := bufio.NewReader(stdin).ReadString('\n')
	if err != nil && !errors.Is(err, io.EOF) {
		return "", err
	}
	return strings.TrimRight(line, "\r\n"), nil
}
