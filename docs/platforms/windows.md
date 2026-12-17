# Windows 客户端

Windows 是独立 WinUI 3 / .NET 应用，不是 Flutter 桌面构建。Core 处理消息与状态语义，Infrastructure 负责网络、存储与系统服务，App 负责原生界面。

## 启动与配对

重复启动会把激活请求转给现有实例，恢复主窗口或配对窗口。启用托盘后也适用。

当前 [App.xaml.cs](../../MicaGoWindowsClient/src/micaGO.App/App.xaml.cs) 会先检查本地已保存配对，有配对则直接显示主窗口并在后台恢复连接；没有配对或恢复失败才显示连接窗口。旧文档中“永不自动恢复”和更早的“配对页 Loaded 阻塞恢复”都不能直接套回当前实现。

ConnectionWindow、MainWindow 和连接页使用代码构建的原生 WinUI 宿主。早期 compiled Window / 启动页 XBF 在 Release 下发生过原生崩溃，不恢复这些 XAML 宿主，除非有隔离的发布与启动验证。

配对支持 v4 JSON、可选摄像头和 QR 图片；识别结果先填入，按连接后才兑换。兑换前检查 Credential Manager。普通连接配置 JSON 不含凭据，Credential Manager 保存设备凭据。

鉴权拒绝会结束当前凭据会话，停止迟到响应和重连，关闭聊天/媒体并清理旧配对内容。普通 403 不按撤销处理。偏好队列保持服务器范围，不能串到新配对。

## 消息与缓存

- 消息与缓存身份保留 `chat_guid + guid`，不单用 GUID。
- `Message.PresentationKey` 保留本地发送到服务端确认的展示身份；`Message.ServerKey` 才是同步隐藏身份。
- `MessageSemantics` 负责正文规范化、发送匹配、离线/跳转时间线断层检测（`HasOfflineMiddleGap` / `ReplaceServerRows`）与 URL 提取；`ThreadPresentation` 负责时间、发送者分组、回应、回复、本地化系统消息、消息显示偏好（`MessageDisplayOptions`）和脚注。
- `ChatSummary` 和 `MessageRow` 是稳定行对象。更新状态不应替换整行或 Reset 整个列表。
- `ChatListCollection.Apply` 负责聊天列表差异。实时事件只更新受影响路线，旧事件不倒退预览或未读。
- 发送结果不确定时保留待确认状态。文字和附件任务保存到 `pending_sends`，旧 `pending_uploads` 有迁移，不能自动重新发送。
- 历史使用服务端统一多路线游标，每次 50 行；离线向上翻页使用 `date_created <=` 加边界 `excludeGuids` 并排除隐藏记录，避免同毫秒消息漏页。顶部滚动加载旧消息保留首个可见行位置；引用/搜索跳转不重叠历史窗口时替换确认窗口并提供回到最新入口。

不要把本地实时修改再作为旧缓存快照合并，导致临时行复活；切换会话后不能保留其他路线的临时或确认消息。

## 联系人

支持从 Mac 单向同步联系人与缩略头像（存入独立 `server_contacts` 表与 `server_contact_avatars` 目录，仅对非隐藏可见会话按 SHA-256 懒加载缩略图），同时保留本地 vCard 导入入口（解析使用 `FolkerKinzel.VCards`）。本机导入始终优先于 Mac 同步结果且不回传服务端；清除导入联系人仅清理本地 `vcf` 记录与关联，保留 Mac 同步数据，关闭 Mac 同步或解绑时清理 `server_contacts`。名字不作为合并 key。RFC UID 或持久 fallback ID 提供 `contact_id`；同批导入和后续重复导入都要复用身份。

头像按内容哈希本地缓存。清联系人仅清理本地导入联系人和头像，不删除聊天、配对或 Mac 同步数据。不要恢复 Google OAuth/People 或 CSV 导入界面。

## 原生界面

自定义聊天背景使用 WinUI 原生 `Image.Stretch`，支持原始大小（不缩放，超出区域裁剪）、填充（拉伸）、均匀（完整显示，可能留白）和均匀填充（保持比例铺满，可能裁剪）。默认均匀填充；选择持久保存。

当前聊天画布延伸到浮动编辑器后方。窗口层使用两层 `MicaKind.Base`：侧栏透明透出 Mica，主内容区与二级页使用 `LayerFillColorDefaultBrush`，嵌套顶部会话栏使用轻量半透明叠层避免双重加雾；输入胶囊、附件暂存条与独立发送按钮使用应用内 Acrylic 模糊聊天背景。系统桌面背景采样不能冒充聊天背景模糊，高对比度保持不透明回退。

选择文件、剪贴板粘贴或拖拽进入聊天区先暂存到输入框上方的附件暂存条（含缩略图、体积统计与单项移除），确认后再随消息发送；语音录制支持先停止并试听再决定发送或取消。

侧栏支持右键置顶/静音/标读/隐藏/选择，也支持 `Ctrl+点击` 或菜单进入会话多选批量操作，隐藏会话与隐藏消息均提供 5 秒撤销入口。侧栏搜索同时筛选本地会话并补充全局历史消息搜索；会话顶栏、详情页与 `Ctrl+Shift+F` 提供会话内消息搜索并支持跳转到历史上下文。消息多选支持全选、批量复制、带头像与服务标识的转发选择器和批量隐藏。

会话详情结合本地条件索引与 `/api/chats/media` 展示共享媒体（含“查看全部”画廊）、共享文件、共享链接、已解析联系人的群成员头像/姓名及会话本地自定义头像。媒体查看器跨合并路线聚合媒体、过滤贴纸，支持键盘左右翻页、`Ctrl+C` 复制图片，以及不关闭窗口的另存与外部打开操作。

