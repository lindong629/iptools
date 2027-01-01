#!/bin/bash
# 构建 macOS 版 IP 切换器（.app）
set -e
cd "$(dirname "$0")"

APP_NAME="IP切换器"
BUNDLE="$APP_NAME.app"

echo "==> 编译 Swift 源码"
swiftc -O -swift-version 5 main.swift -o "$APP_NAME"

echo "==> 组装 app bundle"
rm -rf "$BUNDLE"
mkdir -p "$BUNDLE/Contents/MacOS" "$BUNDLE/Contents/Resources"
cp "$APP_NAME" "$BUNDLE/Contents/MacOS/$APP_NAME"
[ -f AppIcon.icns ] && cp AppIcon.icns "$BUNDLE/Contents/Resources/AppIcon.icns"
[ -f ../data/oui.csv ] && cp ../data/oui.csv "$BUNDLE/Contents/Resources/oui.csv"

cat > "$BUNDLE/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleName</key><string>IP切换器</string>
	<key>CFBundleDisplayName</key><string>IP 切换器</string>
	<key>CFBundleExecutable</key><string>IP切换器</string>
	<key>CFBundleIdentifier</key><string>com.lindong.ipswitcher</string>
	<key>CFBundleVersion</key><string>2.4</string>
	<key>CFBundleShortVersionString</key><string>2.4</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleIconFile</key><string>AppIcon</string>
	<key>LSMinimumSystemVersion</key><string>11.0</string>
	<key>NSHighResolutionCapable</key><true/>
	<key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
	<key>NSPrincipalClass</key><string>NSApplication</string>
	<key>NSAppleEventsUsageDescription</key><string>用于在 iTerm 或终端里打开已配置的 SSH 登录会话（ssh 别名）。</string>
	<key>NSAppTransportSecurity</key>
	<dict>
		<key>NSExceptionDomains</key>
		<dict>
			<key>ip-api.com</key>
			<dict>
				<key>NSExceptionAllowsInsecureHTTPLoads</key><true/>
			</dict>
		</dict>
	</dict>
</dict>
</plist>
EOF

echo "==> 本地签名"
codesign --force --sign - "$BUNDLE"

echo "完成：$(pwd)/$BUNDLE"
