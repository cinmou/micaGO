# Push troubleshooting

**English** · [简体中文](troubleshooting.zh-Hans.md)

Check each stage in order to isolate where delivery stops rather than clearing app data or re-pairing repeatedly.

| Symptom | What to check |
| --- | --- |
| Client configuration unavailable | Confirm `google-services.json` still exists at its saved path on the Mac, is readable, and is valid JSON |
| Service account invalid | Verify you selected the service account private key JSON (not a second `google-services.json`) and that the file was not moved |
| No active push device listed | Confirm the phone is paired, push is enabled in **Settings → Notifications**, and registration succeeded |
| Google returns a permission error | Check that Firebase Cloud Messaging API is enabled and the service account belongs to the same project with FCM send permission |
| Token request times out on Android | Check Google Play Services and direct network connectivity to Google on the phone (a working LAN chat connection does not prove Google is reachable) |
| UnifiedPush fails to deliver | Confirm both Mac and phone can reach the distributor URL over HTTPS; private LAN hosts must be listed in `unifiedpush.private_hosts` in `~/.micago/config.yaml` |
| Server reports sent, nothing shown on phone | Check Android notification permission, battery optimisation, Do Not Disturb, whether the app is open in that chat, or whether the chat is muted/hidden |
| Avatar or layout looks different | System `MessagingStyle` templates vary across Android versions and OEMs; visual differences do not indicate push failure |
| Firestore URL updated, client stays offline | Clients do not automatically rediscover from Firestore when all saved routes fail; update the route in Settings or re-pair |

If you move or clean up Firebase files on your Mac, re-select them in micaGO Companion → **Message Push** and save again.

When collecting `adb logcat` diagnostics, keep only status codes and step names—never post push tokens, UnifiedPush endpoints, device credentials, private messages, or service account contents. After fixing an issue, test end-to-end background delivery as described in [Firebase setup](README.md) or [Notifications & push](../../notifications.md).
