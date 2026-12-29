# micaGO Flutter Client

Android（API 24+）与 Linux 客户端，连接自托管的 Mac micaGO 服务端。Windows 使用[独立 WinUI 客户端](../MicaGoWindowsClient)。

```sh
cd MicaGoFlutterClient
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
# Linux: flutter build linux --release
```

本地编译测试包或发布包优先使用 `scripts/build-release.sh`（自动将 Flutter build 号 `+1`）。

- [安装与配对](../docs/getting-started.zh-Hans.md)
- [Flutter 平台说明](../docs/platforms/flutter.md)
- [消息](../docs/features/messaging.md) · [未读](../docs/features/unread.md) · [媒体](../docs/features/media.md) · [通知与推送](../docs/features/notifications.md)
- [构建与发布](../docs/DEVELOPMENT.md)
