#!/usr/bin/env bash
# Build KeyPrompt.app with plain swiftc — no Xcode project needed.
# Usage: ./build.sh            (universal arm64 + x86_64)
#        ARCHS=arm64 ./build.sh
set -euo pipefail
cd "$(dirname "$0")"

APP=build/KeyPrompt.app
ARCHS=${ARCHS:-"arm64 x86_64"}
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

bins=()
for arch in $ARCHS; do
  swiftc -O -wmo -swift-version 5 \
    -target "$arch-apple-macos12.0" \
    Sources/*.swift \
    -o "build/KeyPrompt-$arch"
  bins+=("build/KeyPrompt-$arch")
done

lipo -create "${bins[@]}" -output "$APP/Contents/MacOS/KeyPrompt"
strip -x "$APP/Contents/MacOS/KeyPrompt"
rm -f "${bins[@]}"
cp Resources/Info.plist "$APP/Contents/Info.plist"
iconutil -c icns Resources/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP"
echo "Built $APP ($(du -sh "$APP" | cut -f1))"

# Drag-to-install disk image
if [[ "${DMG:-1}" == "1" ]]; then
  STAGE=build/dmg
  mkdir -p "$STAGE"
  cp -R "$APP" "$STAGE/"
  ln -s /Applications "$STAGE/Applications"
  hdiutil create -quiet -volname KeyPrompt -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov build/KeyPrompt.dmg
  rm -rf "$STAGE"
  echo "Built build/KeyPrompt.dmg ($(du -h build/KeyPrompt.dmg | cut -f1))"
fi
