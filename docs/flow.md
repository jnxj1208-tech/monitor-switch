# 运行流程 v3（Tailscale 直连）

> 配套 [architecture.md](architecture.md)。核心变化：不再有 Cloudflare Worker 地址簿与地址上报；三端在同一个 Tailscale tailnet 内用 Mac 的 MagicDNS 名称 / `100.x` 地址直连 `:8000`。Mac 未开机时，Windows 版内置后端以 `monitor-switch-win:8000` 接管关屏/开屏，并支持单向切到 Mac。

---

## 1. Tailscale 接入与 Mac 启动

### 1.1 准备

1. Mac、Windows、iPhone 安装 Tailscale，登录同一个 tailnet，保持在线。
2. 建议把 Mac 设备名设为 `monitor-switch`（管理后台 Machine name 或 `tailscale set --hostname=monitor-switch`），Windows 设备名设为 `monitor-switch-win`，MagicDNS 短名即可直接使用。
3. 确认 tailnet ACL 允许客户端访问 Mac / Windows 的 `tcp:8000`（默认全放行）。

### 1.2 Mac 启动时序

```mermaid
sequenceDiagram
    participant U as 用户
    participant APP as MonitorSwitch.app
    participant EXE as server.py :8000
    participant TS as tailscale CLI
    U->>APP: 启动 / 开机自启
    APP->>EXE: 探测 127.0.0.1:8000，未占用则拉起 sidecar
    EXE->>TS: tailscale status --json
    TS-->>EXE: Self.DNSName / TailscaleIPs（MagicDNS / 100.x）
    EXE-->>U: 日志打印 http://monitor-switch…:8000/ 与 http://100.x:8000/
    Note over EXE: 监听 0.0.0.0:8000，不再向任何云端上报
```

- 检测不到已连接的 Tailscale 时，日志会提示先登录，但 HTTP 服务仍会启动（局域网/回环可用）。

---

## 2. Windows 启动与连接

```mermaid
flowchart TD
    A["开机自启 / 双击"] --> B["启动内置 Rust 后端 0.0.0.0:8000<br/>读 %APPDATA%\\MonitorSwitch\\config.json"]
    B --> C{"有缓存 Mac host?"}
    C -->|"是"| D["GET http://<host>:<port>/status（1.5s）"]
    D -->|"200"| E["连接 Mac 主后端，展示 current / display_on"]
    D -->|"超时 / 拒绝 / 非 200"| L["GET http://127.0.0.1:8000/status"]
    L -->|"200"| M["使用 Windows 本机后端<br/>source=local-win（不覆盖缓存 Mac 地址）"]
    L -->|"失败"| F["Tailscale 自动发现（≥8s 节流）"]
    C -->|"否"| F
    F --> G["候选：monitor-switch + 在线 peer<br/>优先名字含 monitor/switch/mac 的节点"]
    G --> H["逐个 GET /status（900ms）"]
    H -->|"命中"| I["写回 host，source=tailscale，连接 Mac"]
    H -->|"全部失败"| N["GET http://127.0.0.1:8000/status"]
    N -->|"200"| M
    N -->|"失败"| J["界面提示：检查 Tailscale、Mac 服务与 Windows 后端"]
```

- **Windows 本机后端**：随 Tauri App 启动，监听 `0.0.0.0:8000`，提供 `/status`、`/power`、`/switch` 接口；`/power` 使用 `SC_MONITORPOWER` 关屏/开屏；`/switch?action=mac` 通过 dxva2 写 VCP `0x60=1` 单向切到 Mac（成功后 `current=1`）；`/switch?action=win` 不写 DDC，直接返回「不支持切回 Windows，请使用 Mac 端或显示器 OSD」错误。Mac 恢复后下一次解析自动切回 Mac。
- **手动「自动发现」**：Tailscale 未命中时，额外走同一局域网 UDP `8001` 广播兜底（旧能力）。
- 地址抽屉可输入 MagicDNS 名称、`100.x` 地址与端口；`保存并重连` 后下一轮轮询按新地址探测。Windows 设备名需在 Tailscale 管理后台或 `tailscale set --hostname=monitor-switch-win` 设为 `monitor-switch-win`。
- 轮询：忙时 1.5s，闲时 2.2s；离线时扫描最多 8 秒一次。

---

## 3. iOS 启动与连接

```mermaid
flowchart TD
    A["打开 App / 回到前台"] --> B["读取保存的 Mac 主地址（默认 monitor-switch:8000）"]
    B --> C["GET /status（2.5s）"]
    C -->|"200"| F["连接 Mac 主后端，前台轮询 2.5s（切换中 1.5s）"]
    C -->|"失败"| G["依次尝试 monitor-switch → monitor-switch-win"]
    G -->|"Windows 命中"| H["连接 Windows 备用后端<br/>addressSource=Windows 备用"]
    G -->|"全部失败"| I["提示：确认两端 Tailscale 与 Windows 版 MonitorSwitch 正在运行"]
    H --> K["每 8 秒低频探测 Mac 主地址"]
    K -->|"Mac 恢复"| F
    K -->|"仍不可达"| H
    F --> J["进入后台 → 停止轮询<br/>回到前台 → 立即刷新一次"]
```

