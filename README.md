# monitor-switch · 局域网显示器输入源软切换

两台电脑共用一台显示器，不用按显示器上的物理按钮，在 **Mac / Windows / iPhone 三端独立 App** 里点一下就能切换输入源，还能远程关闭 / 打开显示器。

> **v2 状态**：三端独立安装包由 GitHub Actions 构建 —— macOS `.dmg`（universal）、Windows NSIS `.exe`、iOS 未签名 `.ipa`；Mac / Windows 用同一套 Tauri v2 工程（React + TS 自建 UI），iOS 用 SwiftUI 自建 UI。
> 地址同步：Mac 启动比对一次、仅本地 IP 变化才推送；Windows / iOS 缓存优先，连不上才拉云端。
> 架构见 [docs/architecture.md](docs/architecture.md)，视觉与交互规范见 [docs/design.md](docs/design.md)，切换流程与时序见 [docs/flow.md](docs/flow.md)。

实测环境：**HKC S2716Q**（HDMI1 ← MacBook Pro，DP ← Windows 台式机），macOS + Windows 11 + iPhone 13（iOS 18.7.7），同一局域网。

## 产物与安装

| 端 | 产物 | 安装方式 |
|---|---|---|
| macOS | `MonitorSwitch_2.0.0_universal.dmg` | 挂载后拖入「应用程序」；未签名首次需右键 → 打开 |
| Windows | `MonitorSwitch_2.0.0_x64-setup.exe` | NSIS 安装包，装到 `%LOCALAPPDATA%\MonitorSwitch` |
| iOS | `MonitorSwitch-unsigned.ipa` | AltStore / SideStore 免费 Apple ID 自签（7 天续签），首次打开允许「本地网络」 |

构建流水线：`.github/workflows/desktop.yml`（macOS dmg + Windows NSIS 矩阵）、`.github/workflows/ios.yml`（iOS ipa）。

## 为什么控制服务放在 Mac 上

这台显示器的 DDC/CI 输入切换有个很怪的特性（实测结论）：

- **只有从 Mac（HDMI 口）发 DDC 命令才稳定可靠**；Windows 侧写入一律无效（回读报 `os error -1071241847`）。
- 切回 Mac：单发输入码 `1` 即可，约 2 秒。
- 切到 Windows：**必须快速连续发送一整组输入码**（17 个码），单发会被显示器自动弹回 Mac，全程约 20–30 秒。
- 切换期间**不能有并发的 DDC 读轮询**，否则会互相干扰导致偶发失败。

v2 落地口径：**DDC 执行器（`server.py` + 定制 `ddcctl`）随 macOS `.app` 打包**，由 App 在启动时拉起为本地 sidecar，退出时回收；App 注册登录项开机自启。Windows / iOS 客户端只经局域网 `:8000` 发 HTTP，不直接调 DDC。

## 架构概览

```mermaid
flowchart TB
    subgraph CF["Cloudflare · 仅地址簿"]
        WK["Worker switch.tiaogou.shop<br/>GET /api/address · POST /register · GET /healthz"]
    end
    subgraph MAC["Mac（唯一控制端）"]
        EXE["内置 Python 执行器 server.py :8000<br/>/status · /switch · /power"]
        AGT["agent/address_sync.py<br/>启动比对 · 仅 IP 变更推送"]
    end
    WIN["Windows App（客户端）"]
    IOS["iPhone App（客户端）"]
    WIN -->|"HTTP :8000"| EXE
    IOS -->|"HTTP :8000"| EXE
    AGT -->|"变更才推送"| WK
    WIN -.->|"缓存失效才拉"| WK
    IOS -.->|"缓存失效才拉"| WK
```

### 地址同步规则

- **Mac 代理**（`agent/address_sync.py`，LaunchAgent 常驻）：启动时拉一次云端与本机 IP 比对；一致且记录新鲜就不发请求；之后只在本地 IP 真的变化（或记录过期）才推送一次。
- **Windows / iOS**：先读落盘缓存直连；探测失败才拉云端 `/api/address`，拿到后更新缓存并落盘。
- Worker **只存地址**，不转发任何切换 / 电源流量，也不下发 UI。

## 本地 API（Mac 执行器，给三端客户端）

| 路径 | 说明 |
|---|---|
| `GET /status` | JSON：`busy / action / progress / total / last_result / last_error / current / display_on / ok` |
| `GET /switch?action=mac` | 切到 Mac（HDMI1，输入码 1，约 2 秒） |
| `GET /switch?action=win` | 切到 Windows（DP，17 码序列，约 20–30 秒） |
| `GET /power?state=off` | 关闭显示器（VCP `0xD6 = 4` 待机） |
| `GET /power?state=on` | 打开显示器（`0xD6 = 1`，必要时重试并促使 HDMI 重握手，约 3–15 秒） |

`current`：`1` = Mac，`4` = Windows；`display_on`：`true` 屏幕开，`false` 屏幕关。

## 目录结构

```
monitor-switch/
├── apps/desktop/              # Tauri v2：一套代码出 macOS dmg + Windows NSIS
│   ├── src/                   # 前端 UI（React + TS，自建界面）
│   └── src-tauri/             # Rust 核心：状态模型 · 地址解析 · 托盘 · 命令
├── ios/MonitorSwitch/         # SwiftUI 客户端：DesignTokens / Components / MonitorClient / ContentView
├── agent/address_sync.py      # Mac 地址守护：启动比对 + 仅变更推送
├── worker/                    # Cloudflare Worker（仅地址簿）
├── packages/design-tokens/     # 颜色 / 字阶 / 动效令牌单一真源
├── assets/icons/              # app-icon.png 母版 + regenerate_icons.py（派生三端图标）
├── docs/                      # architecture / design / flow / troubleshooting
├── mac/                       # legacy：Python DDC 执行器、定制 ddcctl、v1 脚本
├── windows/                   # legacy：v1 嗅探脚本与打包产物
└── .github/workflows/         # desktop.yml · ios.yml
```

## 已知限制

- 换一台显示器，输入码映射和「切 Windows 需要序列」的结论**不一定成立**，需要重新实测（方法见 [troubleshooting.md](docs/troubleshooting.md)）。
- 三端安装包均**未签名**：macOS 首次右键打开；Windows 可能弹 SmartScreen；iOS 靠免费 Apple ID 7 天续签。
- macOS 执行器调用系统 `/usr/bin/python3`（3.9+），不随包携带 Python；系统 Python 被移除时，App 会提示后端不可达。地址同步守护（`agent/address_sync.py`）是独立 LaunchAgent，与 App 自启互不依赖。
- 切换后画面偏暗：多半是对比度 VCP `0x12` 被带偏到 0，执行 `ddcctl -d 1 -b 82 -c 50` 恢复（亮度 / 对比度按自己习惯调整）。
- 关屏后显示器进入待机，DDC 回读仍可用，但单靠 DDC 唤醒不一定一次成功：`power_on` 会重试 `0xD6=1`，失败后让 Mac 屏幕休眠 → 唤醒一次促使 HDMI 重新握手。
