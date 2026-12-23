# 系统架构 v3（三端独立产物 · Tailscale 通信）

> 架构现状：桌面端 Tauri v2 工程与 iOS SwiftUI 重写已完成；**Mac 侧 DDC 执行器（`server.py` + 定制 `ddcctl`）作为资源打进 `.app`，由 Rust 在 macOS 启动时拉起为 sidecar，退出时回收**；App 注册登录项开机自启。
> 通信方案已从 Cloudflare Worker 地址簿改为 **Tailscale tailnet 直连**：三端加入同一 tailnet，用 Mac 的 MagicDNS 名称或 `100.x` 地址访问 `:8000`，仓库不再包含 Worker / 地址上报脚本 / Token。
> 视觉与交互规范见 [design.md](design.md)，切换流程与时序见 [flow.md](flow.md)。
> 硬件环境：MacBook Pro 走 HDMI1（唯一能写 DDC 的口）、Windows 台式机走 DP、HKC S2716Q、iPhone 13（iOS 18.7.7）。

---

## 1. 设计目标

| # | 目标 | 具体含义 |
|---|---|---|
| 1 | **三端各自独立成包** | Mac 出 `.dmg`，Windows 出 `NSIS .exe`，iOS 出 `.ipa`。装完即用，不依赖另一台机器上的网页 |
| 2 | **UI 全部自建** | 每端都有自己的本地界面。Mac / Windows 用 Tauri v2 一套代码出两个包，iOS 用 SwiftUI |
| 3 | **通信去中心化** | 不依赖公网地址簿或自建服务器；三端通过 Tailscale（WireGuard 加密隧道）直连 Mac 的 `:8000` |
| 4 | **地址稳定** | Tailscale 节点地址（MagicDNS / `100.x`）不随局域网 DHCP 变化，无需上报与同步 |
| 5 | **Mac 主控制端 + Windows 备用后端** | 输入源切换优先走 Mac 的 HDMI1 DDC；Mac 未开机时 Windows 内置本机后端接管关屏/开屏（系统级显示器电源）与单向切到 Mac（dxva2 `0x60=1`） |

---

## 2. 产物与构建矩阵

| 端 | 产物 | 格式 | 技术栈 | 构建方式 |
|---|---|---|---|---|
| Mac | **MonitorSwitch.dmg** | `.dmg`（内含 `.app`，未签名） | Tauri v2（Rust 核心 + 自建前端 UI） | Actions `desktop.yml`：`tauri build --target universal-apple-darwin` |
| Windows | **MonitorSwitch-Setup.exe** | NSIS 安装包 | 同一套 Tauri 工程 | Actions `desktop.yml`：`tauri build --bundles nsis` |
| iOS | **MonitorSwitch.ipa** | 未签名 `.ipa`，AltStore / SideStore 自签 | SwiftUI | Actions `ios.yml`（`macos-15-intel`） |

**关键点**：Mac 和 Windows 是同一份 Tauri 工程的两个 target，共享：Tailscale 地址解析、HTTP 客户端、状态模型、UI 组件。macOS 启动内置 Python 执行器作为主后端；Windows 在 Tauri 进程内启动一个 Rust 本机 HTTP 后端（`src-tauri/src/win_backend.rs`，同样监听 `0.0.0.0:8000`）作为 Mac 离线时的备用控制端。

---

## 3. 总体架构

