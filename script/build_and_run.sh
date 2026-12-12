#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd -P)"
APP="$ROOT/dist/QuotaFlow.app"
BIN="$APP/Contents/MacOS/QuotaFlow"
MODE="${1:-run}"
CONFIG=release
case "$MODE" in
    --debug) CONFIG=debug ;;
    run|--verify|--logs|--telemetry|--build-only) ;;
    *) echo "Usage: $0 [--build-only|--debug|--verify|--logs|--telemetry]" >&2; exit 2 ;;
esac

swift build -c "$CONFIG" --product QuotaFlow
BUILD="$(swift build -c "$CONFIG" --show-bin-path)"
WIDGET_BUILD="$ROOT/.build/widget"
SIGN_ID="${QUOTAFLOW_SIGN_ID:-}"
if [[ -z "$SIGN_ID" ]]; then
    SIGN_ID="$(security find-identity -v -p codesigning | awk '/"Apple Development:/{id=$2; n++}END{if(n==1) print id}')"
fi
if [[ -n "$SIGN_ID" && "$SIGN_ID" != "-" ]]; then
    script/build_widget.sh "$WIDGET_BUILD" "$SIGN_ID"
else
    SIGN_ID="-"
    echo "Using local ad-hoc signature, live desktop panel only."
fi
own_pid() {
    /bin/ps -axo pid=,comm= | /usr/bin/awk -v target="$BIN" '{p=$1; sub(/^ *[0-9]+ +/, ""); if ($0==target) print p}'
}
if [[ "$MODE" != --build-only ]]; then
    for pid in $(own_pid); do kill -TERM "$pid"; done
    for _ in {1..30}; do [[ -z "$(own_pid)" ]] && break; sleep 0.1; done
    if [[ -n "$(own_pid)" ]]; then echo "QuotaFlow is still running" >&2; exit 1; fi
fi

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
mkdir -p "$APP/Contents/Resources/Marks"
cp "$ROOT"/Resources/Marks/*.svg "$APP/Contents/Resources/Marks/"
if [[ ! -e "$APP/Contents/Resources/QuotaFlow.icns" || script/icon.swift -nt "$APP/Contents/Resources/QuotaFlow.icns" ]]; then
    swift script/icon.swift "$ROOT/.build/QuotaFlow.iconset"
    /usr/bin/iconutil -c icns "$ROOT/.build/QuotaFlow.iconset" -o "$APP/Contents/Resources/QuotaFlow.icns"
fi
cp "$BUILD/QuotaFlow" "$BIN.new"
mv "$BIN.new" "$BIN"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
<key>CFBundleIdentifier</key><string>local.quotaflow.island</string>
<key>CFBundleExecutable</key><string>QuotaFlow</string>
<key>CFBundleName</key><string>QuotaFlow</string>
<key>CFBundleDisplayName</key><string>余量</string>
<key>CFBundleIconFile</key><string>QuotaFlow.icns</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
<key>CFBundleShortVersionString</key><string>0.9.0</string>
<key>CFBundleVersion</key><string>9</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSUIElement</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST
PLUGIN="$APP/Contents/PlugIns/QuotaFlowWidget.appex"
if [[ -d "$PLUGIN" ]]; then
    mv "$PLUGIN" "$ROOT/.build/previous-widget-$$.appex"
fi
if [[ "$SIGN_ID" != "-" ]]; then
    mkdir -p "$APP/Contents/PlugIns"
    ditto "$WIDGET_BUILD/QuotaFlowWidget.appex" "$PLUGIN"
    plutil -insert QuotaFlowGroup -string "$(cat "$WIDGET_BUILD/group")" "$APP/Contents/Info.plist"
    /usr/bin/codesign --force --timestamp=none --sign "$SIGN_ID" --entitlements "$WIDGET_BUILD/app.entitlements" "$APP"
else
    /usr/bin/codesign --force --sign - "$APP"
fi
/usr/bin/codesign --verify --strict --deep "$APP"
if [[ "$MODE" == --build-only ]]; then exit; fi
if [[ "$MODE" == --debug ]]; then exec /usr/bin/lldb -- "$BIN"; fi
if [[ -n "${CODEX_HOME:-}" ]]; then
    /usr/bin/open -n --env "CODEX_HOME=$CODEX_HOME" "$APP"
else
    /usr/bin/open -n "$APP"
fi
case "$MODE" in
    --verify)
        sleep 2
        pid="$(own_pid)"
        [[ -n "$pid" ]] || { echo 'Launch failed' >&2; exit 1; }
        echo "QuotaFlow running (PID $pid)" ;;
    --logs) exec /usr/bin/log stream --info --style compact --predicate 'process == "QuotaFlow"' ;;
    --telemetry) exec /usr/bin/log stream --info --style compact --predicate 'subsystem == "local.quotaflow.island"' ;;
esac
