#!/bin/bash
# 显示器切换：找到切换服务并自动打开浏览器（双击运行）
cd "$(dirname "$0")"

# 1) 优先使用本机（Mac）上的切换服务
if curl -s --max-time 2 http://127.0.0.1:8000/status | grep -q '"ok": *true\|"ok":true'; then
  IP=$(ipconfig getifaddr en0 2>/dev/null || ipconfig getifaddr en1 2>/dev/null)
  URL="http://${IP:-127.0.0.1}:8000/"
  echo "✅ 本机切换服务在线：$URL"
  open "$URL"
  exit 0
fi

# 2) 本机服务没开：嗅探局域网（UDP 广播 + 网段扫描）
echo "本机服务未运行，正在局域网嗅探…"
python3 discover_monitor_switch.py --open --scan
rc=$?
if [ $rc -ne 0 ]; then
  echo ""
  echo "未发现切换服务。请先双击 monitor-switch-mac/启动服务.command 启动 Mac 上的服务。"
  read -n 1 -p "按任意键关闭…"
fi
