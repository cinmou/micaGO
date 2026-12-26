# 消息、发送与会话

## 消息身份

一条消息属于具体聊天路线。使用聊天 GUID 和服务端消息 GUID 定位它；同一联系人下的多个电话或邮箱不能省略路线。

客户端发送前会建立临时气泡。临时 GUID 和展示用 key 不能充当跨设备消息身份。隐藏单条消息时，持久 key 为 `chatGuid + U+001F + messageGuid`；Windows 使用 `Message.ServerKey`。

## 历史与增量

聊天列表来自 `/api/chats`。历史使用 `/api/messages/history`，可查询多个路线，服务端按 `(date_created, source_rowid)` 返回统一分页游标，并支持 `?around=<messageGuid>` 获取上下文窗口用于引用回复、搜索结果定位或阅读位置恢复。不要恢复客户端逐路线并行取历史后再拼接的做法。当客户端翻到 `relay.db` 当前缓存边界时，服务端按需从 Mac `chat.db` 继续向前回填历史消息写入 `relay.db`（不推进 `last_message_rowid` 主扫描游标，也不触发实时通知），遵循当前同步屏蔽规则。离线或网络异常时，客户端向上翻页自动回退读取本地 SQLite 历史，且检测到长时间离线后的中间断层时不静默拼接断层两端。消息全文与附件文件名搜索使用 `/api/messages/search`。

客户端采用两段式历史加载与双向无跳动滚动：向上滚动时自动分页加载至 Mac 端配置的 `recentMessagesPerChat` 默认同步窗口（默认 `200` 条，Mac Companion 展示为“每会话默认同步条数”）；达到该上限且仍有更早记录时停止自动加载，在列表顶部展示简洁的“加载更多”按钮按需继续向前加载，并保持当前阅读视口不跳动。处于历史浏览状态（偏离底部）收到新消息时不强行拉回底部，并在回到底部按钮上展示未读计数角标。各客户端在本地持久化每会话的阅读位置锚点（不跨设备同步）：靠近底部退出时清除锚点，下次打开默认停在最新消息；停留在历史位置退出时记录锚点并在下次打开时恢复（优先命中本地缓存，超出范围时通过 `?around=<messageGuid>` 恢复），点击回到底部或发送消息时回到实时底部并清除锚点。

`/api/messages/delta` 按 relay 变更序号追赶新消息、补查插入和已有消息的更新，不用于向上翻历史。游标是不可解释的整数，不能由消息 ROWID 推算。旧 ROWID 游标升级后会重放现有记录，客户端按消息身份合并。隐藏、已读或联系人合并不能改变消息摄取和历史分页游标。

## 发送状态

客户端先显示乐观气泡，再上传或提交文本。服务端通过 Messages 发送，随后从 `chat.db` 查找确认记录。

明确拒绝以及建连前即可确认未送达服务器的网络失败（DNS 失败、连接被拒、网络/路由不可达、TCP 建连超时、TLS 握手失败、503 或断连态下的 502）直接显示发送失败并由用户重试。建连之后的 HTTP 响应超时、202 `send_confirmation_timeout`、传输中断或 504 可能仍已发出，必须保留“等待确认”的可能性，不能自动重发。客户端文本发送超时（28 秒）略高于服务端确认窗口（20 秒），避免高延迟下客户端抢先断开；AppleScript 成功交由 Messages.app 后若客户端在确认轮询中途断连，服务端保留 `sent_unconfirmed` 延迟对账而非误报不可恢复失败。

服务端 WebSocket 广播采用每连接独立有界发送队列，慢客户端或假死连接只会被单独踢出，不阻塞其他客户端与同步循环。Flutter 的增量补拉（`catchUp` / `runDeltaSync`）优先独立拉取 delta（不被偏好、已读或 `/api/sync/now` 瞬时失败阻断），支持合并重跑与在线瞬时失败退避补拉；会话页与列表页在瞬时 502/503/504、超时或连接恢复后自动重载。

Flutter 持续显示本地气泡的“等待发送确认”。长按等待确认或发送失败的气泡可以从本机移除它。Mac 随后同步到的真实消息仍会显示。

`send:match` 带具体 `tempGuid` 时只确认对应发送；确认后的消息认领会保留至少两分钟加十秒，并延长到可能匹配该记录的在途发送结束。匹配下界使用本次请求开始时间，未确认记录超过恢复期限后清理。delta 兜底匹配需要逐条消费候选，不能把一条服务端消息确认到多个临时气泡。附件匹配含名称、大小和时间范围，存在歧义时不猜。

