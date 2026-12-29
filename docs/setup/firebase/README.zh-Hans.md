# Android 推送配置：Firebase / FCM

[English](README.md) · **简体中文**

自建 Firebase（FCM）是可选功能。如果不想配置 Google Cloud 项目、或希望推送内容加密不经第三方读取，优先使用 [UnifiedPush](../../notifications.zh-Hans.md)。请先完成正常配对和聊天收发，再配置推送。Windows 与 Linux 通过实时连接显示桌面通知，不需要 FCM。

## 在 Firebase 准备两个文件

1. 在 [Firebase Console](https://console.firebase.google.com/) 创建或选择项目。
2. 添加 Android 应用，包名填写 `com.micago.message.mica_go`，下载 `google-services.json`。
3. 在「项目设置 → 服务账号」生成新的私钥 JSON 文件。该文件仅供 Mac 后端读取，不要放进手机或提交到仓库。
4. 确认项目已启用 **Firebase Cloud Messaging API**。服务账号需具备发送权限（`roles/firebasecloudmessaging.admin` 含 `cloudmessaging.messages.create`），不要为此直接授予 Owner。

两个文件必须来自同一个 Firebase 项目。客户端在运行时通过已鉴权接口动态读取配置，无需重新编译 APK。

## 在 Mac 保存并启用

将两个文件放在不会随手清理的固定目录（如 `~/.micago/`）。Companion 只记录文件路径，不会另存副本；移动或删除原文件会导致配置失效。

打开 micaGO Companion「消息推送」页，开启通知与 FCM，分别选择 `google-services.json` 和服务账号私钥 JSON，设定通知预览级别后保存。关闭 FCM 开关会保留路径引用，点击清除配置才会移除。

Android 客户端下次初始化推送时会从 Mac 拉取客户端配置，向 Google 申请推送令牌并注册回 Mac。Android 13 及以上还需授予系统通知权限。

## 验证实际送达

在 Companion「消息推送」页确认客户端配置与服务账号均有效，且手机已注册为 FCM 设备。服务端测试推送返回成功仅代表 Google 接收了请求，不代表手机已弹出通知。

让手机退出当前会话并切到后台，用自己控制的测试会话发一条新消息检查系统通知。测试 FCM 时请先关闭前台保活，避免把 WebSocket 本地通知误认为 FCM 唤醒。

## 隐私与可选 Firestore URL 写入

- 通知预览级别决定经过 Google 的 FCM 字段：「发送者和消息」包含姓名与正文；「仅发送者」不含正文；「不显示内容」省略姓名、正文与会话标识。聊天历史与附件始终只走你的 Mac 连接同步。
- Companion 可选的 Firestore 公网 URL 同步仅将 `publicBaseUrl` 写入 `server/config` 文档（不含凭据、消息或附件），默认关闭。当前客户端在所有已存线路均离线时没有完整的 Firestore 自动重发现流程，无明确用途请保持关闭，且切勿将 Firestore 规则设为公开读写。

遇到问题请按[推送故障排查](troubleshooting.zh-Hans.md)逐项定位。
