#!/bin/zsh
# Build Dictate.app, sign it with "Dictate Local Signing", and install it to ~/Applications.
#
#   ./build.sh                     build, sign, quit the running Dictate, install to ~/Applications
#   NO_INSTALL=1 ./build.sh        build and sign build/Dictate.app only: no quit, no install
#   ./build.sh release <version> [--publish]
#                                  a release (never installs): build, zip to releases/Dictate.zip, sign it for
#                                  Sparkle into releases/appcast.xml, then print the `gh release create` command
#                                  and stop. With --publish it asks, then runs that command itself.
#
# A fork can build without editing this script: DICTATE_IDENTITY (the signing certificate's name) and
# DICTATE_REPO (owner/name on GitHub, which also sets the update feed) override the defaults below.
#
# Updates: the Sparkle public EdDSA key comes from $SPARKLE_PUBLIC_KEY, else from sparkle-public-key.txt
# (one line, git-ignored). Without it the app has no update feed (About says updates aren't configured) and
# a release refuses to run. generate_appcast signs with the private key in the login Keychain, or with
# $SPARKLE_PRIVATE_KEY_FILE (an exported copy) when set. README, "Building releases", has the setup.
set -e
cd "$(dirname "$0")"
APP=build/Dictate.app
IDENTITY="${DICTATE_IDENTITY:-Dictate Local Signing}"
REPO="${DICTATE_REPO:-KarimUOB/dictate}"
FEED="https://github.com/$REPO/releases/latest/download/appcast.xml"
SPARKLE_BIN=.build/artifacts/sparkle/Sparkle/bin

RELEASE=
PUBLISH=
if [[ $1 == release ]]; then
  RELEASE=$2
  if [[ ! $RELEASE =~ '^[0-9]+\.[0-9]+(\.[0-9]+)?$' ]]; then
    echo "usage: ./build.sh release <version> [--publish]   (a version like 0.9.1)" >&2; exit 1
  fi
  if [[ -n $3 && $3 != --publish ]]; then echo "unknown option: $3" >&2; exit 1; fi
  if [[ $3 == --publish ]]; then PUBLISH=1; fi
elif [[ -n $1 ]]; then
  echo "unknown command: $1 (use ./build.sh, NO_INSTALL=1 ./build.sh or ./build.sh release <version>)" >&2; exit 1
fi

KEY=$SPARKLE_PUBLIC_KEY
if [[ -z $KEY && -f sparkle-public-key.txt ]]; then KEY=$(tr -d ' \t\r\n' < sparkle-public-key.txt); fi
if [[ -n $KEY && ! $KEY =~ '^[A-Za-z0-9+/]{43}=$' ]]; then
  echo "the Sparkle public key isn't a key (expected the 44 characters generate_keys prints)" >&2; exit 1
fi

if [[ -n $RELEASE ]]; then
  if [[ -z $KEY ]]; then
    echo "release: no Sparkle public key. Set SPARKLE_PUBLIC_KEY or create sparkle-public-key.txt (README, Building releases)." >&2; exit 1
  fi
  if [[ -n $(git status --porcelain) ]]; then
    echo "release: commit (or remove) your changes and untracked files first: the build number is the commit count" >&2; exit 1
  fi
  # Every release says what is in it: the notes show in the update window, on the GitHub release and in What's new.
  NOTES=$(grep -m1 '[^[:space:]]' releases/Dictate.md 2>/dev/null || true)
  if [[ -z $NOTES ]]; then
    echo "release: write what's new in releases/Dictate.md first (one \"- **Title.** What changed.\" line per change)." >&2; exit 1
  fi
  if [[ -f releases/appcast.xml ]] && ! grep -qF "<sparkle:shortVersionString>$RELEASE<" releases/appcast.xml && grep -qF -- "$NOTES" releases/appcast.xml; then
    echo "release: releases/Dictate.md still has an earlier release's notes. Rewrite it for $RELEASE." >&2; exit 1
  fi
  if [[ -n $NO_INSTALL ]]; then echo "(a release never installs; NO_INSTALL isn't needed)"; fi
fi

# The version people see: the release's, else from the latest tag (v0.9.1-3-gabc1234 → 0.9.1-3-gabc1234).
# The build number Sparkle compares: the commit count, which only grows.
if [[ -n $RELEASE ]]; then
  VERSION=$RELEASE
