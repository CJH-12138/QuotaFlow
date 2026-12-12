#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="$1"
IDENTITY="$2"
WIDGET="$OUT/QuotaFlowWidget.appex"
mkdir -p "$WIDGET/Contents/MacOS"
/usr/bin/swiftc -O -parse-as-library -swift-version 5 -application-extension \
    -target "$(uname -m)-apple-macos26.0" Sources/QuotaFlow/WidgetSnapshot.swift Widget/QuotaWidget.swift \
    -o "$WIDGET/Contents/MacOS/QuotaFlowWidget"
codesign --force --timestamp=none --sign "$IDENTITY" "$WIDGET/Contents/MacOS/QuotaFlowWidget"
TEAM="$(codesign -dv "$WIDGET/Contents/MacOS/QuotaFlowWidget" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
[[ "$TEAM" =~ ^[A-Z0-9]{10}$ ]] || { echo 'A local Apple Development identity with a team is required for WidgetKit';exit 1; }
GROUP="$TEAM.local.quotaflow.island"
echo "$GROUP" > "$OUT/group"
cat > "$WIDGET/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.quotaflow.island.widget</string>
<key>CFBundleName</key><string>QuotaFlowWidget</string>
<key>CFBundleDisplayName</key><string>余量</string>
<key>CFBundleExecutable</key><string>QuotaFlowWidget</string>
<key>CFBundlePackageType</key><string>XPC!</string>
<key>CFBundleShortVersionString</key><string>0.9.0</string>
<key>CFBundleVersion</key><string>9</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>QuotaFlowGroup</key><string>$GROUP</string>
<key>NSExtension</key><dict><key>NSExtensionPointIdentifier</key><string>com.apple.widgetkit-extension</string></dict>
</dict></plist>
PLIST
for target in app widget;do
  {
    echo '<plist version="1.0"><dict>'
    if [[ "$target" == widget ]];then echo '<key>com.apple.security.app-sandbox</key><true/>';fi
    echo "<key>com.apple.security.application-groups</key><array><string>$GROUP</string></array>"
    echo '</dict></plist>'
  } > "$OUT/$target.entitlements"
done
codesign --force --timestamp=none --sign "$IDENTITY" --entitlements "$OUT/widget.entitlements" "$WIDGET"
codesign --verify --strict "$WIDGET"