- 地址面板可填写 `monitor-switch`、`monitor-switch-win`、`mac.<tailnet>.ts.net` 或 `100.x`（支持 `host:port`、`http://` 前缀），`保存并重连` 落盘 `lastHost` / `lastPort`；自动兜底到 `monitor-switch-win` 不会覆盖保存的 Mac 主地址。
- 首次打开需允许「本地网络」权限。

---

## 4. 切换输入源

```mermaid
sequenceDiagram
    participant U as 用户（任一客户端）
    participant M as Mac :8000（Tailscale）
    participant S as 状态机
    participant D as ddcctl
    participant H as 显示器
    U->>M: GET /switch?action=win
    M->>S: 检查 busy
    alt busy
        S-->>U: {ok:true, started:false}
    else 空闲
        S-->>U: {ok:true, started:true}
        loop 17 个输入码（每步 1.2s）
            S->>D: ddcctl -d 1 -i <code>
            D->>H: VCP 0x60 = code
            S->>S: progress += 1
            U->>M: GET /status（进度）
        end
        S->>D: 回读输入源
        S->>S: busy=false, current=4
    end
```

- 回 Mac：Mac 端单发输入码 `1`，约 2 s；Windows 备用后端通过 dxva2 写 `0x60=1`，同样单向切到 Mac。
- 切 Windows：Mac 端整组 `3,4,2,15,16,17,18,5,6,7,8,9,10,11,12,13,14`，约 20–30 s；期间暂停周期回读。Windows 备用后端无法切回 Windows（只能由 Mac 端或显示器 OSD 完成）。
- 失败：`last_error` 记录，客户端提示重试（重发整组）。

---

## 5. 关闭 / 打开显示器

```mermaid
flowchart TD
    A["GET /power?state=off|on"] --> B{"busy?"}
    B -->|"是"| C["started=false"]
    B -->|"否"| D{"off / on"}
    D -->|"off"| E["ddcctl -d 1 -P 4（0xD6=4 待机）<br/>2s 后回读 → display_on=false"]
    D -->|"on"| F["ddcctl -d 1 -P 1（0xD6=1）<br/>每 1.2s 重试，最多 6 次"]
    F --> G{"回读 0xD6=1?"}
    G -->|"是"| H["display_on=true（约 3~6s）"]
    G -->|"第 4 次仍失败"| I["pmset displaysleepnow → caffeinate -u<br/>让 HDMI 重新握手"] --> F
    E --> J["busy=false + last_result"]
    H --> J
```

---

## 6. 异常与降级矩阵

| 场景 | 表现 | 处理 |
|---|---|---|
| Mac App 未运行 | 客户端 `/status` 超时 | 若 Windows 版 App 在线，自动切到 `monitor-switch-win` / Windows 本机后端；两端都不可达才提示「找不到控制服务」 |
| Mac 换了局域网/Wi-Fi | Tailscale 地址不变 | 无需处理；仍是 `monitor-switch` / `100.x` |
| Tailscale 未登录或断开 | 请求超时 | 提示检查三端 Tailscale 状态；恢复后下一轮自动连上 |
| Mac 睡眠/未开机 | `/status` 超时 | 自动切到 Windows 备用后端（`monitor-switch-win` / 本机 `127.0.0.1`），仍可关闭/打开显示器及单向切到 Mac；Mac 唤醒后自动切回 |
| 切换失败（current 未变） | `last_error` 有值 | 客户端显示重试，整组重发 |
| 动作进行中重复点击 | `started=false` | 按钮禁用 + 提示「切换进行中」 |
| iPhone 未给本地网络权限 | 请求失败 | 设置 → 隐私与安全性 → 本地网络开启 |
| 免费签名到期（7 天） | App 打不开 | AltStore / SideStore 续签 |

---

## 7. 与 v2 流程的主要差异

| 环节 | v2（Cloudflare） | v3（Tailscale） |
|---|---|---|
| 地址来源 | Worker `/api/address` + KV | MagicDNS / `100.x`，本地自动发现 |
| Mac 上报 | `agent/address_sync.py` 启动比对 + 变更推送 | 无上报，server 启动仅打印 Tailscale 入口 |
| 客户端兜底 | 拉云端地址 | 缓存 / 约定短名 / `tailscale status --json` 探测 / Windows 备用后端 |
| 公网依赖 | 自定义域名 + Cloudflare 边缘 | Tailscale 协调服务器 + WireGuard 隧道 |
| 手动配置 | Worker 地址 + Token | 地址抽屉填 MagicDNS / `100.x` + 端口 |
| 首次配置 | 部署 Worker、绑域名、写 token | 三端登录同一 tailnet，Mac 改名 `monitor-switch`、Windows 改名 `monitor-switch-win` |