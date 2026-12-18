# monitor-switch · 局域网显示器输入源软切换

两台电脑共用一台显示器，不用按显示器上的物理按钮，在**网页 / 手机**上点一下就能切换输入源，还能远程**关闭 / 打开显示器**。

> **v2 目标（设计中）**：三端独立产物 —— Mac .dmg、Windows NSIS .exe、iOS .ipa，各自内置自建 UI（Tauri v2 + SwiftUI），地址同步改为「Mac 启动拉一次 + IP 变化才推送」「客户端缓存优先 + 云端兜底」。
> 架构见 [docs/architecture.md](docs/architecture.md)，视觉与交互规范见 [docs/design.md](docs/design.md)。当前仓库代码仍为 v1（Python 服务 + 网页 UI）。

实测环境：**HKC S2716Q**（HDMI1 ← MacBook Pro，DP ← Windows 台式机），macOS + Windows 11 + iPhone，同一局域网。

## 为什么服务放在 Mac 上

这台显示器的 DDC/CI 输入切换有个很怪的特性（实测结论）：

- **只有从 Mac（HDMI 口）发 DDC 命令才稳定可靠**；Windows 侧写入一律无效（回读报 `os error -1071241847`）。
- 切回 Mac：单发输入码 `1` 即可，约 2 秒。
- 切到 Windows：**必须快速连续发送一整组输入码**，单发会被显示器自动弹回 Mac，全程约 20–30 秒。
- 切换期间**不能有并发的 DDC 读轮询**，否则会互相干扰导致偶发失败。

因此架构是：Mac 跑唯一的控制服务（HTTP + 网页 UI），Windows / iPhone 都只是客户端。

## 架构图

```mermaid
flowchart LR
    subgraph LAN["同一局域网 192.168.0.x"]
        subgraph MAC["MacBook Pro（控制端）"]
            SRV["server.py<br/>HTTP :8000 网页+API<br/>UDP :8001 广播<br/>mDNS :5353 应答"]
            DDC["ddcctl"]
            SRV -->|"DDC/CI 命令"| DDC
        end
        subgraph WIN["Windows 台式机（客户端）"]
            WCMD["桌面入口 .cmd"] --> WPY["discover_monitor_switch.py<br/>UDP 嗅探 + 网段扫描"]
        end
        PHONE["iPhone Safari<br/>http://monitor-switch.local:8000/"]
    end
    MON["HKC S2716Q 显示器"]
    DDC -->|"HDMI1（DDC 通道）"| MON
    WIN -->|"DP（仅画面）"| MON
    MAC -->|"HDMI1（画面）"| MON
    WPY -.->|"发现服务地址"| SRV
    WCMD -.->|"打开网页 /switch"| SRV
    PHONE -.->|"mDNS 解析 + HTTP"| SRV
```

更多细节见 [docs/architecture.md](docs/architecture.md)（各端职责、端口协议、地址同步），视觉规范见 [docs/design.md](docs/design.md)，切换流程见 [docs/flow.md](docs/flow.md)。

## 快速开始

### 1. Mac（控制端，必须先启动）

