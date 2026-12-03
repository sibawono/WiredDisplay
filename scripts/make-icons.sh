#!/bin/bash
# Compiles Shared/Resources/AppIcon.icon (Apple Icon Composer Liquid Glass)
# into native macOS Assets.car + AppIcon.icns and iPadOS AppIcon.icon +
# AppIcon.appiconset (opaque fallback) + AppIconArt.imageset (in-app artwork).
set -euo pipefail
cd "$(dirname "$0")/.."

ICON_SRC="Shared/Resources/AppIcon.icon"
ICTOOL="/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool"

if [[ ! -d "$ICON_SRC" ]]; then
  echo "error: $ICON_SRC not found" >&2
  exit 1
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/wd-icons.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

# 1. macOS native Liquid Glass Assets.car + fallback AppIcon.icns via actool.
mkdir -p macOSHost/Resources "$WORK/mac"
xcrun actool "$ICON_SRC" \
  --compile "$WORK/mac" \
  --output-format human-readable-text \
  --notices --warnings --errors \
  --output-partial-info-plist "$WORK/mac/info.plist" \
  --app-icon AppIcon \
  --include-all-app-icons \
  --enable-on-demand-resources NO \
  --development-region en \
  --target-device mac \
  --minimum-deployment-target 14.0 \
  --platform macosx
cp "$WORK/mac/Assets.car" macOSHost/Resources/Assets.car
cp "$WORK/mac/AppIcon.icns" macOSHost/Resources/AppIcon.icns

# Export crisp 256px macOS & 512px iPadOS connection-status icons (Default rendition).
STATUS_SRC="Shared/Resources"
if [[ -x "$ICTOOL" && -d "$STATUS_SRC" ]]; then
  for pair in "AppIcon-connected:StatusIcon-Connected:StatusIconConnected" \
              "AppIcon-waiting connection:StatusIcon-Waiting:StatusIconWaiting" \
              "AppIcon-No Connection:StatusIcon-NoConnection:StatusIconNoConnection"; do
    IFS=: read -r src_name mac_name ios_set <<< "$pair"
    if [[ -d "$STATUS_SRC/${src_name}.icon" ]]; then
      "$ICTOOL" "$STATUS_SRC/${src_name}.icon" --export-image \
        --output-file "macOSHost/Resources/${mac_name}.png" \
        --platform macOS --rendition Default --width 256 --height 256 --scale 1 --design-generation 27 >/dev/null
      SET_DIR="iPadOSClient/WiredDisplayClient/Assets.xcassets/${ios_set}.imageset"
      mkdir -p "$SET_DIR"
      "$ICTOOL" "$STATUS_SRC/${src_name}.icon" --export-image \
        --output-file "$SET_DIR/${ios_set}.png" \
        --platform iOS --rendition Default --width 512 --height 512 --scale 1 --design-generation 27 >/dev/null
      cat > "$SET_DIR/Contents.json" <<JSON
{
  "images" : [
    {
      "filename" : "${ios_set}.png",
      "idiom" : "universal"
    }
  ],
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
JSON
    fi
  done
fi

# 2. iPadOS native Liquid Glass AppIcon.icon (compiled directly by Xcode 26/27).
rm -rf iPadOSClient/WiredDisplayClient/AppIcon.icon
cp -R "$ICON_SRC" iPadOSClient/WiredDisplayClient/AppIcon.icon

# 3. iPadOS in-app artwork (AppIconArt.imageset) + fallback AppIcon.appiconset.
ART="iPadOSClient/WiredDisplayClient/Assets.xcassets/AppIconArt.imageset"
SET="iPadOSClient/WiredDisplayClient/Assets.xcassets/AppIcon.appiconset"
mkdir -p "$ART" "$SET"

if [[ -x "$ICTOOL" ]]; then
  "$ICTOOL" "$ICON_SRC" --export-image --output-file "$ART/AppIconArt.png" \
    --platform iOS --rendition Default --width 1024 --height 1024 --scale 1 --design-generation 27 >/dev/null
  "$ICTOOL" "$ICON_SRC" --export-image --output-file "$ART/AppIconArt-Dark.png" \
    --platform iOS --rendition Dark --width 1024 --height 1024 --scale 1 --design-generation 27 >/dev/null

  cat > "$ART/Contents.json" <<'JSON'
{
  "images" : [
    {
      "filename" : "AppIconArt.png",
      "idiom" : "universal"
    },
    {
      "appearances" : [
        {
          "appearance" : "luminosity",
          "value" : "dark"
        }
      ],
      "filename" : "AppIconArt-Dark.png",
      "idiom" : "universal"
    }
  ],
  "info" : {
    "author" : "xcode",
    "version" : 1
  }
}
JSON

  # Flatten transparent squircle corners onto opaque background for legacy iOS/iPadOS AppIcon.appiconset fallback.
  swift - "$ART/AppIconArt.png" "$SET/AppIcon-1024.png" <<'SWIFT'
import AppKit
let srcURL = URL(fileURLWithPath: CommandLine.arguments[1])
let dstURL = URL(fileURLWithPath: CommandLine.arguments[2])
let src = NSImage(contentsOf: srcURL)!
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024,
                           bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
                           colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let grad = NSGradient(starting: NSColor(srgbRed: 0.0, green: 0.43162, blue: 0.81697, alpha: 1),
                      ending: NSColor(srgbRed: 0.0, green: 0.29987, blue: 0.56760, alpha: 1))!
grad.draw(in: NSRect(x: 0, y: 0, width: 1024, height: 1024), angle: -90)
src.draw(in: NSRect(x: 0, y: 0, width: 1024, height: 1024))
NSGraphicsContext.restoreGraphicsState()
let png = rep.representation(using: .png, properties: [:])!
try png.write(to: dstURL)
SWIFT
fi

echo "Liquid Glass icons compiled and installed for macOS Host and iPadOS Client."
