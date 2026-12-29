# micaGO Windows

独立 WinUI 3 / .NET 10 客户端（Windows App SDK 2.2），连接同一套 micaGO 服务端，提供聊天、附件、原生通知和可选托盘。

<p>
  <img src="../docs/assets/windows-chat.png" alt="Windows conversation" width="640" />
</p>

## 开发与打包

在 Windows 上从仓库根目录执行：

```powershell
dotnet run --project MicaGoWindowsClient/tests/micaGO.Core.ContractTests -c Release
dotnet build MicaGoWindowsClient/micaGO.Windows.sln -c Debug -p:Platform=x64
```

打包便携 ZIP 使用 `scripts/package-release-x64.ps1`，构建安装器使用 `scripts/build-installer-x64.ps1`（本地运行默认将 Windows build 号 `+1`）。Core 契约测试不替代 Windows 原生验收，完整检查项见[手动检查](../docs/manual-test-flow.md)。

- [Windows 平台说明](../docs/platforms/windows.md)
- [开发与发布](../docs/DEVELOPMENT.md)
- [第三方资源声明](THIRD-PARTY-NOTICES.md)
