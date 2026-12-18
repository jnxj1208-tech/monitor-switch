#!/bin/bash
# 本地构建未签名 IPA（需要完整版 Xcode，不是只有命令行工具）
# 用法：./build.sh
set -e
cd "$(dirname "$0")"

if ! xcodebuild -version >/dev/null 2>&1; then
  echo "❌ 未检测到完整版 Xcode：请先从 App Store 安装 Xcode，然后执行"
  echo "   sudo xcode-select -s /Applications/Xcode.app/Contents/Developer"
  exit 1
fi

if [ ! -d MonitorSwitch.xcodeproj ]; then
  if ! command -v xcodegen >/dev/null 2>&1; then
    echo "未找到 xcodegen，尝试用 Homebrew 安装…"
    brew install xcodegen
  fi
  xcodegen generate
fi

xcodebuild \
  -project MonitorSwitch.xcodeproj \
  -scheme MonitorSwitch \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
  build

rm -rf dist
mkdir -p dist/Payload
cp -R build/Build/Products/Release-iphoneos/MonitorSwitch.app dist/Payload/
(cd dist && zip -qry MonitorSwitch-unsigned.ipa Payload)

echo
echo "✅ 已生成：$(pwd)/dist/MonitorSwitch-unsigned.ipa"
echo "下一步：用 AltStore / SideStore 打开该 ipa 安装（首次需数据线连电脑 + 手机开启开发者模式）"