```mermaid
flowchart TB
    subgraph TS["Tailscale tailnet · WireGuard 加密"]
        subgraph MAC["Mac · 控制端（唯一能写 DDC）"]
            subgraph EXE["内置 Python 执行器（随 App 打包，Rust 拉起）"]
                MAPI["本地 HTTP 0.0.0.0:8000<br/>/status · /switch · /power"]
                MDNS["mDNS 应答 :5353（旧别名兼容）"]
                MUSN["UDP 广播 :8001（旧脚本兼容）"]
                MDDC["ddcctl 定制 sidecar<br/>输入源 / 电源 VCP"]
                MAPI --> MDDC
            end
            subgraph APP["MonitorSwitch.app（Tauri 壳）"]
                MUI["自建 UI"]
                MCORE["Rust core<br/>状态模型 · 地址解析 · 托盘"]
                MUI <--> MCORE
            end
            MCORE -->|"127.0.0.1:8000"| MAPI
        end

        subgraph WIN["Windows · MonitorSwitch.exe"]
            WUI["自建 UI + 托盘"]
            WRES["地址解析<br/>缓存 Mac → 本机后端兜底 / Tailscale 发现"]
            WHOST["内置 Rust 本机后端 0.0.0.0:8000<br/>/status · /power · /switch(mac 单向)<br/>SC_MONITORPOWER + dxva2 0x60=1"]
            WCACHE[("config.json<br/>%APPDATA%")]
            WUI <--> WRES
            WRES <--> WCACHE
            WRES -.->|"Mac 离线 · 127.0.0.1:8000"| WHOST
        end

        subgraph IOS["iPhone · MonitorSwitch"]
            IUI["SwiftUI 自建 UI"]
            IRES["地址解析<br/>缓存 → monitor-switch → monitor-switch-win"]
            IUI <--> IRES
        end

        WRES -->|"HTTP :8000 · MagicDNS / 100.x"| MAPI
        IRES -->|"HTTP :8000 · MagicDNS / 100.x"| MAPI
        IRES -.->|"Mac 离线 · monitor-switch-win"| WHOST
    end

    MON["HKC S2716Q<br/>HDMI1=Mac(1) · DP=Windows(4)"]
    MDDC -->|"DDC/CI"| MON
    WHOST -.->|"系统显示器电源 + 单向 HDMI1"| MON
    MAC -->|"HDMI1 画面"| MON
    WIN -->|"DP 画面"| MON
```

**边界原则**

1. **Mac 是主控制端**：DDC 输入源切换只在 HDMI1 侧可靠；Windows 写 dxva2 `0x60=1` 只能单向切到 Mac 且切不回来，因此 Windows 后端仅在 Mac 不可达时提供关屏/开屏兜底和单向切到 Mac（`action=win` 返回明确的「不支持」错误）。
2. **本地 HTTP API 统一**：Mac `server.py` 与 Windows 内置后端均监听 `0.0.0.0:8000`，路径一致；`/status`、`/power` 行为一致，`/switch?action=mac` 在 Windows 端走 dxva2 单向切换，`action=win` 返回「不支持」错误。Windows 后端使用 MagicDNS 名 `monitor-switch-win` 供手机兜底访问，本机桌面端通过 `127.0.0.1:8000` 回落。
3. **不使用任何中心化地址服务**：Cloudflare Worker、KV、自定义域名、`TOKEN`、`agent/address_sync.py` 已全部移除；流量不经过第三方中继（仅 Tailscale 自身协调连接，必要时走 Tailscale DERP 中继，均为 WireGuard 加密）。
4. **UI 不进浏览器**：三端各自渲染界面；Mac 的 `/` 与 `/ui` 仅作为 v1 兼容保留。

---

## 4. 技术选型：为什么是 Tauri v2

| 方案 | 出 dmg | 出 NSIS | 包体 | 调 IOKit 写 DDC | 结论 |
|---|---|---|---|---|---|
| **Tauri v2（Rust + WebView）** | 内置 | 内置 | ~8–15 MB | Rust 直接 FFI，或 sidecar 调 ddcctl | **采用** |
| Electron | 需 electron-builder | 需 electron-builder | ~90–130 MB | 必须写原生 addon | 包太大 |
| Flutter | 需第三方 dmg 打包链 | 可用 msix/NSIS 插件 | ~25 MB | 需 method channel + Swift | 打包链更绕 |
| 纯原生（SwiftUI + WinUI） | 原生 | 需 WiX/Inno | 最小 | 最直接 | 两端 UI 要写两遍 |

* **前端**：React + TypeScript（`apps/desktop/src`），深色 UI，Windows / macOS 共用组件。
* **DDC 执行器**：`server.py` + 定制 `ddcctl`（`-i` 输入源、`-P` 电源，`WIN_SEQUENCE` 不变）打包在 `src-tauri/resources/executor/`；Rust 在 macOS 启动时探测 `127.0.0.1:8000`，未占用才用 `/usr/bin/python3` 拉起，退出 App 时回收子进程。
* **iOS 保持 SwiftUI**：沿用现有工程出未签名 IPA。

---

## 5. Mac 端（MonitorSwitch.app / .dmg）

