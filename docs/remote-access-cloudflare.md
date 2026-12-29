# Remote access

**English** · [简体中文](remote-access-cloudflare.zh-Hans.md)

Remote access is optional. Local Wi-Fi pairing works without it. Choose one of three ways to reach your Mac away from home: Tailscale (private mesh or Tailscale Serve), Cloudflare Tunnel, or your own HTTPS reverse proxy.

## Option 1: Tailscale (private IP or Tailscale Serve)

If your Mac and client devices belong to the same Tailnet:

- Direct VPN IP: in micaGO Companion → **Pairing & Network**, confirm your `100.x.y.z` address has **VPN** ticked (enabled automatically for `100.64.0.0/10`). Clients connect directly to `https://<Tailscale-IP>:3001` and pin the paired server certificate. The same **VPN** toggle works for WireGuard and ZeroTier interfaces.
- Tailscale Serve (`ts.net` HTTPS): when Tailscale is installed on the Mac, **Pairing & Network** displays a Tailscale Serve panel. Enable it to run `tailscale serve --bg`, forwarding `https://<node>.<tailnet>.ts.net` to the local HTTP control port (`127.0.0.1:3000`). If the public URL field is empty, Companion fills and saves the `ts.net` origin automatically. Serve stays private to your Tailnet (it does not enable public Funnel).

## Option 2: Cloudflare Tunnel

A Cloudflare Tunnel exposes your local control port through a public HTTPS hostname in your own Cloudflare account:

```text
client HTTPS/WSS → https://micago.example.com → cloudflared on Mac → http://127.0.0.1:3000
```

Cloudflare terminates TLS at the edge; device credentials still authenticate every request, but this is not application-layer end-to-end encryption.

Create a locally managed named tunnel (replace the sample hostname):

```sh
brew install cloudflared
cloudflared tunnel login
cloudflared tunnel create micago-server
cloudflared tunnel route dns micago-server micago.example.com
```

Create `~/.cloudflared/config.yml` using the generated tunnel ID and credentials file (adjust the port if you changed the local control address):

```yaml
tunnel: <tunnel-id>
credentials-file: /Users/<you>/.cloudflared/<tunnel-id>.json
ingress:
  - hostname: micago.example.com
    service: http://127.0.0.1:3000
  - service: http_status:404
```

Run `cloudflared tunnel run micago-server` yourself, or use the tunnel supervision controls in micaGO Companion → **Pairing & Network**. Companion only supervises a `cloudflared` process it started; do not run both an external tunnel and Companion's managed tunnel for the same hostname. See [Cloudflare's tunnel documentation](https://developers.cloudflare.com/cloudflare-one/networks/connectors/cloudflare-tunnel/do-more-with-tunnels/local-management/create-local-tunnel/) for account details.

## Option 3: Custom HTTPS reverse proxy

Point Caddy, Nginx, or another TLS-terminating proxy at `http://127.0.0.1:3000`. Use a certificate trusted by your client OS, preserve the `Authorization` and `Host` headers, and allow WebSocket upgrades on `/ws`.

## Save and test the remote URL

In micaGO Companion → **Pairing & Network**, enter only the public HTTPS origin (for example `https://micago.example.com`) without `/api` or `/ws`, save, and run the reachability check.

New pairing codes include the remote URL automatically. Existing paired clients refresh advertised URLs the next time they reach the server; if every previously saved route is already unreachable, re-pair the device.

Disconnect from home Wi-Fi and test both message loading (authenticated REST) and live incoming updates (`wss://`). Your Mac must remain awake, online, and signed in to Messages; background push notifications alone do not keep the chat API reachable.

Return to [Getting started](getting-started.md).
