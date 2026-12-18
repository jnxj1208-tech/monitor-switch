#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
显示器切换服务自动嗅探脚本（Windows 端）
- 服务实际运行在 Mac 上（HTTP 8000），这里负责把它找出来并打开网页；
- 先监听 UDP 8001 广播（Mac 服务每 2 秒广播一次），收不到再扫描局域网网段兜底；
- Mac 的 IP 变了也没关系，每次双击都会重新嗅探。
用法：
    py -3 discover_monitor_switch.py            # 只嗅探并打印地址
    py -3 discover_monitor_switch.py --open     # 发现后自动打开浏览器
    py -3 discover_monitor_switch.py --scan     # 同时扫描网段兜底
"""

import argparse
import json
import socket
import sys
import threading
import urllib.request
import webbrowser

PORT = 8000
DISCOVERY_PORT = 8001
MAGIC = "MONITOR_SWITCH_DISCOVERY"

found = {"url": None}
lock = threading.Lock()
args = None


def lookup(url: str) -> bool:
    """访问 /status 验证：在线，且是 Mac 上那份带进度状态的新版服务。"""
    try:
        with urllib.request.urlopen(url.rstrip("/") + "/status", timeout=2) as resp:
            data = json.loads(resp.read().decode("utf-8"))
            return bool(data.get("ok")) and "busy" in data
    except Exception:
        return False


def on_found(url: str, source: str = ""):
    if not url:
        return
    if not lookup(url):
        return
    with lock:
        if found["url"]:
            return
        found["url"] = url
    print(f"\n发现显示器切换服务（{source}）：{url}")
    if args.open:
        webbrowser.open(url)


def listen_broadcast():
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    try:
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
    except OSError:
        pass
    sock.bind(("0.0.0.0", DISCOVERY_PORT))
    sock.settimeout(2)
    while not found["url"]:
        try:
            data, addr = sock.recvfrom(4096)
            payload = json.loads(data.decode("utf-8"))
            if payload.get("magic") != MAGIC:
                continue
            # 只要 Mac 上那份服务发的广播
            if payload.get("host") not in (None, "mac"):
                continue
            url = payload.get("url")
            ips = payload.get("ips") or []
            if not url and ips:
                url = f"http://{ips[0]}:{PORT}/"
            on_found(url, f"广播 {addr[0]}")
        except socket.timeout:
            continue
        except Exception:
            continue
    sock.close()


def current_subnet() -> str:
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("192.168.0.1", 8000))
        local = s.getsockname()[0]
        s.close()
        return ".".join(local.split(".")[:3]) + "."
    except Exception:
        return "192.168.0."


def try_host(host: str):
    if found["url"]:
        return
    url = f"http://{host}:{PORT}/"
    on_found(url, "网段扫描")


def scan_subnet():
    prefix = current_subnet()
    print(f"扫描网段 {prefix}1-254（HTTP {PORT}）…")
    threads = []
    for i in range(1, 255):
        host = f"{prefix}{i}"
        t = threading.Thread(target=try_host, args=(host,), daemon=True)
        t.start()
        threads.append(t)
        if len(threads) >= 32:
            [x.join() for x in threads]
            threads = []
            if found["url"]:
                return
    [x.join() for x in threads]


def main():
    global args
    parser = argparse.ArgumentParser(description="自动嗅探局域网显示器切换服务（Mac）")
    parser.add_argument("--open", action="store_true", help="发现后自动打开浏览器")
    parser.add_argument("--scan", action="store_true", help="同时扫描网段兜底")
    args = parser.parse_args()

    t = threading.Thread(target=listen_broadcast, daemon=True)
    t.start()

    if args.scan:
        # 先给广播 2~3 秒机会，没等到再扫网段
        t.join(timeout=3)
        if not found["url"]:
            scan_subnet()
    else:
        print("监听 UDP 8001 广播中…（按 Ctrl+C 退出）")
        t.join(timeout=10)
        if not found["url"]:
            print("未收到广播，可加 --scan 扫描网段兜底。")

    if not found["url"]:
        sys.exit(1)


if __name__ == "__main__":
    main()