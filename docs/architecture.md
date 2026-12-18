# 系统架构 v2（三端独立产物）

> 目标态架构文档。v2 落地现状：桌面端 Tauri v2 工程与 iOS SwiftUI 重写已完成；**Mac 侧 DDC 执行器（`server.py` + 定制 `ddcctl`）作为资源打进 `.app`，由 Rust 在 macOS 启动时拉起为 sidecar，退出时回收**；App 注册登录项开机自启；常驻地址守护由 `agent/address_sync.py` 承担。
> 视觉与交互规范见 [design.md](design.md)：颜色/字阶/间距令牌、**文字系统（8 级字阶、数字与单位格式、混排规则）**、Source Route / Sequence Meter 等组件规格、状态矩阵、**动效系统（时长曲线令牌 + 逐交互规格 + 编排）**、交付资产与验收清单。
> 硬件环境不变：MacBook Pro 走 HDMI1（唯一能写 DDC 的口）、Windows 台式机走 DP、HKC S2716Q、iPhone 13（iOS 18.7.7），同一局域网。



***

## 1. 四条设计目标



| # | 目标             | 具体含义                                                                        |
| - | -------------- | --------------------------------------------------------------------------- |
| 1 | **三端各自独立成包**   | Mac 出 `.dmg`，Windows 出 `NSIS .exe`，iOS 出 `.ipa`。装完即用，不依赖另一台机器上的网页           |
| 2 | **UI 全部自建**    | 每端都有自己的本地界面（不再 "打开浏览器访问 Mac 的网页"）。Mac / Windows 用跨端框架一套代码出两个包，iOS 用 SwiftUI |
| 3 | **地址同步只做必要动作** | Mac **不轮询上报**：启动时向云端拉一次 → 与本机地址比对 → 一致就什么都不做；之后只在**本地 IP 真的变化**时才推送一次       |
| 4 | **客户端缓存优先**    | Windows /iOS 先读本地落盘缓存直连；连不上才向云端拉最新地址，拿到后**更新缓存并落盘**                         |



***

## 2. 产物与构建矩阵



| 端       | 产物                          | 格式                                                      | 技术栈                                | 构建命令                                                                | 目标机器                               |
| ------- | --------------------------- | ------------------------------------------------------- | ---------------------------------- | ------------------------------------------------------------------- | ---------------------------------- |
| Mac     | **MonitorSwitch.dmg**       | `.dmg`（内含 `.app`，ad-hoc 或 Developer ID 签名 + 可选公证）       | Tauri v2（Rust 核心 + 自建前端 UI）        | Actions `desktop.yml`：`npm ci` → `npm run build` → `tauri build --target universal-apple-darwin` | macOS 12+，Intel / Apple Silicon 通用 |
| Windows | **MonitorSwitch-Setup.exe** | NSIS 安装包（`.exe`，可选 `--bundle nsis` 出 `.msi`）            | 同一套 Tauri 工程（`#[cfg(windows)]` 分支） | Actions `desktop.yml`：`npm ci` → `npm run build` → `tauri build --bundles nsis`                  | Windows 10 / 11 x64                |
| iOS     | **MonitorSwitch.ipa**       | 未签名 `.ipa` → 免费 Apple ID 自签安装（AltStore / SideStore，7 天） | SwiftUI（沿用现有工程）                    | GitHub Actions `macos-15` 或本地 Xcode                                 | iPhone，iOS 16+                     |

**关键点：Mac 和 Windows 是同一份 Tauri 工程的两个 target**，共享：地址解析、HTTP 客户端、状态模型、UI 组件；只有「DDC 控制」是 macOS 专属（`#[cfg(target_os = "macos")]`）。



`mermaid
flowchart LR
    SRC["apps/desktop<br/>Tauri v2 工程<br/>Rust 核心 + 前端 UI"]
    SRC -->|"tauri build<br/>--target macos"| DMG["MonitorSwitch.dmg<br/>含 DDC 控制 + 本地服务"]
    SRC -->|"tauri build<br/>--bundles nsis"| NSIS["MonitorSwitch-Setup.exe<br/>纯客户端"]
    IOS["apps/ios<br/>SwiftUI 工程"] -->|"xcodebuild / Actions"| IPA["MonitorSwitch.ipa"]
`



