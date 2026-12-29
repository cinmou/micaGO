# Client install & connection

**English** · [简体中文](android-client-connection.zh-Hans.md)

Start micaGO Companion and the backend on your Mac before pairing a client. You can also use the embedded [Web UI](web-ui-cli.md) without installing a native client.

## Platform installation

### Android (Android 7.0 / API 24+)

Download the matching APK from [Releases](https://github.com/cinmou/micaGO/releases):

- `micaGO-<version>-Android-arm64-v8a.apk` for modern 64-bit phones and tablets.
- `micaGO-<version>-Android-armeabi-v7a.apk` only for older 32-bit devices.

Mac contacts synchronise one-way by default when enabled on the Mac; enable local Contacts permission on Android if you want local contact names and photos to take priority. In-app update checks verify `SHA256SUMS` before launching the system package installer. For background alerts, configure UnifiedPush, FCM, or keep-alive under **Settings → Notifications** and exempt micaGO from aggressive battery optimisation; see [Notifications & push](notifications.md).

### Windows (x64, Windows 10 1809+, Windows 11 recommended)

- Installer: run `micaGO-<version>-Windows.exe`. Verify the checksum against `SHA256SUMS` on GitHub Releases if SmartScreen prompts. The installer closes running micaGO instances (including tray mode) during upgrades.
- Portable archive: extract `micaGO-<version>-Windows-Portable.zip` and run `micaGO\micaGO.App.exe`. Both packages require the .NET 10 Desktop Runtime and share settings and cache under `%LOCALAPPDATA%\micaGO`.

Windows supports optional system tray residency, one-way Mac contact sync, local `.vcf` vCard import (taking priority over Mac contacts), verified in-app updates, and keyboard shortcuts (`Ctrl+F` sidebar search, `Ctrl+Shift+F` in-chat search, `F6` pane focus).

### Linux (x64, glibc 2.38+, Ubuntu 24.04+ / Debian 13+ / Fedora 39+ / Arch)

Install the package for your distribution from [Releases](https://github.com/cinmou/micaGO/releases):

```sh
# Debian / Ubuntu / Linux Mint
sudo apt install ./micaGO-<version>-Linux-amd64.deb

# Fedora
sudo dnf install ./micaGO-<version>-Linux-x86_64.rpm

# openSUSE
sudo zypper install ./micaGO-<version>-Linux-x86_64.rpm

# Arch Linux (build from the bundled PKGBUILD)
cd MicaGoFlutterClient/linux/packaging/aur && makepkg -si
```

`.deb` and `.rpm` install into `/opt/micago/`, link `/usr/bin/micaGO` and `/usr/bin/micago`, and register desktop entries and `hicolor` icons. Runtime dependencies are `gtk3`, `libsecret`, `libayatana-appindicator3`, and `liblzma`.

A portable `micaGO-<version>-Linux.tar.gz` is also available: extract it to a permanent folder and run `./micaGO` (`.desktop` and icon files are included under `share/applications/` and `data/icons/hicolor/`).

Close-to-tray is optional and requires an AppIndicator / Ayatana host; if none is running, closing the window exits the app. Linux pairs via pasted JSON and supports local UTF-8 `.vcf` vCard import alongside Mac contact sync.

## Pairing and route selection

Generate a pairing code in micaGO Companion → **Pairing & Network**. Android can scan the QR code or paste JSON; Windows accepts pasted JSON, a webcam scan, or a QR image file; Linux uses pasted JSON.

Use the same Wi-Fi network for initial LAN pairing and confirm that Companion lists a reachable LAN IP. Do not use `127.0.0.1:3000` on another device, and hide virtual proxy adapters in Companion if they are not routable. For Tailscale, WireGuard, or ZeroTier addresses, tick **VPN** next to that address in **Pairing & Network**, or enable [Remote access](remote-access-cloudflare.md). Clients switch between reachable routes automatically and allow manual route selection in Settings.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| Invalid or expired invitation | Generate a fresh code on the Mac; each invitation lasts five minutes and works once |
| Connection timed out | Wi-Fi client isolation, macOS firewall, wrong virtual adapter IP, or sleeping Mac |
| TLS verification failed | Hostname or server certificate changed; re-pair or fix the route rather than bypassing TLS |
| `401` unauthorised | Credential was revoked or belongs to another server database; pair the device again |
| Chats load but live updates fail | Reverse proxy must forward `/ws` WebSocket upgrades with the `Authorization` header |
| Android cannot save pairing | Check hardware Keystore health; software encrypted storage requires explicit confirmation |
| Missing contact avatars | Confirm the contact has a photo in macOS Contacts and **Message Sync** contact sync is enabled |
| Older attachments return `404` | macOS iCloud Messages can evict local files; download the attachment inside Messages on your Mac |
| No background notifications | Push is independent of chat sync; see [Notifications & push](notifications.md) |
