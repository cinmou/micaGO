# 附件、播放与缓存

## 文件归属与 iCloud 边界

原始附件归属 Mac Messages。服务端仅根据数据库中的附件 GUID 索引通过已鉴权 API 提供文件，绝不接受客户端传入任意磁盘路径读取文件。

Mac 开启「iCloud 云端信息」时，即使设为永久保留且磁盘充足，macOS 仍可能清理 `~/Library/Messages/Attachments` 中的历史本地原件（见 [Apple 说明](https://support.apple.com/en-ie/guide/icloud/mma17ed475f7/icloud)）。服务端只读本地原件且不主动触发 iCloud 回拉，缺失原件时返回 `404`，需在 Mac「信息」对应会话中手动下载。

服务端缩略预览与转码副本、客户端下载缓存均属派生缓存；清理派生缓存不得删除 Messages 原始附件、配对凭据或待同步操作队列。

## 上传与确认契约

图片、普通文件与语音共用发送确认管线：
- 多附件发送先逐个建立本地暂存气泡再上传，上传进度原地更新同一气泡；确认后切换为服务端对应附件字节与身份，禁止把本地待发文件直接写入服务端附件缓存 key。
- 发送结果不确定（建连后超时或 `202`）时保持等待确认，不自动重传。
- 语音转换与发送暂存产生的中间文件在提交后清理；服务端 `MicaGo/Outgoing/` 定期清理超过 24 小时的残留临时目录，严禁操作 Messages 原始附件目录。

## 服务端转码、媒体索引与播放鉴权

贴纸、关联贴纸、语音、位置卡片、链接预览和普通文件分开识别；常见办公文档、压缩包与源码扩展名在缺失 `mime_type` 时仍按文件归类，不误判为链接预览载荷。会话媒体、文件与链接分页索引统一由 `GET /api/chats/media`（`kind=media|files|links`）提供。

Mac 端图片预览与视频转码依赖系统工具，对同一源路径做单飞（singleflight）去重，并将快速图片/音频转换与慢速视频转码拆分到独立并发槽，写完原子重命名发布，防止大视频阻塞聊天缩略图或读到半成品。

客户端音视频播放必须先通过带设备凭据、按配对 TLS 策略校验的客户端传输层下载到本地缓存或受管临时文件，再交给播放器解码；禁止让系统或第三方播放器直接裸连服务端 URL（以免丢失鉴权头或绕过证书指纹校验）。同样，本地预览切到已确认服务端图片时保持固定宽高比容器，避免气泡跳动。各端缓存预算、剪贴板/拖放与外部打开细节见 [Flutter](../platforms/flutter.md) 与 [Windows](../platforms/windows.md)。

## 代码与测试

- 服务端：[httpapi](../../MicaGoServer/micago-server/internal/httpapi)、[media_cache_test.go](../../MicaGoServer/micago-server/internal/httpapi/media_cache_test.go)。
- Flutter：[media_cache.dart](../../MicaGoFlutterClient/lib/core/storage/media_cache.dart)、[media_history_transport_test.dart](../../MicaGoFlutterClient/test/media_history_transport_test.dart)、[chat_layout_stability_test.dart](../../MicaGoFlutterClient/test/chat_layout_stability_test.dart)。
- Windows：[平台说明](../platforms/windows.md)。
