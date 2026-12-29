<p align="center">
  <img src="docs/assets/Server.png" alt="micaGO Companion" width="120" />
</p>

<div align="center">

# micaGO

**English** · [简体中文](README.zh-Hans.md)

*A self-hosted iMessage bridge.*

[![Documentation](https://img.shields.io/badge/Documentation-0064E0?style=for-the-badge)](https://github.com/cinmou/micaGO/blob/main/docs/index.md)
[![Website](https://img.shields.io/badge/Website-007AFF?style=for-the-badge)](https://micago.cinmou.uk)
[![Getting started](https://img.shields.io/badge/Getting_started-0A1317?style=for-the-badge)](https://github.com/cinmou/micaGO/blob/main/docs/getting-started.md)
[![Security model](https://img.shields.io/badge/Security_model-31A24C?style=for-the-badge)](#security)
[![Remote access](https://img.shields.io/badge/Remote_access-5D6C7B?style=for-the-badge)](https://github.com/cinmou/micaGO/blob/main/docs/remote-access-cloudflare.md)
[![Releases](https://img.shields.io/badge/Releases-B89B5E?style=for-the-badge)](https://github.com/cinmou/micaGO/releases)

</div>

---

## Overview

micaGO connects Android, Linux, Windows, and an optional browser client to Messages on your own Mac. A Go backend reads Messages and serves the embedded Web UI, the native micaGO Companion app manages pairing, tunnels, and settings on macOS, Flutter powers Android and Linux, and Windows uses a native WinUI 3 app.

## Screenshots

### Android

|  |  |  |
|:---:|:---:|:---:|
| <img src="docs/assets/Android%201.png" alt="Android conversation list" width="240" /> | <img src="docs/assets/Android%202.png" alt="Android settings" width="240" /> | <img src="docs/assets/Android%203.png" alt="Android message thread" width="240" /> |

### Android Tablet

<p align="center">
  <a href="docs/assets/Pad%201.png"><img src="docs/assets/Pad%201.png" alt="Tablet split view" width="260" /></a>
  <a href="docs/assets/Pad%202.png"><img src="docs/assets/Pad%202.png" alt="Tablet message thread" width="260" /></a>
  <a href="docs/assets/Pad%203.png"><img src="docs/assets/Pad%203.png" alt="Tablet settings" width="260" /></a>
</p>

### Windows

<p align="center">
  <a href="docs/assets/windows-chat.png"><img src="docs/assets/windows-chat.png" alt="Windows conversation" width="260" /></a>
  <a href="docs/assets/windows-chat-dark.png"><img src="docs/assets/windows-chat-dark.png" alt="Windows conversation in dark mode" width="260" /></a>
  <a href="docs/assets/windows-appearance.png"><img src="docs/assets/windows-appearance.png" alt="Windows appearance settings" width="260" /></a>
</p>

### Web UI

<p align="center">
  <a href="docs/assets/web-chat.png"><img src="docs/assets/web-chat.png" alt="Web UI light mode" width="380" /></a>
  <a href="docs/assets/web-chat-dark.png"><img src="docs/assets/web-chat-dark.png" alt="Web UI dark mode" width="380" /></a>
</p>

### micaGO Companion for Mac

<p align="center">
  <a href="docs/assets/Companion1.png"><img src="docs/assets/Companion1.png" alt="micaGO Companion dashboard" width="260" /></a>
  <a href="docs/assets/Companion2.png"><img src="docs/assets/Companion2.png" alt="micaGO Companion pairing" width="260" /></a>
  <a href="docs/assets/Companion3.png"><img src="docs/assets/Companion3.png" alt="micaGO Companion settings" width="260" /></a>
</p>

---

## Requirements

micaGO Companion requires macOS 13 or later, a signed-in Messages account, Full Disk Access to read Messages, and Automation permission to send while Messages is running. Android requires Android 7.0 (API 24) or later. Windows x64 requires Windows 10 1809 or later (Windows 11 recommended). Linux x64 requires glibc 2.38+ and GTK 3.

## What it does

Send and receive texts, attachments, and voice messages; browse history, replies, Tapbacks, stickers, and media; search conversations and check for updates in-app. Clients cache history locally and catch up automatically on reconnect. Read state, hidden conversations and messages, mute rules, and optional one-way Mac contact names and avatars (filtered by Message Sync rules, with local contacts taking priority) stay synchronised across devices.

Android background push via [UnifiedPush (Web Push)](docs/notifications.md) or your own [Firebase (FCM)](docs/setup/firebase/README.md) project, the embedded [Web UI](docs/web-ui-cli.md), [Tailscale Serve and Cloudflare Tunnel](docs/remote-access-cloudflare.md) remote access, foreground keep-alive, and IMCore message actions are all optional and off by default.

## Security

Each device redeems a five-minute, single-use invitation for its own revocable credential; browser sessions use a separate password login and can also be revoked in Companion. Direct LAN HTTPS/WSS pins the server certificate fingerprint, while public HTTPS verifies system certificate trust. Port `3000` is reserved for local control and reverse proxies; paired devices connect over TLS on port `3001`.

A TLS-terminating proxy can inspect forwarded traffic, and FCM previews pass through Google according to your preview setting. This is transport encryption, not application-layer end-to-end encryption. See [Notifications & push](docs/notifications.md) and [Connection rules](docs/features/connection.md).

## Install

Install micaGO Companion on macOS with Homebrew, or download the `.dmg` from [Releases](https://github.com/cinmou/micaGO/releases):

```sh
brew tap cinmou/micago https://github.com/cinmou/micaGO.git
brew trust --cask cinmou/micago/micago
brew install --cask cinmou/micago/micago
```

Download the client package for Android, Windows, or Linux from [Releases](https://github.com/cinmou/micaGO/releases), grant permissions on your Mac, start the server, and scan or paste a pairing invitation. Follow [Getting started](docs/getting-started.md) for first-time setup and [Client install & connection](docs/android-client-connection.md) for platform package commands.

For source builds and architecture (maintained in Chinese), start with [Architecture](docs/ARCHITECTURE.md) and [Development](docs/DEVELOPMENT.md).

## Acknowledgements

[BlueBubbles](https://github.com/BlueBubblesApp) and [imsg](https://imsg.sh) informed research into Messages behaviour; they are independent projects. Third-party graphics and libraries retain their [notices](MicaGoWindowsClient/THIRD-PARTY-NOTICES.md) and [symbol attribution](MicaGoFlutterClient/tool/compat_symbols/NOTICE.md).

Made with ❤️ for everyone.