### 5.1 进程结构

```mermaid
flowchart LR
    subgraph EXE["内置 Python 执行器（随 App 打包）"]
        SRV["本地 HTTP 0.0.0.0:8000<br/>/status · /switch · /power"]
        MD["mDNS :5353（兼容）"]
        BC["UDP 广播 :8001（兼容）"]
        DDC["ddcctl 定制 sidecar"]
        SRV --> DDC
    end
    subgraph APP["MonitorSwitch.app（Tauri 壳）"]
        UI["前端 UI（WebView）"]
        CORE["Rust core<br/>动作状态模型 · 地址解析 · 托盘"]
        UI <--> CORE
    end
    APP -->|"127.0.0.1:8000"| SRV
```

`server.py` 启动时调用 `tailscale status --json`（尝试 PATH 与 `/Applications/Tailscale.app/Contents/MacOS/Tailscale`），读取本机 `TailscaleIPs` 与 `DNSName`，在日志打印可用的 Tailscale 入口；未检测到时提示先登录 Tailscale。

### 5.2 自建 UI 表面

| 表面 | 内容 | 对应组件 |
|---|---|---|
| 主界面 | 当前源名称 + 接口/分辨率、**Source Route** 双卡片、**Sequence Meter**（切 Windows 17 格真实进度）、**Power Pill**、**Status Rail**（`api 2 · host:port · 24 ms`） | `SourceRoute` `SequenceMeter` `PowerPill` `StatusRail` |
| 内联异常 | 在 Sequence 区原地显示「现象 / 原因 / 下一步」，不弹窗、不堆 Toast | `Notice` |
| Tailscale 连接抽屉 | 当前地址、地址来源（本机/缓存/Tailscale 自动发现/手动）、别名输入框（MagicDNS 或 `100.x`）+ 端口、`自动发现`、`保存并重连` | 抽屉 |
| 设置 | 开机自启（托盘勾选）、日志级别 | 托盘 / 表单 |

- 快捷键：`1` 切 Mac、`2` 切 Windows、`P` 电源。
- 托盘常驻，关闭窗口不退出；macOS 用模板托盘图标。

### 5.3 本地 HTTP API（给 Win / iOS）

| 路径 | 说明 |
|---|---|
| `GET /status` | JSON：`busy / action / progress / total / current`（1=Mac，4=Windows）`/ display_on / last_result / last_error / ok` |
| `GET /switch?action=mac\|win` | 触发切换；busy 时返回 `started=false` |
| `GET /power?state=off\|on` | 关屏（VCP `0xD6=4`）/ 开屏（`0xD6=1`，带重试与重握手兜底） |
| `GET /health`（可选扩展） | 轻量存活探测，不带 DDC 回读 |

### 5.4 DDC 能力（实测结论不变）

| 能力 | VCP | 说明 |
|---|---|---|
| 输入源 | `0x60` | 回 Mac 单发 `1`（约 2 s）；切 Windows 必须整组 `WIN_SEQUENCE`（17 个码，约 20–30 s） |
| 电源 | `0xD6` | `1`=开、`4`=待机；待机时 Mac 侧 DDC 仍可读写 |
| 亮度 / 对比度 | `0x10` / `0x12` | 异常偏暗时恢复用 |

约束：动作执行期间**暂停周期回读**，避免 DDC 读干扰写。

---

## 6. Windows 端（MonitorSwitch-Setup.exe / NSIS）

