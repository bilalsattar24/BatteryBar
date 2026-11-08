#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release --product BatteryBar
APP="BatteryBar.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp ".build/release/BatteryBar" "$APP/Contents/MacOS/BatteryBar"
cp "Resources/Info.plist" "$APP/Contents/Info.plist"
codesign --force --sign - "$APP" >/dev/null
echo "Built $APP"
