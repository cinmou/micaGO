# 客户端安装与连接

Android 和 Linux 使用 Flutter 客户端；Windows 使用独立原生 WinUI 客户端；也可以直接启用内嵌的[网页端](web-ui-cli.md)。配对前先在 Mac 启动 micaGO Companion 和后端。

## 各平台安装要点

### Android（Android 7.0 / API 24 及以上）

1. **选包**：从 [Releases](https://github.com/cinmou/micaGO/releases) 下载对应架构的 APK：
   - 绝大多数现代安卓手机选 `micaGO-<版本>-Android-arm64-v8a.apk`；
   - 仅非常老旧的 32 位设备选 `micaGO-<版本>-Android-armeabi-v7a.apk`。
2. **推送与后台**：应用内「设置 → 通知」支持按需选择 UnifiedPush（推荐，配合 ntfy / 系统内置 Web Push）、自建 Firebase（FCM）或前台保活；若收不到后台通知，请将 micaGO 加入系统电池优化白名单。
3. **联系人与更新**：默认可接收 Mac 单向同步的联系人姓名与缩略头像，也可单独开启本机通讯录匹配（本机联系人优先）。检测到新版本时支持应用内下载、校验 `SHA256SUMS` 并拉起安装器（首次需授予“安装未知应用”权限）。

### Windows（推荐 Windows 11，x64）

1. **安装版（推荐）**：下载并运行 `micaGO-<版本>-Windows.exe` 安装器（若系统弹出 SmartScreen 提示，核对来自官方 Releases 与 `SHA256SUMS` 后继续）；升级时安装器会自动尝试退出正在运行的 micaGO（包括托盘驻留状态）。
2. **免安装便携版**：也可下载 `micaGO-<版本>-Windows-Portable.zip`，解压后直接运行 `micaGO\micaGO.App.exe`（与安装版共用 `%LOCALAPPDATA%\micaGO` 中的配置与缓存，同样需要已安装 .NET 10 Desktop Runtime）。
3. **常用功能**：支持托盘常驻、Mac 联系人与头像单向同步 + 可选本地 `.vcf` 导入（本地导入优先）、应用内检查与校验更新，以及常用快捷键（`Ctrl+F` 搜索侧栏、`Ctrl+Shift+F` 会话内搜索、`F6` 切换区域）。

### Linux（x64，需 glibc 2.38 及以上，如 Ubuntu 24.04+ / Debian 13+ / Fedora 39+ / Arch）

1. **包管理器安装（推荐）**：从 [Releases](https://github.com/cinmou/micaGO/releases) 下载对应发行版安装包：
   - **Debian / Ubuntu / Linux Mint**：`sudo apt install ./micaGO-<版本>-Linux-amd64.deb`
   - **Fedora / openSUSE**：`sudo dnf install ./micaGO-<版本>-Linux-x86_64.rpm`（openSUSE 用 `sudo zypper install`）
   - **Arch Linux**：使用仓库内的 [PKGBUILD](../MicaGoFlutterClient/linux/packaging/aur/PKGBUILD) 执行 `makepkg -si`（待作者推送至 AUR 后可通过 `micago-bin` 安装）
   - 系统安装包会把程序装在 `/opt/micago/`，自动创建 `/usr/bin/micaGO` 与 `/usr/bin/micago` 软链，并注册桌面启动器与 `hicolor` 图标；运行时依赖 `gtk3`、`libsecret`、`libayatana-appindicator3` 与 `liblzma`。
2. **便携压缩包**：仍提供 `micaGO-<版本>-Linux.tar.gz`，解压到固定目录后在目录内运行 `./micaGO`；包内附带 `share/applications/` 的 `.desktop` 模板与 `data/icons/hicolor/` 图标，可按需手动复制到 `~/.local/share/`。
3. 关闭窗口常驻系统托盘为可选开关，需要桌面环境支持 AppIndicator / Ayatana（如 `libayatana-appindicator3`）；缺失托盘服务时关闭主窗口会直接退出。
4. Linux 不提供摄像头扫码，配对请直接粘贴连接 JSON；除 Mac 联系人单向同步外，也支持本地导入 UTF-8 `.vcf` 名片。

## 扫码或粘贴 JSON 配对

在 Mac 的「连接」页面生成配对码。Android 可以扫码或粘贴 JSON；Linux 粘贴 JSON；Windows 支持粘贴 JSON、可选摄像头和导入二维码图片。二维码只是另一种输入方式。

邀请有效期 5 分钟且单次使用。连接成功后设备保存自己的凭据；重新启动通常不需要新邀请。过期、已使用、旧版共享令牌格式都需要重新配对。

首次连接用同一 Wi-Fi，检查 Mac 是否显示可用 LAN 地址；如果使用 Tailscale 等虚拟组网，可在「连接」页面的连接地址列表中勾选优先，或直接在 Companion 启用 Tailscale Serve。设备使用 HTTPS，默认端口 3001；不能把 `127.0.0.1:3000` 当成手机地址，也不要把代理虚拟网卡误认为可达 LAN。

公网连接需要先配置自己的 HTTPS 地址，见[外网访问](remote-access-cloudflare.md)。应用可以在可用候选间选择，并在设置中手动切换；手选线路失效后可回退。

## 成功时应看到

聊天列表能加载，实时连接可用。打开已有聊天可取历史，发送有确认结果。能取到 `/api/health` 不代表已鉴权，收到列表也不代表 WebSocket 已连通。

## 常见问题

| 现象 | 检查 |
| --- | --- |
| 邀请无效 | 在 Mac 重新生成，不重复使用已兑换的码 |
| 地址超时 | Wi-Fi 隔离、防火墙、错误网卡地址、Mac 是否休眠 |
| TLS 校验失败 | 地址和证书身份是否变化；不要关闭校验绕过 |
| 401 | 当前凭据被拒绝，重新配对；别通过反复重连掩盖撤销 |
| REST 正常但实时断开 | WSS 地址、代理 WebSocket 支持和实际鉴权日志 |
| Android 配对后无法保存 | 先查 Keystore；软件存储需明确选择，不自动回退明文 |
| 联系人没头像 | 确认 Mac 通讯录里该联系人名片本身有照片，且 Companion 已授权通讯录并开启同步 |
| 部分历史图片或附件加载失败 | 开启 iCloud 信息同步时 macOS 可能清理本机原件，可在 Mac「信息」会话详情尝试重新下载，见[附件与缓存](features/media.md) |
| 没有后台通知 | 连接与推送是两条检查链，见[通知与推送](features/notifications.md)和[推送故障排查](setup/firebase/troubleshooting.md) |

发送显示等待确认时不要连续重发。设备丢失时在 micaGO Companion 撤销它。当前协议与安全边界见[连接规则](features/connection.md)。
