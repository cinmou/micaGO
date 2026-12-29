# Windows 客户端

独立 WinUI 3 / .NET 10 客户端（Windows App SDK 2.2），分为 `micaGO.Core`（消息与同步语义）、`micaGO.Infrastructure`（网络、SQLite、凭据与系统集成）和 `micaGO.App`（原生界面）。

## 启动、窗口与配对

- 单实例激活统一转发至现有主窗口或配对窗口（含托盘隐藏状态）。
- [App.xaml.cs](../../MicaGoWindowsClient/src/micaGO.App/App.xaml.cs) 启动时优先检查已存配对：已配对则直接打开主窗口并在后台恢复连接；无配对或恢复被拒时打开连接窗口。`ConnectionWindow`、`MainWindow` 与连接宿主采用代码构建以规避 Release 下 XBF 启动崩溃。
- 配对支持粘贴 v4 JSON、摄像头扫码与导入二维码图片（识别后先填入表单，点击连接才消费邀请）。设备凭据保存在 Windows Credential Manager，普通连接配置文件不含凭据；收到服务端明确 `401`（`unauthorized`）时终止会话并清理旧配对，普通 `403` 或网络错误保留凭据。偏好待同步队列按服务器隔离。

## 消息、媒体缓存与联系人

- 列表与身份：本地消息表以 `chat_guid + guid` 为主键，`Message.PresentationKey` 保持发送确认前后行身份稳定，`Message.ServerKey` 用于跨设备单条隐藏。`ChatSummary` 与 `MessageRow` 由 `ChatListCollection.Apply` 差分就地更新，避免整表 Reset 抖动。
- 历史与待确认发送：`MessageSemantics` 处理正文规范化、发送对账、离线断层检测与链接提取；`ThreadPresentation` 负责气泡分组、回应、回复与系统事件展示。在线历史走服务端统一多路线游标（每页 50 条），离线向上翻页采用 `date_created <=` 配合 `excludeGuids` 防止同毫秒漏页；待确认消息存入 `pending_sends`，结果不确定时不自动重发。
- 媒体缓存与文件导出：媒体下载先流式写临时文件再原子替换缓存；原件、预览和可播放副本共用 256 MiB 磁盘预算（超限按最近使用时间淘汰至 90%，启动时清理 30 天未访问文件与超 1 小时未完成下载，气泡缩略图限制解码尺寸与内存 LRU）。调用系统默认程序打开历史文档时，先按原文件名与扩展名导出到临时打开目录，避免 `.original` 缓存后缀破坏系统文件关联。
- 联系人与头像：支持 Mac 联系人与缩略头像单向同步（`server_contacts` 表与 `server_contact_avatars/`，仅对非隐藏可见会话按 SHA-256 懒加载）和本地 `.vcf` 导入（`FolkerKinzel.VCards`，按 UID / fallback ID 去重，本地优先且不回传）。会话详情页支持设置本地圆形裁剪自定义头像。

## 原生界面与交互

- 外观与布局：主窗口采用 `MicaKind.Base`，自定义聊天背景延伸至顶栏后并叠加应用内 Acrylic（高对比度模式自动退回不透明系统色）；会话列表底部留白随暂存条、多行输入、字号缩放、录音与多选栏高度动态调整。
- 输入、搜索与多选：选择、粘贴或拖入的附件先进入输入框上方暂存条，语音支持试听后发送。侧栏支持右键与 `Ctrl+点击` 多选批量操作（隐藏带 5 秒撤销）、本地过滤与全局历史搜索；会话内支持 `Ctrl+Shift+F` 搜索跳转上下文及多选复制/转发/隐藏。快捷键：`Ctrl+F` 侧栏搜索、`F6`/`Shift+F6` 切区域、`Shift+F10` 或菜单键打开消息菜单。
- 查看器与渲染：会话详情原页切换媒体/文件/链接与群成员；独立 Mica 媒体查看器支持滚轮/滑块缩放、翻页、`Ctrl+C` 与另存；隐藏会话与隐藏消息共用 `HiddenItemsPage`（`SelectionMode.None` 时禁止调用 `SelectedItems.Clear()`）。侧栏以独立覆盖层绘制选中指示条、关闭通用 `ItemsControl` 进场动画，并在 Composition 容器回收时重置 `opacity`/`scale`/`translation`（停止 `Translation` 动画前须先启用 translation 以防 `E_INVALIDARG`）。Emoji 17 使用内置 SVG，国旗使用可开关的 FluentFlags 3D PNG（见 [THIRD-PARTY-NOTICES.md](../../MicaGoWindowsClient/THIRD-PARTY-NOTICES.md)）。

## 通知、托盘与更新打包

- 原生通知与托盘：运行期间通过实时 WebSocket 弹出系统通知（依赖构建阶段提取的同架构 `Microsoft.WindowsAppRuntime.Insights.Resource.dll`），直接复用本地已缓存的联系人头像（按文件头补齐扩展名副本，不阻塞等待网络），支持内联回复与按原消息时间戳截止点“标为已读”。托盘默认关闭，开启后关窗隐藏至托盘并通过 `ITaskbarList3::SetOverlayIcon` 为未静音未读会话绘制任务栏红点。
- 更新与打包：每日静默检查 GitHub Releases，流式下载并校验 `SHA256SUMS` 后拉起 Inno Setup `.exe` 安装器优雅退出；安装器优先通过 `Local\micaGO.App.Shutdown` 事件通知旧实例（含托盘）退出，超时回退 `taskkill`。打包始终走标准 x64 Release build（见[开发、测试与发布](../DEVELOPMENT.md)），核心协议由 [Core 契约测试](../../MicaGoWindowsClient/tests/micaGO.Core.ContractTests) 覆盖，原生 UI 与通知须在 Windows 实机验收。
