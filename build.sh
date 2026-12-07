#!/bin/sh
# Builds FocusBlock.app (menu-bar only) into ./build. Usage: ./build.sh [--install]
set -e
cd "$(dirname "$0")"
APP=build/FocusBlock.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
swiftc -O -parse-as-library -target arm64-apple-macos14.0 Sources/main.swift -o "$APP/Contents/MacOS/FocusBlock"
cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.focusblock</string>
  <key>CFBundleName</key><string>FocusBlock</string>
  <key>CFBundleExecutable</key><string>FocusBlock</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>FocusBlock reads your browser's current tab to block distracting sites during work blocks.</string>
</dict></plist>
EOF
codesign --force --sign - "$APP"
"$APP/Contents/MacOS/FocusBlock" --selftest
if [ "$1" = "--install" ]; then
  rm -rf /Applications/FocusBlock.app && cp -R "$APP" /Applications/ && open /Applications/FocusBlock.app
fi
if [ "$1" = "--dmg" ]; then
  rm -rf build/dmg build/FocusBlock.dmg && mkdir build/dmg
  cp -R "$APP" build/dmg/ && ln -s /Applications build/dmg/Applications
  hdiutil create -volname FocusBlock -srcfolder build/dmg -format UDZO -ov build/FocusBlock.dmg
  rm -rf build/dmg
fi
