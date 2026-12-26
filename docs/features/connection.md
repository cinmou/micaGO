# 连接与配对

## 第一次连接

micaGO Companion 创建 v4 配对邀请，内容包括可用的 LAN / Public 地址、服务端证书 SHA-256 指纹，以及有效期 5 分钟的一次性配对码。不包含本机管理员凭据。

客户端通过 HTTPS 调用 `POST /api/pairing/redeem`。服务端原子消费邀请，发放独立设备 ID 和凭据；数据库只持久保存设备凭据的哈希。设备删除后凭据被撤销，其已连接 WebSocket 也会关闭。

已使用、过期或作废的二维码不能继续配对。micaGO Companion 隐藏它，只有用户主动生成才替换邀请。配对之后，应用保存设备凭据，正常重连不需要新的二维码。

## 两个端口

| 默认地址 | 用途 | 校验方式 |
| --- | --- | --- |
| `http://127.0.0.1:3000` | micaGO Companion 和本机反向代理 | 本机管理员或设备凭据，按接口限制授权 |
| `https://Mac局域网地址:3001` | 设备直接连接 | 设备凭据与配对证书指纹 |
| 用户设置的公网 HTTPS URL | 外网连接，经用户的代理或隧道 | 设备凭据与系统证书信任链 |

设备 TLS 端口是配置端口加一，最低 TLS 版本为 1.2。HTTP 不对局域网开放。不要通过关闭证书校验或退回明文来解决连接失败。

REST 和原生 WebSocket 都在 `Authorization: Bearer …` 中传递凭据。URL 查询参数令牌和 `--disable-auth` 已移除。仓库里的 Web 构建相关代码不代表目前有可用、安全配对的网页客户端。

## 线路如何选择

配对数据可以携带多个 LAN 地址以及可选的公网地址。隐藏某个 LAN 地址只影响候选地址，不会改变后端监听范围。

Mac「连接」页可以给任一直连地址勾选或取消 VPN。默认只勾选 `100.64.0.0/10`，这个共享地址段不能证明设备已连接 VPN。其他网段由用户标记，例如 WireGuard、ZeroTier 等工具在 Mac 上提供的 IPv4 地址。标记按完整地址保存，换 IP 或端口后要重新检查。两台设备需要自行接入可互通的网络。

配对邀请与 `/api/server/urls` 保留 `kind: lan`，可选布尔字段 `vpn` 只影响标识和选路，直连仍固定证书指纹。Mac 通过原有管理员接口 `PUT /api/server/lan-visibility` 同步 `vpnOverrides`，变更通过 `connection:updated` 通知已配对设备。旧客户端可以继续直连。

Flutter 在蜂窝网络自动配对或重连时按 VPN、远程 HTTPS、普通 LAN 的顺序尝试。在 Wi-Fi 下维持原有直连优先策略。重连时连续的多个直连候选会并行探测（存在备选线路时直连 LAN 使用 4 秒快速探测，公网隧道、VPN 及单线路场景放宽至 8 秒以适配高延迟弱网）。用户手选的线路先单独尝试，失败后才回到自动选择。较早的探测结果不能覆盖用户后来发起的切换。同一线路重连时复用现有 HTTP 客户端，避免掐断在途发送或历史请求；切到新线路时旧客户端平滑退场。前台监听系统网络切换事件并缩短 WebSocket 心跳间隔（15 秒），加快切网与半开连接自愈。

Windows 也通过健康检查和鉴权探测可用线路，支持手动切换和公网回退。两端共享信任规则，具体网络探测实现各自维护，不能假定每个超时参数完全一致。

线路选择只决定“怎么到达服务端”。聊天发送路线决定“用哪个电话或邮箱账号发送”，这两个概念不能混用。

## 凭据失效

服务端只有在设备凭据不存在或已撤销时返回 401；权限不足返回 403，查询凭据时数据库等临时错误返回 503。设备凭据没有自动到期时间。

Flutter 只把带 `error.code = unauthorized` 的 micaGO 401 识别为凭据拒绝，不根据代理的 HTML 登录页清除配对。已确认线路上的真实拒绝会终止该凭据会话；备用地址探测只更新线路状态。重连时先尝试其他候选，只有完整候选集全部明确拒绝时才清除配对；超时、DNS 失败或 503 保留配对等待重试。设备注册只发送到已确认可用的当前线路，旧线路的迟到失败不能撤销新线路。

Flutter 后台通知操作按当前网络顺序尝试已保存的候选线路（蜂窝网络优先 VPN 与公网），失败时不自行删除配对；其中通知回复仅在建连前确认未送达的传输失败（`confirmedUnsent`）时回退下一条候选线路，避免重复发送，幂等的标为已读可在瞬时传输或网关错误时继续回退。回到前台后由统一线路选择确认。消息发送仍不自动重试，避免重复发送。

