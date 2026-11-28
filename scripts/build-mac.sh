#!/usr/bin/env bash
# Baut DJBOX.app (Universal), signiert ALLE Komponenten einheitlich ad-hoc
# (ohne Hardened Runtime, damit keine Team-ID-Konflikte beim Laden des
# Electron-Frameworks entstehen) und erzeugt DMG + ZIP.
# Mit APPLE_IDENTITY="Developer ID Application: …" wird stattdessen richtig signiert.
set -euo pipefail
cd "$(dirname "$0")/.."

ARCH="${ARCH:-universal}"
VERSION=$(node -p "require('./package.json').version")
OUT="dist/mac-${ARCH}"
[ "$ARCH" = "x64" ] && OUT="dist/mac"
APP="$OUT/DJBOX.app"

rm -rf dist
CSC_IDENTITY_AUTO_DISCOVERY=false npx electron-builder --mac dir "--$ARCH" --publish never \
  -c.mac.identity=null -c.mac.hardenedRuntime=false

echo "== Signiere alle Komponenten ad-hoc =="
xattr -cr "$APP"
SIGN=(codesign --force --sign "${APPLE_IDENTITY:--}" --timestamp=none)
# 1) alle einzelnen Mach-O-Dateien (dylibs, Helfer wie chrome_crashpad_handler)
while IFS= read -r -d '' f; do
  if file "$f" | grep -q "Mach-O"; then "${SIGN[@]}" "$f" 2>/dev/null || true; fi
done < <(find "$APP/Contents" -type f -print0)
# 2) Bundles von innen nach außen (Frameworks, Helper-Apps), dann die App selbst
while IFS= read -r -d '' b; do
  "${SIGN[@]}" "$b"
done < <(find "$APP/Contents/Frameworks" -depth \( -name "*.framework" -o -name "*.app" \) -print0)
"${SIGN[@]}" --deep "$APP"

echo "== Prüfe Signaturen =="
codesign --verify --deep --strict --verbose=1 "$APP"
BAD=0
while IFS= read -r -d '' f; do
  if file "$f" | grep -q "Mach-O"; then
    TEAM=$(codesign -dv "$f" 2>&1 | sed -n 's/^TeamIdentifier=//p')
    if [ -z "${APPLE_IDENTITY:-}" ] && [ "$TEAM" != "not set" ]; then
      echo "FEHLER: $f hat TeamIdentifier=$TEAM"; BAD=1
    fi
  fi
done < <(find "$APP" -type f -perm -111 -print0)
[ "$BAD" = 0 ] || exit 1
codesign -dv "$APP/Contents/Frameworks/Electron Framework.framework" 2>&1 | grep -E "Signature|TeamIdentifier|flags"
lipo -info "$APP/Contents/MacOS/DJBOX"

echo "== Erzeuge DMG + ZIP =="
STAGE=$(mktemp -d)
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Programme"
hdiutil create -volname "DJBOX" -srcfolder "$STAGE" -ov -format UDZO "dist/DJBOX-${VERSION}-${ARCH}.dmg" >/dev/null
rm -rf "$STAGE"
ditto -c -k --sequesterRsrc --keepParent "$APP" "dist/DJBOX-${VERSION}-${ARCH}-mac.zip"
hdiutil verify "dist/DJBOX-${VERSION}-${ARCH}.dmg" >/dev/null
ls -la dist/*.dmg dist/*.zip
echo "Fertig."