本地气泡确认后应保留展示身份和位置，并采用服务端确认的媒体内容。后到的旧缓存快照不能重新插入临时气泡，也不能把消息带到另一个聊天中。

SMS 发送需要服务端允许；不能根据会话最新预览来自哪个账号来推断可发送路线。编辑、撤回和删除使用可选 IMCore 能力检测，无法支持时给出真实状态。发送回应、输入状态和群组管理不属于现有发送接口。定时发送尚未实现，旧路线图不代表当前承诺。

## 显示

消息解析区分正文、附件、回应、回复、系统事件与撤回。空正文的回应仍然需要同步；不能把所有空文本行当无效记录丢弃。自定义 Tapback 使用 `associatedMessageEmoji`。

分组、时间分隔、群聊发送者和送达脚注由各端的消息展示模型处理。不要在页面、气泡和同步层各写一套不同的分组规则。空对象占位字符不能直接显示成正文。

## 联系人合并与单向同步

联系人名字不是唯一身份。Mac 端在授权通讯录权限后，可通过 `relay.db` 向已配对设备（Android、Linux、Windows、Web UI）**单向只读同步**联系人姓名、号码/邮箱、稳定 `contactId` 哈希及缩略头像（不回传客户端本地联系人）。服务端按当前 Sync Control 规则过滤（被屏蔽或不在白名单内的联系人与头像不下发），客户端仅对可见会话按内容 SHA-256 懒加载缩略图，默认不拉取隐藏会话和无会话联系人的头像。

Flutter 移动端仍支持本机通讯录，Linux 和 Windows 仍支持本地导入 vCard；客户端本地联系人始终优先于 Mac 同步联系人，清除本地导入时自动回退到 Mac 同步结果。

一对一会话可以按稳定联系人身份合并。发送时仍要保留明确的路线；群聊不参与联系人合并。

两端的合并入口和路线范围并非完全相同。当前没有已经批准的跨端统一选择流程；后续修改应核对两端实现，不把旧建议直接当成产品要求。

## 隐藏、屏蔽和本地设置

- 隐藏聊天：跨设备同步，聊天继续摄取，但不出现在列表且不通知。
- 隐藏消息：跨设备同步单条可见性，不删除 Messages 原始记录。
- Sync Control 屏蔽：控制后续同步或推送，不自动清除已经同步的数据。
- 静音：Windows 与 Flutter 通过 `PUT /api/chats/mute` 保存聊天路线的推送静音，合并会话的多路线在同一事务更新；保留管理员已有同步规则。成功后广播规则变化，其他客户端刷新静音状态。取消静音回到继承默认推送策略。
- 置顶、主题和联系人匹配：按各端现有设置处理。

聊天和消息隐藏使用带版本检查、mutation ID（操作 ID）的服务端批量更新。Flutter 的 `HiddenPreferenceSync` 共用队列、冲突处理和服务端隔离，聊天与消息各自保留存储键、身份和本地记录迁移；已读状态使用独立同步实现。客户端保存待同步操作，冲突时提供明确选择。清缓存要保留队列；旧本地隐藏记录不能无提示覆盖服务端。

## 实现与验证

- 服务端：[httpapi](../../MicaGoServer/micago-server/internal/httpapi)、[relaydb](../../MicaGoServer/micago-server/internal/relaydb)。
- Flutter：[thread_controller_reconciliation_test.dart](../../MicaGoFlutterClient/test/thread_controller_reconciliation_test.dart)、[late_send_confirmation_test.dart](../../MicaGoFlutterClient/test/late_send_confirmation_test.dart)、[message_visibility_thread_test.dart](../../MicaGoFlutterClient/test/message_visibility_thread_test.dart)。
- Windows：[MessageSemantics.cs](../../MicaGoWindowsClient/src/micaGO.Core/Models/MessageSemantics.cs)、[LateSendConfirmationTests.cs](../../MicaGoWindowsClient/tests/micaGO.Core.ContractTests/LateSendConfirmationTests.cs)、[ContactConversationTests.cs](../../MicaGoWindowsClient/tests/micaGO.Core.ContractTests/ContactConversationTests.cs)。
