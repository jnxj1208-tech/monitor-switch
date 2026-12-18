#!/usr/bin/env python3
"""
从母版 app-icon.png 一次性派生三端全部图标，保证桌面（macOS/Windows）与 iOS 同一套 logo。

用法（仓库根目录）：
    python assets/icons/regenerate_icons.py

产物：
  桌面端 apps/desktop/src-tauri/icons/
    32x32.png · 64x64.png · 128x128.png · 128x128@2x.png · icon.png
    icon.icns（macOS，10 档尺寸）· icon.ico（Windows，7 档尺寸）
  iOS    ios/MonitorSwitch/Assets.xcassets/AppIcon.appiconset/AppIcon.png（1024×1024）
"""

import io
import struct
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
MASTER = ROOT / "assets" / "icons" / "app-icon.png"
DESKTOP = ROOT / "apps" / "desktop" / "src-tauri" / "icons"
IOS = (
    ROOT
    / "ios"
    / "MonitorSwitch"
    / "Assets.xcassets"
    / "AppIcon.appiconset"
    / "AppIcon.png"
)

# (OSType, 像素尺寸) —— 覆盖 macOS iconset 全部 10 档（含非 Retina 基础档）
ICNS_ENTRIES = [
    (b"icp4", 16),
    (b"icp5", 32),
    (b"ic11", 32),   # 16@2x
    (b"icp6", 64),
    (b"ic12", 64),   # 32@2x
    (b"ic07", 128),
    (b"ic13", 256),  # 128@2x
    (b"ic08", 256),
    (b"ic14", 512),  # 256@2x
    (b"ic09", 512),
    (b"ic10", 1024), # 512@2x
]

ICO_SIZES = [16, 24, 32, 48, 64, 128, 256]

DESKTOP_PNGS = {
    "32x32.png": 32,
    "64x64.png": 64,
    "128x128.png": 128,
    "128x128@2x.png": 256,
    "icon.png": 512,
}

# macOS 菜单栏模板图：透明底 + 白色字形，alpha 由母版亮度提取
TRAY_TEMPLATE = "tray-template.png"
TRAY_SIZE = 32


def load_master() -> Image.Image:
    im = Image.open(MASTER).convert("RGB")
    if im.size[0] != im.size[1]:
        raise SystemExit(f"母版必须是正方形，当前 {im.size}")
    return im


def resize(im: Image.Image, size: int) -> Image.Image:
    return im.resize((size, size), Image.LANCZOS)


def write_icns(im: Image.Image, path: Path) -> None:
    entries = []
    for ostype, size in ICNS_ENTRIES:
        payload = io.BytesIO()
        resize(im, size).save(payload, "png")
        body = payload.getvalue()
        entries.append((ostype, 8 + len(body), body))

    toc_entries = b"".join(
        ostype + struct.pack(">I", total_len) for ostype, total_len, _ in entries
    )
    body = b"".join(
        ostype + struct.pack(">I", total_len) + body for ostype, total_len, body in entries
    )
    toc_len = 8 + len(toc_entries)
    total = 8 + toc_len + len(body)
    path.write_bytes(
        b"icns" + struct.pack(">I", total) + b"TOC " + struct.pack(">I", toc_len) + toc_entries + body
    )


def write_tray_template(master: Image.Image, path: Path) -> None:
    small = resize(master, TRAY_SIZE).convert("RGB")
    out = Image.new("RGBA", (TRAY_SIZE, TRAY_SIZE), (255, 255, 255, 0))
    sp = small.load()
    op = out.load()
    for y in range(TRAY_SIZE):
        for x in range(TRAY_SIZE):
            r, g, b = sp[x, y]
            lum = (0.299 * r + 0.587 * g + 0.114 * b) / 255.0
            # 背景近黑 → 0；字形亮部 → 255；蓝色光点取中段
            alpha = max(0.0, min(1.0, (lum - 0.18) / 0.5))
            op[x, y] = (255, 255, 255, round(alpha * 255))
    out.save(path)


def main() -> None:
    master = load_master()
    DESKTOP.mkdir(parents=True, exist_ok=True)

    for name, size in DESKTOP_PNGS.items():
        # tauri-build 校验 bundle.icon 内的 PNG 必须为 RGBA
        resize(master, size).convert("RGBA").save(DESKTOP / name)

    write_tray_template(master, DESKTOP / TRAY_TEMPLATE)

    # Windows ico：Pillow 内置多尺寸容器
    ico_src = resize(master, 256)
    ico_src.save(DESKTOP / "icon.ico", sizes=[(s, s) for s in ICO_SIZES])

    # macOS icns：手工写全 10 档
    write_icns(master, DESKTOP / "icon.icns")

    # iOS 1024（不透明，RGB）
    IOS.parent.mkdir(parents=True, exist_ok=True)
    resize(master, 1024).save(IOS, "png")

    print("图标已重新生成：")
    for p in sorted(DESKTOP.iterdir()):
        if p.is_file():
            print(f"  {p.relative_to(ROOT)}  {p.stat().st_size} B")
    print(f"  {IOS.relative_to(ROOT)}  {IOS.stat().st_size} B")


if __name__ == "__main__":
    main()
