# 通知与推送实现

> 用户配置说明见 [Notifications & push](../notifications.md) · [通知与推送设置](../notifications.zh-Hans.md)。

## 投递渠道

服务端通知分发器支持 `none`（默认关闭）、`webhook`、`fcm` 和 `unifiedpush`；旧配置中的废弃 `hms` 段直接忽略，未配置或服务账号无效的 `fcm` 不列为可用渠道。

客户端在线时通过 WebSocket / delta 获取消息并由本机生成通知；前台实时连接已消费的消息须按消息身份与后台推送去重，不得重复弹窗。Windows 与 Linux 仅在进程运行期间通过实时 WebSocket 显示系统通知，不使用 FCM 或 UnifiedPush；桌面平台通知细节见 [Flutter](../platforms/flutter.md) 与 [Windows](../platforms/windows.md)。

## UnifiedPush（Web Push）

`unifiedpush` 渠道发送 RFC 8030 标准 Web Push：载荷采用与 FCM `data` 一致的扁平字段，按 RFC 8291（`aes128gcm`）加密至设备公钥，并以 RFC 8292 VAPID 签名。VAPID P-256 私钥首次加载时原子生成于 `~/.micago/vapid_private_key.pem`（`0600`），文件损坏时直接报错，不静默覆盖以免已有订阅全部失联。客户端经 `GET /api/push/unifiedpush` 读取 VAPID 公钥，注册时 `pushToken` 为 `{endpoint,p256dh,auth}` JSON；收到推送网关 `404`/`410` 时清除该设备令牌，设备列表接口仅暴露 `pushEndpointHost`，投递失败日志只记 host 与状态码，不打印响应正文或完整能力 URL。

出站安全边界：Mac 默认仅向公网 HTTPS 端点发 POST，每次建连前校验全部 DNS 解析结果（IPv6 限 `2000::/3` 并剔除保留/文档/隧道段，IPv4 映射地址按 IPv4 核验）并直连已核验 IP，忽略环境代理、禁止重定向、拒绝环回/链路本地/内网/组播地址。局域网自建分发器须由 Mac 管理员在 `config.yaml` 的 `unifiedpush.private_hosts` 中显式列出准确主机名或 IP（不支持通配符，配对设备无权修改，仍强制校验 TLS）。

Android 客户端在「设置 → 通知 → 推送服务」由用户显式选择已安装外置分发器或内置 `FCM (Google Play)` 分发器，失败时不自动静默切换；技术取舍与后台引擎兼容细节见 [ADR 0005](../decisions/0005-unifiedpush.md)。

## 传统 FCM 与 Google 数据边界

UnifiedPush 经任何网关（含内置 Google Play Web Push）投递时，网关只能看到密文、时间与包大小。以下边界仅针对自建 Firebase（`fcm`）路径：

- 预览模式决定明文经过 Google 的字段：「发送者和消息」含名称与正文；「仅发送者」不含正文；「不显示内容」省略正文、发送者姓名、handle、会话标题与 `chatGuid`（改用通用标题且点击不定位具体会话），但消息标识、时间与附件类型等元数据仍经过 Google。
- 服务账号私钥仅留在 Mac，通过 `cloud.google.com/go/auth` 2LO provider 换取并缓存 OAuth 令牌（到期前 1 分钟刷新，沿用请求取消信号与超时，不扫描环境默认凭据，关闭 SDK 调试日志，对外错误不暴露断言、令牌或原始响应体）。手机仅通过 `GET /api/fcm/client` 获取客户端公开配置。
- 可选 Firestore 同步只向 `server/config` 写入 `publicBaseUrl`，不含凭据、消息或附件。
- Companion「消息推送」关闭 FCM 时保留已存文件路径引用，显式清除配置才移除路径；文件缺失或校验失败时不得显示“已配置”。

## 通知缓冲、回复与标读契约

Android 前台与后台引擎通过 SQLite 事务共享每设备每会话的通知预览缓冲（每会话最多 6 条、总计 100 会话），配合系统 `MessagingStyle`、`Person` 与 Android 11+ 会话快捷方式展示；群聊头像与发言者个人头像严格区分。无聊天路线的测试推送不入缓冲，每次覆盖上一条。解绑或凭据撤销时一并清除系统通知与会话快捷方式。

系统通知的点击、内联回复、快捷回复（最多 4 条自定义短语及系统 `allowGeneratedReplies`，支持手机与 Wear OS）与“标为已读”动作只携带 `chatGuid`、设备 ID 和原始消息时间戳，绝不携带设备凭据：
- 点击通知打开会话时立即触发增量补拉，并在连接异常时校验活性与重连。
- 后台回复与标读执行前必须校验当前配对设备 ID 一致；回复按普通发送处理，结果不确定时不自动重发；标读必须具备有效原始消息时间作截止点，只清理截止点之前的通知并保留操作期间新到的消息，详见[未读](unread.md)。

## 代码与测试

- 服务端：[notify](../../MicaGoServer/micago-server/internal/notify)、[notification_status_test.go](../../MicaGoServer/micago-server/internal/httpapi/notification_status_test.go)。
- Flutter：[push_service.dart](../../MicaGoFlutterClient/lib/core/network/push_service.dart)、[notification_display.dart](../../MicaGoFlutterClient/lib/core/network/notification_display.dart)、[micago_conversations](../../MicaGoFlutterClient/packages/micago_conversations)。
- 测试：[notification_display_test.dart](../../MicaGoFlutterClient/test/notification_display_test.dart)、[notification_reply_test.dart](../../MicaGoFlutterClient/test/notification_reply_test.dart)、[notification_quick_reply_e2e_test.dart](../../MicaGoFlutterClient/test/notification_quick_reply_e2e_test.dart)。
