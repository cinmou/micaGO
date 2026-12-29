# 连接与配对

## 配对邀请与凭据发放

micaGO Companion 生成 v4 配对邀请，包含可见的 LAN / 公网候选地址、服务端证书 SHA-256 指纹及有效期 5 分钟的单次配对码，不包含本机管理员凭据。

客户端通过 HTTPS 调用 `POST /api/pairing/redeem`。服务端原子消费邀请并签发独立设备 ID 与 256 位随机凭据，`relay.db` 仅保存凭据 SHA-256 哈希。已使用、过期或被新邀请替换的配对码立即失效；撤销设备时服务端删除凭据并主动断开其在线 WebSocket。

## 端口与传输鉴权

| 默认地址 | 用途 | 校验方式 |
| --- | --- | --- |
| `http://127.0.0.1:3000` | micaGO Companion 与本机反向代理 | 本机管理员或设备凭据，按路由权限放行 |
| `https://<Mac局域网IP>:3001` | 设备直接连接（配置端口 `+1`，TLS 1.2+） | 设备凭据 + 配对证书 SHA-256 指纹固定 |
| 用户配置的远程 HTTPS URL | 经隧道或反向代理连接 | 设备凭据 + 系统证书信任链 |

局域网不开放明文 HTTP。REST 与原生 WebSocket 均通过 `Authorization: Bearer …` 传凭据，不支持 URL 查询参数传令牌或无鉴权模式；连接失败时严禁跳过 TLS 校验或回退明文。

## 线路标记与选路规则

配对载荷与 `GET /api/server/urls` 返回多个 `kind: lan` 直连候选及可选 `public` 地址。隐藏某个 LAN 地址仅将其移出候选列表，不改变后端监听范围。

Companion「配对与网络」页可给任一直连地址标记 `vpn: true`（`100.64.0.0/10` 默认勾选，WireGuard / ZeroTier 等网段由用户按完整地址标记，经 `PUT /api/server/lan-visibility` 同步 `vpnOverrides` 并广播 `connection:updated`）。`vpn` 标记只影响选路优先级与界面展示，直连仍固定校验配对证书指纹。

选路策略：
- 用户手选的固定线路优先单独尝试，失败后才回退自动选路；早先发出的慢探测结果不得覆盖用户随后的手动切换。
- Wi-Fi 下优先直连 LAN；蜂窝移动网络下按 VPN 直连 → 远程 HTTPS → 普通 LAN 顺序探测。
- 多个直连候选可并行探测（存在备选线路时 LAN 探测超时 4 秒；单线路、VPN 与远程隧道放宽至 8 秒）。同一线路重连复用现有 HTTP 客户端，避免掐断在途请求。
- 网络线路只决定如何到达服务端，与聊天发送使用的电话/邮箱路线互不耦合。

## 凭据失效与权限范围

服务端仅在设备凭据不存在或已撤销时返回 `401`（`error.code = unauthorized`）；权限不足返回 `403`，数据库忙等临时故障返回 `503`。设备凭据无自动过期时间。

客户端只将带 `error.code = unauthorized` 的服务端 `401` 视为凭据拒绝，不因反向代理返回的 HTML 登录页或网关错误误清配对。重连时先遍历其余候选线路，仅当全部候选明确拒绝凭据时才清除本地配对；超时、DNS 失败、`503` 或后台通知操作失败均保留凭据等待下次重试。各平台本地安全存储细节见 [Flutter](../platforms/flutter.md) 与 [Windows](../platforms/windows.md)。

设备凭据仅可访问允许的聊天、消息、附件、联系人只读缓存及自身设备接口：
- 全局通知预览、同步范围/深度、消息同步规则/策略与测试联系人的修改仅限 Mac 本机管理员，设备调用返回 `403`（只读查询仍允许）。
- `PUT /api/chats/mute` 允许设备修改会话静音；`PUT /api/sync/settings` 对设备仅放行 `allowSmsSend` 字段。

普通 HTTP 鉴权查询不持有设备撤销锁（并发上限 16、单次超时 2 秒；非管理员鉴权与配对兑换共享 120 rps / 突发 240 令牌桶，超限返回 `429`）。WebSocket 升级在撤销锁内二次核验凭据后注册，防止与撤销竞态。

## 可选内嵌网页端

`micago-server` 内嵌网页端默认关闭；关闭时 `/`、`/assets/*` 与 `/api/web/*` 均返回 `404`，`/robots.txt` 固定返回 `Disallow: /`。

启用前须设置至少 6 位访问密码（`relay.db` 仅存随机盐 + PBKDF2-HMAC-SHA256 哈希）。浏览器通过 `POST /api/web/login` 登录（单 IP 连续失败 5 次限流 5 分钟），成功后签发独立 `web-*` 会话令牌并写入 30 天 `HttpOnly; SameSite=Strict` Cookie（HTTPS 下附加 `Secure`）。网页端不使用设备配对码。

网页会话仅具备最小聊天权限（会话列表、历史、附件读取、已读、隐藏过滤、文本/附件发送、`/ws` 实时同步与登出），写操作与 `/ws` 强制校验同源 `Origin`；禁止访问同步控制、推送配置、配对与设备管理接口。网页会话统一展示在 Companion 已配对设备列表中，支持单条吊销、改密全踢及关闭网页端即刻失效。

## 代码与测试

- 服务端：[device_auth.go](../../MicaGoServer/micago-server/internal/httpapi/device_auth.go)、[device_auth_test.go](../../MicaGoServer/micago-server/internal/httpapi/device_auth_test.go)、[web_auth_test.go](../../MicaGoServer/micago-server/internal/httpapi/web_auth_test.go)。
- Flutter：[connection_candidate.dart](../../MicaGoFlutterClient/lib/core/network/connection_candidate.dart)、[app_controller.dart](../../MicaGoFlutterClient/lib/core/app_controller.dart)、[pairing_payload_test.dart](../../MicaGoFlutterClient/test/pairing_payload_test.dart)。
- Windows：[ConnectionManager.cs](../../MicaGoWindowsClient/src/micaGO.Infrastructure/Connection/ConnectionManager.cs)、[Core 契约测试](../../MicaGoWindowsClient/tests/micaGO.Core.ContractTests)。
