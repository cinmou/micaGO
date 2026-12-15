package main

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestRunWebCLILifecycle(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)
	// Point to an unused local port so the CLI exercises the offline relay.db path deterministically.
	addrFlag := "--addr=127.0.0.1:1"

	var out, errOut bytes.Buffer
	if err := runWebCLI([]string{"status", addrFlag}, strings.NewReader(""), &out, &errOut); err != nil {
		t.Fatalf("web status: %v", err)
	}
	if !strings.Contains(out.String(), "enabled:         false") {
		t.Fatalf("expected disabled status, got:\n%s", out.String())
	}

	out.Reset()
	if err := runWebCLI([]string{"enable", "--password-stdin", addrFlag}, strings.NewReader("cli-secret-123\n"), &out, &errOut); err != nil {
		t.Fatalf("web enable: %v", err)
	}
	if !strings.Contains(out.String(), "enabled:         true") || !strings.Contains(out.String(), "password set:    true") {
		t.Fatalf("expected enabled status, got:\n%s", out.String())
	}

	// Ensure relay.db was created inside the temporary HOME
	if _, err := os.Stat(filepath.Join(home, ".micago", "relay.db")); err != nil {
		t.Fatalf("expected relay.db in temp home: %v", err)
	}

	out.Reset()
	if err := runWebCLI([]string{"passwd", "--password-stdin", addrFlag}, strings.NewReader("new-secret-456\n"), &out, &errOut); err != nil {
		t.Fatalf("web passwd: %v", err)
	}
	if !strings.Contains(out.String(), "Web UI password updated") {
		t.Fatalf("unexpected passwd output:\n%s", out.String())
	}

	out.Reset()
	if err := runWebCLI([]string{"disable", "--revoke-sessions", addrFlag}, strings.NewReader(""), &out, &errOut); err != nil {
		t.Fatalf("web disable: %v", err)
	}
	if !strings.Contains(out.String(), "enabled:         false") {
		t.Fatalf("expected disabled status, got:\n%s", out.String())
	}

	// Short password must be rejected
	if err := runWebCLI([]string{"passwd", "--password-stdin", addrFlag}, strings.NewReader("123\n"), &out, &errOut); err == nil {
		t.Fatalf("expected short password error")
	}
}
