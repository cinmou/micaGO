# micaGO 文档目录

[English](index.md) · **简体中文** · [项目主页](../README.zh-Hans.md)

用户指南提供英文与简体中文两套；工程与架构文档统一使用简体中文，并保留准确的代码名与接口标识符。

## 用户指南

| 主题 | 文档 |
| --- | --- |
| 安装 Mac 端、授予系统权限并配对第一台设备 | [快速上手](getting-started.zh-Hans.md) |
| Android、Windows、Linux 安装命令、配对方式与常见连接排错 | [客户端安装与连接](android-client-connection.zh-Hans.md) |
| 开启内嵌网页端，或脱离 Companion 仅用命令行运行后端 | [网页端与极简 CLI 运行指南](web-ui-cli.zh-Hans.md) |
| 使用内置 Tailscale Serve、Cloudflare Tunnel 或反向代理远程连接 | [远程访问配置](remote-access-cloudflare.zh-Hans.md) |
| 配置 Android UnifiedPush（Web Push）、桌面通知与前台保活 | [通知与推送设置](notifications.zh-Hans.md) |
| 配置可选的自建 Firebase（FCM）Android 推送 | [Firebase（FCM）配置](setup/firebase/README.zh-Hans.md) · [推送故障排查](setup/firebase/troubleshooting.zh-Hans.md) |

## 工程与开发文档

| 主题 | 文档 |
| --- | --- |
| 组件分工、数据归属、同步机制与信任边界 | [架构设计](ARCHITECTURE.md) |
| Build 号递增规则、本地编译、测试与发版流程 | [开发、测试与发布](DEVELOPMENT.md) |
| 跨设备实机与发版验收检查单 | [手动检查清单](manual-test-flow.md) |
| HTTP 路由、游标边界、WebSocket 事件与权限范围 | [API 阅读导航](reference/api.md) |
| 重要架构取舍记录（ADR） | [决策记录](decisions/README.md) |

### 跨端功能契约

- [连接与配对](features/connection.md)：v4 一次性邀请、独立设备凭据、双端口模型、选路策略与网页端会话鉴权。
- [消息、发送与会话](features/messaging.md)：消息路线身份、两段式历史分页、delta 变更流、发送确认与联系人单向同步。
- [已读与未读](features/unread.md)：已读水位、手动未读、合并会话汇总与通知截止点标读。
- [附件、播放与缓存](features/media.md)：Messages 原件与 iCloud 边界、服务端转码单飞、客户端缓存淘汰与上传确认。
- [通知与推送实现](features/notifications.md)：投递渠道、UnifiedPush 加密与出站校验、FCM 数据范围及后台通知操作。

## Platforms

各平台原生实现细节：

- [Flutter（Android 与 Linux）](platforms/flutter.md)：Keystore / Secret Service 凭据存储、Linux GTK 多窗口与托盘、vCard 导入及界面约定。
- [macOS（Companion 与后端进程）](platforms/macos.md)：窗口与菜单栏生命周期、子进程监管、Tailscale Serve / Tunnel 与系统权限。
- [Windows（WinUI 3）](platforms/windows.md)：稳定列表行差分、Mica 外观、原生通知、托盘红点与安装器打包。
