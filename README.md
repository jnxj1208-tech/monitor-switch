# monitor-switch · 双机共用显示器的输入源软切换（Tailscale 通信）

两台电脑共用一台显示器，不用按显示器上的物理按钮，在 **Mac / Windows / iPhone 三端独立 App** 里点一下就能切换输入源，还能远程关闭 / 打开显示器。

> **v3 状态**：三端统一走 **Tailscale tailnet（WireGuard 加密隧道）** 直连 Mac 的 `:8000`，不再依赖 Cloudflare Worker、自定义域名或上报 Token。三端独立安装包由 GitHub Actions 构建 —— macOS `.dmg`（universal）、Windows NSIS `.exe`、iOS 未签名 `.ipa`；Mac / Windows 用同一套 Tauri v2 工程（React + TS 自建 UI），iOS 用 SwiftUI 自建 UI。
> 架构见 [docs/architecture.md](docs/architecture.md)，视觉与交互规范见 [docs/design.md](docs/design.md)，切换流程与时序见 [docs/flow.md](docs/flow.md)。

实测环境：**HKC S2716Q**（HDMI1 ← MacBook Pro，DP ← Windows 台式机），macOS + Windows 11 + iPhone 13（iOS 18.7.7）。

## 产物与安装

| 端 | 产物 | 安装方式 |
|---|---|---|
| macOS | `MonitorSwitch_2.0.0_universal.dmg` | 挂载后拖入「应用程序」；未签名首次需右键 → 打开 |
| Windows | `MonitorSwitch_2.0.0_x64-setup.exe` | NSIS 安装包，装到 `%LOCALAPPDATA%\MonitorSwitch` |
| iOS | `MonitorSwitch-unsigned.ipa` | AltStore / SideStore 免费 Apple ID 自签（7 天续签），首次打开允许「本地网络」 |

构建流水线：`.github/workflows/desktop.yml`（macOS dmg + Windows NSIS 矩阵）、`.github/workflows/ios.yml`（iOS ipa）。

## 为什么控制服务放在 Mac 上

这台显示器的 DDC/CI 输入切换有个很怪的特性（实测结论）：

- **只有从 Mac（HDMI 口）发 DDC 命令才稳定可靠**；Windows 侧写入大多数情况下回读报 `os error -1071241847`，但 dxva2 写 `0x60=1` 可单向把画面切到 Mac（切回 Windows 仍必须靠 Mac 端）。
- 切回 Mac：单发输入码 `1` 即可，约 2 秒。
- 切到 Windows：**必须快速连续发送一整组输入码**（17 个码），单发会被显示器自动弹回 Mac，全程约 20–30 秒。
- 切换期间**不能有并发的 DDC 读轮询**，否则会互相干扰导致偶发失败。

v2 落地口径：**Mac 是主控制端**：DDC 执行器（`server.py` + 定制 `ddcctl`）随 macOS `.app` 打包，由 App 在启动时拉起为本地 sidecar，退出时回收；App 注册登录项开机自启。Windows / iOS 客户端经 Tailscale 优先直连 Mac `:8000` 发 HTTP。

**Windows 备用后端（v3.1）**：Windows 版 App 内置了一个 Rust 写的本机 HTTP 服务（同样监听 `0.0.0.0:8000`，API 与 Mac 端一致）。当 Mac 未开机、Tailscale 中的 `monitor-switch` 不可达时：

- iPhone 自动尝试备用 MagicDNS 名 **`monitor-switch-win`**，连上后仍可点「关闭显示器 / 打开显示器」，并可单向切到 Mac；
- Windows 桌面端在缓存的 Mac 地址不可达时自动回落到 `127.0.0.1:8000` 本机后端；Mac 恢复后自动切回 Mac；
- Windows 后端关屏/开屏使用系统级 `SC_MONITORPOWER`（不依赖 DDC `0xD6`，不会改变分辨率或让显示器从 Windows 枚举中消失）；**输入源只支持单向切到 Mac**：`action=mac` 通过 dxva2 写 VCP `0x60=1`（DP → HDMI1）；切到 Mac 后 Windows 侧 DDC 全部报 `-1071241847`、再写 `0x60=4` 也无法切回 DP，所以 `action=win` 返回不支持，切回 Windows 必须使用 Mac 端（17 码序列）或显示器 OSD。

## Tailscale 通信方案

三台设备登录同一个 Tailscale tailnet 后，彼此拥有稳定的 `100.64.0.0/10` 地址和 MagicDNS 名称，不再需要云端地址簿：

