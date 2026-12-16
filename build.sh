#!/bin/bash
# Builds "MacSys Status.app", installs it in /Applications and starts it.
# Run it again after changing the code: it quits and replaces the installed copy.
# Needs the Xcode Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"

NAME="MacSys Status"   # app name shown in Finder, Launchpad and Spotlight
EXEC="MacSysStatus"    # executable inside the bundle
INSTALLED="/Applications/$NAME.app"
STAGE="$(mktemp -d)"
APP="$STAGE/$NAME.app"
trap 'rm -rf "$STAGE"' EXIT

# The icon is generated once; delete AppIcon.icns to redraw it (also rewrites AppIcon.png).
[ -f AppIcon.icns ] || xcrun swift make_icon.swift

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# Universal binary: runs on Apple Silicon and Intel Macs.
# The x86_64 link may warn that libswiftCompatibilityPacks.a has no x86_64 slice; this app
# does not use that library, so the warning is harmless.
for ARCH in arm64 x86_64; do
  xcrun swiftc -O -swift-version 5 \
    -target "$ARCH-apple-macos13.0" \
    -o "$STAGE/$EXEC-$ARCH" \
    main.swift
done
lipo -create -output "$APP/Contents/MacOS/$EXEC" "$STAGE/$EXEC-arm64" "$STAGE/$EXEC-x86_64"

cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# The bundle identifier keeps the app's original name so saved settings (position, opacity) carry over.
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>$EXEC</string>
  <key>CFBundleIdentifier</key><string>local.performancestatus</string>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleDisplayName</key><string>$NAME</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.1</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP"

# Keep a copy next to the sources (for sharing, e.g. on GitHub).
rm -rf "./$NAME.app"
ditto "$APP" "./$NAME.app"

# Quit the running copy, replace the installed app and start the new one.
if pkill -x "$EXEC"; then sleep 1; fi
rm -rf "$INSTALLED"
ditto "$APP" "$INSTALLED"
open "$INSTALLED"
echo "Installed and started $INSTALLED"