***

## 3. 总体架构



`mermaid
flowchart TB
    subgraph CF["Cloudflare · 只做地址簿"]
        WK["Worker switch.tiaogou.shop<br/>GET /api/address<br/>POST /register<br/>KV: address"]
    end

    subgraph MAC["Mac · 控制端（唯一能写 DDC）"]
        subgraph EXE["内置 Python 执行器（随 App 打包，Rust 拉起）"]
            MAPI["本地 HTTP :8000<br/>/status · /switch · /power"]
            MMDNS["mDNS 应答 :5353（可选）"]
            MUSN["UDP 广播 :8001（可选）"]
            MDDC["ddcctl 定制 sidecar<br/>输入源 / 电源 VCP"]
            MAPI --> MDDC
        end
        subgraph APP["MonitorSwitch.app（Tauri 壳 · 客户端）"]
            MUI["自建 UI<br/>切换 / 电源 / 状态 / 设置"]
            MCORE["Rust core<br/>状态模型 · 地址解析 · 托盘"]
            MUI <--> MCORE
        end
        MCORE -->|"127.0.0.1:8000"| MAPI
    end

    subgraph WIN["Windows · MonitorSwitch.exe（客户端）"]
        WUI["自建 UI + 托盘"]
        WRES["地址解析<br/>缓存 → 云端兜底"]
        WCACHE[("cache.json<br/>%APPDATA%")]
        WUI <--> WRES
        WRES <--> WCACHE
    end

    subgraph IOS["iPhone · MonitorSwitch（客户端）"]
        IUI["SwiftUI 自建 UI"]
        IRES["地址解析<br/>UserDefaults → 云端兜底"]
        IUI <--> IRES
    end

    MON["HKC S2716Q<br/>HDMI1=Mac(1) · DP=Windows(4)"]

    WRES -->|"GET /status · /switch · /power"| MAPI
    IRES -->|"GET /status · /switch · /power"| MAPI
    AGENT["agent/address_sync.py<br/>启动比对一次 · 仅本地 IP 变更才推送"] --> WK
    WRES -.->|"缓存失效时才拉"| WK
    IRES -.->|"缓存失效时才拉"| WK
    MDDC -->|"DDC/CI"| MON
    MAC -->|"HDMI1 画面"| MON
    WIN -->|"DP 画面"| MON
`

**边界原则**



1. **Mac 是唯一控制端**：DDC 写入通道只在 HDMI1 侧有效（v1 实测结论不变），Windows 侧写 `0x60` 一律失败。

2. **Mac 本地 HTTP API 保留**：Windows /iOS 要触发动作，必须有入口。API 只在局域网可达，不做公网暴露。

3. **Worker 只做地址簿**：不转发任何切换 / 电源流量，也不下发 UI。

4. **UI 不进浏览器**：三端各自渲染自己的界面，Mac 的网页 UI 在 v2 下线。



***

## 4. 技术选型：为什么是 Tauri v2



| 方案                           | 出 dmg              | 出 NSIS               | 包体          | 调 IOKit 写 DDC                  | 结论                      |
| ---------------------------- | ------------------ | -------------------- | ----------- | ------------------------------ | ----------------------- |
| **Tauri v2（Rust + WebView）** | 内置                 | 内置（`--bundles nsis`） | \~8–15 MB   | Rust 直接 FFI，或 sidecar 调 ddcctl | **采用**                  |
| Electron                     | 需 electron-builder | 需 electron-builder   | \~90–130 MB | 必须写原生 addon                    | 包太大，DDC 仍要原生桥           |
| Flutter                      | 需第三方 dmg 打包链       | 可用 msix/NSIS 插件      | \~25 MB     | 需 method channel + Swift       | 打包链更绕                   |
| 纯原生（SwiftUI + WinUI）         | 原生                 | 需 WiX/Inno           | 最小          | 最直接                            | 两端 UI 要写两遍，违背 "跨端框架" 要求 |



