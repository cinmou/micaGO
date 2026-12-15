# Getting started

**English** · [简体中文](getting-started.zh-Hans.md) · [繁體中文](getting-started.zh-Hant.md)

micaGO connects your devices to Messages on your own Mac. Android and Linux use the Flutter client; Windows has a separate native client.

## Install and authorize the Mac

To install micaGO Companion with Homebrew, run:

```sh
brew tap cinmou/micago https://github.com/cinmou/micaGO.git
brew trust --cask cinmou/micago/micago
brew install --cask cinmou/micago/micago
```

Then open micaGO Companion and continue from step 3. Download your device's client from [Releases](https://github.com/cinmou/micaGO/releases).

1. Download micaGO Companion and the client for your device from [Releases](https://github.com/cinmou/micaGO/releases). For Android, pick `Android-arm64-v8a.apk` on almost all modern phones (use `Android-armeabi-v7a.apk` only on older 32-bit devices).
2. Move micaGO Companion to Applications and launch it. macOS 13 or newer is required.
3. Grant Full Disk Access in System Settings so the backend can read Messages. Restart the backend after changing the permission if needed.
4. Sign in to Messages on the Mac. Sending requires Messages to be running and Automation permission when macOS requests it.
5. *(Optional)* Grant Contacts permission in Companion → Sync Control to sync Mac contact names and thumbnails one-way to your paired clients.

Start the backend in micaGO Companion and confirm it is reachable. The local control address defaults to `http://127.0.0.1:3000`; devices use HTTPS on port 3001.

## Pair a device

1. Use the same Wi-Fi for the first connection.
2. In micaGO Companion → Connections, generate a pairing code (or click Add Device from the Dashboard).
3. On the client, scan the QR or paste its connection JSON. Windows and Linux can use JSON without a camera.
4. Complete the connection. An expired or used invitation needs a new code on the Mac.

The invitation lasts five minutes and works once. The connected device saves a separate credential and normally reconnects without scanning again. Never paste pairing JSON into a public issue.

Confirm that chats load and realtime connects. Use an existing conversation to check sending; an uncertain send result must not be retried automatically.

## Optional next steps

- [Client install & connection](android-client-connection.md): Android ABI choice, Windows installer, Linux tarball setup, pairing and troubleshooting.
- [Web UI & headless CLI](web-ui-cli.md): enable the embedded browser client or run `micago-server` without Companion.
- [Remote access](remote-access-cloudflare.md) adds your own public HTTPS address (or use the built-in Tailscale Serve panel in Companion).
- [Notifications & Push](features/notifications.md) covers optional UnifiedPush (ntfy / Web Push) and desktop notifications; [Firebase setup](setup/firebase/README.md) covers optional self-hosted Android FCM. Keep-alive is another optional path; none of these are needed for initial pairing.
- [Manual checks](manual-test-flow.md) cover cross-device read state, attachments and background notifications.

Revoke a lost device in micaGO Companion. Do not reset the entire relay database just to clear cached messages. See [documentation](index.md) for current behavior and development references.
