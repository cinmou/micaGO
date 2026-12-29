# 快速上手

[English](getting-started.md) · **简体中文**

micaGO 把其他设备连接到你自己的 Mac「信息」（Messages）。Android 和 Linux 使用 Flutter 客户端，Windows 使用独立原生客户端。

## 配置 Mac 端

用 Homebrew 安装 micaGO Companion：

```sh
brew tap cinmou/micago https://github.com/cinmou/micaGO.git
brew trust --cask cinmou/micago/micago
brew install --cask cinmou/micago/micago
```

也可从 [Releases](https://github.com/cinmou/micaGO/releases) 下载 `.dmg`，将 micaGO Companion 拖入「应用程序」。系统需 macOS 13 或更新版本。

1. 打开 micaGO Companion。
2. 在「系统设置 → 隐私与安全性 → 完全磁盘访问权限」中授权，让后端读取「信息」数据库。运行中修改权限后需重启后端。
3. 在 Mac「信息」中登录账号。发送消息要求「信息」保持运行，并在系统提示时授予自动化（Automation）权限。
4. 如需向已配对设备单向同步 Mac 联系人姓名与缩略头像，可在 Companion「消息同步」页授予通讯录权限并开启同步。
5. 在 Companion 启动后端并确认运行正常。默认 `http://127.0.0.1:3000` 仅用于本机控制，配对设备通过 HTTPS 连接 `3001` 端口。

## 配对第一台设备

1. 从 [Releases](https://github.com/cinmou/micaGO/releases) 下载对应设备的客户端，各平台包格式见[客户端安装与连接](android-client-connection.zh-Hans.md)。
2. 首次配对让设备与 Mac 接入同一 Wi-Fi。
3. 在 micaGO Companion「配对与网络」页生成配对码（或在「仪表盘」点「添加设备」）。
4. 在客户端扫描二维码，或直接粘贴连接 JSON。
5. 完成连接。若配对码已过期或已被使用，在 Mac 重新生成。

配对邀请有效期 5 分钟且单次有效。设备兑换后保存独立凭据，日常重连无需重新扫码。不要将配对 JSON 贴到公开 Issue。

确认会话列表加载且实时连接正常后，用一个已有会话测试发送。界面显示等待发送确认时不要连续重发。

## 按需配置

- [客户端安装与连接](android-client-connection.zh-Hans.md)：Android 架构选包、Windows 安装器与便携包、Linux 发行版安装及连接排错。
- [网页端与极简 CLI 运行指南](web-ui-cli.zh-Hans.md)：启用内嵌网页端，或脱离 Companion 仅运行单二进制后端。
- [远程访问配置](remote-access-cloudflare.zh-Hans.md)：使用内置 Tailscale Serve、Cloudflare Tunnel 或反向代理在外网连接。
- [通知与推送设置](notifications.zh-Hans.md)：按需开启 Android UnifiedPush（Web Push）、桌面通知、前台保活，或配置自建 [Firebase（FCM）](setup/firebase/README.zh-Hans.md)。

设备丢失时在 Companion「配对与网络」页撤销该设备。返回[文档目录](index.zh-Hans.md)查看全部指南与开发说明。
