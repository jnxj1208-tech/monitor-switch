#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
显示器切换服务自动嗅探脚本（Mac 端）
- 监听 UDP 8001 广播，自动发现 Windows 上的切换服务；
- 收到广播后直接打印网页地址；带 --open 参数时自动用默认浏览器打开；
- 也会扫描局域网常见网段，作为广播收不到时的兜底。
用法：
    python3 discover_monitor_switch.py          # 监听广播，发现后打印地址
    python3 discover_monitor_switch.py --open    # 发现后自动打开浏览器
    python3 discover_monitor_switch.py --scan    # 同时扫描网段兜底
"""

import argparse
import json
import socket
import subprocess
import sys
import threading
import urllib.request

PORT = 8000
DISCOVERY_PORT = 8001
MAGIC = "MONITOR_SWITCH_DISCOVERY"

found = {"url": None}
lock = threading.Lock()


def lookup(url: str) -> bool:
    """访问 /status 验证服务在线。"""
    try:
        with urllib.request.urlopen(url.rstrip("/") + "/status", timeout=2) as resp:
            data = json.loads(resp.read().decode("utf-8"))
            return bool(data.get("ok"))
    except Exception:
        return False


def on_found(payload: dict):
    url = payload.get("url")
    ips = payload.get("ips") or []
    if not url and ips:
        url = f"http://{ips[0]}:{PORT}/"
    if not url:
        return
    with lock:
        if found["url"]:
            return
        found["url"] = url
    print(f"\n✅ 发现显示器切换服务：{url}")
    if args.open:
        subprocess.run(["open", url])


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
            if payload.get("magic") == MAGIC:
                on_found(payload)
        except socket.timeout:
            continue
        except Exception:
            continue
    sock.close()


def current_subnet() -> str:
    """取本机 en0 所在网段前缀，兜底扫描用。"""
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("192.168.0.1", 8000))
        local = s.getsockname()[0]
        s.close()
        return ".".join(local.split(".")[:3]) + "."
    except Exception:
        return "192.168.0."


def scan_subnet():
    prefix = current_subnet()
    print(f"扫描网段 {prefix}1-254（HTTP {PORT}）…")
    threads = []
    for i in range(1, 255):
        host = f"{prefix}{i}"
        t = threading.Thread(target=lambda h=host: try_host(h), daemon=True)
        t.start()
        threads.append(t)
        if len(threads) >= 32:
            [x.join() for x in threads]
            threads = []
    if threads:
        [x.join() for x in threads]


def try_host(host: str):
    if found["url"]:
        return
    url = f"http://{host}:{PORT}/"
    if lookup(url):
        on_found({"url": url})


def main():
    global args
    parser = argparse.ArgumentParser(description="自动嗅探局域网显示器切换服务")
    parser.add_argument("--open", action="store_true", help="发现后自动打开浏览器")
    parser.add_argument("--scan", action="store_true", help="扫描网段兜底（广播收不到时用）")
    args = parser.parse_args()

    t = threading.Thread(target=listen_broadcast, daemon=True)
    t.start()

    if args.scan:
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
