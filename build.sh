#!/bin/zsh
# Build Dictate.app and install it to ~/Applications.
set -e
cd "$(dirname "$0")"
APP=build/Dictate.app
rm -rf build && mkdir -p $APP/Contents/MacOS $APP/Contents/Resources
swiftc -O -swift-version 5 -target arm64-apple-macos26 Sources/main.swift -o $APP/Contents/MacOS/Dictate \
  -framework AppKit -framework AVFoundation -framework ApplicationServices -framework Security -framework SwiftUI -framework Combine -framework Speech
cat > $APP/Contents/Info.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>dev.karimarafa.dictate</string>
  <key>CFBundleName</key><string>Dictate</string>
  <key>CFBundleExecutable</key><string>Dictate</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSUIElement</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>Dictate checks whether the current browser tab is T3 so it only auto-sends there.</string>
  <key>NSMicrophoneUsageDescription</key><string>Dictate records your voice while the dictation key is active.</string>
</dict></plist>
PLIST
codesign --force --sign "Dictate Local Signing" $APP
pkill -x Dictate || true
rm -rf ~/Applications/Dictate.app && cp -R $APP ~/Applications/
echo "installed ~/Applications/Dictate.app"
