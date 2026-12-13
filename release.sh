#!/bin/zsh
# Builds a signed disk image for sharing: ./release.sh "Developer ID Application: Your Name (TEAMID)"
# Add a notarytool keychain profile name as the second argument to notarize it too.
set -e
cd "$(dirname "$0")"
ID="$1"; PROFILE="$2"
[ -n "$ID" ] || { echo "usage: ./release.sh <signing identity> [notarytool profile]"; exit 1; }
./build.sh "build/Wheels Up.app"
codesign --force --options runtime --timestamp --entitlements WheelsUp.entitlements --sign "$ID" "build/Wheels Up.app"
rm -rf build/dmg build/WheelsUp.dmg && mkdir -p build/dmg
cp -R "build/Wheels Up.app" build/dmg/ && ln -s /Applications build/dmg/Applications
hdiutil create -volname "Wheels Up" -srcfolder build/dmg -ov -format UDZO build/WheelsUp.dmg >/dev/null
codesign --force --timestamp --sign "$ID" build/WheelsUp.dmg
if [ -n "$PROFILE" ]; then
  xcrun notarytool submit build/WheelsUp.dmg --keychain-profile "$PROFILE" --wait
  xcrun stapler staple build/WheelsUp.dmg
fi
echo "Built build/WheelsUp.dmg"
