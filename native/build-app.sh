#!/usr/bin/env bash
# Builds "DJBOX.app" (Universal: Apple Silicon + Intel), ad-hoc signed, plus DMG and ZIP.
set -euo pipefail
cd "$(dirname "$0")"
VERSION="1.3.0"
APP="dist/DJBOX.app"

swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/DJBOXNative"

rm -rf dist && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/DJBOXNative"
cp -R Resources/Fonts "$APP/Contents/Resources/Fonts"

# icon from the shared 1024px artwork
ICONSET=$(mktemp -d)/AppIcon.iconset
mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s Resources/AppIcon-1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) Resources/AppIcon-1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>de</string>
  <key>CFBundleLocalizations</key><array><string>de</string></array>
  <key>CFBundleName</key><string>DJBOX</string>
  <key>CFBundleDisplayName</key><string>DJBOX</string>
  <key>CFBundleIdentifier</key><string>app.djbox.native</string>
  <key>CFBundleExecutable</key><string>DJBOXNative</string>
  <key>ATSApplicationFontsPath</key><string>Fonts</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.music</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSSupportsAutomaticTermination</key><false/>
</dict>
</plist>
PLIST

codesign --force --deep --sign - --timestamp=none "$APP"
codesign --verify --deep --strict --verbose=1 "$APP"
lipo -info "$APP/Contents/MacOS/DJBOXNative"

STAGE=$(mktemp -d)
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Programme"
hdiutil create -volname "DJBOX" -srcfolder "$STAGE" -ov -format UDZO "dist/DJBOX-${VERSION}-universal.dmg" >/dev/null
ditto -c -k --sequesterRsrc --keepParent "$APP" "dist/DJBOX-${VERSION}-universal-mac.zip"
ls -la dist
