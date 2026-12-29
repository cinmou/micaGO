# 推送故障排查

[English](troubleshooting.md) · **简体中文**

按链路顺序定位卡在哪一步，不要靠反复清空应用数据或重新配对碰运气。

| 现象 | 检查项 |
| --- | --- |
| 客户端配置不可用 | `google-services.json` 是否仍在 Mac 原路径、文件可读且内容有效 |
| 服务账号无效 | 是否误选成了客户端配置文件，或私钥文件已被移动/清理 |
| 无已注册推送设备 | 手机是否已完成配对、在「设置 → 通知」开启了推送服务并成功注册令牌 |
| Google 返回权限错误 | Firebase Cloud Messaging API 是否已启用，服务账号与客户端配置是否属于同一项目且具备发送权限 |
| 手机获取令牌超时 | 检查手机 Google Play 服务及到 Google 的网络连通性（聊天直连正常不代表手机能连上 Google） |
| UnifiedPush 投递失败 | 确认 Mac 与手机都能通过 HTTPS 访问分发器；局域网自建分发器须写入 Mac `~/.micago/config.yaml` 的 `unifiedpush.private_hosts` |
| 服务端显示已发送但手机不弹窗 | 检查系统通知权限、电池优化限制、免打扰、应用是否正停留在该会话前台，以及该会话是否被静音或隐藏 |
| 通知头像或折叠样式变化 | Android `MessagingStyle` 模板由系统版本与厂商决定，样式差异不等于推送失败 |
| Firestore 公网地址已更新但旧设备离线 | 所有已存线路失效时客户端不会从 Firestore 自动重发现，需在设置中更新线路或重新配对 |

Mac 上的 JSON 文件被移动或清理后，在 micaGO Companion「消息推送」页重新选择文件并保存即可。

用 `adb logcat` 排查时只保留步骤、状态和错误码，不要贴出推送令牌、UnifiedPush endpoint、设备凭据、聊天内容或服务账号文件。修复后按 [Firebase 配置](README.zh-Hans.md)或[通知与推送设置](../../notifications.zh-Hans.md)在后台实测验证。