* **优先做客户端，同时内置备用后端**：Mac 可达时只对 Mac 的 `:8000` 发 HTTP；Mac 不可达时回落到本机 `127.0.0.1:8000` 的 Rust 后端。
* **本机后端（`src-tauri/src/win_backend.rs`）**：Tauri 启动时在后台线程绑定 `0.0.0.0:8000`，提供与 Mac 相同的 `/status`、`/switch`、`/power`；状态 JSON 额外带 `backend: "windows"`。端口被占用时不阻塞 App，日志写入 `%APPDATA%\MonitorSwitch\backend.log`。
* **显示器电源**：`/power?state=off|on` 使用 `PostMessage(HWND_BROADCAST, WM_SYSCOMMAND, SC_MONITORPOWER, 2|-1)`。实测 Windows 上 `SetVCPFeature(0xD6=4)` 会关掉显示器但导致显示器从 PnP/dxva2 消失、分辨率掉到 1024×768 且无法软件唤醒，所以 Windows 后端不走 DDC 待机。
* **输入源**：`/switch?action=mac` 枚举物理显示器并通过 dxva2 写 VCP `0x60=1`（优先选当前输入 `0x60=4` 的显示器），成功后 `current=1`；实测切走后 Windows 仍假报显示器在线、分辨率保持 2560×1440，DDC 回读全部报 `-1071241847`，再写 `0x60=4` 也无法切回，所以 `action=win` 不写 DDC，直接以 `last_error` 返回「Windows 备用后端不支持切回 Windows，请使用 Mac 端或显示器 OSD」。
* **回退逻辑**：`resolve` 先探测缓存/手动的 Mac 地址；失败后 Windows 立即尝试 `127.0.0.1:8000`（`addrSource = local-win`，不覆盖缓存的 Mac 地址）。没有缓存地址时先做 Tailscale 自动发现，再回落本机。托盘动作也走同一 `resolve`，因此 Mac 离线时托盘「关闭显示器」同样落到 Windows 后端。Mac 恢复后下一轮解析自动切回。
* 自建 UI 与 macOS 同构：Source Route + Sequence Meter + Power Pill + Status Rail；地址抽屉可手动填地址并触发「自动发现」。
* 托盘菜单：`切到 Mac` / `切到 Windows` / `关闭显示器` / `打开显示器` / `开机自启` / `打开主界面` / `退出`。Mac 离线时托盘「切到 Mac」同样走 Windows 后端单向切换；「切到 Windows」由后端返回不支持。
* 安装包：NSIS，安装到 `%LOCALAPPDATA%\MonitorSwitch`，配置写在 `%APPDATA%\MonitorSwitch\config.json`。

---

## 7. iOS 端（MonitorSwitch.ipa）

* SwiftUI 自建 UI：同一套 Source Route / Sequence Meter / Power Pill / Status Rail 语言，保留 17 格真实进度与触感反馈。
* 地址解析：`UserDefaults` 保存的 Mac 主地址（默认 `monitor-switch`）→ 探测 `/status` → 失败时依次兜底 `monitor-switch`、`monitor-switch-win`（Windows 备用，不覆盖保存的 Mac 主地址）→ 可在地址面板手动输入 MagicDNS 名称 / `100.x` 地址并保存。
* Mac 离线连到 `monitor-switch-win` 时，`addressSource` 显示「Windows 备用」；轮询每 8 秒低频探测一次 Mac 主地址，Mac 开机后自动切回。连在 Windows 备用后端时可关屏/开屏及单向切到 Mac，不能切回 Windows（界面会提示改用 Mac 端或显示器 OSD）。
* 轮询：仅前台每 2.5 s 拉 `/status`（切换中 1.5 s）；进入后台停止，回前台立即刷新一次。
* 分发：GitHub Actions 出未签名 IPA → AltStore / SideStore 免费签名（7 天）；首次打开允许「本地网络」。

---

## 8. Tailscale 通信与地址解析

### 8.1 网络前提

三台设备（Mac 主控制端、Windows 备用控制端、iPhone 客户端）安装 Tailscale 并登录同一个 tailnet，开启 MagicDNS（默认开启）。推荐将 Mac 的设备名设为 **`monitor-switch`**、Windows 的设备名设为 **`monitor-switch-win`**，则客户端可分别用 `http://monitor-switch:8000`、`http://monitor-switch-win:8000` 访问；也可以使用 MagicDNS 全名 `mac.<tailnet>.ts.net` 或 Tailscale IP `100.x.y.z`。

- 传输层：Tailscale 在设备间建立 WireGuard 隧道，应用层使用 HTTP 即可，无需自备 TLS 证书；公网不暴露端口。
- ACL：默认 tailnet 内节点互访；可收紧为仅允许 Windows / iPhone 访问 Mac 的 `tcp:8000`，以及访问 Windows 备用后端的 `tcp:8000`。
- 无中心地址簿：Mac 的 Tailscale 地址在设备生命周期内保持稳定，局域网切换不会导致地址失效。

### 8.2 Desktop（Tauri）地址解析

