# 网页端与极简 CLI 运行指南

[English](web-ui-cli.md) · **简体中文**

micaGO 网页端内嵌在单个 `micago-server` 二进制中，默认关闭。你可以在 micaGO Companion「配对与网络」页图形化开启，也可以不启动 Companion，直接用命令行最小化运行。

CLI 与 Companion 共用 `~/.micago/config.yaml` 和 `~/.micago/relay.db`，可随时互相切换。

## 准备条件

- 已登录「信息」App 的 macOS，发送消息时「信息」需在当前登录会话保持运行。
- 给运行 `micago-server` 的终端（或独立二进制）授予系统权限：
  - 完全磁盘访问权限（系统设置 → 隐私与安全性 → 完全磁盘访问权限），用于读取 `chat.db` 与附件。
  - 自动化权限，首次发消息时允许控制「信息」。

## 获取 `micago-server`

直接复用 `micaGO Companion.app` 内置二进制：

```sh
/Applications/micaGO\ Companion.app/Contents/MacOS/micago-server --version
```

或从源码编译：

```sh
cd MicaGoServer/micago-server
go build -o micago-server ./cmd/micago
```

## 用 CLI 启用与管理网页端

密码仅以随机盐 + PBKDF2-HMAC-SHA256 哈希存入 `relay.db`，不保存明文，也不写入 `config.yaml`。

```sh
# 1. 交互式设置访问密码（至少 6 位，终端不回显）并开启网页端
./micago-server web enable

# 2. 启动服务端
./micago-server

# 仅配合本机浏览器或本机隧道/反代使用时可加 --local-only，
# 只监听 127.0.0.1:3000，不开放 3001 局域网 TLS 端口：
./micago-server --local-only
```

管理命令在服务端运行或停止时均可执行（运行中修改会自动断开被注销的在线 WebSocket）：

```sh
./micago-server web status                      # 查看开关状态、本机地址与在线浏览器会话数
./micago-server web passwd                      # 修改密码并注销所有旧浏览器会话
./micago-server web revoke-all                  # 一键踢出所有已登录浏览器
./micago-server web disable                     # 关闭网页端（加 --revoke-sessions 同时清除已保存令牌）
```

自动化脚本或 `launchd` 场景下通过标准输入传入密码，避免留在进程参数里：

```sh
printf '%s\n' 'your-strong-password' | ./micago-server web enable --password-stdin
```

## 访问方式

任何能到达 `micago-server` 的路径均可访问网页端，包括纯 IP：

| 场景 | 访问地址 | 说明 |
| --- | --- | --- |
| 本机直接访问 | `http://127.0.0.1:3000` | 开箱即用 |
| 局域网 / Tailscale / WireGuard 纯 IP | `https://<Mac的IP>:3001` | 默认模式（未加 `--local-only`）自带 TLS，首次访问在浏览器确认自签证书即可 |
| 端口转发 / frp / SSH 隧道 | `http://<主机>:<端口>` 或 `https://<域名>` | 将上游指向本机 `127.0.0.1:3000` |
| 反向代理 / Cloudflare Tunnel / Tailscale Serve | `https://<你的域名>` | 上游指向 `http://127.0.0.1:3000`，同时转发 `/ws` WebSocket 升级与 `Host` 头 |

纯 IP 明文 HTTP 下登录 Cookie（`HttpOnly; SameSite=Strict`）、WebSocket、媒体预览、搜索与复制均可正常工作。不要在公网直接裸跑明文 `http://`，否则密码与聊天内容会明文经过公网；公网请启用 HTTPS 或走 WireGuard / Tailscale 加密隧道。浏览器将网页安装为独立 PWA 窗口同样要求 HTTPS 或 `localhost`。

## 纯 CLI 模式边界

- macOS 通讯录抓取由 micaGO Companion 执行；单独运行 `micago-server` 不会主动同步新通讯录变更，但此前由 Companion 写入 `relay.db` 的联系人姓名与头像继续有效。
- 网页端会话仅开放聊天最小权限集，不能修改「消息同步」规则、推送配置、配对码或已配对设备；单 IP 连续输错 5 次密码将限流 5 分钟。

公网 HTTPS 接入方式见[远程访问配置](remote-access-cloudflare.zh-Hans.md)。
