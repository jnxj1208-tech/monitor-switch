#!/bin/bash
# 双击启动显示器切换服务（Mac 端）
cd "$(dirname "$0")"
echo "正在启动显示器切换服务…"
# 若已在运行则先结束旧进程
pkill -f "monitor-switch-mac/server.py" 2>/dev/null
sleep 1
python3 server.py &
SRV=$!
sleep 2
IP=$(ipconfig getifaddr en0 2>/dev/null || ipconfig getifaddr en1 2>/dev/null)
TS_BIN="/Applications/Tailscale.app/Contents/MacOS/Tailscale"
if [ -x "$TS_BIN" ]; then
  TS_IP=$("$TS_BIN" ip -4 2>/dev/null | head -n1)
else
  TS_IP=$(tailscale ip -4 2>/dev/null | head -n1)
fi
URL="http://${TS_IP:-${IP:-127.0.0.1}}:8000/"
echo "本机网页地址：$URL"
[ -n "$TS_IP" ] && echo "Tailscale 地址：http://${TS_IP}:8000/"
open "$URL"
echo "服务运行中（关闭本窗口或按 Ctrl+C 停止）"
wait $SRV