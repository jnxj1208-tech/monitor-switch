# 运行流程 v2

> 配套 [architecture.md](architecture.md)。v2 的核心变化：UI 内置到各端、Mac 不再周期上报、客户端缓存优先。

---

## 1. Mac 启动与地址同步

### 1.1 时序

```mermaid
sequenceDiagram
    participant U as 用户
    participant A as MonitorSwitch.app
    participant F as synced.json
    participant K as Worker /api/address
    participant M as 本机网卡

    U->>A: 启动
    A->>F: 读 {lastPushIp, lastPushTs}
    A->>M: 读当前局域网 IPv4（en0/en1）
    A->>K: GET /api/address（本次启动唯一一次）
    alt cloud.ip == 当前 IP
        K-->>A: {ip, port, ts}
        Note over A: 一致 → 不推送，直接进入监听态
    else 不一致 / 400x 无记录 / 请求失败
        K-->>A: 旧地址或错误
        A->>K: POST /register（Bearer TOKEN）
        K-->>A: {ok:true, ip}
        A->>F: 写回 lastPushIp / lastPushTs
    end
    Note over A: 之后不再有任何周期请求
    M->>A: IP 变化事件（NWPathMonitor / 5s 比对）
    A->>K: POST /register（仅当 IP ≠ lastPushIp）
    A->>F: 更新 lastPushIp
```

### 1.2 判定表

| 本地缓存 lastPushIp | 云端 ip | 当前 IP | 动作 |
|---|---|---|---|
| 空 | 任意 | 任意 | GET → POST |
| = 当前 IP | = 当前 IP | — | 只 GET，不 POST |
| ≠ 当前 IP | = 当前 IP | — | 只 GET，更新本地记录，不 POST |
| ≠ 当前 IP | ≠ 当前 IP | — | GET → POST 覆盖 |
| 任意 | 404 无记录 | — | GET（404）→ POST |
| 任意 | 请求超时 | — | 直接 POST（幂等，无需先 GET） |

### 1.3 IP 变化触发

```mermaid
flowchart TD
    A["监听态（无任何网络请求）"] --> B{"NWPathMonitor 路径变化?<br/>或 5s 比对发现 IPv4 变了?"}
    B -->|"否"| A
    B -->|"是"| C["重新取本机局域网 IPv4"]
    C --> D{"IP == lastPushIp?"}
    D -->|"是"| A
    D -->|"否"| E["POST /register"]
    E -->|"200"| F["更新 lastPushIp / lastPushTs"] --> A
    E -->|"失败"| G["指数退避 1s/2s/4s… ≤60s 重试<br/>UI 标『待推送』"] --> E
```

> 睡眠唤醒、切换 Wi-Fi、插拔网线都会触发一次路径变化事件；这时代价仅一次 POST。

---

## 2. Windows 启动与连接

```mermaid
flowchart TD
    A["双击 / 开机自启"] --> B["读 %APPDATA%\\MonitorSwitch\\cache.json"]
    B --> C{"缓存存在?"}
    C -->|"是"| D["GET http://<ip>:8000/health（1.5s）"]
    D -->|"200"| E["进入主界面，展示 current / display_on"]
    D -->|"超时 · 拒绝 · 非 200"| F["GET 云端 /api/address（5s）"]
    C -->|"否"| F
    F -->|"200"| G["写缓存并落盘（source=cloud）"] --> H["GET /health 复测"]
    F -->|"失败"| I["（可选）UDP 8001 监听 3s → 失败则扫 /24 网段"]
    H -->|"200"| E
    H -->|"失败"| J["界面提示：Mac 服务未启动 / 不在同一 Wi-Fi<br/>提供『手动填地址』入口"]
    I -->|"命中"| G
    I -->|"未命中"| J
```

- 命中缓存后**完全不访问云端**，离线（仅局域网）也能用。
- 托盘常驻：托盘菜单含「切到 Mac / 切到 Windows / 关屏 / 开屏 / 打开主界面 / 退出」。

---

## 3. iOS 启动与连接

```mermaid
flowchart TD
    A["打开 App / 回到前台"] --> B["读 UserDefaults：lastIp / lastPort / lastSavedAt"]
    B --> C{"有缓存?"}
    C -->|"是"| D["GET http://<ip>:8000/health（1.5s）"]
    D -->|"200"| E["进入主界面，开始前台轮询（2s）"]
    D -->|"失败"| F["GET https://switch.tiaogou.shop/api/address"]
    C -->|"否"| F
    F -->|"200"| G["更新 UserDefaults 并落盘"] --> H["GET /health 复测"]
    F -->|"失败"| I["提示：先用缓存地址尝试，或检查手机网络"]
    H -->|"200"| E
    H -->|"失败"| I
    E --> J["进入后台 → 停止轮询<br/>回到前台 → 立即刷新一次"]
```

- 前台每 2 s 拉 `/health`（轻量），切 Windows 期间改拉 `/status` 显示进度。
- 首次打开需允许「本地网络」权限，否则直连 `http://<ip>:8000` 会被系统拦。

---

## 4. 切换输入源

```mermaid
sequenceDiagram
    participant U as 用户（任一客户端）
    participant M as Mac :8000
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

- 回 Mac：单发输入码 `1`，约 2 s。
- 切 Windows：整组 `3,4,2,15,16,17,18,5,6,7,8,9,10,11,12,13,14`，约 20–30 s；期间**暂停周期回读**（并发 DDC 读会打断写入）。
- 失败：`last_error` 记录，客户端提示「重试」（重发整组）。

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
| Mac App 未运行 | 客户端 `/health` 超时 | 拉云端仍拿到同一个 IP → 界面提示「Mac 服务未启动」；不自动重试打满 |
| Mac 换了 IP | 缓存 `/health` 失败 | 拉云端拿新地址 → 覆盖缓存 → 复测 |
| 云端不可达（无外网） | `GET /api/address` 失败 | 用缓存直连；仍失败则（可选）UDP 广播 / 网段扫描 |
| Mac 睡眠 | `/health` 超时 | 提示「可能已睡眠」，可先 `/power?state=on`（待机下 DDC 仍响应） |
| 切换失败（current 未变） | `last_error` 有值 | 客户端显示「重试」，整组重发 |
| 动作进行中重复点击 | `started=false` | 按钮禁用 + 提示「切换进行中」 |
| iPhone 未给本地网络权限 | 请求直接失败 | 引导去「设置 → 隐私与安全性 → 本地网络」开启 |
| 免费签名到期（7 天） | App 打不开 | AltStore / SideStore 续签 |

---

## 7. 与 v1 流程的主要差异

| 环节 | v1 | v2 |
|---|---|---|
| 打开界面 | 浏览器访问 Mac 网页 / 双击脚本 | 直接开各端 App 窗口 |
| Mac 地址上报 | 每 30 s POST | 启动 GET 一次 + IP 变化才 POST |
| Windows 取址 | 每次双击都 UDP 嗅探 + 扫网段 | 缓存直连优先，失败才云端，最后才嗅探 |
| iOS 取址 | 每 30 s 拉云端 | 缓存直连优先，失败才拉云端 |
| 界面来源 | Mac 下发 HTML | 各端本地渲染 |