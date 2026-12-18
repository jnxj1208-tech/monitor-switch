#!/usr/bin/env python3
"""地址同步代理：让 Mac 只在「本机局域网地址变化」时才推送一次，而不是每 30 秒上报。

行为（设计文档 §flow 判定表）：
  1. 启动时取一次云端记录，与本机 IP 比对：
       - 一致 → 什么都不做（云端已经是正确的）
       - 不一致 → POST /register 推送一次
  2. 之后每 5 秒只做本地检查（读网卡地址，零网络开销）；
     只有 IP 真的变了才再推送一次。
  3. 推送失败保留 last_pushed，下一轮自动重试。

配置（不写进仓库，放本机）：
  ~/Library/Application Support/MonitorSwitch/agent.json
  { "worker": "https://switch.tiaogou.shop", "token": "<TOKEN>", "port": 8000 }
"""
from __future__ import annotations

import json
import os
import socket
import sys
import time
import urllib.error
import urllib.request

CONF_DIR = os.path.expanduser("~/Library/Application Support/MonitorSwitch")
CONF_PATH = os.path.join(CONF_DIR, "agent.json")
CHECK_INTERVAL = 5.0
PROBE_TARGETS = [("223.5.5.5", 80), ("8.8.8.8", 80)]


def load_conf() -> dict:
    try:
        with open(CONF_PATH, "r", encoding="utf-8") as f:
            return json.load(f)
    except FileNotFoundError:
        return {}


def lan_ip() -> str | None:
    for host, port in PROBE_TARGETS:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        try:
            s.connect((host, port))
            ip = s.getsockname()[0]
            if ip and not ip.startswith("127."):
                return ip
        except OSError:
            continue
        finally:
            s.close()
    return None


def http_json(url: str, payload: dict | None = None, token: str | None = None,
              timeout: float = 6.0) -> dict:
    data = None
    headers = {"accept": "application/json", "User-Agent": "MonitorSwitch/2.0"}
    if payload is not None:
        data = json.dumps(payload).encode()
        headers["content-type"] = "application/json"
    if token:
        headers["authorization"] = "Bearer " + token
    req = urllib.request.Request(url, data=data, headers=headers,
                                 method="POST" if data else "GET")
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode() or "{}")


def log(msg: str) -> None:
    print(time.strftime("%H:%M:%S"), msg, flush=True)


class Syncer:
    def __init__(self) -> None:
        conf = load_conf()
        self.worker = str(conf.get("worker") or "https://switch.tiaogou.shop").rstrip("/")
        self.token = str(conf.get("token") or "")
        self.port = int(conf.get("port") or 8000)
        self.pushed_ip: str | None = None

    def cloud_record(self) -> dict | None:
        try:
            return http_json(self.worker + "/api/address")
        except urllib.error.HTTPError as e:
            if e.code == 404:
                return None
            log(f"云端查询失败 HTTP {e.code}")
        except Exception as e:  # noqa: BLE001
            log(f"云端查询异常：{e}")
        return None

    def push(self, ip: str, reason: str) -> bool:
        if not self.token:
            log("缺少 token，无法推送（见 agent.json）")
            return False
        try:
            http_json(self.worker + "/register", {"ip": ip, "port": self.port}, self.token)
            self.pushed_ip = ip
            log(f"已推送 {ip}:{self.port}（{reason}）")
            return True
        except Exception as e:  # noqa: BLE001
            log(f"推送失败：{e}")
            return False

    def start(self) -> None:
        ip = lan_ip()
        if not ip:
            log("读不到局域网地址，稍后重试")
        else:
            rec = self.cloud_record()
            remote = (rec.get("ip") or None) if rec else None
            stale = bool(rec and rec.get("stale", True))
            if remote == ip and not stale:
                self.pushed_ip = ip
                log(f"云端已是 {ip}，无需推送")
            else:
                reason = "记录过期" if stale else f"云端 {remote or '空'} ≠ 本机 {ip}"
                log(f"{reason}，推送一次")
                self.push(ip, "启动比对")

        while True:
            time.sleep(CHECK_INTERVAL)
            cur = lan_ip()
            if not cur:
                continue
            if cur != self.pushed_ip:
                self.push(cur, "本机地址变化")


if __name__ == "__main__":
    try:
        Syncer().start()
    except KeyboardInterrupt:
        sys.exit(0)