#!/bin/zsh
# Build Dictate.app and install it to ~/Applications.
# NO_INSTALL=1 ./build.sh builds, bundles and signs build/Dictate.app only: no kill, no install.
set -e
cd "$(dirname "$0")"
APP=build/Dictate.app
rm -rf build && mkdir -p $APP/Contents/MacOS $APP/Contents/Resources
swift build -c release --arch arm64 --product Dictate
cp .build/arm64-apple-macosx/release/Dictate $APP/Contents/MacOS/Dictate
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
  <key>NSAppleEventsUsageDescription</key><string>Dictate reads the current browser tab's address so it can press Enter only on sites you chose.</string>
  <key>NSMicrophoneUsageDescription</key><string>Dictate records your voice while the dictation key is active.</string>
</dict></plist>
PLIST
codesign --force --sign "Dictate Local Signing" $APP
if [[ -n "$NO_INSTALL" ]]; then echo "built $APP (not installed)"; exit 0; fi
pkill -x Dictate || true
rm -rf ~/Applications/Dictate.app && cp -R $APP ~/Applications/
echo "installed ~/Applications/Dictate.app"
