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
URL="http://${IP:-127.0.0.1}:8000/"
echo "网页地址：$URL"
open "$URL"
echo "服务运行中（关闭本窗口或按 Ctrl+C 停止）"
wait $SRV