* **前端**：React + TypeScript（`apps/desktop/src`），深色 UI 与现有网页风格保持一致；Windows /macOS 共用组件，按平台微调（窗口尺寸、托盘）。

* **DDC 实现（v2 落地口径）**：执行器 `server.py` + 定制 `ddcctl`（`-i` 输入源、`-P` 电源，`WIN_SEQUENCE` 序列不变）作为 `src-tauri/resources/executor/` 资源打包进 `.app`；Rust 在 macOS 启动时探测 `127.0.0.1:8000`，未占用才用 `/usr/bin/python3` 拉起，退出 App 时回收子进程。其余两端（Windows / iOS）只经 `127.0.0.1:8000` 发 HTTP，不直接调 DDC。后续可把执行器迁进 Rust 直连 IOKit，去掉 Python 依赖。

* **iOS 保持 SwiftUI**：`apps/ios` 现有工程已能出 IPA 并装到 iPhone 13，不动技术栈，只改地址解析逻辑。



***

## 5. Mac 端（MonitorSwitch.app/.dmg）

### 5.1 进程结构



`mermaid
flowchart LR
    subgraph EXE["内置 Python 执行器（随 App 打包）"]
        SRV["本地 HTTP :8000<br/>/status · /switch · /power"]
        MD["mDNS :5353（可选）"]
        BC["UDP 广播 :8001（可选）"]
        DDC["ddcctl 定制 sidecar"]
        SRV --> DDC
    end
    subgraph APP["MonitorSwitch.app（Tauri 壳 · 客户端）"]
        UI["前端 UI（WebView）"]
        IPC["Tauri IPC"]
        CORE["Rust core"]
        SM["动作状态模型<br/>busy / action / progress / total"]
        RES["地址解析<br/>本地 → 缓存 → 云端兜底"]
        UI <--> IPC <--> CORE
        CORE --> SM
        CORE --> RES
    end
    AGENT["agent/address_sync.py<br/>启动比对 · 仅 IP 变更才推送"]
    APP -->|"127.0.0.1:8000"| SRV
`

### 5.2 自建 UI（表面清单）

视觉与组件规格见 [design.md](design.md) §7–§9，此处只列表面与职责。

| 表面 | 内容 | 对应组件 |
|---|---|---|
| 主界面 | 当前源名称 + 接口/分辨率、**Source Route** 双卡片（点卡片即切换）、**Sequence Meter**（切 Windows 时 17 格真实进度）、**Power Pill**（开/待机）、**Status Rail**（`api 2 · ip:port · 24 ms`） | `SourceRoute` `SequenceMeter` `PowerPill` `StatusRail` |
| 内联异常 | 在 Sequence 区原地显示「现象 / 原因 / 下一步」，不弹窗、不堆 Toast | `Notice` |
| 地址抽屉 | 本机 IP、云端记录（IP + 相对时间）、同步徽标（已同步 / 待推送 / 推送失败）、`立即同步`、`monitor-switch.local 可用` | 抽屉 |
| 设置 | 开机自启、mDNS 开关、UDP 广播开关、云端地址与 TOKEN、日志级别 | 表单 |

- 快捷键：`⌘1` 切 Mac、`⌘2` 切 Windows、`⌘P` 电源、`⌘R` 重连。
- 菜单栏常驻托盘项（内嵌 32px 图标，随三端同一母版派生），关闭窗口不退出。
- 切换中锁定全部控件，窗口高度固定，任何状态都不产生布局跳动。

### 5.3 本地 HTTP API（给 Win /iOS）

保持 v1 的路径与语义，新增版本字段，便于客户端判断兼容性。



| 路径                            | 说明                                                                                                                      |
| ----------------------------- | ----------------------------------------------------------------------------------------------------------------------- |
| `GET /status`                 | `api:2`、`version`、`busy`、`action`、`progress`、`total`、`current`（1=Mac，4=Windows）、`display_on`、`last_result`、`last_error` |
| `GET /switch?action=mac\|win` | 触发切换；busy 时返回 `started=false`                                                                                           |
| `GET /power?state=off\|on`    | 关屏（VCP `0xD6=4`）/ 开屏（`0xD6=1`，带重试与重握手兜底）                                                                                |
| `GET /health`                 | 轻量存活探测（比 `/status` 更快，不含 DDC 回读），客户端缓存探测优先用它                                                                            |

