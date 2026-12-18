# worker · Cloudflare Worker 地址簿

只存 Mac 上报的**局域网 IP**，不做流量转发。iPhone 访问 Worker 会 302 跳转到 Mac 的局域网地址（流量仍然走局域网）。

## 部署现状

- Worker：`monitor-switch-address`
- 地址：https://switch.tiaogou.shop （已绑定自定义域名）
- KV 命名空间：`KV`（id `b5fdba5c509b4393b3d9fc597d4b12ac`）
- Secret：`TOKEN`（上报密钥，Mac 端 `worker.json` 里的 `token` 必须一致）

## 接口

| 路径 | 方法 | 说明 |
|---|---|---|
| `/register` | POST | Mac 上报地址，需 `Authorization: Bearer <TOKEN>`；body `{"ips":["192.168.0.199"],"port":8000}` |
| `/api/address` | GET | 返回当前记录的 JSON（ip/port/host/ts） |
| `/` | GET | 302 跳转到 `http://<ip>:<port>/`；未上报或超过 5 分钟显示提示 |

## 重新部署

```bash
cd worker
wrangler deploy
```

## Mac 端配置

`monitor-switch-mac/worker.json`（模板见 `worker.json.example`）：

```json
{
  "url": "https://switch.tiaogou.shop",
  "token": "<与 Worker TOKEN 一致>",
  "interval": 30
}
```

Mac 服务每 30 秒上报一次（失败 5 秒后重试），IP 变化自动跟随。
注意：Cloudflare 会拦截默认的 `Python-urllib` User-Agent（返回 403），server.py 已显式设置 `User-Agent: monitor-switch-reporter/1.0`。

## 为什么不用 workers.dev

`*.workers.dev` 在部分网络环境下直连超时，自定义域名走 Cloudflare 边缘节点可正常访问。