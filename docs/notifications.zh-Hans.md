# 通知与推送设置

[English](notifications.md) · **简体中文**

客户端处于运行并连线状态时，新消息直接通过 WebSocket 实时送达并弹出本地通知，不依赖任何第三方推送。Android 后台推送与桌面端托盘常驻均为可选功能，默认关闭。

## Android 后台通知方案

在 Android 客户端「设置 → 通知」中按需选择一种后台唤醒方式：

### 1. UnifiedPush（推荐）

UnifiedPush 使用服务端自动生成的 VAPID 密钥（`~/.micago/vapid_private_key.pem`）发送符合 RFC 8291 标准的加密 Web Push。即使开启了“发送者和消息”预览，推送中转服务也只能看到密文、时间与体积，且无需创建 Firebase 项目。

1. 确认 Mac 可以访问外网（或你自建的推送服务器）HTTPS 地址。
2. 在 Android 打开「设置 → 通知 → 推送服务」，选择分发器：
   - **FCM (Google Play)**：内置于应用中，有 Google Play 服务的手机可直接选用，走系统原生加密 Web Push 通道，零服务端配置。
   - **独立分发器应用**（如 [ntfy](https://ntfy.sh)、NextPush、Sunup）：先安装并配置好分发器 App，再回到 micaGO 选择它；Mac 与手机都需要能访问该分发器地址。
3. 授予 Android 系统通知权限，并将 micaGO（以及外置分发器 App）加入系统电池优化白名单。

如果在局域网自建 ntfy，需由 Mac 管理员在 `~/.micago/config.yaml` 的 `unifiedpush.private_hosts` 中填入准确主机名或 IP，并配置有效 TLS 证书。

### 2. 自建 Firebase（FCM）

如需使用你自己的 Google Firebase 项目发送传统 FCM 数据推送，按 [Firebase（FCM）配置](setup/firebase/README.zh-Hans.md) 和[推送故障排查](setup/firebase/troubleshooting.zh-Hans.md)操作。注意传统 FCM 载荷不带端到端加密，预览内容会按所选预览级别经过 Google。

### 3. 前台保活服务

Android「设置 → 通知」还提供可选的前台保活开关，不经过任何推送中转，直接在后台维持 WebSocket 长连接；代价是状态栏常驻一条保活通知且耗电相对更高。

### 快捷回复与预览隐私

Android「设置 → 通知」支持通知内联回复、标为已读及最多 4 条自定义快捷回复（同样适用于 Wear OS 手表）。通知预览级别（发送者和消息、仅发送者、不显示内容）可在 micaGO Companion「消息推送」页或客户端修改。

## Windows 与 Linux 桌面通知

Windows 和 Linux 在进程运行期间直接通过实时 WebSocket 显示原生系统通知，不使用 FCM 或 UnifiedPush：

- 默认关闭主窗口即退出进程；如需关窗后继续在后台收通知，请在客户端设置中开启系统托盘常驻（Linux 需桌面环境提供 AppIndicator / Ayatana 托盘服务）。
- Windows 通知支持内联回复和标为已读；Linux 桌面通知支持点击打开与标为已读。
- 已静音或已隐藏的会话在所有平台均不弹通知。

协议细节与工程约束见[通知与推送实现](features/notifications.md)。
