# Flutter 客户端

Flutter 客户端面向 Android（最低 API 24）与 Linux。Windows 使用独立 WinUI 客户端；其他平台工程目录不代表同等支持与验收。

## 主要位置

| 位置 | 内容 |
| --- | --- |
| `lib/core/app_controller.dart` | 配对、线路、同步、设备与全局状态 |
| `lib/core/network/` | REST、WebSocket、偏好同步、通知 |
| `lib/core/storage/` | 凭据、SQLite、媒体缓存 |
| `lib/features/chats/` | 消息模型、会话线程与媒体界面 |
| `lib/core/ui/` | 共用弹窗与提示 |
| `lib/core/l10n/app_localizations.dart` | 英文、简体与繁体文案（三表保持 key 一致） |

## 凭据、网络与生命周期

- 扫码与粘贴均只接受 v4 安全邀请，共用 `saveAndActivate`，随后走线路选择与 delta 补齐。兑换成功后若 Keystore 写入失败，重试使用内存中已发放凭据，不重复消费邀请。
- 仅在硬件 Keystore 探测失败且用户明确同意时启用软件加密存储（独立目录、不参与系统备份，无法防 root）；解绑或凭据撤销时同时清理两类存储。
- 回到前台先检查已有鉴权连接再决定重连与 delta 补齐，短暂失焦或权限弹窗不打断健康连接；过期历史请求或探测结果不能覆盖最新会话、线路与前台状态。
- 原生 WebSocket 使用协议 ping 与握手超时，重连探测串行；凭据被拒绝后停止自动重连。REST 请求共用传输、状态码与 `ApiException` 错误处理。

## 聊天、界面与更新

- 消息身份、发送确认、已读与媒体缓存规则见[消息](../features/messaging.md)、[未读](../features/unread.md)、[媒体](../features/media.md)。线程展示列表按消息集合与隐藏状态缓存，重建时复用列表身份。
- 通讯录支持“同步 Mac 联系人”（单向只读，元数据存 `server-contacts.json`，缩略头像按 SHA-256 懒加载缓存在 `server-contact-avatars/`，关闭或解绑自动清理）及本机通讯录匹配 / Linux vCard 导入；本机联系人优先且不反向同步。
- 弹窗与 bottom sheet 行为集中在 `core/ui/app_dialog.dart`，配对弹窗共用 `pairing_dialogs.dart`，非模态提示与隐藏 Undo 共用 `TopBanner`。
- 「设置 → 显示」提供 85%–130% 字号与粗体开关（叠加系统辅助设置）；「外观」页内调整配色、聊天背景与应用图标；应用语言位于设置首页「关于」上方（Linux 位于「通用」）。开发者模式由连续点击版本号解锁，在子页底部提供关闭入口。
- 自动检查更新默认每日静默查一次 GitHub Releases 并持久化结果与跳过版本。Android 支持应用内下载 APK、校验 `SHA256SUMS`、复用已校验包并唤起 `FileProvider` 安装器；Linux 下载 `.tar.gz` 或打开发布页。

## Android 专属规则

- 系统通知与 FCM 后台引擎复用同一套通知模型、原生插件与 SQLite 缓冲，见[通知](../features/notifications.md)。
- 「设置 → 外观 → 应用图标」提供默认、经典与简约三套图标，基于 3 个 `activity-alias` 指向始终启用的 `MainActivity`（`singleTask` + `MAIN/INFO` 稳定入口，避免通知和快捷方式指向被禁用的别名）。别名名称跨升级保留；Android 13+ 批量切换状态，旧版先启后禁。图标源与生成脚本在 `tool/launcher_icons/` 与 `tool/generate_launcher_icons.cjs`（使用开发工具 `sharp`，经典版保留原安卓资源不重合成）。

## Linux 桌面规则

- **打包与图标**：应用图标由 `tool/generate_launcher_icons.py`（依赖 `rsvg-convert`）生成到 `linux/icons/hicolor/`。`.deb` / `.rpm`（`linux/packaging/nfpm.yaml`）与 Arch 配方（`linux/packaging/aur/PKGBUILD`）安装到 `/opt/micago/`，建立 `/usr/bin/micaGO` 与 `/usr/bin/micago` 软链并注册 desktop/图标；便携 `.tar.gz` 解压直接运行 `./micaGO`。设备注册平台值为 `linux`。
- **窗口、托盘与多窗口**：单实例依赖会话 D-Bus，记住窗口尺寸/最大化状态（`micago/window_state.ini`）并在标题栏显示未读数。设置页与图片查看器作为共享引擎的独立 GTK 窗口打开（`runWidget` / `ViewCollection`），共享底栏面板在 Linux 渲染为带关闭按钮的桌面对话框。默认关窗即退出；开启“关闭窗口后常驻系统托盘”（`micago.linux.trayEnabled`）后依赖 AppIndicator/Ayatana（构建需 `libayatana-appindicator3-dev`），托盘/通知唤醒隐藏窗口时强制重绘避免 KDE Wayland 黑屏。
- **输入、交互与外观**：仅支持粘贴配对 JSON（无摄像头扫码）；通知设置隐藏 Android 专属项。输入框支持 `Enter` 发送、`Ctrl+Enter` 换行（组合输入法时不发送），加号菜单提供 GTK 多选文件与录音（依赖 `parecord` / `ffmpeg`）。右键或 `Shift+F10` 打开操作菜单，常用快捷键：`Ctrl+F` 搜索、`F5` 刷新、`Ctrl+,` 设置、`Ctrl+W` 关闭子窗口、`Alt+↑/↓` 切会话、`Ctrl+Q` 退出；图片查看器支持滚轮缩放、`Ctrl+C` 复制、`Ctrl+S` 另存。专属 “Linux” 配色参考 KDE Breeze，字号缩放保存在 `micago.linux.textScale`，侧栏宽度保存在 `linux_sidebar_width`。
- **本地 vCard 导入**：通过 GTK 原生文件框流式读取 UTF-8 `.vcf`（兼容 CR/LF、折行与 quoted-printable），按 UID SHA-256 或电话/邮箱去重（不按姓名合并），头像缩放至最长边 256px PNG 按内容哈希存于 `linux-contact-avatars/`，元数据原子写入 `linux-contacts.json`。

## 验证

[测试目录](../../MicaGoFlutterClient/test) 覆盖配对、线路、发送确认、通知、布局与状态同步。构建与实机步骤见[开发](../DEVELOPMENT.md)。
