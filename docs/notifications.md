# Notifications & push

**English** · [简体中文](notifications.zh-Hans.md)

While a client is open and connected, incoming messages arrive over WebSocket and trigger local notifications without any external push service. Background delivery on Android and desktop tray alerts are optional and off by default.

## Android background options

Configure background delivery on Android under **Settings → Notifications**:

### 1. UnifiedPush (recommended)

UnifiedPush delivers RFC 8291 end-to-end encrypted Web Push notifications signed with a VAPID key generated automatically on your Mac (`~/.micago/vapid_private_key.pem`). The push relay only sees ciphertext, timing, and payload size—even when sender names and message previews are enabled, and no Firebase project is needed.

1. Ensure your Mac can reach the internet (or your self-hosted push server) over HTTPS.
2. On Android, open **Settings → Notifications → Push service** and pick a distributor:
   - **FCM (Google Play)**: built into the app on phones with Google Play Services; uses Google's native Web Push transport with zero Firebase configuration.
   - **External distributor** (such as [ntfy](https://ntfy.sh), NextPush, or Sunup): install and configure the distributor app first, then select it in micaGO. Both your Mac and your phone must be able to reach the distributor server.
3. Grant Android system notification permission when prompted, and exempt micaGO (plus your distributor app, if external) from battery restrictions.

If you self-host ntfy on a private LAN hostname or IP, list the exact host under `unifiedpush.private_hosts` in `~/.micago/config.yaml` on your Mac and use a valid TLS certificate.

### 2. Self-hosted Firebase (FCM)

If you prefer traditional FCM data push through your own Google Firebase project, follow [Firebase (FCM) setup](setup/firebase/README.md) and [Push troubleshooting](setup/firebase/troubleshooting.md). Note that unlike UnifiedPush, unencrypted FCM preview fields pass through Google according to your preview setting.

### 3. Foreground keep-alive

Android also offers an optional foreground service under **Settings → Notifications** that keeps the direct WebSocket connection alive in the background without any push relay, at the cost of a persistent status bar notification and higher battery usage.

### Quick replies and previews

Android notifications support inline reply, mark-as-read, and up to four custom quick-reply phrases (also available on Wear OS watches) under **Settings → Notifications**. Notification preview detail (sender and message, sender only, or hidden) can be adjusted in micaGO Companion → **Message Push** or from the client.

## Windows and Linux desktop notifications

Windows and Linux display native desktop notifications over their active WebSocket connection—neither uses FCM or UnifiedPush:

- Closing the main window exits by default. Enable system tray residency in Settings if you want the app to keep running and delivering notifications after closing the window (Linux requires an AppIndicator / Ayatana tray host).
- Windows notifications support inline reply and mark-as-read; Linux desktop notifications support mark-as-read and click-to-open.
- Muted or hidden conversations do not trigger notifications on any platform.

For protocol details and implementation rules (Chinese), see [Notification internals](features/notifications.md).
