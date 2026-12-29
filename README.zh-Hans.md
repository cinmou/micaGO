<p align="center">
  <img src="docs/assets/Server.png" alt="micaGO Companion" width="120" />
</p>

<div align="center">

# micaGO

[English](README.md) · **简体中文**

*自托管的 iMessage 桥接工具。*

[![文档](https://img.shields.io/badge/%E6%96%87%E6%A1%A3-0064E0?style=for-the-badge)](https://github.com/cinmou/micaGO/blob/main/docs/index.zh-Hans.md)
[![官网](https://img.shields.io/badge/%E5%AE%98%E7%BD%91-007AFF?style=for-the-badge)](https://micago.cinmou.uk)
[![快速上手](https://img.shields.io/badge/%E5%BF%AB%E9%80%9F%E4%B8%8A%E6%89%8B-0A1317?style=for-the-badge)](https://github.com/cinmou/micaGO/blob/main/docs/getting-started.zh-Hans.md)
[![安全模型](https://img.shields.io/badge/%E5%AE%89%E5%85%A8%E6%A8%A1%E5%9E%8B-31A24C?style=for-the-badge)](#安全)
[![远程访问](https://img.shields.io/badge/%E8%BF%9C%E7%A8%8B%E8%AE%BF%E9%97%AE-5D6C7B?style=for-the-badge)](https://github.com/cinmou/micaGO/blob/main/docs/remote-access-cloudflare.zh-Hans.md)
[![Releases](https://img.shields.io/badge/Releases-B89B5E?style=for-the-badge)](https://github.com/cinmou/micaGO/releases)

</div>

---

## 概览

micaGO 把 Android、Linux、Windows 和可选网页端连接到自己的 Mac「信息」（Messages）。Go 后端读取消息并内嵌网页端，macOS 菜单栏应用 micaGO Companion 管理配对、隧道与设置，Android 与 Linux 使用 Flutter 客户端，Windows 使用独立 WinUI 3 应用。

## 应用截图

### Android 手机

|  |  |  |
|:---:|:---:|:---:|
| <img src="docs/assets/Android%201.png" alt="Android 会话列表" width="240" /> | <img src="docs/assets/Android%202.png" alt="Android 设置界面" width="240" /> | <img src="docs/assets/Android%203.png" alt="Android 聊天界面" width="240" /> |

### Android 平板

<p align="center">
  <a href="docs/assets/Pad%201.png"><img src="docs/assets/Pad%201.png" alt="平板分栏界面" width="260" /></a>
  <a href="docs/assets/Pad%202.png"><img src="docs/assets/Pad%202.png" alt="平板聊天界面" width="260" /></a>
  <a href="docs/assets/Pad%203.png"><img src="docs/assets/Pad%203.png" alt="平板设置界面" width="260" /></a>
</p>

### Windows

<p align="center">
  <a href="docs/assets/windows-chat.png"><img src="docs/assets/windows-chat.png" alt="Windows 客户端聊天界面" width="260" /></a>
  <a href="docs/assets/windows-chat-dark.png"><img src="docs/assets/windows-chat-dark.png" alt="Windows 客户端深色聊天界面" width="260" /></a>
  <a href="docs/assets/windows-appearance.png"><img src="docs/assets/windows-appearance.png" alt="Windows 客户端外观设置" width="260" /></a>
</p>

### 内嵌网页端

<p align="center">
  <a href="docs/assets/web-chat.png"><img src="docs/assets/web-chat.png" alt="网页端浅色模式" width="380" /></a>
  <a href="docs/assets/web-chat-dark.png"><img src="docs/assets/web-chat-dark.png" alt="网页端深色模式" width="380" /></a>
</p>

### micaGO Companion

<p align="center">
  <a href="docs/assets/Companion1.png"><img src="docs/assets/Companion1.png" alt="micaGO Companion 仪表盘" width="260" /></a>
  <a href="docs/assets/Companion2.png"><img src="docs/assets/Companion2.png" alt="micaGO Companion 配对与网络" width="260" /></a>
  <a href="docs/assets/Companion3.png"><img src="docs/assets/Companion3.png" alt="micaGO Companion 设置" width="260" /></a>
</p>

---

## 系统要求

micaGO Companion 需要 macOS 13 及以上版本、已登录「信息」，并授予完全磁盘访问权限（读取）和自动化权限（发送时「信息」需保持运行）。Android 要求 Android 7.0（API 24）及以上；Windows x64 要求 Windows 10 1809 及以上（推荐 Windows 11）；Linux x64 要求 glibc 2.38+ 与 GTK 3。

## 功能

收发文本、附件和语音，浏览历史、回复、回应、贴纸和媒体，支持全局与会话内搜索及应用内检查更新。客户端维护本地缓存并在重连后自动补齐。已读状态、隐藏聊天与消息、静音规则，以及可选的 Mac 联系人姓名与缩略头像单向同步（遵循「消息同步」过滤规则，本机联系人优先）在多端协同。

Android 后台推送（[UnifiedPush](docs/notifications.zh-Hans.md) 或自建 [Firebase FCM](docs/setup/firebase/README.zh-Hans.md)）、[内嵌网页端](docs/web-ui-cli.zh-Hans.md)、[Tailscale Serve 与 Cloudflare Tunnel 远程访问](docs/remote-access-cloudflare.zh-Hans.md)、前台保活与 IMCore 消息操作均为可选功能，默认关闭。

## 安全

每台设备通过 5 分钟有效的一次性邀请换取独立凭据；网页端使用独立密码登录，所有设备与网页会话都可在 Companion 单独撤销。局域网 HTTPS/WSS 固定配对证书指纹，公网 HTTPS 校验系统信任链。默认 `3000` 端口仅用于本机控制与本地代理，设备直连使用 `3001` TLS 端口。

终止 TLS 的反向代理可接触转发内容，开启 FCM 时通知预览按所选模式经过 Google。这是传输加密，不是应用层端到端加密。详见[通知与推送](docs/notifications.zh-Hans.md)和[连接规则](docs/features/connection.md)。

## 安装

在 macOS 上用 Homebrew 安装 micaGO Companion，或从 [Releases](https://github.com/cinmou/micaGO/releases) 下载 `.dmg`：

```sh
brew tap cinmou/micago https://github.com/cinmou/micaGO.git
brew trust --cask cinmou/micago/micago
brew install --cask cinmou/micago/micago
```

从 [Releases](https://github.com/cinmou/micaGO/releases) 下载对应客户端，在 Mac 授权并启动后端后扫码或粘贴配对 JSON。首次配置见[快速上手](docs/getting-started.zh-Hans.md)，各平台安装命令与排错见[客户端安装与连接](docs/android-client-connection.zh-Hans.md)。

源码构建与工程规范从[架构](docs/ARCHITECTURE.md)和[开发、测试与发布](docs/DEVELOPMENT.md)进入。

## 致谢

[BlueBubbles](https://github.com/BlueBubblesApp) 与 [imsg](https://imsg.sh) 为 Messages 行为研究提供参考，它们是独立项目。第三方图形与库保留各自[声明](MicaGoWindowsClient/THIRD-PARTY-NOTICES.md)和[符号来源](MicaGoFlutterClient/tool/compat_symbols/NOTICE.md)。

Made with ❤️ for everyone.