```mermaid
flowchart TD
    A["bootstrap / 轮询 resolve"] --> B{"macOS 且 127.0.0.1:8000 可达?"}
    B -->|"是"| C["source=local"]
    B -->|"否"| D{"cfg.host 非空且 /status 可达?"}
    D -->|"是"| E["source=保留原来源（Mac）"]
    D -->|"否"| W{"cfg.host 非空 且 Windows 本机 127.0.0.1:8000 可达?"}
    W -->|"是"| WL["source=local-win<br/>不覆盖 cfg.host"]
    W -->|"否"| F{"距上次发现 ≥ 8s?"}
    F -->|"否"| Z["返回离线"]
    F -->|"是"| G["tailscale status --json<br/>候选项 = monitor-switch + 在线 peer<br/>（名字含 monitor/switch > mac/macOS > 其他）"]
    G --> H["逐个 GET http://<候选>:8000/status<br/>单次 900ms"]
    H -->|"命中"| I["写回 cfg：host / source=tailscale"]
    H -->|"全部失败"| W2{"Windows 本机 127.0.0.1:8000 可达?"}
    W2 -->|"是"| WL
    W2 -->|"否"| Z
```

* **Windows 本机后端兜底**：`local-win` 只用于本次解析，不写入 `cfg.host`；Mac 恢复后下一次 `resolve` 自动切回 Mac。只有没有缓存 Mac 地址时才先走 Tailscale 自动发现（优先找 Mac），再回落本机。
* **手动「自动发现」按钮**：先走上面的 Tailscale 探测；全部失败时延迟到同一局域网 UDP `8001` 广播兜底（旧能力）。
* **配置迁移**：旧版 `config.json` 的 `addrSource: "cloud"` 读入时自动降级为 `cache`，`token` 字段被忽略。
* **节流**：离线时 Tailscale 扫描最多 8 秒一次，轮询不会每 2 秒拉起 CLI。

### 8.3 iOS 地址解析

```mermaid
flowchart TD
    A["启动 / 回前台 / 轮询发现离线"] --> B["读取保存的 Mac 主地址（默认 monitor-switch）"]
    B --> C{"GET http://<主机>:<端口>/status"}
    C -->|"成功"| D["Mac 主后端 · Tailscale"]
    C -->|"失败"| E["依次尝试 monitor-switch → monitor-switch-win"]
    E -->|"Windows 命中"| F["Windows 备用后端<br/>addressSource=Windows 备用<br/>每 8 秒探测一次 Mac 主地址"]
    E -->|"全部失败"| G["提示：确认 Tailscale 在线 / Windows 版 MonitorSwitch 正在运行"]
    F -->|"Mac 恢复"| D
```

### 8.4 缓存结构

Windows `%APPDATA%\MonitorSwitch\config.json`：
```json
{ "host": "monitor-switch", "port": 8000, "current": "mac", "addrSource": "tailscale" }
```

iOS `UserDefaults`：`lastHost`（字符串，保存的 Mac 主地址，默认 `monitor-switch`）、`lastPort`（整数）。自动兜底到 `monitor-switch-win` 不写入 `lastHost`。

---

## 9. 端口与协议

| 端口 / 协议 | 方向 | 用途 | 说明 |
|---|---|---|---|
| TCP `8000` / HTTP | Win、iOS ↔ Mac（经 Tailscale）；Win、iOS ↔ Windows 备用后端（`monitor-switch-win` / 本机回环） | `/status`、`/switch`、`/power` | Tailscale 隧道或本机回环加密/隔离；Windows 后端 `/switch?action=mac` 单向切到 Mac，`action=win` 不支持 |
| UDP `41641`（及 NAT 打洞） | Tailscale 节点 ↔ 节点 / DERP | Tailscale 自身连接 | 由 Tailscale 管理，应用无需配置 |
| UDP `5353` / mDNS | 局域网 ↔ Mac | `monitor-switch.local` | 旧别名兼容，可选 |
| UDP `8001` / 广播 | Mac → 局域网 | 旧版脚本 / 自动发现兜底 | 保留为可选 |
| DDC/CI | Mac → 显示器（HDMI1 通道常通）；Windows → 显示器（仅单向切到 Mac） | `0x60` / `0xD6` / `0x10` / `0x12` | Mac 是主控制通道；Windows 仅用 dxva2 写 `0x60=1` 单向切到 Mac |
| `WM_SYSCOMMAND / SC_MONITORPOWER` | Windows → 本机显示栈 | 关屏 / 开屏 | Windows 备用后端使用，不依赖 DDC |

