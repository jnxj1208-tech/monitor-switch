# 显示器切换服务（Mac 控制版）

两台电脑共用一台 HKC S2716Q：Mac 接 HDMI1，Windows 接 DP。
实测这台显示器的 DDC 输入切换**只有从 Mac（HDMI 口）发命令才稳定**，所以服务放在 Mac 上，
网页可从局域网任意电脑打开，点按钮即可切换，不用按显示器物理键。

## 启动
双击 `启动服务.command`（或终端运行 `python3 server.py`）。
启动后会自动打开网页，地址形如 `http://192.168.0.199:8000/`。

## 使用
- 网页两个大按钮：**切到 Mac** / **切到 Windows**。
- 切到 Mac：约 2 秒。
- 切到 Windows：约 20–30 秒（显示器需要一组连续输入码才会稳定停在 DP，单发会被自动弹回），页面有进度条，期间请勿操作。
- 下方电源按钮：**关闭显示器** / **打开显示器**（走 DDC 的 VCP 0xD6 电源模式，和当前输入源无关，显示 Mac 或 Windows 时都能关/开）。
  - 关屏后显示器进入待机，Mac 侧 DDC 读电源仍可响应；唤醒时先反复发 D6=1，必要时自动让 Mac 屏幕休眠再唤醒一次促使 HDMI 重新握手。

## 自动发现（IP 变了也能找到）
服务会在 UDP 8001 广播自身地址。在任意电脑运行上一级目录的
`discover_monitor_switch.py` 即可自动发现并打开网页：

```bash
python3 discover_monitor_switch.py --open --scan
```

## 接口
- `GET /`            网页
- `GET /status`      状态（current：1=Mac，4=Windows；display_on：屏幕开/关；busy/progress）
- `GET /switch?action=mac|win`  触发切换输入源
- `GET /power?state=off|on`     关闭 / 打开显示器
- `GET /ui?action=mac|win|off|on&back=<url>`  手机入口页跳过来用的「动作执行页」：展示进度，完成后自动跳回 `back`（即 Cloudflare Worker 的固定域名入口页）

## 说明
- 输入源码：1=Mac(HDMI1)，4=Windows(DP)。
- 切到 Windows 的可靠序列已固化在 `server.py` 的 `WIN_SEQUENCE`。
- 切换期间服务会暂停后台状态轮询，避免 DDC 读写互相干扰（这是早期偶发失败的原因）。
- 开关屏需要同目录的定制版 `ddcctl`（官方版没有 `-P` 参数）：`server.py` 优先使用同目录 `ddcctl`，找不到才用 `/usr/local/bin/ddcctl`。重新构建：`./build-ddcctl.sh`（需要 Xcode 命令行工具；仅 Intel Mac 适用）。