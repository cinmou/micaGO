# micaGO documentation

**English** · [简体中文](index.zh-Hans.md) · [Project README](../README.md)

User guides are maintained in British English and Simplified Chinese. Engineering documentation is maintained in Simplified Chinese while keeping exact code and API identifiers.

## User guides

| Topic | Guide |
| --- | --- |
| Install on macOS, grant permissions, and pair your first device | [Getting started](getting-started.md) |
| Install Android, Windows, or Linux clients and troubleshoot pairing | [Client install & connection](android-client-connection.md) |
| Enable the built-in browser client or run `micago-server` headlessly | [Web UI & headless CLI](web-ui-cli.md) |
| Connect away from home via Tailscale Serve, Cloudflare Tunnel, or proxy | [Remote access](remote-access-cloudflare.md) |
| Configure UnifiedPush (Web Push), desktop alerts, or keep-alive | [Notifications & push](notifications.md) |
| Set up optional self-hosted Firebase (FCM) on Android | [Firebase (FCM) setup](setup/firebase/README.md) · [Troubleshooting](setup/firebase/troubleshooting.md) |

## Engineering reference (Chinese)

| Area | Document |
| --- | --- |
| Components, storage ownership, sync flow, and trust boundaries | [Architecture](ARCHITECTURE.md) |
| Build numbers, local builds, automated checks, and release packaging | [Development & release](DEVELOPMENT.md) |
| Cross-device QA checklist before shipping | [Manual verification](manual-test-flow.md) |
| HTTP endpoints, cursors, WebSocket events, and auth scopes | [API navigation](reference/api.md) |
| Architecture Decision Records (ADRs) | [Decisions](decisions/README.md) |

### Feature contracts (Chinese)

- [Connection](features/connection.md): v4 pairing, device credentials, ports, route selection, and Web UI auth.
- [Messaging](features/messaging.md): message identity, two-stage history, delta sync, send confirmation, and contact sync.
- [Unread](features/unread.md): read watermarks, manual unread flags, merged routes, and mark-read actions.
- [Media](features/media.md): Messages attachments, transcoding, client LRU caches, and upload confirmation.
- [Notifications](features/notifications.md): delivery channels, UnifiedPush encryption, FCM data boundaries, and reply/read targets.

## Platforms

Platform-specific implementation details (Chinese):

- [Flutter (Android & Linux)](platforms/flutter.md): Keystore/Secret Service storage, multi-window GTK host, tray, and UI conventions.
- [macOS (Companion & backend)](platforms/macos.md): Window lifecycle, process supervision, tunnels, Tailscale Serve, and permissions.
- [Windows (WinUI 3)](platforms/windows.md): Stable row collections, Mica chrome, native notifications, and packaging.
