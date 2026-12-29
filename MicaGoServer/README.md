# micaGO Server

Mac 侧包含两个组件：[Go 后端](micago-server)读取 Messages 并提供 API 与可选内嵌网页端，[micaGO Companion](micago-mac-companion)管理后端进程、配对、设置与可选隧道。

```sh
cd MicaGoServer/micago-server
go run ./cmd/micago
```

默认本机 HTTP 控制端口为 `3000`，设备 TLS 端口为 `3001`。`relay.db` 同时保存消息缓存与配对、已读、隐藏偏好等 micaGO 自有状态，不要将其当缓存直接删除。

- [架构](../docs/ARCHITECTURE.md) · [API 导航](../docs/reference/api.md) · [开发与发布](../docs/DEVELOPMENT.md)
- [连接](../docs/features/connection.md) · [消息](../docs/features/messaging.md) · [媒体](../docs/features/media.md) · [通知](../docs/features/notifications.md)
