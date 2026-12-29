# Flutter 客户端（Android 与 Linux）

Flutter 工程面向 Android（API 24+）与 Linux x64 桌面；Windows 使用独立 WinUI 3 客户端。仓库中其余平台脚手架目录不代表已支持或已验收。

## 目录结构

| 路径 | 职责 |
| --- | --- |
| `lib/core/app_controller.dart` | 配对、选路、增量补拉（`catchUp` / `runDeltaSync`）、设备注册与全局状态 |
| `lib/core/network/` | REST 传输、WebSocket（15 秒前台心跳與切网自愈）、偏好同步、推送与通知 |
| `lib/core/storage/` | 凭据安全存储、本地 SQLite、内存与磁盘媒体缓存 |
| `lib/features/chats/` | 消息展示模型、两段式历史线程、暂存附件与媒体界面 |
| `lib/core/ui/` | 共用弹窗（`app_dialog.dart`、`pairing_dialogs.dart`）与顶部横幅（`TopBanner`） |
| `lib/core/l10n/app_localizations.dart` | 应用内界面文案表（保持多语言 key 对齐） |

## 凭据安全存储与网络生命周期

扫码与粘贴只接受 v4 配对邀请，共用 `saveAndActivate`，兑换成功后立即进入选路与 delta 同步；若兑换成功但本地安全存储写入失败，重试直接复用内存中已签发凭据，不重复消费一次性邀请：
- Android 默认使用无生物识别绑定的硬件 AndroidKeyStore AES-256-GCM 原子文件（`micago_hw_credentials_v1`），首次读取时平滑迁移旧 `flutter_secure_storage` 凭据，重新配对探测硬件正常后自动退出兼容模式。仅当硬件 Keystore 确实不可用且用户明确同意时启用独立目录的软件加密存储（不参与系统备份），绝不自动退回明文；解绑或撤销时同时清理两处存储。
- Linux 使用系统 Secret Service：读取配对或兑换邀请前先通过 D-Bus 激活 `org.freedesktop.secrets`，无法激活时回退尝试 `org.kde.secretservicecompat`（KSecretD），并以读写探针确认可用后再消费邀请；服务缺失或密钥环锁定时保留现有凭据并提示用户恢复后重试。

应用回到前台（含从下拉通知栏 `inactive -> resumed` 返回）先校验当前鉴权连接活性再决定重连与 delta 补齐；`runDeltaSync` 独立拉取消息增量，不被偏好、已读或 `/api/sync/now` 瞬时失败阻塞，支持合并重跑与瞬时 `502`/`503`/`504` 退避重试。后台通知动作按当前网络顺序尝试候选线路（通知回复仅在建连前确认未发出的 `confirmedUnsent` 错误下才回退下一候选，防止重复发送；幂等的标读可在瞬时错误下继续回退）。

## 聊天、媒体缓存与界面约定

- 跨端消息、已读与附件契约见[消息](../features/messaging.md)、[未读](../features/unread.md)、[媒体](../features/media.md)。会话线程展示列表按消息集合与隐藏状态缓存复用。
- 媒体缓存采用 48 MiB 内存 LRU 与 256 MiB 磁盘缓存（缩略图、预览与原图分 key 存放，待发本地附件不参与淘汰）；启动与写入后淘汰超额或 30 天未访问文件及超过 1 小时的 `.part` 残留。会话详情按合并路线从 SQLite 部分索引每批 64 条读取候选，默认保留相册、最多 18 个文件和 4 个链接，输入搜索词后分批检索正文并自动取消旧查询。
- 输入框通过 `pasteboard` 支持快捷键与菜单粘贴文件、图片和截图（文件列表优先于同剪贴板位图）；Android `content://` 经分享通道流式落入缓存并保留原文件名；文件选择、粘贴与拖放统一进入 `StagedAttachment` 预览，切换会话时丢弃未完成读取。
- 通讯录支持 Mac 单向同步（元数据存 `server-contacts.json`，头像按 SHA-256 懒加载至 `server-contact-avatars/`，关闭或解绑即清理）及 Android 本机通讯录 / Linux 本地 vCard 导入（本地优先）。
- 「设置 → 显示」提供 85%–130% 字号与粗体开关；「外观」调整配色与聊天背景；语言切换位于设置首页「关于」上方（Linux 位于「通用」）；连续点击版本号解锁开发者模式，在子页底部关闭。每日静默检查一次 GitHub Releases，Android 下载 APK 后校验 `SHA256SUMS` 并经 `FileProvider` 拉起安装器。

## Android 专属行为

- 系统通知与 UnifiedPush / FCM 后台通道共用同一套原生通知插件与 SQLite 预览缓冲，见[通知实现](../features/notifications.md)。
- 「设置 → 外观 → 应用图标」提供默认、经典、简约三套图标，由 3 个 `activity-alias` 指向常驻启用的 `MainActivity`（`singleTask` + `MAIN/INFO`，防止切换图标导致通知或桌面快捷方式失效）；Android 13+ 批量原子切换，旧系统先启后禁。图标生成工具位于 `tool/launcher_icons/` 与 `tool/generate_launcher_icons.cjs`。

## Linux 桌面专属行为

- 打包与图标：图标由 `tool/generate_launcher_icons.py`（依赖 `rsvg-convert`）生成至 `linux/icons/hicolor/`。`.deb` / `.rpm`（`linux/packaging/nfpm.yaml`）与 Arch `PKGBUILD` 安装到 `/opt/micago/`，建立 `/usr/bin/micaGO` 与 `/usr/bin/micago` 软链；设备注册平台值为 `linux`。
- 多窗口与托盘：基于会话 D-Bus 保持单实例，窗口尺寸与最大化状态存于 `micago/window_state.ini`，标题栏同步未读计数。设置页与图片查看器作为同一引擎内的独立 GTK 窗口运行（`LinuxWindowHost` / `ViewCollection`），底栏面板在桌面端渲染为带关闭按钮的对话框。开启 `micago.linux.trayEnabled` 后依赖 AppIndicator / Ayatana 驻留托盘，唤醒隐藏窗口时强制触发重绘以规避 KDE Wayland 黑屏。
- 输入、媒体与桌面通知：仅支持粘贴 JSON 配对；输入框 `Enter` 发送、`Ctrl+Enter` 换行，`Ctrl+V` 与 `Shift+Insert` 共用图片/文件粘贴 action，聊天区通过 `desktop_drop` 接收文件拖放；加号菜单提供 GTK 多选文件与录音（依赖 `parecord` 和 `ffmpeg`）。音视频经鉴权 API 下载到 `micago-media-*` 系统临时目录后以本地文件 URI 交给默认播放器，不暴露服务端地址或凭据。进程存活且窗口不在前台时通过桌面通知服务弹窗（生成圆形 PNG 头像遮罩并缓存，支持点击唤起与按截止点“标为已读”，无内联回复）。支持“Linux”（参考 KDE Breeze）配色，流式导入 UTF-8 `.vcf`（按 UID 哈希或号码/邮箱去重，256px PNG 头像存于 `linux-contact-avatars/`，元数据原子写入 `linux-contacts.json`）。

## 验证

自动化测试位于 [MicaGoFlutterClient/test](../../MicaGoFlutterClient/test)；构建、打包与实机调试流程见[开发、测试与发布](../DEVELOPMENT.md)。
