# 消息、发送与会话

## 消息身份

每条消息归属具体聊天路线，由 `chatGuid` 与服务端消息 `guid` 共同唯一标识；同一联系人合并多个电话或邮箱时不得省略 `chatGuid`。

发送前生成的 `tempGuid` 和界面行 key 仅用于本机乐观气泡与对账，不能充当跨设备持久身份。单条消息隐藏的持久键为 `chatGuid + U+001F + messageGuid`（Windows 对应 `Message.ServerKey`）。

## 历史分页与增量同步

会话列表由 `GET /api/chats` 提供；消息全文与附件文件名搜索使用 `GET /api/messages/search`。

历史查询统一走 `GET /api/messages/history`（支持多条 `chatGuid` 路线合并分页及 `?around=<messageGuid>` 上下文定位），服务端按 `(date_created, source_rowid)` 返回不透明分页游标，客户端不逐路线并行拉取再本地拼接。翻至 `relay.db` 缓存上界时，服务端按需从 `chat.db` 向旧历史回填（遵循当前消息同步屏蔽规则，不推进 `last_message_rowid`，也不触发实时推送）。离线翻页回退本地 SQLite，遇到长离线造成的中间断层时不静默拼接断层两端。

客户端采用两段式历史加载与阅读位置恢复：
- 向上滚动自动分页至服务端配置的 `recentMessagesPerChat`（默认 `200` 条）；到达上限且仍有更早消息时停在列表顶部展示“加载更多”按钮，加载时保持当前视口无跳动。
- 偏离底部浏览历史时收到新消息不强拉回底部，仅在回到底部按钮展示未读角标。
- 各端在本地按会话保存阅读位置锚点（不跨设备同步）：靠近底部退出时清除锚点；停在历史位置退出时记录锚点，下次打开优先从本地缓存或 `?around=<messageGuid>` 恢复，发送消息或点回到底部时清除。

`GET /api/messages/delta` 按 `relay.db` 变更序号追赶新消息、回填补查和状态变更，不用于向上翻历史。游标是不透明整数，不可由 `ROWID` 推算；隐藏、已读或联系人合并均不改变消息摄取与历史游标。

## 发送确认状态机

客户端先插入乐观气泡，再提交文本或附件；服务端交由 Messages 发送后轮询 `chat.db` 确认。

- 明确拒绝，或建连前即可确认未送达的网络错误（DNS 失败、连接被拒、网络不可达、TCP 建连超时、TLS 握手失败、`503` 或断连态 `502`）：直接标为发送失败，允许用户手动重试。
- 建连后的 HTTP 响应超时（客户端文本超时 28 秒，高于服务端 20 秒确认窗口）、`202 send_confirmation_timeout`、传输中断或 `504`：消息可能已发出，必须保持“等待发送确认”，严禁自动重发。AppleScript 已提交但客户端中途断连时，服务端保留 `sent_unconfirmed` 延迟对账。

`send:match` 带 `tempGuid` 时只确认对应气泡；服务端消息认领保留至少 130 秒并覆盖在途发送窗口。delta 兜底匹配按本次请求开始时间作下界并逐条消费候选，禁止把同一条服务端消息匹配给多个临时气泡；附件匹配同时核对文件名、大小与时间窗口，存在歧义时不强猜。气泡确认后保持原展示身份与位置并切换为服务端字节，迟到的旧缓存快照不得重新插入已确认的临时气泡。

服务端 WebSocket 广播对每条连接使用独立有界发送队列，慢连接单独踢出，不阻塞其他客户端与同步主循环。SMS 发送须服务端开启 `allowSmsSend`；编辑、撤回和删除依赖可选 IMCore 能力探测，不支持时如实返回能力状态。

## 消息解析与联系人同步

解析层区分正文、附件、回应（Tapback，含 `associatedMessageEmoji` 自定义表情）、回复、系统事件与撤回；空正文的回应记录仍需同步，并剥离 `U+FFFC` 对象占位符。气泡分组、时间分隔与群聊发言者脚注在各端展示模型内统一计算。

Mac 授予通讯录权限后，Companion 将联系人姓名、号码/邮箱、稳定 `contactId` 哈希及 256px 内缩略头像写入 `relay.db`，按「消息同步」规则过滤后向各端单向只读下发；客户端仅对可见非隐藏会话按 SHA-256 懒加载头像。Android 本机通讯录及 Linux / Windows 本地导入的 vCard 始终优先于 Mac 同步联系人且不回传。一对一会话可按稳定联系人身份合并展示，发送时仍须指定明确路线；群聊不参与合并。各端路线选择入口细节存在差异，修改前分别核对两端实现。

## 隐藏、屏蔽与静音

- 隐藏会话：跨设备同步；继续后台摄取历史，但从列表隐藏且不弹通知。
- 隐藏单条消息：跨设备同步可见性，不删除 Mac `chat.db` 原始记录。
- 消息同步（Sync Control）屏蔽：控制后续同步与推送下发，不自动抹除已同步记录。
- 会话静音：通过 `PUT /api/chats/mute` 在同一事务内更新合并会话涉及路线的推送模式并广播刷新，保留管理员其余同步规则；取消静音恢复继承默认策略。

会话与单条消息隐藏采用带版本检查与 `mutationId` 幂等保护的批量接口；清理本地缓存时必须保留待同步队列，旧本地记录不得无提示覆盖服务端新版本。

## 代码与测试

- 服务端：[httpapi](../../MicaGoServer/micago-server/internal/httpapi)、[relaydb](../../MicaGoServer/micago-server/internal/relaydb)。
- Flutter：[thread_controller_reconciliation_test.dart](../../MicaGoFlutterClient/test/thread_controller_reconciliation_test.dart)、[late_send_confirmation_test.dart](../../MicaGoFlutterClient/test/late_send_confirmation_test.dart)、[message_visibility_thread_test.dart](../../MicaGoFlutterClient/test/message_visibility_thread_test.dart)。
- Windows：[MessageSemantics.cs](../../MicaGoWindowsClient/src/micaGO.Core/Models/MessageSemantics.cs)、[LateSendConfirmationTests.cs](../../MicaGoWindowsClient/tests/micaGO.Core.ContractTests/LateSendConfirmationTests.cs)、[ContactConversationTests.cs](../../MicaGoWindowsClient/tests/micaGO.Core.ContractTests/ContactConversationTests.cs)。
