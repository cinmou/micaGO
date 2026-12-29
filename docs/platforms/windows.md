# Windows 客户端

独立 WinUI 3 / .NET 10 应用（Windows App SDK 2.2）。分层：`micaGO.Core`（消息与状态语义）、`micaGO.Infrastructure`（网络、存储与系统服务）、`micaGO.App`（原生界面）。

## 启动、窗口与配对

- 单实例激活转发到已有主窗口或配对窗口（启用托盘时同样适用）。
- [App.xaml.cs](../../MicaGoWindowsClient/src/micaGO.App/App.xaml.cs) 启动时先检查已保存配对：有配对直接显示主窗口并在后台恢复连接；无配对或恢复失败再打开连接窗口。
- `ConnectionWindow`、`MainWindow` 与连接页使用代码构建宿主（历史上 compiled Window / 启动页 XBF 在 Release 下发生过原生崩溃）。
- 配对支持 v4 JSON、可选摄像头与二维码图片，识别后先填入表单，点击连接才兑换。凭据存于 Windows Credential Manager，普通连接配置不含凭据。
- 收到真实 401 鉴权拒绝时终止当前凭据会话、停止迟到回调与重连并清理旧配对数据；普通 403 不按撤销处理。偏好队列按服务器隔离。

## 消息、缓存与联系人

- **稳定身份与列表**：消息与缓存以 `chat_guid + guid` 为主键；`Message.PresentationKey` 维持发送确认前后展示身份，`Message.ServerKey` 用于跨设备隐藏。`ChatSummary`、`MessageRow` 为稳定行对象，由 `ChatListCollection.Apply` 差分更新，避免整表 Reset。
- **语义与历史**：`MessageSemantics` 负责正文规范化、发送匹配、断层检测与 URL 提取；`ThreadPresentation` 负责分组、回应、回复、本地化系统提示与展示偏好。历史走服务端统一多路线游标（每页 50 行），离线向上翻页使用 `date_created <=` + `excludeGuids` 防止同毫秒漏页；待确认文本/附件存于 `pending_sends`，不自动重发。
- **联系人与自定义头像**：支持 Mac 联系人与缩略头像单向同步（`server_contacts` 表与 `server_contact_avatars/`，仅对非隐藏可见会话按 SHA-256 懒加载）和本地 `.vcf` 导入（`FolkerKinzel.VCards`，按 UID / fallback ID 去重，不按姓名合并）。本地导入优先且不回传；清空导入不影响聊天、配对与 Mac 同步。会话详情支持本地圆形裁剪自定义头像与恢复默认头像。

## 原生界面与交互

- **材质与布局**：窗口使用 `MicaKind.Base`，无自定义壁纸时顶栏透出 Mica，有壁纸时壁纸延伸至顶栏后并叠加应用内 Acrylic；聊天背景支持原生 `Image.Stretch`（默认均匀填充）。底部留白随实际编辑器高度（暂存条、多行、大字号、录音、多选）动态调整；高对比度模式退回不透明系统色。
- **输入、搜索与多选**：选择/粘贴/拖拽附件先进入输入框上方暂存条；语音支持试听后再发。侧栏支持右键与 `Ctrl+点击` 多选批量操作（隐藏带 5 秒撤销）、本地会话过滤 + 全局历史搜索；会话内支持 `Ctrl+Shift+F` 搜索与跳转上下文，消息多选支持复制、转发与隐藏。常用快捷键：`Ctrl+F` 侧栏搜索、`F6`/`Shift+F6` 切区域、`Shift+F10`/菜单键打开消息菜单。
- **详情、查看器与隐藏项**：会话详情页原页切换媒体/文件/链接（结合本地缓存与 `/api/chats/media`）与群成员；独立 Mica 媒体查看器支持滚轮/滑块缩放、左右翻页、`Ctrl+C`、`Esc` 与另存/外部打开；隐藏联系人与消息共用 `HiddenItemsPage`（禁止在 `SelectionMode.None` 时清空 `SelectedItems`）。
- **动画与渲染**：侧栏保留 `ListViewItemPresenter` 并以覆盖层选中指示条分离重排动画；关闭通用 `ItemsControl` 进场动画避免回收闪烁；Composition 容器回收重置 `opacity`/`scale`/`translation`，停止 `Translation` 动画前须先启用 translation 防 `E_INVALIDARG`。Emoji 17 使用随附 SVG，国旗使用 FluentFlags 3D PNG（外观可开关，声明见 [THIRD-PARTY-NOTICES.md](../../MicaGoWindowsClient/THIRD-PARTY-NOTICES.md)）。

## 通知、托盘、更新与打包

- **通知与托盘**：原生通知依赖构建步骤提取的架构匹配 `Microsoft.WindowsAppRuntime.Insights.Resource.dll`（保留 `Register()` HRESULT 诊断）。通知直接复用已缓存的 Mac 联系人头像（按文件头补扩展名副本，不阻塞等待下载），支持内联回复与按原消息截止点“标为已读”。托盘默认关闭，启用后关窗隐藏到托盘；未静音未读会话通过 `ITaskbarList3::SetOverlayIcon` 显示任务栏红点。静音通过服务端接口同步。设备注册使用 SQLite 外稳定随机 ID（Windows/native，无 FCM）。
- **更新与打包**：每日静默检查 GitHub Releases，弹窗支持流式下载与 SHA-256 校验后拉起 Inno Setup `.exe` 安装器并优雅退出。升级/卸载时安装器通过 `Local\micaGO.App.Shutdown` 事件优先优雅关闭运行中实例（含托盘），对旧版依次回退 `taskkill`。打包脚本见[开发](../DEVELOPMENT.md)（始终使用正常 x64 Release build，避免未经验证的 RID self-contained publish）。
- **验证**：[Core 契约测试](../../MicaGoWindowsClient/tests/micaGO.Core.ContractTests)覆盖语义与协议；原生构建、Release 启动、DPI、主题、IME、通知、托盘与摄像头需在 Windows 实机验收。