1. Mac、Windows、iPhone 都安装 Tailscale 并登录同一账号（同一 tailnet），开启 MagicDNS（默认开启）。
2. 推荐把 Mac 在 Tailscale 中的设备名改成 **`monitor-switch`**（管理后台改 Machine name，或 `tailscale set --hostname=monitor-switch`）。把 Windows 的设备名改成 **`monitor-switch-win`**（管理后台改 Machine name，或 `tailscale set --hostname=monitor-switch-win`）。这样三端用 `monitor-switch:8000` / `monitor-switch-win:8000` 就能零配置直连与自动兜底。
3. 启动 Mac 上的切换服务，终端日志会打印可用的 Tailscale 入口，例如：
   - `http://monitor-switch.<tailnet>.ts.net:8000/`
   - `http://100.x.y.z:8000/`
4. Windows 端启动后先探测「缓存 / 手动的 Mac 地址」；不可达时立即回落到本机 `127.0.0.1:8000` 的 Windows 备用后端（不覆盖缓存的 Mac 地址），没有缓存地址时先做 `tailscale status --json` 自动发现再回落本机。也可在地址抽屉手动填写 MagicDNS 名称或 `100.x` 地址；iOS 默认尝试 `monitor-switch`，不可达时兜底 `monitor-switch-win`，地址抽屉里可改成 `mac.<tailnet>.ts.net` 或 `100.x` 地址。

```mermaid
flowchart TB
    subgraph TS["Tailscale tailnet · WireGuard 加密"]
        EXE["Mac 内置 Python 执行器<br/>monitor-switch:8000<br/>/status · /switch · /power"]
        WINB["Windows App 内置 Rust 后端<br/>monitor-switch-win:8000<br/>Mac 离线时接管关屏/开屏 + 单向切到 Mac"]
        WIN["Windows App（优先连 Mac）"]
        IOS["iPhone App（Mac 优先，Windows 备用）"]
        WIN -->|"HTTP :8000 · Tailscale IP / MagicDNS"| EXE
        WIN -.->|"Mac 不可达 → 127.0.0.1:8000"| WINB
        IOS -->|"HTTP :8000 · Tailscale IP / MagicDNS"| EXE
        IOS -.->|"monitor-switch 不可达 → monitor-switch-win"| WINB
    end
```

- **不再有 Cloudflare Worker / KV / 自定义域名 / `TOKEN` / `agent/address_sync.py`**，仓库里相关代码与配置已删除。
- 切换和电源流量只走 tailnet 内部，由 Tailscale 的 WireGuard 隧道加密；公网不暴露任何端口。
- 默认 tailnet ACL 允许节点互访；如需收紧，可在 Tailscale ACL 中只放行客户端到 Mac 的 `tcp:8000`。

```mermaid
flowchart LR
    A["Windows / iOS 启动"] --> B["读缓存地址或约定 MagicDNS 名 monitor-switch"]
    B --> C{"GET http://<host>:8000/status"}
    C -->|"成功"| D["直连可用 · 已连接"]
    C -->|"失败"| E["桌面端：tailscale status --json 列出在线节点<br/>逐个探测 :8000/status"]
    E -->|"命中"| F["写回缓存并连接"]
    E -->|"未命中"| G["提示检查 Tailscale 与 Mac 服务<br/>可手动填 MagicDNS / 100.x 地址"]
```

### 地址解析规则