### 5.4 DDC 能力（沿用 v1 实测结论）



| 能力       | VCP             | 说明                                                                 |
| -------- | --------------- | ------------------------------------------------------------------ |
| 输入源      | `0x60`          | 回 Mac 单发 `1`（约 2 s）；切 Windows 必须整组 `WIN_SEQUENCE`（17 个码，约 20–30 s） |
| 电源       | `0xD6`          | `1`= 开、`4`= 待机；待机时 Mac 侧 DDC 仍可读写                                  |
| 亮度 / 对比度 | `0x10` / `0x12` | 异常偏暗时恢复用                                                           |

约束：动作执行期间**暂停周期回读**，避免 DDC 读干扰写（v1 的偶发失败根因）。



***

## 6. Windows 端（MonitorSwitch-Setup.exe/ NSIS）



* 纯客户端：**不碰 DDC**，只对 Mac 的 `:8000` 发 HTTP。

- 自建 UI：与 macOS 同构的 **Source Route** 主界面 + Sequence Meter + Power Pill + Status Rail（规格见 design.md §7–§8），设置页含手动填地址、清缓存、开机自启、日志。
- 常驻托盘，托盘菜单：`切到 Mac` / `切到 Windows` / `关闭显示器` / `打开显示器` / `开机自启`（勾选态切换，macOS 写 LaunchAgent、Windows 写注册表 Run）/ `打开主界面` / `退出`。

* 地址解析链（详见 §8.2）：**落盘缓存 → 直连探测 → 失败才拉云端 → 回写缓存**；可选最后用 UDP 广播 / 网段扫描兜底。

* 安装包：NSIS，安装到 `%LOCALAPPDATA%\MonitorSwitch`，创建开始菜单与可选开机自启，卸载不留配置（`cache.json` 在 `%APPDATA%\MonitorSwitch`，卸载时询问是否保留）。



***

## 7. iOS 端（MonitorSwitch.ipa）



- SwiftUI 自建 UI：与桌面端同一套 **Source Route / Sequence Meter / Power Pill / Status Rail** 语言（design.md §7.3、§8），保留 17 格真实进度与触感反馈。

* 地址解析：`UserDefaults` 缓存优先 → 探测 `/health` → 失败拉云端 `/api/address` → 覆盖缓存并落盘。

* 轮询：仅在 App 前台时每 2 s 拉 `/health`（或 `/status`）；进入后台停止，回前台立即刷新一次（省电、避免无意义请求）。

* 分发：GitHub Actions 出未签名 IPA → AltStore / SideStore 免费签名（7 天），首次打开需允许「本地网络」。



***

## 8. 地址同步协议 v2

### 8.1 Mac：拉一次 + 变更才推送

**不做的事**：不再每 30 秒 POST 上报；不做周期性 GET。



`mermaid
stateDiagram-v2
    [*] --> 启动
    启动 --> 读本地记录: 读 synced.json<br/>{lastIp, lastPushTs}
    读本地记录 --> 拉云端: GET /api/address（仅此一次）
    拉云端 --> 已同步: cloud.ip == 本机当前 IP<br/>（什么都不做）
    拉云端 --> 待推送: 不一致 / 云端无记录 / 请求失败
    待推送 --> 已同步: POST /register 成功<br/>写回 synced.json
    待推送 --> 待推送: 失败 → 指数退避重试<br/>（1s/2s/4s…上限 60s）
    已同步 --> 监听: 进入监听态（不轮询）
    监听 --> 待推送: 检测到本机 IP 变化<br/>（与 lastPushIp 不同）
    监听 --> 监听: IP 未变（永不发请求）
`

**实现要点**



* **网络监听**：macOS 用 `NWPathMonitor` 监听路径变化 + 低频（5 s）比对 `en0/en1` 的 IPv4，二选一触发判定；只用事件驱动，不做云端轮询。

