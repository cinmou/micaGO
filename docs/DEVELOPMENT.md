# 开发、测试与发布

以下命令从仓库根目录执行。

## 版本与 Build 号规则

- `scripts/check-versions.py` 校验 Go、Flutter、Xcode、DMG 脚本与 Windows 的主版本和代号一致，并分别校验各平台内部 build 号一致。改版本时保留测试里的历史版本比较样本。
- 各平台 build 号独立递增，不强求跨端统一；每次本地编译（含手机测试包、单端打包）或打包发布前，对应平台 build 号须 `+1`。
- 本地运行各端打包脚本默认自动 `+1`（`CI=true` 或传入跳过参数时跳过）；直接运行 `flutter build` / `xcodebuild` / `dotnet build` 前先执行：

```sh
python3 scripts/bump-build.py <flutter|mac|windows|all>
```

## 本地开发

**Go 服务端**（Go 1.26.7，SQLite 需 cgo；实际运行需 macOS、Messages 数据及权限）：

```sh
cd MicaGoServer/micago-server
go test ./...
go vet ./...
go run ./cmd/micago
```

**micaGO Companion**（Xcode 构建阶段自动带上 Go 后端与 IMCore helper）：

```sh
cd MicaGoServer/micago-mac-companion
xcodebuild -project MicaGoCompanion.xcodeproj -scheme MicaGoCompanion -configuration Debug build
```

**Flutter 客户端**（依赖见 [pubspec.yaml](../MicaGoFlutterClient/pubspec.yaml)）：

```sh
cd MicaGoFlutterClient
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
# Linux: flutter build linux --release
```

Android 图标入口使用 `activity-alias`，本机 Flutter 工具的 Manifest 解析器只查 `activity`，`flutter run` 可能报找不到启动入口。安卓实机调试优先用 `./MicaGoFlutterClient/scripts/build-release.sh android --debug`（自动递增 Flutter build 号），再 `adb install -r build/app/outputs/flutter-apk/app-debug.apk`、`adb shell am start -n com.micago.message.mica_go/.MainActivity`，然后 `flutter attach`。

**Windows 客户端**（.NET 10 + Windows App SDK 2.2）：

```powershell
dotnet run --project MicaGoWindowsClient/tests/micaGO.Core.ContractTests -c Release
dotnet build MicaGoWindowsClient/micaGO.Windows.sln -c Debug -p:Platform=x64
```

macOS 上跑通 Core 契约测试不等于 WinUI 构建通过；XAML、Composition、通知与安装启动需在 Windows 验证，见 [Windows 说明](platforms/windows.md)。

## 按改动选择检查

| 改动 | 检查 |
| --- | --- |
| Go 行为或 API | `go test ./...`、`go vet ./...`；涉及并发时补充相关 `go test -race` |
| micaGO Companion | Xcode 构建 + [scripts](../MicaGoServer/micago-mac-companion/scripts) 中对应回归脚本；窗口改动需实机打开检查 |
| Flutter | `flutter analyze`、`flutter test`；涉及原生插件时构建对应平台 |
| Windows | Core 契约测试 + Windows 构建；原生 UI 改动做实机检查 |
| 文档 | 检查链接、锚点、代码路径、命令与中英双语用户入口；纯文档改动不重打应用 |

Companion 的脚本回归位于 [MicaGoServer/micago-mac-companion/scripts](../MicaGoServer/micago-mac-companion/scripts)（如 `test-api-client.sh`、`test-connection-payload.sh`、`test-dashboard-window.sh`、`test-dashboard-lifecycle.sh`、`test-backend-restart.sh`、`test-startup-ownership.sh`、`test-tunnel-recovery.sh`、`test-update-validation.sh`）。其中 `test-dashboard-lifecycle.sh` 需 macOS 15+ 桌面会话。跨设备验收见 [手动检查](manual-test-flow.md)。

## Mac 发布

使用 [package-dmg.sh](../MicaGoServer/micago-mac-companion/scripts/package-dmg.sh) 与 `create-dmg`（本地默认先将 macOS `project.pbxproj` 与 Go `version.go` 的 build 号 `+1`，已提前递增时传 `BUMP_BUILD=0`）。本地包默认 ad-hoc 签名并注入 Automation entitlements；公开包需 Developer ID 签名、公证、staple 与 Sparkle 签名：

```sh
brew install create-dmg
cd MicaGoServer/micago-mac-companion
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
APPLE_TEAM_ID="TEAMID" \
NOTARIZE=1 NOTARY_KEYCHAIN_PROFILE="micaGO-notary" \
scripts/package-dmg.sh
```

