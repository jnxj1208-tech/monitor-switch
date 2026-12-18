# 切换流程

## 总体流程（从点按钮到画面切换）

```mermaid
flowchart TD
    A["用户在网页点『切到 Mac / 切到 Windows』"] --> B["GET /switch?action=mac|win"]
    B --> C{"state.busy?"}
    C -->|"是"| C1["返回 started=false<br/>页面提示切换进行中"] --> Z1["结束"]
    C -->|"否"| D["置 busy=true<br/>记录 action / total"]
    D --> E{"action"}
    E -->|"mac"| F["ddcctl -d 1 -i 1<br/>单发输入码 1"]
    F --> G["约 2 秒完成"]
    E -->|"win"| H["按 WIN_SEQUENCE 依次发送 17 个输入码<br/>3,4,2,15,16,17,18,5,6,7,8,9,10,11,12,13,14<br/>每步间隔 1.2s"]
    H --> I["每步更新 progress<br/>页面进度条实时刷新"]
    I --> J["约 20–30 秒完成"]
    G --> K["回读输入源确认 current"]
    J --> K
    K --> L["置 busy=false<br/>写 last_result / last_error"]
    L --> M["页面轮询 /status 显示结果"]
```

要点：

1. **切 Windows 必须发整组序列**，单发任何码都会被显示器弹回 Mac；序列是实测摸出来的，顺序和间隔（1.2s）都影响成功率。
2. **busy 期间周期回读线程跳过 DDC 读**，避免读写并发把切换打崩。
3. 页面每 1–2 秒轮询 `/status`，进度条 = `progress / total`。

## 时序图（以 iPhone 切到 Windows 为例）

```mermaid
sequenceDiagram
    participant U as iPhone Safari
    participant N as mDNS 应答器(Mac:5353)
    participant H as HTTP 服务(Mac:8000)
    participant S as 切换状态机
    participant D as ddcctl
    participant M as 显示器

    U->>N: 查询 monitor-switch.local (A)
    N-->>U: 192.168.0.199 (TTL 120s)
    U->>N: 查询 AAAA
    N-->>U: NOERROR / 0 答案（只有 IPv4，立即返回）
    U->>H: GET /
    H-->>U: 切换网页
    U->>H: GET /switch?action=win
    H->>S: start_switch("win")
    S-->>H: started=true
    H-->>U: {"ok":true,"started":true}
    loop 17 个输入码，每步 1.2s
        S->>D: ddcctl -d 1 -i <code>
        D->>M: DDC/CI VCP 0x60 = <code>
        S->>S: progress += 1
        U->>H: GET /status（轮询）
        H-->>U: progress / total → 进度条
    end
    M->>M: 输入源锁定 DP（Windows 画面出现）
    S->>D: ddcctl -d 1 -i ?（回读确认）
    D-->>S: current = 4
    S->>S: busy=false, last_result=已切到 Windows
    U->>H: GET /status
    H-->>U: 显示「已切到 Windows」
```

## 客户端发现服务的流程

```mermaid
flowchart TD
    subgraph win["Windows 双击 显示器切换-打开网页.cmd"]
        A1["启动 discover_monitor_switch.py --open --scan"] --> A2["监听 UDP 8001"]
        A2 --> A3{"3 秒内收到广播?<br/>magic 校验 + host=mac"}
        A3 -->|"是"| A6
        A3 -->|"否"| A4["取本机网段前缀<br/>32 并发扫 x.x.x.1-254:8000"]
        A4 --> A5["GET /status 校验<br/>ok=true 且含 busy 字段"]
        A5 --> A6["webbrowser.open(url)"]
    end
    subgraph mac["Mac 双击 显示器切换-打开网页.command"]
        B1["curl 127.0.0.1:8000/status"] --> B2{"在线?"}
        B2 -->|"是"| B3["open http://本机IP:8000/"]
        B2 -->|"否"| B4["python3 discover_monitor_switch.py --open --scan"]
    end
    subgraph ios["iPhone"]
        C1["打开收藏的 monitor-switch.local:8000"] --> C2["iOS 系统 mDNS 解析<br/>（服务内置应答器响应）"] --> C3["加载切换网页"]
    end
```

## 关闭 / 打开显示器流程

```mermaid
flowchart TD
    A["点『关闭显示器 / 打开显示器』"] --> B["GET /power?state=off|on"]
    B --> C{"state.busy?"}
    C -->|"是"| C1["started=false"]
    C -->|"否"| D["启动后台线程"]
    D --> E{"off / on"}
    E -->|"off"| F["ddcctl -d 1 -P 4（VCP 0xD6=4 待机）<br/>等 2s 回读 → display_on=false"]
    E -->|"on"| G["ddcctl -d 1 -P 1<br/>每 1.2s 重试，最多 6 次"]
    G --> H{"回读 0xD6 = 1 ?"}
    H -->|"是"| I["display_on=true，约 3~6s"]
    H -->|"第 4 次仍失败"| J["pmset displaysleepnow → caffeinate -u<br/>（Mac 屏幕休眠再唤醒，促使 HDMI 重新握手）"]
    J --> G
    F --> K["busy=false + last_result"]
    I --> K
```

要点：关屏后显示器进入待机，Mac 的 DDC 仍可回读/写入，但单次 `0xD6=1` 不一定立刻唤醒，所以用「重复发送 + 必要时屏幕休眠唤醒重握手」的组合，实测约 3~6 秒恢复。

## 失败与重试

- `/switch` 在 busy 时返回 `started=false`，不会排队，用户等当前任务结束再点。
- 序列发完但 `current` 不是预期值：`last_error` 记录，页面提示失败，可再点一次（实测重发一次基本都能成功）。
- 服务重启后 `current` 由回读线程在 5 秒内补齐。