底部留白来自实际编辑器高度，包含附件暂存条、多行、大字体、录音和多选状态，不用固定高度遮挡最后一条消息。原生 TextBox 的焦点、选择、输入法、粘贴行为应保留。

侧栏仍保留 `ListViewItemPresenter` 模板根，当前选中效果使用覆盖在可视区域上的共用选中指示条；它与实时单行重排动画分开。通用 ItemsControl 进场/容器动画保持关闭，避免回收闪烁。新消息的单次进场由稳定 MessageRow 标记，使用短距离位移；已有消息交给原生列表布局，不按新增行高度整屏补偿。历史、确认、脚注更新和回收不能重复播放，状态更新保留未变化的正文与回应内容。设置分类在当前 SettingsPage 内切换，避免重复初始化；进入子页面仍使用原生导航。快速切换聊天后，过期页面回调不能更新输入框或滚动位置。

Composition 回收要重置 opacity、scale、translation。停止 Translation 动画前先启用 translation，否则切换长会话可能抛出 `E_INVALIDARG`。列表滚动由原生布局与锚点控制，不叠加每条发送的手动滚动动画。

中文文本通过统一 Language 和字体回退处理，图标和 emoji 字体分开。系统字体覆盖不足的 Emoji 17 序列使用现有 SVG，国家与地区旗帜使用随附 FluentFlags 3D PNG（可在外观设置开关，默认开启），并保留[第三方声明](../../MicaGoWindowsClient/THIRD-PARTY-NOTICES.md)。

Ctrl+F 搜索，F6 / Shift+F6 切区域，Shift+F10 / 菜单键打开消息菜单。侧栏宽度可拖动并保存，详情区保留最小宽度；不要让自适应布局覆盖用户拖动结果。

媒体查看器使用独立窗口，画布留白和底栏透出窗口的系统 Mica 背景。图片默认适应窗口，可用底部滑块缩放。鼠标移入画布时显示翻页按钮，左右方向键切换媒体，Esc 关闭窗口。复制、另存为和打开方式收在右上角菜单。

## 通知、托盘与设备

原生通知需要架构匹配的 `Microsoft.WindowsAppRuntime.Insights.Resource.dll`，由项目构建步骤提取。`IsSupported()` 为 true 不保证 `Register()` 成功，保留 HRESULT 供诊断。联系人图失败时应回退为正常通知，不能丢掉投递。

通知可直接使用已缓存的 Mac 联系人头像，无需导入 vCard。首次用于通知时，客户端按 `.img` 文件头识别 JPEG 或 PNG，在同目录缓存带对应扩展名的副本，随原头像一起清理。通知不等待头像下载。

通知偏好在实时连接前载入，初次历史补齐保持静默。通知支持内联回复与“标为已读”操作，均不携带凭据，执行前检查当前会话；不确定发送不能自动重试。通知点击、标读和回复清理携带原消息截止点，只移除截止点以内的通知。

外观设置包含消息显示偏好（隐藏空不支持项、合并连续系统提示、合并回应、特效提示）；在「设置 → 通用」开启开发者模式后，设置侧栏显示「开发者」，其中包含离线测试联系人和实时同步诊断（状态、游标、有界事件日志，以及立即同步、重连、复制/清空日志）。

静音写入服务端聊天规则，网络失败时显示错误并恢复开关。首次成功连接新静音接口时，已有本地静音按当前聊天路线迁移到服务端；之后从服务端回填，Windows 和 Flutter 共用静音状态。

托盘默认关闭，只有用户启用才注册；启用时关窗才隐藏到托盘。托盘资源损坏应关闭该功能，不让应用启动崩溃。菜单保持系统绘制并跟随主题。

设备使用保存在 SQLite 外的稳定随机 ID，注册为 Windows/native，无 FCM。清缓存不能创建另一台重复设备。

## 打包与验证

使用 [package-release-x64.ps1](../../MicaGoWindowsClient/scripts/package-release-x64.ps1) 的正常 x64 Release build 输出，再由安装器脚本包装。客户端每天静默检查一次 GitHub Releases 并缓存检查结果与已跳过版本；发现包含 Windows 安装包的新版本时，在设置/关于入口显示角标并通过侧栏 `InfoBar` 提示，弹窗展示更新说明并支持流式下载、SHA-256 校验后拉起 Inno Setup 安装器并优雅退出当前进程（含托盘释放）。升级与卸载时，Inno Setup 在 `PrepareToInstall` / `InitializeUninstall` 中自动关闭运行中的 `micaGO.App.exe`（包括托盘驻留状态）：先通过 `Local\micaGO.App.Shutdown` 事件请求新版优雅退出（释放托盘图标与句柄），对不支持该事件的旧版依次回退到 `taskkill /IM` 与 `taskkill /F /T /IM`，并保留 Restart Manager 检查；仅在跨权限无法自动关闭时提示用户手动退出。验收时分别用前台和托盘状态运行旧版再启动安装器，确认能自动关闭并继续升级。不要换成旧的 RID-specific self-contained publish 路径；它曾在激活 Page XBF 时崩溃。

[Core 契约测试](../../MicaGoWindowsClient/tests/micaGO.Core.ContractTests) 覆盖语义与协议；原生构建、Release 启动、DPI、主题、IME、辅助功能、通知和摄像头要在 Windows 上检查。不要把文档中的历史测试数量当作当前覆盖数量。
