#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
显示器切换服务（Mac 端 · 可靠控制通道）
========================================
这台 HKC S2716Q 的 DDC 输入切换，只有从 Mac(HDMI 口) 发命令才稳定可靠：
  - 切到 Mac     ：ddcctl -d 1 -i 1
  - 切到 Windows ：需要快速发送一整组输入码（实测可重复成功），单发某个码会被显示器自动弹回。
因此把切换服务放在 Mac 上，网页可从局域网任意电脑打开，UDP 8001 广播供自动嗅探。

用法：
    python3 server.py            # 启动服务（HTTP 8000 + UDP 8001 广播）
浏览器打开 http://<Mac_IP>:8000/ 即可可视化切换。
"""

import json
import os
import re
import socket
import struct
import subprocess
import threading
import time
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

DDCCTL = "/usr/local/bin/ddcctl"
HTTP_PORT = 8000
DISCOVERY_PORT = 8001
MAGIC = "MONITOR_SWITCH_DISCOVERY"
MDNS_ADDR = "224.0.0.251"
MDNS_PORT = 5353
MDNS_ALIAS = "monitor-switch.local"   # iPhone 书签用：http://monitor-switch.local:8000/
WORKER_CONFIG = os.path.join(os.path.dirname(os.path.abspath(__file__)), "worker.json")

# 切到 Windows 的可靠序列（实测两次成功，输入源稳定落在 4=DP/Windows）
WIN_SEQUENCE = [3, 4, 2, 15, 16, 17, 18, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14]
STEP_DELAY = 1.2

state = {
    "busy": False,
    "action": None,
    "progress": 0,
    "total": 0,
    "last_result": None,
    "last_error": None,
    "current": None,
}
lock = threading.Lock()


def ddc_read_input():
    """读取当前输入源数值（1=Mac, 4=Windows）。失败返回 None。"""
    try:
        out = subprocess.run(
            [DDCCTL, "-d", "1", "-i", "?"],
            capture_output=True, text=True, timeout=8,
        ).stdout
        m = re.search(r"current:\s*(\d+)", out)
        return int(m.group(1)) if m else None
    except Exception:
        return None


def ddc_set(code):
    try:
        subprocess.run(
            [DDCCTL, "-d", "1", "-i", str(code)],
            capture_output=True, text=True, timeout=8,
        )
    except Exception:
        pass


def refresh_current():
    cur = ddc_read_input()
    with lock:
        if cur is not None:
            state["current"] = cur


def switch_to_mac():
    with lock:
        state.update(busy=True, action="mac", progress=1, total=1,
                     last_result=None, last_error=None)
    try:
        ddc_set(1)
        time.sleep(2.0)
        cur = ddc_read_input()
        with lock:
            state["current"] = cur if cur is not None else state["current"]
            state["last_result"] = "已切到 Mac" if cur == 1 else f"已发送（回读={cur}）"
    except Exception as e:
        with lock:
            state["last_error"] = str(e)
    finally:
        with lock:
            state["busy"] = False
            state["progress"] = state["total"]


def switch_to_win():
    with lock:
        state.update(busy=True, action="win", progress=0,
                     total=len(WIN_SEQUENCE), last_result=None, last_error=None)
    try:
        for idx, code in enumerate(WIN_SEQUENCE, 1):
            ddc_set(code)
            with lock:
                state["progress"] = idx
            time.sleep(STEP_DELAY)
        time.sleep(1.5)
        # 验证，必要时再补一轮
        cur = ddc_read_input()
        if cur != 4:
            for code in WIN_SEQUENCE:
                ddc_set(code)
                time.sleep(STEP_DELAY)
            time.sleep(1.5)
            cur = ddc_read_input()
        with lock:
            state["current"] = cur if cur is not None else state["current"]
            state["last_result"] = "已切到 Windows" if cur == 4 else f"已发送（回读={cur}，请以屏幕为准）"
    except Exception as e:
        with lock:
            state["last_error"] = str(e)
    finally:
        with lock:
            state["busy"] = False


def start_switch(action):
    with lock:
        if state["busy"]:
            return False
    t = threading.Thread(target=switch_to_mac if action == "mac" else switch_to_win,
                         daemon=True)
    t.start()
    return True


def local_ips():
    ips = []
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("192.168.0.1", 8000))
        ips.append(s.getsockname()[0])
        s.close()
    except Exception:
        pass
    try:
        for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            ip = info[4][0]
            if ip not in ips and not ip.startswith("127."):
                ips.append(ip)
    except Exception:
        pass
    return ips or ["127.0.0.1"]


def discovery_broadcaster():
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
    while True:
        ips = local_ips()
        payload = json.dumps({
            "magic": MAGIC,
            "url": f"http://{ips[0]}:{HTTP_PORT}/",
            "ips": ips,
            "host": "mac",
        }).encode("utf-8")
        for target in ("255.255.255.255", "<broadcast>"):
            try:
                sock.sendto(payload, (target, DISCOVERY_PORT))
            except Exception:
                pass
        time.sleep(2)


HTML = """<!DOCTYPE html>
<html lang="zh">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>显示器切换</title>
<style>
  :root { color-scheme: dark; }
  * { box-sizing: border-box; }
  body { margin:0; min-height:100vh; display:flex; align-items:center; justify-content:center;
         font-family:-apple-system,"PingFang SC",sans-serif; background:#0f1220; color:#e8eaf2; }
  .card { width:min(440px,92vw); background:#1a1e33; border-radius:20px; padding:32px 28px;
          box-shadow:0 20px 60px rgba(0,0,0,.45); }
  h1 { font-size:20px; margin:0 0 4px; }
  .sub { color:#8b90ad; font-size:13px; margin-bottom:24px; }
  .btn { width:100%; border:none; border-radius:14px; padding:20px; font-size:18px; font-weight:600;
         cursor:pointer; margin-bottom:14px; transition:.15s; color:#fff; }
  .btn:active { transform:scale(.98); }
  .mac { background:linear-gradient(135deg,#3b82f6,#2563eb); }
  .win { background:linear-gradient(135deg,#10b981,#059669); }
  .btn:disabled { opacity:.5; cursor:default; }
  .status { margin-top:8px; font-size:14px; color:#aeb3cf; min-height:22px; text-align:center; }
  .bar { height:8px; background:#2a2f4a; border-radius:6px; overflow:hidden; margin-top:14px; display:none; }
  .bar > i { display:block; height:100%; width:0; background:linear-gradient(90deg,#10b981,#34d399); transition:.3s; }
  .pill { display:inline-block; padding:3px 10px; border-radius:20px; background:#2a2f4a; font-size:12px; }
</style>
</head>
<body>
<div class="card">
  <h1>🖥️ 显示器切换</h1>
  <div class="sub">HKC S2716Q · 由 Mac 可靠控制 · <span class="pill" id="cur">读取中…</span></div>
  <button class="btn mac" id="bmac" onclick="sw('mac')">切到 Mac（HDMI1）</button>
  <button class="btn win" id="bwin" onclick="sw('win')">切到 Windows（DP）</button>
  <div class="bar" id="bar"><i id="fill"></i></div>
  <div class="status" id="st">就绪</div>
</div>
<script>
const NAME={1:'Mac',4:'Windows'};
async function sw(a){
  document.getElementById('bmac').disabled=true;
  document.getElementById('bwin').disabled=true;
  document.getElementById('st').textContent = a==='win' ? '正在切换（约 20 秒，请勿操作）…' : '正在切换…';
  if(a==='win'){document.getElementById('bar').style.display='block';}
  await fetch('/switch?action='+a);
  poll();
}
async function poll(){
  try{
    const r=await fetch('/status'); const s=await r.json();
    const cur=document.getElementById('cur');
    cur.textContent = s.current!=null ? ('当前：'+(NAME[s.current]||('码'+s.current))) : '当前：未知';
    if(s.busy){
      document.getElementById('st').textContent = s.action==='win'
        ? `正在切换 Windows… ${s.progress}/${s.total}` : '正在切换 Mac…';
      if(s.total>0){document.getElementById('fill').style.width=(100*s.progress/s.total)+'%';}
      setTimeout(poll,600);
    }else{
      document.getElementById('bmac').disabled=false;
      document.getElementById('bwin').disabled=false;
      document.getElementById('fill').style.width='100%';
      document.getElementById('st').textContent = s.last_error ? ('出错：'+s.last_error) : (s.last_result||'就绪');
      setTimeout(()=>{document.getElementById('bar').style.display='none';},1500);
      setTimeout(poll,3000);
    }
  }catch(e){ setTimeout(poll,1500); }
}
poll();
</script>
</body>
</html>"""


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def _send(self, code, body, ctype="application/json; charset=utf-8"):
        data = body.encode("utf-8") if isinstance(body, str) else body
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Access-Control-Allow-Origin", "*")
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        path = self.path.split("?")[0]
        if path == "/":
            self._send(200, HTML, "text/html; charset=utf-8")
        elif path == "/status":
            with lock:
                s = dict(state)
            s["ok"] = True
            self._send(200, json.dumps(s, ensure_ascii=False))
        elif path == "/switch":
            qs = self.path.split("?", 1)[1] if "?" in self.path else ""
            action = dict(p.split("=", 1) for p in qs.split("&") if "=" in p).get("action")
            if action not in ("mac", "win"):
                self._send(400, json.dumps({"ok": False, "error": "action 须为 mac 或 win"}))
                return
            started = start_switch(action)
            self._send(200, json.dumps({"ok": True, "started": started,
                                        "busy": not started}, ensure_ascii=False))
        else:
            self._send(404, json.dumps({"ok": False}))


def periodic_refresh():
    while True:
        with lock:
            idle = not state["busy"]
        if idle:
            refresh_current()
        time.sleep(5)


def _dns_question_names(data):
    """从 DNS 查询包里解析出问题列表 [(name_lower, qtype, qclass)]。"""
    if len(data) < 12:
        return []
    qd = struct.unpack(">H", data[4:6])[0]
    off = 12
    out = []
    for _ in range(qd):
        labels = []
        while off < len(data):
            n = data[off]
            if n == 0:
                off += 1
                break
            if n & 0xC0:  # 压缩指针，查询里极少见，直接跳过 2 字节
                off += 2
                break
            labels.append(data[off + 1: off + 1 + n].decode("ascii", "ignore"))
            off += 1 + n
        if off + 4 > len(data):
            break
        qtype, qclass = struct.unpack(">HH", data[off:off + 4])
        out.append((".".join(labels).lower(), qtype, qclass))
        off += 4
    return out


def mdns_responder():
    """极简 mDNS 应答：让 iPhone/局域网设备用 http://monitor-switch.local:8000/ 直接访问。
    只回答本服务自己的名字（A 记录），不碰别的。"""
    hostname = (socket.gethostname() or "mac").split(".")[0]
    try:
        hn = subprocess.run(["scutil", "--get", "LocalHostName"],
                            capture_output=True, text=True, timeout=2).stdout.strip()
        if hn:
            hostname = hn
    except Exception:
        pass
    names = {f"{hostname}.local".lower(), MDNS_ALIAS.lower()}

    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    try:
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEPORT, 1)
    except (AttributeError, OSError):
        pass
    try:
        sock.bind(("", MDNS_PORT))
    except OSError:
        return
    try:
        sock.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_TTL, 255)
    except OSError:
        pass
    ips = [ip for ip in local_ips() if not ip.startswith("127.")]
    for ip in ips:
        try:
            sock.setsockopt(socket.IPPROTO_IP, socket.IP_ADD_MEMBERSHIP,
                            struct.pack("4s4s", socket.inet_aton(MDNS_ADDR), socket.inet_aton(ip)))
        except OSError:
            pass
    if ips:
        try:
            sock.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_IF, socket.inet_aton(ips[0]))
        except OSError:
            pass

    while True:
        try:
            data, addr = sock.recvfrom(4096)
        except Exception:
            continue
        if len(data) < 12:
            continue
        flags = struct.unpack(">H", data[2:4])[0]
        if flags & 0x8000:   # 响应包，忽略
            continue
        for name, qtype, qclass in _dns_question_names(data):
            if name not in names:
                continue
            if qtype == 1 or qtype == 255:
                ip = ips[0] if ips else "127.0.0.1"
                question = _dns_encode(name) + struct.pack(">HH", 1, 1)
                answer = (b"\xc0\x0c" + struct.pack(">HHIH", 1, 0x8001, 120, 4)
                          + socket.inet_aton(ip))
                resp = struct.pack(">HHHHHH", 0, 0x8400, 1, 1, 0, 0) + question + answer
            elif qtype == 28:
                # 只提供 IPv4：AAAA 立即回 NOERROR/0 答案，避免客户端等 AAAA 超时
                question = _dns_encode(name) + struct.pack(">HH", 28, 1)
                resp = struct.pack(">HHHHHH", 0, 0x8400, 1, 0, 0, 0) + question
            else:
                continue
            unicast = bool(qclass & 0x8000) or addr[1] != MDNS_PORT
            try:
                if unicast:
                    sock.sendto(resp, addr)
                else:
                    sock.sendto(resp, (MDNS_ADDR, MDNS_PORT))
            except OSError:
                pass


def _dns_encode(name):
    out = b""
    for part in name.rstrip(".").split("."):
        out += bytes([len(part)]) + part.encode("ascii", "ignore")
    return out + b"\x00"


def worker_reporter():
    """可选：定时把本机局域网 IP 上报到 Cloudflare Worker（只上报地址，不暴露服务）。
    读取同目录 worker.json：{"url": "https://<worker域名>", "token": "<上报密钥>", "interval": 30}
    没配置 worker.json 就不启用，不影响原有局域网/UDP/mDNS 功能。"""
    if not os.path.exists(WORKER_CONFIG):
        return
    try:
        with open(WORKER_CONFIG, "r", encoding="utf-8") as f:
            cfg = json.load(f)
        url = cfg["url"].rstrip("/")
        token = cfg.get("token", "")
        interval = max(5, int(cfg.get("interval", 30)))
    except Exception as e:
        print(f"[worker] worker.json 读取失败，上报已禁用：{e}")
        return
    while True:
        ok = False
        try:
            ips = [ip for ip in local_ips() if not ip.startswith("127.")]
            if ips:
                body = json.dumps({
                    "ips": ips, "port": HTTP_PORT, "host": socket.gethostname()
                }).encode("utf-8")
                req = urllib.request.Request(
                    url + "/register", data=body, method="POST",
                    headers={"Content-Type": "application/json",
                             "Authorization": "Bearer " + token,
                             # Cloudflare 会拦默认的 Python-urllib UA，必须显式指定
                             "User-Agent": "monitor-switch-reporter/1.0"},
                )
                with urllib.request.urlopen(req, timeout=8) as resp:
                    resp.read()
                ok = True
        except Exception as e:
            print(f"[worker] 上报失败：{e}")
        time.sleep(interval if ok else 5)   # 失败 5 秒后重试


def main():
    threading.Thread(target=discovery_broadcaster, daemon=True).start()
    threading.Thread(target=periodic_refresh, daemon=True).start()
    threading.Thread(target=mdns_responder, daemon=True).start()
    threading.Thread(target=worker_reporter, daemon=True).start()
    srv = ThreadingHTTPServer(("0.0.0.0", HTTP_PORT), Handler)
    ips = local_ips()
    print(f"✅ 显示器切换服务已启动（Mac 控制）")
    print(f"   网页：http://{ips[0]}:{HTTP_PORT}/")
    print(f"   手机/固定入口：http://{MDNS_ALIAS}:{HTTP_PORT}/")
    print(f"   UDP 广播端口：{DISCOVERY_PORT}")
    print(f"   Worker 上报：{'已配置' if os.path.exists(WORKER_CONFIG) else '未配置（跳过）'}")
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()