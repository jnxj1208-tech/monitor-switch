# -*- coding: utf-8 -*-
"""Windows 双击入口：无参数时自动执行 --open --scan。"""
import sys
from discover_monitor_switch import main

if __name__ == "__main__":
    if len(sys.argv) == 1:
        sys.argv.extend(["--open", "--scan"])
    main()