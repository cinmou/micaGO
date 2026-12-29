# micaGO 架构设计

micaGO 把 Mac 上的 Messages 提供给用户自己的其他设备。项目不包含托管账号服务或云端消息中继；远程隧道、反向代理和推送服务均由用户按需配置。

## 组件分工

| 组件 | 职责 | 代码入口 |
| --- | --- | --- |
| Go 服务端 | 只读同步 Messages、维护 `relay.db`、提供 REST/WebSocket API、执行发送、内嵌可选网页端 | [app.go](../MicaGoServer/micago-server/internal/app/app.go) |
| micaGO Companion | 管理自有后端进程、配对、隧道、通讯录提取与服务端配置 | [MicaGoCompanionApp.swift](../MicaGoServer/micago-mac-companion/MicaGoCompanion/MicaGoCompanionApp.swift) |
| Flutter 客户端 | Android 与 Linux 上的聊天、离线缓存、后台通知与多窗口交互 | [app_controller.dart](../MicaGoFlutterClient/lib/core/app_controller.dart) |
| Windows 客户端 | 独立原生 WinUI 3 应用，共用服务端 REST/WebSocket 协议 | [App.xaml.cs](../MicaGoWindowsClient/src/micaGO.App/App.xaml.cs) |
| 内嵌网页端 | Go 二进制内置的可选浏览器客户端，使用独立密码登录与受限会话 | [webui](../MicaGoServer/micago-server/internal/webui) |

```mermaid
flowchart LR
    Messages["Mac Messages"] --> ChatDB[("chat.db")]
    ChatDB --> Sync["Go 同步任务"]
    Sync --> Relay[("relay.db")]
    Relay --> API["REST API / 可选 Web UI"]
    Sync --> WS["WebSocket 事件"]
    API --> Client["Flutter / Windows / 浏览器"]
    WS --> Client
    Client --> Send["发送接口"]
    Send --> AppleScript["AppleScript / 可选 IMCore"]
    AppleScript --> Messages
    Companion["micaGO Companion"] --> Control["本机控制接口 (127.0.0.1:3000)"]
    Control --> Sync
    Sync -. "可选推送" .-> Push["UnifiedPush (Web Push) / 自建 FCM"]
    Push -. "加密载荷或通知数据" .-> Client
```

## 数据归属

`chat.db` 是 Apple Messages 数据库，Go 后端只读访问；消息发送交由 Messages 执行，随后从 `chat.db` 对账确认。

`relay.db` 是服务端持久化库。聊天、消息和附件索引可从 `chat.db` 重建，但配对凭据哈希、网页端密码哈希、设备注册表、消息同步规则、隐藏偏好和已读水位属于 micaGO 自有状态。清理缓存时严禁直接删除整个 `relay.db`。

客户端 SQLite 保存聊天缓存、已读镜像和待同步变更队列；客户端媒体目录保存已下载附件。待同步队列独立于普通缓存，清缓存不能丢弃尚未提交的隐藏、已读或待确认发送。

Mac 的 `~/.micago/config.yaml` 保存本机配置与管理员凭据，`tls/` 保存服务端 TLS 证书与私钥，`vapid_private_key.pem` 保存 UnifiedPush 签名私钥。备份或迁移时须一并保留，且不得提交进仓库。

## 摄取与增量同步

同步任务从 `chat.db` 读取新消息，并轮询已有消息的编辑、撤回、送达等状态变化（默认间隔 5 秒，叠加文件监听触发）。只有按 `ROWID` 递增的主扫描推进 `last_message_rowid`；时间窗口回填和状态扫描使用各自进度，不得跳过未读记录，无变化的记录不重复落库或广播。

REST 历史分页与增量追赶使用两套互不混用的游标：
- 历史分页（`/api/messages/history`）按 `(date_created, source_rowid)` 游标向旧记录翻页，触及 `relay.db` 边界时按需向 `chat.db` 回填。
- 增量同步（`/api/messages/delta`）按 `relay.db` 单调递增的变更序号追赶新消息与状态更新；消息、状态和附件变更在同一 SQLite 事务内刷新该消息的最新序号。旧 `ROWID` 游标升级时从变更流起点重放并按消息身份合并。

WebSocket 提供实时事件，断线重连后客户端仍须执行 delta 补漏。

## 状态权威源

| 状态 | 权威源 |
| --- | --- |
| 已确认消息、附件与发送结果 | 服务端从 Messages 读取的记录 |
| 待确认发送气泡 | 客户端本地临时状态，确认后与服务端记录合并 |
| 已读水位、手动未读、跨设备隐藏、会话静音 | 服务端持久状态；客户端乐观更新并排队提交 |
| 联系人姓名与头像 | Mac 通讯录可按「消息同步」过滤后单向只读下发；客户端本机联系人或本地导入 vCard 优先且不回传 |
| 当前连接线路与界面主题 | 客户端各自维护；网络线路与聊天发送账号（电话/邮箱路线）互不影响 |

同一联系人可包含多个电话或邮箱路线（`chatGuid`）。消息身份、已读水位、隐藏偏好与发送确认均保留具体路线，不仅凭联系人名字合并。详见[消息](features/messaging.md)与[未读](features/unread.md)。

## 信任边界

默认本机 HTTP 控制端口为 `3000`；设备直连 HTTPS/WSS 端口为 `3001`。反向代理转发至 `127.0.0.1:3000` 时，外部请求仍按各自设备凭据或网页会话鉴权，无法获取本机管理员权限。

v4 配对码是 5 分钟单次邀请，兑换后设备持有独立可撤销凭据。局域网直连固定配对证书指纹，公网 HTTPS 校验系统信任链；详见[连接](features/connection.md)。终止 TLS 的代理可接触转发流量，传统 FCM 预览按配置经过 Google，UnifiedPush 载荷加密至设备公钥；数据边界见[通知实现](features/notifications.md)。

## 代码入口

HTTP 路由集中在 [router.go](../MicaGoServer/micago-server/internal/httpapi/router.go)，同步与持久化在 [relaydb](../MicaGoServer/micago-server/internal/relaydb)，Messages 解析在 [store](../MicaGoServer/micago-server/internal/store)。接口约定见 [API 导航](reference/api.md)，各端原生细节见[平台文档](index.zh-Hans.md#platforms)。
