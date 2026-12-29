# Web UI & headless CLI

**English** · [简体中文](web-ui-cli.zh-Hans.md)

The micaGO Web UI is embedded in the single `micago-server` binary and is disabled by default. Enable it either in micaGO Companion → **Pairing & Network** or directly from the command line without running Companion.

CLI commands and Companion share `~/.micago/config.yaml` and `~/.micago/relay.db`, so you can switch between them freely.

## Prerequisites

- macOS signed in to Messages, with Messages running in the active user session whenever messages are sent.
- Grant system permissions to the terminal (or standalone binary) running `micago-server`:
  - Full Disk Access in **System Settings → Privacy & Security** to read `chat.db` and attachments.
  - Automation permission for Messages when sending for the first time.

## Obtain `micago-server`

Reuse the binary bundled inside `micaGO Companion.app`:

```sh
/Applications/micaGO\ Companion.app/Contents/MacOS/micago-server --version
```

Or build from source:

```sh
cd MicaGoServer/micago-server
go build -o micago-server ./cmd/micago
```

## Enable and manage via CLI

Passwords are stored in `relay.db` as a random salt + PBKDF2-HMAC-SHA256 hash—never in plaintext or `config.yaml`.

```sh
# 1. Set an access password (minimum 6 characters, hidden input) and enable Web UI
./micago-server web enable

# 2. Start the server
./micago-server

# Bind only 127.0.0.1:3000 (disable LAN TLS port 3001) when used solely locally or behind a local tunnel/proxy:
./micago-server --local-only
```

Management commands work whether the server is running or stopped (a running server disconnects revoked browser WebSockets immediately):

```sh
./micago-server web status                      # Show state, local URLs, and active browser session count
./micago-server web passwd                      # Change password and revoke existing browser sessions
./micago-server web revoke-all                  # Sign out all browsers
./micago-server web disable                     # Disable Web UI (add --revoke-sessions to clear saved tokens)
```

For scripts or `launchd`, pipe the password over standard input instead of passing it on the command line:

```sh
printf '%s\n' 'your-strong-password' | ./micago-server web enable --password-stdin
```

## Access methods

The Web UI works over any route that reaches `micago-server`, including raw IP addresses:

| Scenario | URL | Notes |
| --- | --- | --- |
| Same Mac | `http://127.0.0.1:3000` | Works out of the box |
| LAN / Tailscale / WireGuard IP | `https://<Mac-IP>:3001` | Enabled by default without `--local-only`; accept the self-signed certificate on first visit |
| Port forwarding / frp / SSH tunnel | `http://<host>:<port>` or `https://<domain>` | Point upstream at `127.0.0.1:3000` |
| Reverse proxy / Cloudflare Tunnel / Tailscale Serve | `https://<your-domain>` | Forward `http://127.0.0.1:3000` along with `/ws` WebSocket upgrades and the `Host` header |

Plain HTTP over a raw IP supports login cookies (`HttpOnly; SameSite=Strict`), WebSockets, media previews, search, and copy. Do not expose plain `http://` over the public internet—passwords and messages would travel unencrypted; use HTTPS or an encrypted WireGuard / Tailscale tunnel. Browsers also require HTTPS or `localhost` to install the page as a standalone PWA window.

## Headless CLI boundaries

- macOS Contacts synchronisation is performed by micaGO Companion. Running `micago-server` alone will not pull new Contacts changes from macOS, though contacts and avatars previously written to `relay.db` by Companion remain available.
- Browser sessions are restricted to chat permissions only: they cannot alter Message Sync rules, push configuration, pairing invitations, or paired devices. Five failed login attempts from one IP trigger a five-minute rate limit.

See [Remote access](remote-access-cloudflare.md) for public HTTPS setup.
