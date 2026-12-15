# 网页端与极简 CLI 运行指南

micaGO 网页端内嵌在单个 `micago-server` 二进制中，默认关闭。你可以在 Mac Companion「配对与网络 → 网页端」里图形化启用，也可以**不启动 Mac Companion**，仅用 Go 后端 CLI 最小化运行。

CLI 与 Mac Companion 共用同一份配置（`~/.micago/config.yaml`）和数据库（`~/.micago/relay.db`），随时可以互相切换。

## 准备条件

- 已登录「信息（Messages）」App 的 macOS，且发消息时「信息」App 保持在当前登录会话中运行。
- 给运行 `micago-server` 的终端（或独立二进制）授予系统权限：
  - **完全磁盘访问权限**：系统设置 → 隐私与安全性 → 完全磁盘访问权限（用于读取 `chat.db` 与附件）。
  - **自动化 → 信息**：首次发送消息时允许控制「信息」App。

## 获取 `micago-server`

- **已有 `micaGO Companion.app`**：直接复用包内自带的后端二进制：
  ```sh
  /Applications/micaGO\ Companion.app/Contents/MacOS/micago-server --version
  ```
- **从源码构建**：
  ```sh
  cd MicaGoServer/micago-server
  go build -o micago-server ./cmd/micago
  ```

## 用 CLI 启用与管理网页端

密码只以随机盐 + PBKDF2-HMAC-SHA256 哈希写入 `relay.db`，不保存明文，也不会写入 `config.yaml`。

```sh
# 1. 交互式设置访问密码（至少 6 位，终端不回显）并开启网页端
./micago-server web enable

# 2. 启动服务端
./micago-server

# 如果只配合本机浏览器或本机内网穿透/反代使用，可加 --local-only，
# 只监听 127.0.0.1:3000，不开放 3001 局域网 TLS 端口：
./micago-server --local-only
```

常用管理命令（服务端运行中或已停止均可直接执行；若服务端正在运行，会自动通知在线 WebSocket 立即生效）：

```sh
./micago-server web status                      # 查看开关状态、本地地址与已登录浏览器数量
./micago-server web passwd                      # 修改访问密码（同时注销所有旧浏览器会话）
./micago-server web revoke-all                  # 一键踢出所有已登录浏览器
./micago-server web disable                     # 关闭网页端（加 --revoke-sessions 同时清除已保存会话）
```

自动化脚本或 `launchd` 场景下，避免把密码写进命令行参数，可通过标准输入传入：

```sh
printf '%s\n' 'your-strong-password' | ./micago-server web enable --password-stdin
```

## 访问方式（不依赖 Cloudflare Tunnel）

网页端不绑定 Cloudflare Tunnel，任何能到达 `micago-server` 的访问方式都支持，包括**纯 IP 访问**：

| 场景 | 访问地址 | 说明 |
| --- | --- | --- |
| **本机直接访问** | `http://127.0.0.1:3000` | 最简单，无需额外工具 |
| **局域网 / Tailscale / WireGuard 纯 IP 直连** | `https://<Mac的IP>:3001` | 默认模式（不加 `--local-only`）已开启 TLS，纯 IP 直接访问；首次打开在浏览器确认自签证书即可 |
| **内网穿透（frp / NPS / SSH 转发等）** | `http://<服务器IP>:<端口>` 或 `https://<域名>` | 将隧道目标指向本机 `127.0.0.1:3000` 即可，纯 IP + 非标准端口开箱即用 |
| **反向代理 / Cloudflare Tunnel / Tailscale Serve** | `https://<你的域名>` | 将上游指向 `http://127.0.0.1:3000`，同时转发 WebSocket（`/ws`）与 `Host` 头 |

### 关于纯 IP 明文 HTTP 的注意事项

- **可以正常收发**：登录 Cookie（`HttpOnly; SameSite=Strict`）、WebSocket、图片/视频预览、搜索与复制文本在纯 IP 明文 HTTP 下均可正常工作。
- **公网安全提醒**：如果通过公网 IP 直接跑明文 `http://`（例如未套 TLS 的 frp TCP 穿透），登录密码与聊天内容会以明文经过公网；**公网访问强烈建议开启 HTTPS/TLS**（如 Cloudflare Tunnel、Caddy/Nginx 自动证书、Tailscale Serve/Funnel），或在 WireGuard / Tailscale 加密隧道内使用纯 IP。
- **PWA 独立窗口**：浏览器要求 HTTPS 或 `localhost` 才允许「添加到主屏幕 / 安装为独立窗口」；纯 IP 明文 HTTP 仍可作为普通网页标签使用。

## 纯 CLI 模式的已知边界

- **联系人姓名与头像**：自动抓取 macOS 通讯录并同步姓名/头像由 Mac Companion 完成。纯 CLI 单独运行时不会自动拉取通讯录，界面会直接显示群名或手机号/邮箱；如果之前用 Mac Companion 同步过一次，已写入 `relay.db` 的联系人姓名和头像在 CLI 模式下会继续生效。
- **权限隔离**：网页端会话仅开放聊天最小权限集，不能修改同步规则、推送配置、配对码或已配对设备；连续输错 5 次密码将触发 5 分钟单 IP 限流。

更多鉴权与网络细则见 [连接与配对](features/connection.md) 与 [Cloudflare Tunnel 配置](remote-access-cloudflare.md)。
