# micaGO Companion 与 macOS 后端

micaGO Companion 是 macOS（13+）SwiftUI 菜单栏应用，管理自有 Go 后端进程、配对邀请、已连接设备、消息同步规则、消息推送配置与可选远程隧道。

## 窗口与菜单栏状态

主窗口统一由 SwiftUI `WindowGroup` 托管并以固定场景值标识仪表盘，`openWindow` 在 App 入口注册（不依赖主界面先渲染，不回退手写 `NSWindow`）；关闭主窗口后应用继续驻留菜单栏，更新或系统权限弹窗不计入主窗口识别。菜单栏图标使用 template rendering 适配深浅色。

菜单栏与「仪表盘」共用 `serverDisplayState(process:reachable:)` 合并子进程状态与本机 API 可达性；检测到非自身启动的外部后端在线时如实显示外部服务，绝不接管或终止外部进程。登录自启直接使用 `SMAppService.mainApp`。

## 后端监管、故障通知与隧道

重启后端须等待旧子进程彻底退出，停止或退出应用时取消待执行的重启任务，旧进程的迟到回调不得污染新进程；崩溃退避遵守重试上限，缺少完全磁盘访问权限时不死循环重启。更新前仅关停自有后端并记录恢复标记，Sparkle 升级完成或取消后按标记恢复，不覆盖用户自定义二进制。

后台故障提醒在首次遇到持续异常时请求 macOS 通知权限：自有后端异常退出且不再自动重启、缺少完全磁盘访问权限、后端在线但「信息」停止运行约 12 秒，或受管 Cloudflare Tunnel 超过约 30 秒未注册连接，均发送单次本机通知（同一持续故障不重复打扰；点击直达「仪表盘」或「配对与网络」）。

远程连接托管（「配对与网络」页）：
- Cloudflare Tunnel：Companion 仅监管自己拉起的 `cloudflared` 子进程，意外退出按 `2/4/8/16/32/60` 秒退避拉起，连接稳定注册满 60 秒后重置退避；外部自行运行的隧道不接管。
- Tailscale Serve：检测到 Tailscale CLI 或标准路径 `Tailscale.app` 时展示 Serve 面板，通过 `tailscale serve --bg` 将 Tailnet HTTPS 根路径转发至当前本机 HTTP 控制端口（退出 Companion 不关停 Serve；仅管理本应用创建且匹配的根映射，不调用 Funnel 或全局 reset，443 已被占用时不接管）。远程地址为空时自动填入并保存 `https://<node>.<tailnet>.ts.net`；停用 Serve 时仅清理仍指向该节点且无未存编辑的远程地址。模拟 CLI 回归脚本见 [test-tailscale.sh](../../MicaGoServer/micago-mac-companion/scripts/test-tailscale.sh)。

## 配置、权限与通讯录提取

`~/.micago/config.yaml`、管理员凭据与旧配置迁移统一由 Go 后端负责；Companion 不直接拼写 YAML，启动地址偏好通过 `--addr` 传入自有后端并在首次启动后重读配置连接控制 API。`APIClient` 保留原始 HTTP 状态码、超时与断连类型，仅在本机配置凭据确实发生变更时对 `401` 重读重试一次。调试同步问题前先核对运行中的后端版本，开发联调使用 [build-backend.sh](../../MicaGoServer/micago-server/scripts/build-backend.sh)。

完全磁盘访问用于只读访问 `chat.db` 与附件，Automation（Apple Events entitlement 在 Xcode 与 DMG 打包阶段同时注入 App 与后端）用于驱动 Messages 发送，高级编辑/撤回/删除依赖可选 IMCore helper 能力探测。

通讯录权限可选（被系统拒绝后直接引导跳转系统设置，不反复触发无效授权请求）。授权后 Companion 在启动及系统通讯录变更时提取姓名、电话/邮箱、稳定 ID 哈希与 256px 内缩略头像，经本机控制接口写入 `relay.db`；「消息同步」页的“向已配对设备同步联系人与头像”开关控制是否按同步规则单向只读下发至各客户端。

## 表单状态同步

- 「消息推送」页选择 JSON 文件仅处于待保存态，以服务端校验结果为准展示“已配置”；保存成功后清空临时文件选择器，关闭 FCM 保留后端路径引用，点击清除配置才移除引用。远端拉取的推送配置只覆盖本地未编辑字段，防止冲掉未保存修改或客户端刚调整的预览隐私。
- 隐藏偏好请求区分离线、HTTP 错误与无效响应，主动取消的请求不覆盖既有提示。
- 同步监控展示最近一次完成快照；接口字段 `pendingTriggerCount` 为历史保留命名，实际含义是累计触发次数。

## 代码与检查

核心入口位于 [AppModel.swift](../../MicaGoServer/micago-mac-companion/MicaGoCompanion/AppModel.swift)、[BackendController.swift](../../MicaGoServer/micago-mac-companion/MicaGoCompanion/Services/BackendController.swift) 与 [TunnelController.swift](../../MicaGoServer/micago-mac-companion/MicaGoCompanion/Services/TunnelController.swift)；编译、回归脚本与 DMG 公证打包流程见[开发、测试与发布](../DEVELOPMENT.md)。
