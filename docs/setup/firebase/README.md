# Android push setup: Firebase / FCM

**English** · [简体中文](README.zh-Hans.md)

Self-hosted Firebase Cloud Messaging (FCM) is optional. If you prefer encrypted Web Push without setting up a Google Cloud project, use [UnifiedPush](../../notifications.md) instead. Complete normal pairing and verify chat messaging before configuring push. Windows and Linux use their own live connections and do not use FCM.

## Prepare two files in Firebase

1. Create or select a project in the [Firebase Console](https://console.firebase.google.com/).
2. Register an Android app with package name `com.micago.message.mica_go` and download `google-services.json`.
3. Under **Project settings → Service accounts**, generate a private key JSON file. Keep this file on your Mac only; never copy it to your phone or commit it to Git.
4. Confirm that **Firebase Cloud Messaging API** is enabled for the project. The service account needs permission to send messages (`roles/firebasecloudmessaging.admin` includes `cloudmessaging.messages.create`); do not grant Project Owner just for push.

Both files must come from the same Firebase project. micaGO loads `google-services.json` dynamically over the authenticated API, so you do not need to rebuild the APK.

## Configure micaGO Companion

Store both JSON files in a permanent folder on your Mac such as `~/.micago/`—Companion records their file paths rather than importing copies, so moving or deleting them later will break FCM.

Open micaGO Companion → **Message Push**, enable notifications and FCM, select `google-services.json` and the service account JSON file, choose your notification preview level, and save. Turning FCM off keeps the saved paths until you explicitly clear them.

On the next push check, the paired Android client fetches the client configuration from your Mac, obtains an FCM token from Google, and registers it with the server. Android 13 and later also require system notification permission.

## Verify delivery

Confirm in Companion → **Message Push** that both configuration files validate and that your phone appears as an active FCM device. A successful server test push only confirms that Google accepted the request—not that the phone displayed it.

Leave the active chat on your phone, move micaGO to the background, and trigger a real message in a test conversation you control. Disable foreground keep-alive while testing FCM so a live WebSocket notification is not mistaken for an FCM wake-up.

## Privacy and optional Firestore URL write

- Preview level controls what passes through Google in FCM payloads: **Sender and message** sends both name and text; **Sender only** omits body text; **None** omits names, text, and chat routing metadata. Chat history and attachments always sync directly from your Mac.
- Companion's optional **Firestore public URL sync** writes only `publicBaseUrl` to `server/config` (no credentials, messages, or attachments) and is off by default. Clients do not currently perform full automatic Firestore URL rediscovery when every saved route is offline, so leave this disabled unless you specifically use that document, and never set public read/write rules on Firestore.

If notifications fail to arrive, check [Push troubleshooting](troubleshooting.md).
