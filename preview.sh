#!/bin/bash
# Standalone sandboxed preview. No extension or developer account required.
set -eu
cd "$(dirname "$0")"
app="$PWD/.build/LensLayer Preview.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
xcrun actool App/LensLayer.icon --compile "$app/Contents/Resources" --app-icon LensLayer \
    --platform macosx --target-device mac --minimum-deployment-target 14.0 \
    --output-partial-info-plist .build/PreviewIcon.plist
xcrun swiftc -O -parse-as-library App/*.swift Shared/*.swift -o "$app/Contents/MacOS/LensLayer"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.jgerth.LensLayer.Preview</string>
<key>CFBundleExecutable</key><string>LensLayer</string>
<key>CFBundleName</key><string>LensLayer Preview</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>NSCameraUsageDescription</key><string>Preview your selected camera with a watermark.</string>
</dict></plist>
PLIST
/usr/libexec/PlistBuddy -c 'Merge .build/PreviewIcon.plist' "$app/Contents/Info.plist"
cp LICENSE THIRD_PARTY_LICENSE.txt "$app/Contents/Resources/"
cp App/LensLayer.entitlements .build/Preview.entitlements
/usr/libexec/PlistBuddy -c 'Delete :com.apple.security.application-groups' .build/Preview.entitlements
/usr/libexec/PlistBuddy -c 'Delete :com.apple.developer.system-extension.install' .build/Preview.entitlements
codesign --force -s - --entitlements .build/Preview.entitlements "$app"
open "$app"
