# 架构说明

## 总览

```mermaid
flowchart TB
    subgraph clients["客户端（只发 HTTP，不碰 DDC）"]
        W["Windows 浏览器"]
        P["iPhone Safari"]
        M2["Mac 浏览器"]
    end

    subgraph mac["Mac · 控制端 server.py"]
        H["HTTP 服务 :8000<br/>/ 网页 · /status · /switch · /power"]
        S["切换状态机<br/>busy / progress / current / display_on"]
        B["UDP 广播器 :8001<br/>每 2s 广播服务地址"]
        D["mDNS 应答器 :5353<br/>monitor-switch.local → 本机 IP"]
        R["周期回读线程<br/>每 5s 读输入源 + 电源状态（busy 时跳过）"]
        H --> S
        S -->|"subprocess"| C["ddcctl -d 1 -i <code><br/>ddcctl -d 1 -P <1|4>"]
        R --> C
    end

    MON["HKC S2716Q"]
    W -->|HTTP| H
    P -->|"mDNS 查询"| D
    P -->|HTTP| H
    M2 -->|HTTP| H
    B -.->|"广播 JSON"| W
    C -->|"DDC/CI over HDMI1"| MON
```

## 组件职责

| 组件 | 位置 | 职责 | 关键点 |
|---|---|---|---|
| HTTP 服务 | Mac :8000 | 网页 UI + `/status` + `/switch` + `/power` | `ThreadingHTTPServer`，局域网任意设备可访问 |
| 切换状态机 | server.py 内 | 串行执行切换，维护 `busy/progress/total/current` | 同一时刻只允许一个切换任务；`/switch` 在 busy 时拒绝 |
| UDP 广播器 | Mac :8001 | 每 2 秒向 `255.255.255.255:8001` 广播服务地址 | 载荷 JSON：`magic/url/ips/host`，`magic=MONITOR_SWITCH_DISCOVERY` |
| mDNS 应答器 | Mac :5353 | 应答 `monitor-switch.local` 与本机 `.local` 名的 A 查询 | 自实现极简 DNS 应答（约 100 行）；AAAA 查询回 NOERROR/0 答案，避免客户端等 IPv6 超时 |
| 周期回读 | server.py 内 | 每 5 秒 `ddcctl -i ?` / `-P ?` 刷新 `current` 与 `display_on` | **busy 时必须跳过**——并发 DDC 读会干扰写入导致切换失败 |
| Windows 嗅探 | windows/*.py | 监听 UDP 8001 → 3 秒收不到再扫 `192.168.0.1-254:8000` | 命中后校验 `/status` 含 `busy` 字段，防止连到旧版服务 |
| Mac 桌面入口 | mac/*.command | 本机 `/status` 在线 → 直接 open；否则嗅探 | 服务常驻时零等待 |

## 端口与协议

| 端口 | 协议 | 方向 | 用途 |
|---|---|---|---|
| 8000 | TCP/HTTP | 客户端 → Mac | 网页与切换 API |
| 8001 | UDP 广播 | Mac → 全网段 | 服务发现（电脑端嗅探脚本用） |
| 5353 | UDP 组播 224.0.0.251 | iPhone ↔ Mac | mDNS 域名解析（手机端用） |
| — | DDC/CI (I²C over HDMI) | Mac → 显示器 | VCP `0x60` 输入源、`0xD6` 电源模式（1=开 4=待机）、`0x10` 亮度、`0x12` 对比度 |

## 三种发现机制的分工

```mermaid
flowchart LR
    A["要打开切换页面"] --> B{"哪台设备？"}
    B -->|"Mac 本机"| C["curl 127.0.0.1:8000/status<br/>在线 → 直接 open"]
    B -->|"Windows"| D["UDP 8001 广播监听 3s<br/>收不到 → 并发扫描网段 :8000<br/>校验 /status → 打开浏览器"]
    B -->|"iPhone"| E["Safari 输入固定域名<br/>monitor-switch.local:8000<br/>系统 mDNS 自动解析当前 IP"]
    C --> F["切换网页"]
    D --> F
    E --> F
```

- **电脑端**用 UDP 嗅探：脚本能直接收广播，IP 变动无感。
- **手机端**用 mDNS：Safari 无法收 UDP 广播，但 iOS 原生支持 `.local` 解析，域名固定、IP 跟随。
- 两者都不需要把 IP 写死在任何地方。

## 为什么 Windows 不能当控制端（实测死路）

| 尝试 | 结果 |
|---|---|
| Windows `monitor-input.exe` 写 `0x60 = 4/15/18` | 写入后回读报 `os error -1071241847`，输入源不变 |
| 连续发送、重置显卡驱动、改分辨率触发重枚举 | 全部无效 |
| Mac 单发 `-i 4`（DP 标准码之一） | 显示器立刻弹回 Mac |
| Mac 按 `WIN_SEQUENCE` 连续发 17 个码 | **稳定成功**（多次实测） |

结论：这台显示器的 DDC 写入通道只在 HDMI1（Mac）侧有效，且切 DP 需要特定序列。服务因此固定在 Mac。