* **幂等**：`POST /register` 是覆盖写 KV，重复推送无副作用，因此网络抖动时可直接重发而不必先 GET。

* **判定依据**：本地 `synced.json` 记录 `lastPushIp`；只有「当前 IP ≠ lastPushIp」才推送。IP 变回旧值也算变化（会推一次，代价可忽略）。

* **失败不阻塞**：推送失败只影响「手机能否拿到新地址」，本机 UI 一切照常；失败时 UI 显示「待推送」并可手动重试。

* **启动即比对的价值**：Mac 关机期间云端可能被别的记录覆盖或过期，启动时 GET 一次能立刻纠正，而不是盲目推送。

### 8.2 Windows /iOS：缓存优先，云端兜底



`mermaid
flowchart TD
    A["启动 / 回前台"] --> B["读落盘缓存<br/>Windows: cache.json · iOS: UserDefaults"]
    B --> C{"有缓存?"}
    C -->|"否"| G["GET 云端 /api/address"]
    C -->|"是"| D["GET http://<cache.ip>:8000/health<br/>超时 1.5s"]
    D -->|"200"| E["使用缓存地址<br/>（不访问云端）"]
    D -->|"超时 / 拒绝"| G
    G -->|"200"| H["拿到最新 ip/port<br/>写入缓存并落盘"]
    G -->|"失败"| I["（可选）UDP 8001 广播 / 网段扫描兜底"]
    H --> J["再探测 /health"]
    J -->|"200"| E
    J -->|"失败"| K["提示：Mac 服务未启动或不在同一 Wi-Fi"]
    I -->|"命中"| H
    I -->|"未命中"| K
`

**缓存结构（两端一致）**



`
{
  "ip": "192.168.0.199",
  "port": 8000,
  "savedAt": 1766000000,
  "source": "cloud"
}
`



* 缓存**只在探测失败后**才被替换，避免把一次网络抖动写成错误地址长期留存。

* 云端返回的 `ts` 超过 5 分钟视为「Mac 可能已离线」，UI 给出黄色提示但仍尝试直连。

* 缓存落盘位置：Windows `%APPDATA%\MonitorSwitch\cache.json`；iOS `UserDefaults`（`lastIp` / `lastPort` / `lastSavedAt`）。

### 8.3 一条完整时序（Windows 开机后第一次切换）



`mermaid
sequenceDiagram
    participant W as Windows App
    participant C as cache.json
    participant K as Worker (KV)
    participant M as Mac :8000
    participant D as ddcctl / 显示器

    W->>C: 读缓存 ip=192.168.0.199
    W->>M: GET /health (1.5s)
    M-->>W: 200 ok
    Note over W: 命中缓存，未访问云端
    W->>M: GET /switch?action=win
    M-->>W: started=true
    M->>D: 依次发 WIN_SEQUENCE 17 码
    loop 每 1s
        W->>M: GET /status
        M-->>W: progress/total
    end
    M-->>W: busy=false, current=4
    Note over M: Mac 侧 IP 未变，全程不向云端发任何请求
`



***

## 9. Cloudflare Worker（语义更新）



| 路由                                            | 方法   | 语义变化                                                   |
| --------------------------------------------- | ---- | ------------------------------------------------------ |
| `GET /api/address`                            | GET  | 主入口。返回 `{ip, port, updated_at, age_ms, stale}`；客户端**仅缓存失效时**调用 |
| `POST /register`                              | POST | 语义收紧为「**变更通知**」：Mac 只在 IP 变化时调用，幂等覆盖写 KV               |
| `GET /healthz`                                | GET  | 新增：Worker 自身存活探测，便于诊断                                  |
| `/`、`/go`、`/icon.png`、`/manifest.webmanifest` | —    | **v2 下线**（不再提供网页入口页，UI 已内置到客户端）                        |



* KV 键仍是 `address`，值 `{ip, ips, port, host, ts}`。

* `POST /register` 校验 `Authorization: Bearer <TOKEN>`；`GET /api/address` 公开只读（只暴露局域网 IP，无控制能力）。