Android 默认使用独立的无生物识别限制 AndroidKeyStore AES-256-GCM 原子文件（`micago_hw_credentials_v1`）保存凭据，旧版 `flutter_secure_storage` 中的凭据会在首次读取后平滑迁移；非机密偏好不写入 Keystore。若此前正常设备被误困在兼容模式，重新配对探测硬件 Keystore 正常后会自动退出兼容模式。仅当设备硬件 Keystore 确实不可用时，才经用户明确同意改用软件加密存储；不能自动回退到明文。Windows 用 Credential Manager，普通连接配置文件不包含凭据。Linux 的存储行为需要在目标桌面环境核对。

Linux 使用系统 Secret Service 保存设备凭据。读取已有配对及开始新配对时，先通过 D-Bus 激活 `org.freedesktop.secrets`。若该服务名不能自动激活，则尝试 KDE 已安装的 `org.kde.secretservicecompat`，由 KSecretD 提供标准接口。兑换一次性邀请码前，复用安全存储读写探针确认凭据能写入并读回。服务不可用或密钥环锁定时给出对应提示，保留已有凭据，用户恢复服务后可重试。

客户端设置备份不携带设备凭据和待同步操作队列。恢复设置后仍需建立有效配对。

设备凭据只能访问明确允许的聊天、消息、附件和自身设备接口。全局通知预览、同步范围/深度、同步规则、同步策略和测试联系人的修改由 Mac 本机管理员执行，设备调用返回 403。读取同步设置、规则及测试联系人状态仍允许。`PUT /api/chats/mute` 单独允许设备修改聊天静音（仅更新推送模式）；`PUT /api/sync/settings` 对已配对设备仅允许修改 `allowSmsSend`，其余同步配置保持原值不变。

普通 HTTP 鉴权查询不占用设备撤销锁。设备凭据查询最多并发 16 个，每次超时 2 秒；非管理员凭据查询和配对兑换共用每秒 120 次、突发 240 次的预算，超额返回 429。WebSocket 接入仍在撤销锁内重新校验身份后注册，避免撤销漏掉新连接。

## 网页端（可选）

`micago-server` 内嵌了一个极简网页端，默认关闭。关闭时 `/`、`/assets/*` 与 `/api/web/*` 均返回 404；`/robots.txt` 始终返回 `Disallow: /`。

用户在 Mac Companion「配对与网络」页启用网页端前必须先设置至少 6 位访问密码（服务端在 `relay.db` 中仅保存随机盐 + PBKDF2-HMAC-SHA256 哈希，不落明文）。浏览器通过 `POST /api/web/login` 验证密码（带单 IP 失败限流），成功后服务端签发独立的 `web-*` 设备会话令牌并写入 30 天 `HttpOnly; SameSite=Strict` Cookie（HTTPS 下附加 `Secure`）。

网页端会话严格限制在最小聊天权限集（会话列表、历史消息、附件预览/播放/下载、已读同步、隐藏会话过滤、发送文本/附件、WebSocket 实时同步与退出登录），写操作与 `/ws` 校验 `Origin` 同源；禁止访问同步控制、推送配置、配对及设备管理接口。网页端会话会显示在 Mac Companion 的已配对设备列表中，支持单独吊销、改密码自动踢出或一键全部下线；关闭网页端开关后所有网页会话立即失效。

## 边界

Telegram 入口与扫码登录网页端尚未作为当前产品协议提供。网页端不使用手机配对凭据或一次性配对码。

## 实现与验证

- 服务端：[device_auth.go](../../MicaGoServer/micago-server/internal/httpapi/device_auth.go)、[device_auth_test.go](../../MicaGoServer/micago-server/internal/httpapi/device_auth_test.go)。
- Flutter：[connection_candidate.dart](../../MicaGoFlutterClient/lib/core/network/connection_candidate.dart)、[app_controller.dart](../../MicaGoFlutterClient/lib/core/app_controller.dart)、[pairing_payload_test.dart](../../MicaGoFlutterClient/test/pairing_payload_test.dart)。
- Windows：[ConnectionManager.cs](../../MicaGoWindowsClient/src/micaGO.Infrastructure/Connection/ConnectionManager.cs)、[契约测试](../../MicaGoWindowsClient/tests/micaGO.Core.ContractTests)。

测试不能替代真实设备上的断网、换网、证书变化和撤销设备验收。操作步骤见[手动检查](../manual-test-flow.md)。
