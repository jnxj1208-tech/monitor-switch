#!/bin/bash
# 重新构建带 -P（VCP 0xD6 电源控制）的 ddcctl（仅 Intel Mac；Apple Silicon 请用 m1ddc 方案）
set -e
cd "$(dirname "$0")"
TMP=$(mktemp -d)
curl -fL https://github.com/kfix/ddcctl/archive/refs/tags/v1.tar.gz | tar -xz -C "$TMP"
cd "$TMP/ddcctl-1"
patch -p1 < "$OLDPWD/ddcctl-power.patch"
make
cp bin/release/ddcctl "$OLDPWD/ddcctl"
chmod +x "$OLDPWD/ddcctl"
echo "已生成 $(pwd)/$OLDPWD/ddcctl -> $OLDPWD/ddcctl"