前置：安装 [ddcctl](https://github.com/kfix/ddcctl) 到 `/usr/local/bin/ddcctl`，Python 3。

```bash
cd mac
chmod +x 启动服务.command
./启动服务.command        # 或 python3 server.py
```

启动后自动打开网页 `http://<Mac_IP>:8000/`，两个大按钮：**切到 Mac** / **切到 Windows**（带进度条），下方还有 **关闭显示器** / **打开显示器** 两个电源按钮。

> 电源控制走 DDC 的 VCP `0xD6`，官方 ddcctl 没有该参数，仓库 `mac/` 下已带定制版 `ddcctl`（`server.py` 优先用同目录这份）。需要重建时运行 `mac/build-ddcctl.sh`（补丁见 `mac/ddcctl-power.patch`，仅 Intel Mac）。

### 2. Windows（客户端）

把 `windows/` 下两个文件放到桌面（需已安装 Python 3）：

- 双击 **显示器切换-打开网页.cmd**：自动嗅探 Mac 服务地址（UDP 8001 广播优先，网段扫描兜底）并打开浏览器。Mac 的 IP 变了也不用改任何东西。

### 3. iPhone（客户端）

连同一 Wi-Fi，Safari 打开：

```
http://monitor-switch.local:8000/
```

`monitor-switch.local` 由 Mac 服务内置的 mDNS 应答解析，IP 变动自动跟随。可「分享 → 添加到主屏幕」当 App 用。

> iPhone 的 Safari 收不到 UDP 广播，所以手机端走 mDNS 域名而不是嗅探脚本。

### 3b. Cloudflare Worker 地址簿（可选，手机打开更快）

mDNS 首次解析慢，可改用 Worker 做「地址簿 + 手机入口页」：

- iPhone 打开 **https://switch.tiaogou.shop/**，看到的是 Worker 直接返回的入口页（带图标/可「添加到主屏幕」，主屏幕书签永远是这个固定域名，不会变成局域网 IP）
- 入口页上的 4 个按钮（切 Mac / 切 Windows / 关屏 / 开屏）链接到 `http://<Mac当前局域网IP>:8000/ui?action=...&back=https://switch.tiaogou.shop/`：由手机浏览器直连局域网 Mac 执行（不经公网转发），Mac 的 `/ui` 页面显示进度，完成后自动跳回固定域名入口页
- Mac 的 `server.py` 每 30 秒把本机局域网 IP 上报给 Worker（配置在 `mac/worker.json`，模板 `worker.json.example`）；IP 变了入口页里的按钮自动跟着变
- 旧的 302 直跳仍保留在 `https://switch.tiaogou.shop/go`
- Worker 代码与部署说明见 `worker/` 目录

### 4. Mac 桌面入口（可选）

`mac/显示器切换-打开网页.command`：先探测本机服务是否在线，在线直接打开页面，否则跑嗅探脚本兜底。

## API

| 路径 | 说明 |
|---|---|
| `GET /` | 可视化切换网页（深色 UI，双按钮 + 进度条） |
| `GET /status` | JSON：`busy / action / progress / total / last_result / current / display_on / ok` |
| `GET /switch?action=mac` | 切到 Mac（HDMI1，输入码 1，约 2 秒） |
| `GET /switch?action=win` | 切到 Windows（DP，序列码，约 20–30 秒） |
| `GET /power?state=off` | 关闭显示器（VCP `0xD6 = 4` 待机，当前显示 Mac 或 Windows 都生效） |
| `GET /power?state=on` | 打开显示器（`0xD6 = 1`，必要时自动重试并让 Mac 屏幕休眠→唤醒一次促使 HDMI 重新握手，约 3–15 秒） |
| `GET /ui?action=mac\|win\|off\|on&back=<url>` | 手机入口页用的动作执行页：显示进度，完成后自动跳回 `back` |

`current`：`1` = Mac，`4` = Windows；`display_on`：`true` 屏幕开，`false` 屏幕关。

## 目录结构

```
monitor-switch/
├── mac/                          # 控制端（唯一能发 DDC 的机器）
│   ├── server.py                 # HTTP 8000 + UDP 8001 广播 + mDNS 5353 应答 + 网页 UI
│   ├── ddcctl                    # 定制版 ddcctl（新增 -P，支持 VCP 0xD6 开关屏）
│   ├── ddcctl-power.patch        # 相对 kfix/ddcctl v1 的补丁
│   ├── build-ddcctl.sh           # 重新编译定制版 ddcctl
│   ├── 启动服务.command           # 双击启动（自动杀旧进程）
│   ├── discover_monitor_switch.py# 嗅探脚本（服务没起时兜底找地址）
│   └── 显示器切换-打开网页.command # 桌面入口：本机在线直开，否则嗅探
├── windows/                      # 客户端
│   ├── discover_monitor_switch.py# UDP 嗅探 + 网段扫描 + 校验 /status
│   └── 显示器切换-打开网页.cmd     # 桌面双击入口
└── docs/
    ├── architecture.md           # 架构图 + 组件/端口/协议说明
    ├── design.md                  # 设计规范（Instrument：颜色/字阶/动效令牌 + 组件 + 验收）
    ├── flow.md                   # 切换流程图 + 时序图
    └── troubleshooting.md        # 踩坑记录与排查手册
```

## 已知限制

- 换一台显示器，输入码映射和「切 Windows 需要序列」的结论**不一定成立**，需要重新实测（方法见 troubleshooting）。
- Mac 重启后需重新双击 `启动服务.command`（未做开机自启）。
- 切换后画面偏暗：多半是对比度 VCP `0x12` 被带偏到 0，执行 `ddcctl -d 1 -b 82 -c 50` 恢复（亮度/对比度按自己习惯调整）。
- 关屏后显示器进入待机，DDC 回读仍可用，但单靠 DDC 唤醒不一定一次成功：`power_on` 会重试 `0xD6=1`，并在第 4 次失败后让 Mac 屏幕休眠→唤醒一次（`pmset displaysleepnow` + `caffeinate -u`）促使 HDMI 重新握手。