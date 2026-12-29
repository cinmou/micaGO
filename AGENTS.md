# 在 micaGO 中工作

先读 [文档入口](docs/index.md)，再按任务选择对应文档，不默认加载全仓文档。

## 项目约束

- 修改前若当前在 `main`，先建 `<type>/<description>` 分支；由用户负责推送。
- 不记录、展示或提交设备凭据、推送令牌、服务账号路径及私钥；不要把 `relay.db` 当缓存直接删除。清理生产数据、改权限、发布或部署前确认授权。
- Firebase、保活、内嵌网页端和 IMCore 消息操作均为可选功能，默认关闭。
- 调试同步前先核对实际运行的后端版本，源码与安装包可能不一致。
- 各平台 build 号独立递增，不强求跨端统一；每次本地编译或打包发布前对应平台 build 号须 `+1`（各端打包脚本本地默认自动递增；直接执行 `flutter build` / `xcodebuild` / `dotnet build` 前先运行 `python3 scripts/bump-build.py <flutter|mac|windows|all>`，见 [开发](docs/DEVELOPMENT.md)）。
- 严格区分静态检查、构建、模拟器、实机和发布验证，应用界面、日志和文档如实反映状态。

## 阅读路线

| 任务 | 先读 |
| --- | --- |
| 跨组件或存储变更 | [架构](docs/ARCHITECTURE.md) |
| 配对、鉴权、线路选择 | [连接](docs/features/connection.md) |
| 发送、消息显示、联系人合并、隐藏 | [消息](docs/features/messaging.md) |
| 未读、已读、通知标读 | [未读](docs/features/unread.md) |
| 附件、播放、媒体缓存 | [媒体](docs/features/media.md) |
| 推送、通知、后台操作 | [通知](docs/features/notifications.md) |
| Flutter / Mac / Windows 细节 | [平台文档](docs/index.md#platforms) |
| 构建、测试、发布 | [开发](docs/DEVELOPMENT.md) |
| 改变已有技术取舍 | [决策记录](docs/decisions/README.md) |

## 文档维护

- 文档与代码冲突时，以实际代码、测试与用户需求核对为准，再同步更新文档。
- 优先原地改写或精简现有文档而非追加；同一规则只在一处详述，其他位置链接过去。
- 工程文档用简明中文并保留准确的代码名和接口名；面向用户的文档与官网维护英式英语（默认 `.md`）和简体中文（`.zh-Hans.md`）两份。
- 重要架构取舍写短 ADR 到 `docs/decisions/`；需要跨会话跟踪的计划才放进 `docs/plans/`，完成后提取规则并删除临时计划。