* 可加 `ETag`/`If-None-Match` 减少 Mac 启动时的响应体（可选，不是必需）。



***

## 10. 端口与协议



| 端口 / 协议           | 方向                       | 用途                                     | v2 变化                      |
| ----------------- | ------------------------ | -------------------------------------- | -------------------------- |
| TCP `8000` / HTTP | Win、iOS ↔ Mac            | `/health`、`/status`、`/switch`、`/power` | 保留，新增 `/health`，新增 `api:2` |
| UDP `5353` / mDNS | 局域网 ↔ Mac                | `monitor-switch.local`                 | 保留为可选                      |
| UDP `8001` / 广播   | Mac → 局域网                | 兜底发现                                   | 保留为可选（仅缓存 + 云端都失败时用）       |
| TCP `443` / HTTPS | Mac、Win、iOS ↔ Cloudflare | 地址簿                                    | 调用频率大幅下降                   |
| DDC/CI            | Mac → 显示器                | `0x60` / `0xD6` / `0x10` / `0x12`      | 不变                         |



***

## 11. 目标目录结构（monorepo）



`
monitor-switch/
├── apps/
│   └── desktop/                  # Tauri v2：一套代码出 dmg + NSIS
│       ├── src/                  # 前端 UI（React + TS，自建界面）
│       ├── src-tauri/
│       │   ├── src/
│       │   │   ├── main.rs
│       │   │   └── lib.rs        # 命令：bootstrap/refresh/switch/power/sync/discover/set_host/hide/quit
│       │   ├── icons/
│       │   └── tauri.conf.json
│       └── package.json
├── ios/
│   ├── project.yml               # XcodeGen 工程
│   └── MonitorSwitch/            # SwiftUI，出 ipa
│       ├── DesignTokens.swift
│       ├── Components.swift
│       ├── MonitorClient.swift
│       └── ContentView.swift
├── agent/
│   └── address_sync.py            # Mac 地址守护：启动比对一次 + 仅 IP 变更才推送
├── worker/                       # Cloudflare Worker（仅地址簿：/api/address · /register · /healthz）
├── packages/
│   └── design-tokens/            # tokens.json / tokens.css（颜色/字阶/动效真源）
├── assets/icons/                  # app-icon.png 母版 + regenerate_icons.py（一次派生三端 icns/ico/iPhone 图标）
├── docs/
│   ├── architecture.md            # 本文件（v2）
│   ├── design.md                  # 设计规范（Instrument）
│   ├── flow.md                   # 流程图与时序图（v2）
│   └── troubleshooting.md
├── .github/workflows/
│   ├── desktop.yml               # 矩阵：macOS universal dmg + Windows NSIS exe
│   └── ios.yml                   # 出未签名 ipa
└── README.md
`

v1 的 `mac/`、`windows/`、`ios/` 目录在迁移期保留（`mac/` 作为 ddcctl 与踩坑记录来源），完成后归档到 `legacy/`。



***

## 12. 迁移计划（v1 → v2）



| 阶段 | 内容                                                                           | 产出                        | 风险             |
| -- | ---------------------------------------------------------------------------- | ------------------------- | -------------- |
| P1 | Tauri 工程骨架 + 共享 UI 组件 + 地址解析（缓存 / 云端）                                        | 两端可跑的空壳（无 DDC）            | 低              |
| P2 | macOS：ddcctl sidecar 接入、动作状态机、本地 HTTP `/health` `/status` `/switch` `/power` | Mac 端功能对齐 v1              | 中（DDC 时序需实测复现） |
| P3 | Mac 地址同步器（启动拉一次 + 变更推送）+ `synced.json`                                       | 不再 30 s 轮询                | 低              |
| P4 | Windows：客户端 UI + 托盘 + NSIS 打包                                                | `MonitorSwitch-Setup.exe` | 低              |
| P5 | macOS 打包 dmg（通用二进制）+ 签名 / 公证策略                                               | `MonitorSwitch.dmg`       | 中（未签名需右键打开）    |
| P6 | iOS：改地址解析为「缓存优先 + 云端兜底」，去后台轮询                                                | 新 IPA                     | 低              |
| P7 | Worker 收尾：下线入口页，保留 `/api/address` `/register` `/healthz`                     | Worker v2                 | 低              |
| P8 | 文档与 CI 收口，v1 目录归档                                                            | 三端产物 + 文档                 | 低              |

