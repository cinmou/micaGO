# Getting started

**English** · [简体中文](getting-started.zh-Hans.md)

micaGO connects your devices to Messages on your own Mac. Android and Linux use the Flutter client; Windows uses the native WinUI client.

## Set up your Mac

Install micaGO Companion with Homebrew:

```sh
brew tap cinmou/micago https://github.com/cinmou/micaGO.git
brew trust --cask cinmou/micago/micago
brew install --cask cinmou/micago/micago
```

Alternatively, download the `.dmg` from [Releases](https://github.com/cinmou/micaGO/releases) and drag micaGO Companion into Applications. macOS 13 or later is required.

1. Open micaGO Companion.
2. Grant Full Disk Access in System Settings so the backend can read Messages. Restart the backend if you change permissions while it is running.
3. Sign in to Messages on your Mac. Sending requires Messages to stay running and Automation permission when macOS prompts for it.
4. Optionally open **Message Sync** in Companion and grant Contacts access to synchronise Mac contact names and avatars one-way to paired clients.
5. Start the server in Companion and verify it is running. Port `3000` (`http://127.0.0.1:3000`) is for local control only; paired devices connect over HTTPS on port `3001`.

## Pair your first device

1. Download the client for your device from [Releases](https://github.com/cinmou/micaGO/releases). See [Client install & connection](android-client-connection.md) for platform package details.
2. Connect the device and your Mac to the same Wi-Fi network.
3. In micaGO Companion → **Pairing & Network**, generate a pairing code (or click **Add Device** on the Dashboard).
4. Scan the QR code or paste the connection JSON in the client.
5. Complete pairing. Generate a new code on the Mac if the invitation has expired or already been redeemed.

Each invitation expires after five minutes and works once. The client stores its own revocable credential and reconnects without scanning again. Never post pairing JSON in a public issue.

Verify that conversations load and live updates work, then test sending in an existing chat. If a send stays pending confirmation, wait rather than resending immediately.

## Next steps

- [Client install & connection](android-client-connection.md): Android ABI selection, Windows installer/portable packages, Linux `.deb`/`.rpm`/tarball setup, and connection troubleshooting.
- [Web UI & headless CLI](web-ui-cli.md): enable the built-in browser client or run `micago-server` without Companion.
- [Remote access](remote-access-cloudflare.md): connect away from home with Tailscale Serve, Cloudflare Tunnel, or a reverse proxy.
- [Notifications & push](notifications.md): enable optional Android UnifiedPush (Web Push), desktop notifications, keep-alive, or self-hosted [Firebase (FCM)](setup/firebase/README.md).

Revoke lost devices in Companion → **Pairing & Network**. Return to the [documentation index](index.md) for all guides and engineering references.