---

## 10. 目录结构

```
monitor-switch/
├── apps/
│   └── desktop/                  # Tauri v2：一套代码出 dmg + NSIS
│       ├── src/                  # 前端 UI（React + TS）
│       ├── src-tauri/
│       │   ├── src/lib.rs        # 命令：bootstrap/refresh/switch/power/discover/set_host/hide/quit
│       │   ├── src/win_backend.rs # Windows 内置 HTTP 后端：SC_MONITORPOWER 关屏/开屏 + dxva2 单向切到 Mac
│       │   ├── resources/executor/  # server.py + ddcctl（Mac sidecar）
│       │   └── tauri.conf.json
│       └── package.json
├── ios/
│   ├── project.yml
│   └── MonitorSwitch/            # SwiftUI：DesignTokens / Components / MonitorClient / ContentView
├── packages/design-tokens/       # tokens.json / tokens.css
├── assets/icons/                 # app-icon.png 母版 + regenerate_icons.py
├── docs/
│   ├── architecture.md
│   ├── design.md
│   ├── flow.md
│   └── troubleshooting.md
├── mac/                          # legacy：Python DDC 执行器、定制 ddcctl、v1 脚本
├── windows/                      # legacy：v1 嗅探脚本
├── .github/workflows/            # desktop.yml · ios.yml
└── README.md
```

---

## 11. 已知限制

* **硬件绑定**：双向输入源切换的 DDC 写入只有 Mac（HDMI1）可靠；Windows 后端仅支持 dxva2 `0x60=1` 单向切到 Mac，`action=win` 必须由 Mac 端或显示器 OSD 完成。换显示器需重新实测输入码与 `WIN_SEQUENCE`。
* **Tailscale 依赖**：三端必须登录且在线；Mac 睡眠/退出 Tailscale 时由 Windows 备用后端接管关屏/开屏与单向切到 Mac，若 Windows 也不可达则客户端只能提示不可达。
* **iOS 地址能力**：无法调用 `tailscale status --json`，依赖约定短名 `monitor-switch` / `monitor-switch-win` 或手动填写 MagicDNS / 100.x。
* **Windows 后端前提**：Windows 版 MonitorSwitch 保持运行并登录 Tailscale，设备名为 `monitor-switch-win`；首次监听 `0.0.0.0:8000` 需在 Windows 防火墙允许，8000 端口被占用时后端启动失败并记录日志。
* **dmg 未签名**：首次需「右键 → 打开」。
* **iOS 7 天**：免费签名限制不变；AltStore/SideStore 续签。
* **单动作互斥**：`busy` 期间拒绝新动作，不排队。

---

## 12. 设计系统（摘要）

完整规范见 [design.md](design.md)，工程侧硬约束：

| 项 | 约束 |
|---|---|
| 主题 | 仅深色。基底 `#07080B`、卡片 `#0D0F14`、悬浮 `#14171F`；正文 `#ECEEF4` / 次要 `#9BA2B5` / 读数 `#626A7E` |
| 强调色 | 全局只有一个：当前源色（Mac `#6E9BFF` / Win `#2FD3A0`） |
| 描边 | 一律 1px `rgba(255,255,255,.07)`；选中额外 12% 源色外发光 |
| 字阶 | 8 级：`display 30/36` `title 22/28` `subtitle 17/24` `body 14/22` `label 13/18` `caption 12/18` `micro 10/12` `mono 11/16` |
| 栅格 | 4pt；卡片内边距 24；圆角 卡片 18 / 控件 12 / 刻度 2 |
| 核心组件 | `SourceRoute`、`SequenceMeter`、`PowerPill`、`StatusRail`、`Notice` |
| 动效 | 令牌 `90/140/200/280/420ms` + `ease-standard(.2,0,0,1)`；只动 transform/opacity |
| 禁止 | emoji、渐变文字、彩色阴影、Toast 堆叠、假进度、骨架屏闪烁 |
| 令牌真源 | `packages/design-tokens/tokens.json`，代码里禁止硬编码颜色 |