#!/bin/bash
# Builds Ghostwire.app (with icon) into ./build. Usage: scripts/build-app.sh [debug|release]
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG="${1:-release}"

swift build -c "$CONFIG" --product GhostwireApp
BIN="$(swift build -c "$CONFIG" --show-bin-path)/GhostwireApp"

APP=build/Ghostwire.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Ghostwire"

# Icon: render the logo from code, then make every size macOS wants.
ICONSET=build/AppIcon.iconset
rm -rf "$ICONSET" && mkdir -p "$ICONSET"
"$BIN" --render-icon build/icon-1024.png
for s in 16 32 128 256 512; do
  sips -z $s $s build/icon-1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) build/icon-1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Ghostwire</string>
  <key>CFBundleDisplayName</key><string>Ghostwire</string>
  <key>CFBundleIdentifier</key><string>app.ghostwire</string>
  <key>CFBundleExecutable</key><string>Ghostwire</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

# ad-hoc signature so macOS will launch it (retry: signing can fail while an old copy is still quitting)
codesign --force --deep -s - "$APP" 2>/dev/null || { sleep 2; codesign --force --deep -s - "$APP"; }
codesign --verify --deep "$APP"
echo "Built $APP"
