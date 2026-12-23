# 踩坑记录与排查手册

全部为 HKC S2716Q + MacBook Pro (HDMI1) + Windows (DP) 的实测结论。换显示器需重新验证。

## 0. Tailscale 连接排查

1. 三端 Tailscale 均已登录同一 tailnet 且显示在线（`tailscale status`）。
2. Mac 的 Tailscale 设备名建议为 `monitor-switch`，Windows 设备名建议为 `monitor-switch-win`；也可用管理后台看到的 MagicDNS 全名 `xxx.<tailnet>.ts.net` 或 `100.x` 地址，在客户端地址抽屉手动填写。
3. 在 Windows 上验证：`curl http://monitor-switch:8000/status`；不通再看 `tailscale ping monitor-switch`。Mac 未开机时验证 Windows 备用后端：`curl http://127.0.0.1:8000/status`（应返回 `"backend":"windows"`）以及 `curl http://monitor-switch-win:8000/status`（需 Windows 设备名已设置且防火墙放行 8000）。
4. Mac 服务日志启动时应打印 `Tailscale：http://…:8000/`；若显示未检测到 Tailscale，确认 Mac 已打开 Tailscale 并登录（macOS 安装包 CLI 在 `/Applications/Tailscale.app/Contents/MacOS/Tailscale`，不在 PATH，server.py 已尝试该路径）。
5. Tailscale ACL 若收紧过，需允许 Windows/iPhone 访问 Mac 与 Windows 的 `tcp:8000`。
6. iOS 无法运行 `tailscale` CLI 自动发现，优先靠约定名 `monitor-switch`，Mac 离线时兜底尝试 `monitor-switch-win`；也可手动填地址。确认 iPhone 上 Tailscale VPN 已开启。
7. Windows 自动发现依赖本机 `C:\Program Files\Tailscale\tailscale.exe`（或 PATH 中的 `tailscale`）；找不到时请手动填地址。
8. Windows 后端启动监听 `0.0.0.0:8000`，首次可能弹 Windows 防火墙，请允许（尤其 Tailscale 网络）。若 8000 被占用，后端不会阻塞 App，错误日志在 `%APPDATA%\MonitorSwitch\backend.log`；用 `Get-NetTCPConnection -LocalPort 8000 -State Listen` 查占用进程。

## 1. DDC 输入码：标准值在这台显示器上不适用

- VCP `0x60` 回读报告 `max=3`，但实际有效输入码：**`1` = HDMI1（Mac）、`4` = DP（Windows）**。
- 标准 DP 码 `15`（0x0F）被拒绝；`17/18` 等也不按标准映射。
- 摸底方法：`ddcctl -d 1 -i <n>` 逐个试 `1..18`，每发一个观察画面并回读 `-i ?`。
  **注意：全量枚举会把显示器 DDC 状态搞乱**（我们实测枚举后 Windows 侧彻底写不进去，显示器断电重启才恢复），试码要克制、留间隔。

## 2. 切到 Windows 必须发序列，单发会被弹回

- 单发 `4`：画面闪一下立刻弹回 Mac。
- 实测稳定成功的序列（`server.py` 中 `WIN_SEQUENCE`）：

  ```
  3, 4, 2, 15, 16, 17, 18, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14
  ```

  每步间隔 `1.2s`，全程约 20–30 秒。间隔太快/太慢都可能失败。

## 3. 切换期间禁止并发 DDC 读

- 服务最初每 5 秒回读一次输入源，与切换写入并发时**偶发切换失败**。
- 修复：`periodic_refresh` 检查 `state.busy`，busy 时跳过本轮读。自己改代码时别把这个保护删了。

## 4. Windows 侧 DDC 输入源切换基本是死路；关屏不要写 0xD6

现象：`monitor-input.exe`（v1.2.10）能枚举、能读亮度，但写 `0x60` 后回读报 `os error -1071241847`，输入源不变。重置显卡驱动、改分辨率、连发、断电重启显示器都救不回来。后续用 dxva2 `SetVCPFeature(0x60, 1)` 复测：返回成功且**显示器确实从 DP 切到了 HDMI1（Mac）**；但 Windows 仍把该显示器枚举为在线、分辨率保持 2560×1440（显示器是单向切走，Windows 无感知），随后所有 VCP 回读持续报 `-1071241847`，再写 `SetVCPFeature(0x60, 4)` 也返回成功但**无法切回 DP**，必须由 Mac 端（17 码序列）或显示器 OSD 切回。**结论：Windows 侧输入源切换只能单向 Windows→Mac，不能作为双向控制通道**；Windows 备用后端仅对 `/switch?action=mac` 执行 dxva2 `0x60=1` 单向切到 Mac，`action=win` 返回「不支持」错误，关屏/开屏仍走 `SC_MONITORPOWER`。

