# micaGO Companion

macOS（13+）SwiftUI 菜单栏应用，管理 Go 后端、配对、设备、同步规则、可选推送配置与隧道。

在 Xcode 打开 `MicaGoCompanion.xcodeproj`，或从仓库根目录执行：

```sh
xcodebuild -project MicaGoServer/micago-mac-companion/MicaGoCompanion.xcodeproj -scheme MicaGoCompanion -configuration Debug build
```

打包后的后端与 IMCore helper 位于 `Contents/MacOS/`。读取 Messages 需要完全磁盘访问权限，发送需要 Messages 运行与 Automation 权限。

- [Mac 平台说明](../../docs/platforms/macos.md)
- [开发与发布](../../docs/DEVELOPMENT.md)
- [连接与配对](../../docs/features/connection.md)