**v1 → v2 差异对照**



| 维度         | v1（当前代码）                              | v2（本文档）                                     |
| ---------- | ------------------------------------- | ------------------------------------------- |
| 分发         | 源码 + `.command` / `.cmd` 脚本，依赖 Python | dmg / NSIS exe /ipa，装完即用                    |
| Mac UI     | 浏览器访问 `:8000` 网页                      | App 内自建 UI                                  |
| Windows UI | 双击脚本开浏览器                              | App 内自建 UI + 托盘                             |
| 地址上报       | 每 30 s POST `/register`               | 启动 GET 一次 + IP 变化才 POST                     |
| 客户端取址      | Windows：UDP 嗅探 / 网段扫描；iOS：每 30 s 拉云端  | 缓存优先 → 探测 → 失败才拉云端 → 落盘                     |
| 云端能力       | 地址簿 + 手机入口页（HTML）                     | 仅地址簿（HTML 入口页下线）                            |
| 兼容性        | —                                     | `/status` 增加 `api:2`、`version`；新增 `/health` |



***

## 13. 已知限制



* **硬件绑定**：DDC 只有 Mac（HDMI1）可靠；换显示器需重新实测输入码与 `WIN_SEQUENCE`。

* **dmg 未签名**：无付费开发者账号时，用户首次需「右键 → 打开」绕过 Gatekeeper；若日后购买 Developer ID 可加公证。

* **iOS 7 天**：免费签名限制不变，续签需 Mac 上 AltServer 在线且同一 Wi-Fi。

* **缓存优先的代价**：Mac 换 IP 且客户端缓存过期时，第一次动作会多花一次云端拉取（约 200–600 ms）。

* **云端仅地址簿**：Mac 离线时，客户端只能靠缓存 / 广播，公网无法唤醒。

* **单动作互斥**：`busy` 期间拒绝新动作，不排队。
---

## 14. 设计系统（摘要）

完整规范见 [design.md](design.md)。这里是工程侧必须遵守的硬约束：

| 项 | 约束 |
|---|---|
| 主题 | 仅深色。基底 `#07080B`、卡片 `#0D0F14`、悬浮 `#14171F`；正文 `#ECEEF4` / 次要 `#9BA2B5` / 读数 `#626A7E` |
| 强调色 | 全局只有一个：当前源色（Mac `#6E9BFF` / Win `#2FD3A0`），随 `current` 切换，禁止第二处彩色装饰 |
| 描边 | 一律 1px `rgba(255,255,255,.07)`；选中额外 12% 源色外发光（`0 0 24px`） |
| 字阶 | 8 级：`display 30/36` `title 22/28` `subtitle 17/24` `body 14/22` `label 13/18` `caption 12/18` `micro 10/12` `mono 11/16`；一屏最多 4 种字号；中文不加字距；数字 tabular |
| 栅格 | 4pt；卡片内边距 24；圆角 卡片 18 / 控件 12 / 刻度 2 |
| 核心组件 | `SourceRoute`（双卡片 + 连接线，替代四个大按钮）、`SequenceMeter`（17 格，映射真实 DDC 步）、`PowerPill`、`StatusRail`、`Notice` |
| 动效 | 令牌：`90/140/200/280/420ms` + `ease-standard(.2,0,0,1)`；只动 transform/opacity；同时最多 1 个循环（1.6s 呼吸）；Reduce Motion 全部降级为 160ms 交叉淡入 |
| 禁止 | emoji、渐变文字、彩色阴影、Toast 堆叠、假进度、骨架屏闪烁 |
| 令牌真源 | `packages/design-tokens/tokens.json`，两端由它生成 CSS / Swift，代码里禁止硬编码颜色 |
| 验收 | 按 design.md §15 的 15 条逐项过，不过不进构建 |