公证凭据由 `notarytool store-credentials` 存入钥匙串，Sparkle EdDSA 私钥由发布环境提供。输出位于 `MicaGoServer/micago-mac-companion/build/release/`，包含 universal DMG（最低 macOS 13，内含 `Contents/MacOS/micago-server-ui`、`micago-server` 与 `micago-imcore-helper`）及匹配的 `appcast.xml`（由 `validate-update.swift` 校验 URL、版本、大小与 Ed25519 签名）。链接器与 SDK 不匹配时核对 `GO_DEVELOPER_DIR`。

挂载 DMG 后实查图标、Applications 快捷方式与箭头位置（Finder 坐标使用 point，背景图 point 尺寸 = 像素 × 72 / DPI）。Sparkle 是唯一更新引擎，发布前用签名旧版验证升级及配对/设置/后端恢复。

## Android、Linux 与 Windows 发布

**Android / Linux**：本地编译优先用 [build-release.sh](../MicaGoFlutterClient/scripts/build-release.sh)（本地默认递增 Flutter build 号，传 `BUMP_BUILD=0` 跳过）：

```sh
./MicaGoFlutterClient/scripts/build-release.sh android          # 拆分 ABI Release APK
./MicaGoFlutterClient/scripts/build-release.sh android --debug  # Debug APK
./MicaGoFlutterClient/scripts/build-release.sh linux            # Linux Release bundle
```

- Android Release 需有效 keystore，按 ABI 输出 `arm64-v8a` 与 `armeabi-v7a` APK（跳过 `x86_64` 并剔除桌面 `libsqlite3.so`）。
- Linux 在 `ubuntu-24.04`（glibc 2.38+）构建，输出便携 `.tar.gz` 及 `nfpm`（[nfpm.yaml](../MicaGoFlutterClient/linux/packaging/nfpm.yaml)）打包的 `.deb` / `.rpm`。Arch 的 `micago-bin` 配方在 [PKGBUILD](../MicaGoFlutterClient/linux/packaging/aur/PKGBUILD)，公开 Release 后运行 `MicaGoFlutterClient/linux/packaging/aur/update-pkgbuild.sh <version>` 同步校验并生成 `.SRCINFO`。

**Windows**：本地运行以下脚本默认先将 `Directory.Build.props` 中的 `MicaGoBuildNumber` `+1`（传 `-NoBumpBuild` 或 `CI=true` 跳过）：

```powershell
./MicaGoWindowsClient/scripts/package-release-x64.ps1
./MicaGoWindowsClient/scripts/build-installer-x64.ps1
```

产物在 `MicaGoWindowsClient/artifacts/`：便携版 `micaGO-release-x64.zip`（含 `micaGO/` 顶层目录，复用 `%LOCALAPPDATA%\micaGO`）与 Inno Setup 7（兼容 6，支持 Scoop `ISCC.exe`）打包的 `micaGO-Setup-x64.exe`。保留正常 x64 Release build 路径，不要改用未经启动验收的 RID publish 产物；打包后实机验证启动、配对与通知。

## GitHub Release 与 CI

- [ci.yml](../.github/workflows/ci.yml)：在分支 push 和 PR 上执行 Go vet/test、Companion 脚本检查及 Flutter analyze/test/Linux 构建。
- [release.yml](../.github/workflows/release.yml)：打 `v<version>` 标签时构建 Android、Linux 与 Windows 产物、生成 `SHA256SUMS` 并创建 draft Release（已有正式 Release 时失败）；手动 `workflow_dispatch` 可传 `target`（`all` / `flutter` / `android` / `linux` / `windows`）单独编译指定平台而不创建 Release。Action 固定提交 SHA，Android 签名 secrets 仅在签名步骤注入并在构建后清理。
- **Mac 产物**：在本地签名公证后，将同轮生成的 `micaGO-<version>-Mac.dmg` 与 `appcast.xml` 上传到 draft 再发布（不要混用旧 appcast；`SHA256SUMS` 仅覆盖 CI 上传附件）。正式公开后更新 [Casks/micago.rb](../Casks/micago.rb) 的版本与 SHA-256，并用 `brew fetch --cask cinmou/micago/micago` 校验。
- **命名约定**：Release 标题 `micaGO v<version> Phlogopite`，标签 `v<version>`，附件为 `micaGO-<version>-<平台>.<扩展名>`（`Mac.dmg`、`Android-arm64-v8a.apk`、`Android-armeabi-v7a.apk`、`Windows.exe`、`Windows-Portable.zip`、`Linux.tar.gz`、`Linux-amd64.deb`、`Linux-x86_64.rpm`）。Release note 用英文，按平台如实列出功能、修复与限制。
