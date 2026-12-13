#!/bin/zsh
# Builds WheelsUp.app in this folder.
set -e
cd "$(dirname "$0")"
swift build -c release
APP="${1:-WheelsUp.app}"
rm -rf "$APP" && mkdir -p "$APP"/Contents/MacOS
cp .build/release/WheelsUp "$APP"/Contents/MacOS/
cat > "$APP"/Contents/Info.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>WheelsUp</string>
<key>CFBundleIdentifier</key><string>local.wheelsup</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleName</key><string>Wheels Up</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSAppleEventsUsageDescription</key><string>Wheels Up starts and pauses Spotify for your flight.</string>
<key>NSCalendarsFullAccessUsageDescription</key><string>Wheels Up reads today's events to find your focus blocks. Nothing leaves this Mac.</string>
</dict></plist>
PLIST
mkdir -p "$APP"/Contents/Resources/Models
cp logo/AppIcon.icns "$APP"/Contents/Resources/
cp Models/*.obj Models/*.mtl Models/*.png "$APP"/Contents/Resources/Models/
codesign --force --sign - "$APP"
echo "Built $APP"
