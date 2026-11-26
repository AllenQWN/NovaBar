#!/bin/bash
# 将 NovaBar 编译并打包成 build/NovaBar.app（菜单栏应用）
# 用法：./Scripts/make_app.sh
set -euo pipefail
cd "$(dirname "$0")/.."

echo "→ 编译 ..."
"$(dirname "$0")/build.sh"

BIN=".build/release/NovaBar"
APP_DIR="build/NovaBar.app"
CONTENTS="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS/MacOS"

mkdir -p "$MACOS_DIR" "$CONTENTS/Resources"
cp "$BIN" "$MACOS_DIR/NovaBar"

# 应用图标
if [ -f "assets/AppIcon.icns" ]; then
  cp "assets/AppIcon.icns" "$CONTENTS/Resources/AppIcon.icns"
fi

cat > "$CONTENTS/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>NovaBar</string>
    <key>CFBundleDisplayName</key><string>NovaBar</string>
    <key>CFBundleIdentifier</key><string>app.novabar.NovaBar</string>
    <key>CFBundleVersion</key><string>1.0.0</string>
    <key>CFBundleShortVersionString</key><string>1.0.0</string>
    <key>CFBundleExecutable</key><string>NovaBar</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>LSMinimumSystemVersion</key><string>26.5</string>
    <key>LSUIElement</key><true/>
    <key>NSHumanReadableCopyright</key><string>Copyright © 2026 Allen. All rights reserved.</string>
</dict>
</plist>
PLIST

# 用开发证书签名，而不是 ad-hoc。
#
# ad-hoc 签名没有证书，Keychain 只能用 cdhash（二进制哈希）识别应用身份，
# 每次重新编译哈希都变，系统就当成另一个程序，反复弹「输入钥匙串密码」。
# （即使把 designated requirement 改成只认 bundle identifier 也没用，
#   因为 Keychain 的 ACL 对无证书签名仍然退回到 cdhash 校验。）
# 用开发证书签名后，Keychain 记录的是证书身份，证书不变，重新编译身份就不变，
# 授权一次即长期有效。
SIGN_IDENTITY="Apple Development: Qu Allen (K857F5XXR4)"

if security find-identity -v -p codesigning | grep -q "$SIGN_IDENTITY"; then
  codesign --force --sign "$SIGN_IDENTITY" \
    --identifier app.novabar.NovaBar \
    --timestamp=none \
    "$APP_DIR"
else
  echo "⚠️  未找到开发证书，退回 ad-hoc 签名（钥匙串会反复弹授权）"
  codesign --force --sign - \
    --identifier app.novabar.NovaBar \
    -r='designated => identifier "app.novabar.NovaBar"' \
    "$APP_DIR"
fi

echo "✅ 已生成 $APP_DIR"
echo "   启动: open build/NovaBar.app"