else
  VERSION=$(git describe --tags 2>/dev/null || true)
  VERSION=${VERSION#v}
  VERSION=${VERSION:-0.9.0-dev}
fi
BUILD=$(git rev-list --count HEAD 2>/dev/null || echo 1)

# Sparkle offers an update only when its build number is higher than the installed one. Rebuilding the
# same release (same version, same build: after fixing the key, or with --publish) is allowed.
if [[ -n $RELEASE && -f releases/appcast.xml ]]; then
  PAIRS=$(awk -F'[<>]' '/<sparkle:version>/ { b = $3 } /<sparkle:shortVersionString>/ { print b, $3 }' releases/appcast.xml)
  NEWEST=$(print -r -- "$PAIRS" | awk '$1 + 0 > n { n = $1 + 0 } END { print n + 0 }')
  if (( BUILD <= NEWEST )) && ! print -r -- "$PAIRS" | grep -qxF "$BUILD $RELEASE"; then
    echo "release: build $BUILD isn't higher than build $NEWEST in releases/appcast.xml, so no installed copy would update. Commit, then release again." >&2; exit 1
  fi
fi

if ! security find-identity -p codesigning | grep -qF "\"$IDENTITY\""; then
  echo "no code-signing certificate named \"$IDENTITY\" in your keychain. Make a self-signed one first: README.md, \"Building from source\"." >&2; exit 1
fi

rm -rf build && mkdir -p $APP/Contents/MacOS $APP/Contents/Resources $APP/Contents/Frameworks
swift build -c release --arch arm64 --product Dictate
cp .build/arm64-apple-macosx/release/Dictate $APP/Contents/MacOS/Dictate
# Sparkle comes from SwiftPM as a binary framework: copied with its symlinks.
ditto .build/arm64-apple-macosx/release/Sparkle.framework $APP/Contents/Frameworks/Sparkle.framework

# Assets.car holds one thing, the accent colour (the icon's coral), so switches and highlights match the icon
# unless the user chose their own accent in System Settings. Made from Resources/Assets.xcassets with:
#   xcrun actool Resources/Assets.xcassets --compile Resources --platform macosx --minimum-deployment-target 26.0 \
#     --accent-color AccentColor --output-partial-info-plist /dev/null
cp Resources/AppIcon.icns Resources/Assets.car LICENSE THIRD-PARTY-NOTICES.md $APP/Contents/Resources/

UPDATES=
if [[ -n $KEY ]]; then
  UPDATES="  <key>SUFeedURL</key><string>$FEED</string>
  <key>SUPublicEDKey</key><string>$KEY</string>
  <key>SUEnableAutomaticChecks</key><true/>"
fi
cat > $APP/Contents/Info.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>dev.karimarafa.dictate</string>
  <key>CFBundleName</key><string>Dictate</string>
  <key>CFBundleExecutable</key><string>Dictate</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSUIElement</key><true/>
  <key>NSAccentColorName</key><string>AccentColor</string>
  <key>NSAppleEventsUsageDescription</key><string>Dictate reads the current browser tab's address so it can press Enter only on sites you chose.</string>
  <key>NSMicrophoneUsageDescription</key><string>Dictate records your voice while the dictation key is active.</string>
$UPDATES
</dict></plist>
PLIST

# Sign inside out, all with the same identity (never ad hoc): Sparkle's helpers, Sparkle, then the app.
# The helper commands are Sparkle's own (sparkle-project.org/documentation/sandboxing, "Code signing").
# Dictate isn't sandboxed, so Sparkle never uses its XPC services; they are signed so the bundle verifies.
FW=$APP/Contents/Frameworks/Sparkle.framework
codesign --force --sign "$IDENTITY" -o runtime $FW/Versions/B/XPCServices/Installer.xpc
codesign --force --sign "$IDENTITY" -o runtime --preserve-metadata=entitlements $FW/Versions/B/XPCServices/Downloader.xpc
codesign --force --sign "$IDENTITY" -o runtime $FW/Versions/B/Autoupdate
codesign --force --sign "$IDENTITY" -o runtime $FW/Versions/B/Updater.app
codesign --force --sign "$IDENTITY" -o runtime $FW
# The app itself runs hardened too: without it any process could load code into Dictate (DYLD_INSERT_LIBRARIES)
# and use its microphone, Accessibility and Input Monitoring grants. Hardened, it needs an entitlement for each
# protected thing it does: the microphone, and Apple events (the browser tab's address). Library validation is
# off in the entitlements because a self-signed certificate has no Team ID (see the file).
codesign --force --sign "$IDENTITY" -o runtime --entitlements Resources/Dictate.entitlements $APP
codesign --verify --deep --strict $APP
echo "signed $APP: $VERSION ($BUILD), updates $([[ -n $KEY ]] && echo on || echo 'not configured')"

if [[ -z $RELEASE ]]; then
  if [[ -n $NO_INSTALL ]]; then echo "built $APP (not installed)"; exit 0; fi
  pkill -x Dictate || true
  rm -rf ~/Applications/Dictate.app && ditto $APP ~/Applications/Dictate.app
  echo "installed ~/Applications/Dictate.app"
  exit 0
fi

# MARK: release
# releases/ keeps appcast.xml between releases (generate_appcast adds the new version to it). Dictate.zip
# is replaced each time; its download URL is this release's. No deltas: only the zip is uploaded.
if [[ ! -x $SPARKLE_BIN/generate_appcast ]]; then echo "release: $SPARKLE_BIN/generate_appcast is missing (swift package resolve)" >&2; exit 1; fi
mkdir -p releases
rm -f releases/Dictate.zip
# --sequesterRsrc keeps extended attributes out of the bundle: as ._ files they break its seal for unzip.
ditto -c -k --sequesterRsrc --keepParent $APP releases/Dictate.zip
KEYFILE=()
if [[ -n $SPARKLE_PRIVATE_KEY_FILE ]]; then KEYFILE=(--ed-key-file "$SPARKLE_PRIVATE_KEY_FILE"); fi
OUT=$($SPARKLE_BIN/generate_appcast "${KEYFILE[@]}" --maximum-deltas 0 --embed-release-notes \
  --download-url-prefix "https://github.com/$REPO/releases/download/v$RELEASE/" releases 2>&1) || { print -r -- "$OUT"; exit 1; }
print -r -- "$OUT"
# generate_appcast only warns when the app's public key doesn't match the signing key; every installed copy
# would then refuse the update.
if [[ ${OUT:l} == *"does not match"* ]]; then
  echo "release: the public key in the app doesn't match the private key that signed it. Fix the key and run again; don't publish this." >&2
  exit 1
fi
echo "built releases/Dictate.zip and releases/appcast.xml: Dictate $RELEASE (build $BUILD)"

PUBLISH_CMD=(gh release create "v$RELEASE" releases/Dictate.zip releases/appcast.xml --repo $REPO
  --target "$(git rev-parse HEAD)" --title "Dictate $RELEASE" --notes-file releases/Dictate.md)
if [[ -z $PUBLISH ]]; then
  echo "Not published. To publish: make $REPO public, push this commit, then run"
  print -r -- "  ${(q-)PUBLISH_CMD[@]}"
  exit 0
fi

if ! command -v gh >/dev/null; then
  echo "publish: GitHub's gh tool isn't installed (brew install gh). Not published." >&2; exit 1
fi
if ! gh auth status >/dev/null 2>&1; then
  echo "publish: gh isn't signed in (run gh auth login). Not published." >&2; exit 1
fi
VISIBILITY=$(gh repo view $REPO --json visibility -q .visibility 2>/dev/null) || {
  echo "publish: gh couldn't read $REPO. Not published." >&2; exit 1
}
if [[ $VISIBILITY != PUBLIC ]]; then
  echo "publish: $REPO isn't public, so the app can't read the appcast. Not published." >&2; exit 1
fi
if [[ -z $(git branch -r --contains HEAD) ]]; then
  echo "publish: push this commit to GitHub first (the release tag points at it). Not published." >&2; exit 1
fi
print -r -- "${(q-)PUBLISH_CMD[@]}"
read -r "answer?Publish Dictate $RELEASE to everyone on GitHub Releases? Type yes: "
if [[ $answer != yes ]]; then echo "Not published."; exit 1; fi
"${PUBLISH_CMD[@]}"
echo "published v$RELEASE"