- **Mac**：只有本机回环 `127.0.0.1:8000`；server 监听 `0.0.0.0:8000` 接受 tailnet 与局域网访问，启动时探测 Tailscale 状态并打印 MagicDNS / 100.x 入口。
- **Windows（Tauri）**：缓存/手动指定的 Mac 地址 → 不可达时立即尝试 `127.0.0.1:8000`（Windows 本机后端，不覆盖缓存的 Mac 地址）→ 未曾配置 Mac 地址时先做 `tailscale status --json` 自动发现 → 仍不可达再用 Windows 本机后端兜底。Mac 恢复后自动切回 Mac。
- **iOS**：`UserDefaults` 缓存 /**用户保存的 Mac 主地址** → `monitor-switch` → `monitor-switch-win`（Windows 备用，不覆盖保存的 Mac 地址）；当前连在 Windows 备用后端时每 8 秒低频探测 Mac，Mac 开机后自动切回；也可手动填写的 MagicDNS 名称 / `100.x` 地址。
- 三端都不再请求任何云端地址接口。

## 本地 API（Mac 执行器 / Windows 备用后端，给三端客户端）

| 路径 | 说明 |
|---|---|
| `GET /status` | JSON：`busy / action / progress / total / last_result / last_error / current / display_on / ok`（Windows 后端额外带 `backend: "windows"`） |
| `GET /switch?action=mac` | Mac 端：切到 Mac（HDMI1，输入码 1，约 2 秒）；Windows 端：通过 dxva2 写 VCP `0x60=1` 单向切到 Mac，成功后 `current=1` |
| `GET /switch?action=win` | Mac 端：切到 Windows（DP，17 码序列，约 20–30 秒）；Windows 端：不支持切回，返回 `last_error`，需使用 Mac 端或显示器 OSD |
| `GET /power?state=off` | Mac 端：VCP `0xD6 = 4` 待机；Windows 端：系统级 `SC_MONITORPOWER` 关闭显示 |
| `GET /power?state=on` | Mac 端：VCP `0xD6 = 1` 并重试/重握手；Windows 端：系统级 `SC_MONITORPOWER` 唤醒 |

`current`：`1` = Mac，`4` = Windows；`display_on`：`true` 屏幕开，`false` 屏幕关。

**Windows 端为什么不用 DDC 关屏**：实测 `SetVCPFeature(0xD6=4)` 在 Windows 上能把显示器关掉，但显示器会从 Windows 的 PnP / dxva2 枚举中消失，分辨率掉到 1024×768，且 Windows 侧无法再软件唤醒（只能按显示器实体电源键）。因此 Windows 后端改用系统级 `SC_MONITORPOWER`：实测关屏后显示器仍在 PnP 中、分辨率保持 2560×1440，`SC_MONITORPOWER=-1` 可正常唤醒。

## 目录结构

```
monitor-switch/
├── apps/desktop/              # Tauri v2：一套代码出 macOS dmg + Windows NSIS
│   ├── src/                   # 前端 UI（React + TS，自建界面）
│   └── src-tauri/             # Rust 核心：状态模型 · Tailscale 地址解析 · 托盘 · 命令
├── ios/MonitorSwitch/         # SwiftUI 客户端：DesignTokens / Components / MonitorClient / ContentView
├── packages/design-tokens/     # 颜色 / 字阶 / 动效令牌单一真源
├── assets/icons/              # app-icon.png 母版 + regenerate_icons.py（派生三端图标）
├── docs/                      # architecture / design / flow / troubleshooting
├── mac/                       # legacy：Python DDC 执行器、定制 ddcctl、v1 脚本
├── windows/                   # legacy：v1 嗅探脚本与打包产物
└── .github/workflows/         # desktop.yml · ios.yml
```

## 已知限制

- 三端必须都登录 Tailscale 并保持在线；Mac 离线时 iPhone 会改连 Windows 备用后端（需 Windows 版 MonitorSwitch 保持运行并登录 Tailscale，且设备名为 `monitor-switch-win`）；两端都离线时客户端只能提示不可达（无法公网唤醒）。
- Windows 后端只负责关屏/开屏兜底和**单向切到 Mac**：实测 Windows 写 VCP `0x60=1` 能单向切到 Mac，但切到 Mac 后 Windows DDC 全部报 `-1071241847`、无法用 `0x60=4` 切回 DP；`action=win` 不支持，切回必须靠 Mac 端（17 码序列）或显示器 OSD。
- Windows 自动发现依赖本机 `tailscale.exe`（默认 `C:\Program Files\Tailscale\tailscale.exe`，也会尝试 PATH）；没有 CLI 时请手动填写 Mac 的 MagicDNS 名称或 `100.x` 地址。
- iOS 无法运行 `tailscale` CLI，只能靠约定名 `monitor-switch` / `monitor-switch-win` 或手动填写地址；请确认 iPhone 已连接 Tailscale。
- Windows 首次监听 `0.0.0.0:8000` 时 Windows 防火墙可能弹窗，请允许通过（尤其是 Tailscale 网络）；若 8000 端口已被其他程序占用，Windows 后端会在 `%APPDATA%\MonitorSwitch\backend.log` 记录失败。
- 换一台显示器，输入码映射和「切 Windows 需要序列」的结论**不一定成立**，需要重新实测（方法见 [troubleshooting.md](docs/troubleshooting.md)）。
- 三端安装包均**未签名**：macOS 首次右键打开；Windows 可能弹 SmartScreen；iOS 靠免费 Apple ID 7 天续签。
- macOS 执行器调用系统 `/usr/bin/python3`（3.9+），不随包携带 Python；系统 Python 被移除时，App 会提示后端不可达。
- 切换后画面偏暗：多半是对比度 VCP `0x12` 被带偏到 0，执行 `ddcctl -d 1 -b 82 -c 50` 恢复（亮度 / 对比度按自己习惯调整）。
- 关屏后显示器进入待机，DDC 回读仍可用，但单靠 DDC 唤醒不一定一次成功：`power_on` 会重试 `0xD6=1`，失败后让 Mac 屏幕休眠 → 唤醒一次促使 HDMI 重新握手。