**Windows 关屏实测注意**：用 dxva2 `SetVCPFeature(0xD6=4)` 能把 HKC S2716Q 关掉，但显示器随后从 Windows 的 PnP / dxva2 枚举中消失，分辨率掉到 1024×768，且 Windows 侧（包括 `SC_MONITORPOWER -1`、改分辨率、模拟输入、AMD ADL AUX）都无法再唤醒，只能按显示器实体电源键。因此 Windows 后端的 `/power` 改用系统级 `SC_MONITORPOWER`，不再写 `0xD6`。

**系统级 `SC_MONITORPOWER` 实测（Windows 后端现用方案）**：发送 `SC_MONITORPOWER=2` 后显示器正常关屏，PnP 仍为 `Generic Monitor (S2716Q) OK`、分辨率保持 2560×1440；此时 `0xD6` 回读失败但 `0x60`/`0x10` 仍可读。发送 `SC_MONITORPOWER=-1` 后屏幕唤醒，DDC 恢复正常。

**Windows 写 `0x60` 的补充实测**：`SetVCPFeature(0x60, 4)`（当前输入值）返回成功，写入后立即回读会短暂失败，等待约 2–3 秒后可读回 `4`。`SetVCPFeature(0x60, 1)` 确实把显示器切到了 Mac 的 HDMI1（Mac 画面出现），但 Windows 侧显示器枚举与 2560×1440 分辨率保持不变，DDC 所有 VCP 回读持续报 `-1071241847`，且 `SetVCPFeature(0x60, 4)` 虽返回成功也不能切回 DP——只能靠 Mac 端或 OSD 切回。因此 Windows 后端只为 `action=mac` 保留 dxva2 `0x60=1` 单向切换，`action=win` 直接返回不支持；电源控制仍只用 `SC_MONITORPOWER`，主控制通道仍是 Mac 的 HDMI。

**DDC 卡死时的保护**：Windows 后端在切到 Mac 前会先回读 VCP `0x60`；如果所有物理显示器都读失败（常见 `-1071241847`），说明 DDC 通道已卡住，此时 `SetVCPFeature` 可能仍返回成功但不会实际切换，因此后端直接报错并在 `%APPDATA%\MonitorSwitch\backend.log` 记录 `switch mac: Err(...)`，不再假报成功。恢复方法：按显示器电源键重启一次，或先用 Mac 端切换一次；DDC 读回恢复后再点 Mac。

## 5. 切换后画面偏暗 → 查对比度，不是亮度

- 实测亮度 `0x10` 一直是 82 没动，但对比度 `0x12` 会莫名掉到 **0**。
- 恢复：`ddcctl -d 1 -b 82 -c 50`（数值按自己习惯）。

## 6. 端口占用 / 旧进程残留

- 启动报 `Address already in use`：`lsof -ti tcp:8000 -sTCP:LISTEN` 找 PID，`kill -9` 后重启。`启动服务.command` 已内置 pkill，但被 nohup 拉起的进程名不含路径时 pkill 匹配不到，需按 PID 杀。
- UDP 8001 被遗留调试进程（如 `nc`）占用会收不到广播：`lsof -nP -iUDP:8001` 检查。
- 局域网里**只能有一份切换服务**。曾在 Windows 上跑过旧版服务，导致嗅探扫到旧服务（`/status` 无 `busy` 字段）。Windows 嗅探脚本已加校验；如果自建客户端，记得同样校验。

## 7. iPhone 打不开 monitor-switch.local

按顺序排查：

1. 手机和 Mac 是否在**同一 Wi-Fi**（蜂窝网络不行；访客网络/开了 AP 隔离的路由器也不行）。
2. Mac 服务是否在跑：`curl http://127.0.0.1:8000/status`。
3. 域名解析是否通：同网段电脑上 `ping monitor-switch.local` 或 `Resolve-DnsName monitor-switch.local`。
4. 首次解析可能慢 1–2 秒，等一等或刷新；还不行就先用 `http://<Mac_IP>:8000/`。
5. 路由器若屏蔽组播（224.0.0.251:5353），mDNS 不通，只能退回 IP 直连或路由器绑定静态 IP。

## 8. Mac 重启后

服务不会自启。双击 `mac/启动服务.command` 即可；桌面入口 `.command` 检测到服务不在线会提示先启动。想常驻可自行加 launchd（未内置）。