# iOS App · 显示器切换

原生 SwiftUI 小 App，功能和网页版一致：

- 通信走 **Tailscale**：iPhone 与 Mac / Windows 登录同一个 tailnet，默认优先直连 Mac 的 MagicDNS 短名 `monitor-switch:8000`；Mac 不可达时自动尝试 Windows 备用名 `monitor-switch-win:8000`（不覆盖保存的 Mac 主地址），Mac 恢复后自动切回。地址失效时可在地址面板改成 `mac.<tailnet>.ts.net` 或 `100.x` 地址并保存
- 直连控制端 HTTP 接口：`/status` 每 2.5 秒轮询（切换中 1.5 秒）；按钮调用 `/switch?action=mac|win`、`/power?state=off|on`。Windows 备用后端负责关屏/开屏（系统级显示器电源）和单向切到 Mac（dxva2 `0x60=1`）；不支持切回 Windows，界面会提示改用 Mac 端或显示器 OSD
- 4 个按钮：切到 Mac / 切到 Windows / 关闭显示器 / 打开显示器；顶部显示「当前输入源」「屏幕开/关」
- Info.plist 已配置 `NSAllowsArbitraryLoads`（允许访问 tailnet 内的 HTTP）和 `NSLocalNetworkUsageDescription`（首次会弹本地网络权限）

## 构建

### 方式 A：GitHub Actions（不用装 Xcode）

推代码 / 手动触发 `iOS Build` workflow，在 Actions 页面或 Artifacts 下载：

- `MonitorSwitch-unsigned-ipa` → 未签名 IPA
- `MonitorSwitch-xcodeproj` → 生成的 Xcode 工程（仓库里没提交 `.xcodeproj`，靠 `project.yml` 生成）

### 方式 B：Mac 本地构建

需要**完整版 Xcode**（App Store 免费下载，不是只有命令行工具）：

```bash
# 1. 安装 Xcode 后切换
sudo xcode-select -s /Applications/Xcode.app/Contents/Developer

# 2. 构建
cd ios
./build.sh        # 没有 xcodegen 会自动 brew install xcodegen
```

产物：`ios/dist/MonitorSwitch-unsigned.ipa`

## 安装到 iPhone（免费 Apple ID 自签，7 天有效）

1. iPhone：设置 → 隐私与安全性 → 开发者模式 → 打开并重启；首次装完还要在 设置 → 通用 → VPN 与设备管理 里信任证书
2. 电脑（Mac/Windows）安装 AltServer（AltStore Classic）或 SideStore 首次配置
3. 首次数据线连 iPhone，用 AltStore/SideStore 安装 `MonitorSwitch-unsigned.ipa`（用免费 Apple ID 签名）
4. 之后 AltStore 在电脑开着且同一 Wi-Fi 时自动每 7 天续签；SideStore 在手机本地自续
5. 首次打开 App 若提示「允许访问本地网络」，点允许；确保 iPhone 已连接 Tailscale，地址面板可修改 Mac 的 MagicDNS / 100.x 地址；Mac 未开机时需 Windows 版 MonitorSwitch 正在运行、已登录 Tailscale，且设备名为 `monitor-switch-win`

限制：免费账号同时最多 3 个自签 App，证书 7 天过期（续签后数据不丢）。

云端构建产物：推送 `ios/**` 后由 GitHub Actions 的 `iOS Build` 工作流生成，在对应 run 的 Artifacts 中下载 `MonitorSwitch-unsigned-ipa`。

## 结构

```
ios/
├── project.yml                    # xcodegen 工程描述（Bundle ID: shop.tiaogou.monitorswitch）
├── build.sh                       # 本地一键构建未签名 IPA
├── MonitorSwitch/
│   ├── MonitorSwitchApp.swift     # @main 入口
│   ├── ContentView.swift          # 深色 UI + 四个按钮 + 状态
│   ├── MonitorClient.swift        # Tailscale 地址解析 + 轮询 + 触发动作
│   ├── Info.plist                 # ATS / 本地网络权限
│   └── Assets.xcassets/AppIcon    # 1024 图标
└── .github/workflows/ios.yml      # 云端构建（位于仓库根 .github）
```