# 远程访问配置

[English](remote-access-cloudflare.md) · **简体中文**

远程访问是可选功能，局域网 Wi-Fi 配对不依赖它。离开家庭网络时有三种常用连接方式：Tailscale（私网直连或 Tailscale Serve）、Cloudflare Tunnel，或自建 HTTPS 反向代理。

## 方式一：Tailscale（私网 IP 直连或 Tailscale Serve）

Mac 与客户端加入同一 Tailnet 时：

- 私网 IP 直连：在 micaGO Companion「配对与网络」地址列表中确认 `100.x.y.z` 地址已勾选 **VPN**（`100.64.0.0/10` 网段默认勾选）。客户端会直接连接 `https://<Tailscale-IP>:3001` 并校验配对证书指纹。WireGuard 与 ZeroTier 网卡同样可在此手动勾选 **VPN**。
- Tailscale Serve（`ts.net` HTTPS）：Mac 安装 Tailscale 后，「配对与网络」页会显示 Tailscale Serve 面板。启用后自动调用 `tailscale serve --bg` 将 `https://<节点>.<tailnet>.ts.net` 转发至本机控制端口（默认 `127.0.0.1:3000`）；远程地址为空时会自动填入并保存。该功能仅在你的 Tailnet 内私密可达，不会开启公开 Funnel。

## 方式二：Cloudflare Tunnel

使用你自己的 Cloudflare 域名，将公网 HTTPS 转发到本机控制端口：

```text
客户端 HTTPS/WSS → https://micago.example.com → Mac 上的 cloudflared → http://127.0.0.1:3000
```

Cloudflare 边缘节点会终止 TLS；请求仍由独立设备凭据鉴权，但这不是应用层端到端加密。

创建本地命名的隧道（替换示例域名）：

```sh
brew install cloudflared
cloudflared tunnel login
cloudflared tunnel create micago-server
cloudflared tunnel route dns micago-server micago.example.com
```

在 `~/.cloudflared/config.yml` 写入隧道 ID 与凭据路径（若改过本机控制端口请对应调整）：

```yaml
tunnel: <tunnel-id>
credentials-file: /Users/<you>/.cloudflared/<tunnel-id>.json
ingress:
  - hostname: micago.example.com
    service: http://127.0.0.1:3000
  - service: http_status:404
```

你可以自行执行 `cloudflared tunnel run micago-server`，或在 Companion「配对与网络」页使用内置隧道托管开关。Companion 只接管自己启动的进程，同一域名不要同时运行外部进程与内置托管。账号与 CLI 细节见 [Cloudflare 本地隧道文档](https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/do-more-with-tunnels/local-management/create-local-tunnel/)。

## 方式三：自建 HTTPS 反向代理

将 Caddy、Nginx 等反向代理上游指向 `http://127.0.0.1:3000`，配置客户端系统信任的 TLS 证书，保留 `Authorization` 与 `Host` 请求头，并放行 `/ws` 的 WebSocket 升级。

## 保存并验证远程地址

在 micaGO Companion「配对与网络」页只填写远程 HTTPS 源地址（如 `https://micago.example.com`，不要附加 `/api` 或 `/ws`），保存并校验可达性。

新生成的配对码会自动带上该远程地址；已配对客户端下次连上服务端时会自动刷新候选线路。如果旧设备此前保存的所有地址均已不可达，请重新配对。

断开家庭 Wi-Fi 后同时测试会话加载（鉴权 REST）和实时收消息（`wss://`）。远程访问期间 Mac 仍需保持唤醒、联网且已打开「信息」；后台推送本身不能保持聊天接口可达。

返回[快速上手](getting-started.zh-Hans.md)。
