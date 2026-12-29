# 客户端安装与连接

[English](android-client-connection.md) · **简体中文**

配对前先在 Mac 启动 micaGO Companion 和后端；不想安装原生客户端时也可直接启用内嵌[网页端](web-ui-cli.zh-Hans.md)。

## 各平台安装

### Android（Android 7.0 / API 24+）

从 [Releases](https://github.com/cinmou/micaGO/releases) 下载对应架构的 APK：

- 现代 64 位手机与平板选择 `micaGO-<版本>-Android-arm64-v8a.apk`。
- 仅老旧 32 位设备选择 `micaGO-<版本>-Android-armeabi-v7a.apk`。

Mac 开启联系人同步后客户端默认接收单向联系人姓名与缩略头像；在 Android 授予本机通讯录权限后，本机联系人与头像优先。应用内更新会先校验 `SHA256SUMS` 再拉起系统安装器。后台通知需在「设置 → 通知」按需开启 UnifiedPush、FCM 或前台保活，并将应用加入电池优化白名单，详见[通知与推送设置](notifications.zh-Hans.md)。

### Windows（x64，Windows 10 1809+，推荐 Windows 11）

- 安装版：下载运行 `micaGO-<版本>-Windows.exe`（若弹出 SmartScreen，核对官方 Releases 与 `SHA256SUMS` 后继续）；升级时安装器会自动退出运行中的实例（含托盘驻留）。
- 便携版：解压 `micaGO-<版本>-Windows-Portable.zip` 后运行 `micaGO\micaGO.App.exe`。两种包均需 .NET 10 Desktop Runtime，并共用 `%LOCALAPPDATA%\micaGO` 下的配置与缓存。

支持系统托盘常驻、Mac 联系人单向同步与本地 `.vcf` 导入（本地优先）、应用内校验更新及快捷键（`Ctrl+F` 侧栏搜索、`Ctrl+Shift+F` 会话内搜索、`F6` 切换区域）。

### Linux（x64，glibc 2.38+，如 Ubuntu 24.04+ / Debian 13+ / Fedora 39+ / Arch）

从 [Releases](https://github.com/cinmou/micaGO/releases) 下载发行版安装包：

```sh
# Debian / Ubuntu / Linux Mint
sudo apt install ./micaGO-<version>-Linux-amd64.deb

# Fedora
sudo dnf install ./micaGO-<version>-Linux-x86_64.rpm

# openSUSE
sudo zypper install ./micaGO-<version>-Linux-x86_64.rpm

# Arch Linux（使用仓库自带的 PKGBUILD 本地打包安装）
cd MicaGoFlutterClient/linux/packaging/aur && makepkg -si
```

`.deb` 与 `.rpm` 安装至 `/opt/micago/`，创建 `/usr/bin/micaGO` 与 `/usr/bin/micago` 软链并注册桌面入口与 `hicolor` 图标；运行时依赖 `gtk3`、`libsecret`、`libayatana-appindicator3` 与 `liblzma`。

便携版 `micaGO-<version>-Linux.tar.gz` 解压到固定目录后直接运行 `./micaGO`（包内 `share/applications/` 与 `data/icons/hicolor/` 附带桌面入口与图标模板）。

关闭窗口常驻托盘为可选开关，需桌面支持 AppIndicator / Ayatana，缺失托盘宿主时关窗直接退出。Linux 通过粘贴 JSON 配对，并支持导入 UTF-8 `.vcf` 名片。

## 配对与选路

在 micaGO Companion「配对与网络」页生成配对码。Android 支持扫码或粘贴 JSON；Windows 支持粘贴 JSON、摄像头扫码与导入二维码图片；Linux 直接粘贴 JSON。

首次局域网连接请接入同一 Wi-Fi，确认 Companion 列出了可达的局域网 IP；不要在其他设备上填写 `127.0.0.1:3000`，代理软件生成的不可达虚拟网卡可在 Companion 中隐藏。若使用 Tailscale、WireGuard 或 ZeroTier 直连 IP，在「配对与网络」地址列表中勾选 **VPN**，或配置[远程访问](remote-access-cloudflare.zh-Hans.md)。客户端会自动在可达线路间切换，也可在设置中手动指定线路。

## 常见问题

| 现象 | 检查项 |
| --- | --- |
| 邀请无效或过期 | 在 Mac 重新生成；每个配对码有效期 5 分钟且只能兑换一次 |
| 连接超时 | Wi-Fi AP 隔离、macOS 防火墙、误选虚拟网卡地址，或 Mac 已休眠 |
| TLS 校验失败 | 地址或服务端证书发生变化；修复线路或重新配对，不能关闭证书校验 |
| `401` 未授权 | 设备凭据已被撤销或服务端换过新库，重新配对设备 |
| 列表能加载但无实时消息 | 反向代理未转发 `/ws` WebSocket 升级请求或丢弃了 `Authorization` 头 |
| Android 配对后无法保存 | 检查系统硬件 Keystore；仅硬件不可用时可手动确认启用软件加密存储 |
| 联系人无头像 | 确认 Mac 通讯录中该联系人有头像，且 Companion「消息同步」已授权并开启联系人同步 |
| 部分历史附件加载 `404` | 开启「iCloud 云端信息」时 macOS 可能清理本地原件，在 Mac「信息」会话详情手动重新下载 |
| 收不到后台通知 | 聊天连接与后台推送相互独立，按[通知与推送设置](notifications.zh-Hans.md)逐项排查 |
