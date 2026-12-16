<p align="center">
  <img src="docs/assets/Server.png" alt="micaGOServer" width="120" />
</p>

<div align="center">

# micaGO

**English** · [简体中文](README.zh-Hans.md) · [繁體中文](README.zh-Hant.md)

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

micaGO connects Android, Linux, Windows, and optional Web UI clients to Messages on your Mac. A Go backend reads Messages (and embeds the optional Web UI), the native micaGO Companion app manages pairing, tunnels and server settings, and Windows uses an independent WinUI app.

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

micaGO Companion requires macOS 13 or newer and Full Disk Access for Messages data. Sending requires Messages to be running and the appropriate Automation permission. Android requires Android 7.0 / API 24 or newer. Linux runs the Flutter client; Windows runs the native client, with Windows 11 as the primary UI validation environment.

Use the same Wi-Fi for initial setup. Public HTTPS access is optional and requires your own proxy or tunnel. Platform engineering folders do not establish equal support on every OS.

## What it does

Read and send texts, attachments and voice messages; browse history, replies, reactions, stickers and media; search conversations and check for app updates in-app. Clients maintain local caches and catch up after reconnecting. Hidden conversations/messages, mute rules, read state, and optional one-way Mac contact names/thumbnails (filtered by Sync Control, with local contacts taking priority) stay in sync across devices.

Optional Android push supports UnifiedPush (Web Push) or your own Firebase (FCM) project. Optional Web UI, Tailscale Serve / Cloudflare Tunnel remote access, keep-alive, and IMCore message actions are off by default; OS permissions and capability checks apply.

## Security

A five-minute, single-use invitation gives each device an independent credential. Revoke lost devices in Companion. LAN HTTPS/WSS pins the paired certificate; public HTTPS uses system trust. Local HTTP port 3000 is for Companion/proxies, and devices normally use TLS port 3001.

FCM previews can contain sender names and message text. A public proxy may terminate TLS. This is not application-level end-to-end encryption. See [connection](docs/features/connection.md) and [notification privacy](docs/features/notifications.md).

## Install and develop

Install micaGO Companion on macOS with Homebrew:

```sh
brew tap cinmou/micago https://github.com/cinmou/micaGO.git
brew trust --cask cinmou/micago/micago
brew install --cask cinmou/micago/micago
```

Install the Linux x64 client from [Releases](https://github.com/cinmou/micaGO/releases) (Debian/Ubuntu `.deb`, Fedora/openSUSE `.rpm`, or portable `.tar.gz`):

```sh
# Debian / Ubuntu / Linux Mint
sudo apt install ./micaGO-<version>-Linux-amd64.deb

# Fedora
sudo dnf install ./micaGO-<version>-Linux-x86_64.rpm

# openSUSE
sudo zypper install ./micaGO-<version>-Linux-x86_64.rpm

# Arch Linux (build/install with the bundled PKGBUILD recipe)
cd MicaGoFlutterClient/linux/packaging/aur && makepkg -si
```

> `.deb` and `.rpm` packages install `/opt/micago`, `/usr/bin/micaGO`, desktop launcher entries, and `hicolor` icons automatically (packaged in CI starting from releases built after this configuration; the portable `micaGO-<version>-Linux.tar.gz` remains available for any distro).

Download the matching Mac and client packages, launch Companion from Applications, grant access, start the server and create an invitation. Scan or paste the JSON on the client. Detailed steps: [Getting Started](docs/getting-started.md).

For code changes, start with [architecture](docs/ARCHITECTURE.md), [build/test/release instructions](docs/DEVELOPMENT.md), then the relevant feature or platform document. Engineering references are maintained in Chinese with code and API identifiers unchanged.

## Acknowledgments

[BlueBubbles](https://github.com/BlueBubblesApp) and [imsg](https://imsg.sh) informed research into Messages behavior. They are independent projects. Third-party graphics and libraries retain their [notices](MicaGoWindowsClient/THIRD-PARTY-NOTICES.md) and [symbol attribution](MicaGoFlutterClient/tool/compat_symbols/NOTICE.md).

Made with ❤️ for everyone.
