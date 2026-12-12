#!/bin/bash
# Builds dist/WiredDisplay-<version>.dmg: the host app and an Applications
# shortcut on a drawn background (scripts/dmg/make-background.py), and below
# them one "Extras" folder with README and Panduan Instalasi.
# The iPad app is distributed via TestFlight (SignRelay.app is no longer bundled).
# The audio driver and iPad Touch ID / Face ID unlock are installed from the app
# itself (Setup Assistant on first launch, and the Audio and Touch ID & Security
# tabs), which carries them prebuilt; the DMG has no separate installer scripts.
#
# The window layout is set by Finder (AppleScript), so this needs a logged-in
# session; the first run asks once to let Terminal (or the agent) control Finder.
#
# Signing & notarization (D-047): signed with Developer ID Application by default
# when present in the keychain (falling back to Apple Development or ad-hoc `-`).
# Pass NOTARY_PROFILE=wireddisplay-notary for public release DMGs so Apple notarizes
# and staples the DMG. Without NOTARY_PROFILE, the DMG is a local unnotarized build.
# This script never uses sudo.
set -euo pipefail
cd "$(dirname "$0")/.."
IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Developer ID Application/ {print $2; exit}')}"
IDENTITY="${IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')}"
IDENTITY="${IDENTITY:--}"
export SIGN_IDENTITY="$IDENTITY"
TS_FLAG="--timestamp"
if [[ "$IDENTITY" == "-" ]]; then
    TS_FLAG="--timestamp=none"
fi

VERSION="$(sed -n 's/.*<key>CFBundleShortVersionString<\/key><string>\(.*\)<\/string>.*/\1/p' scripts/build-host-app.sh)"
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/wd-dmg.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
ROOT="$STAGE/WiredDisplay"
mkdir -p "$ROOT" dist

# Host app, built and signed by the regular script into the staging folder.
INSTALL_DIR="$ROOT" ./scripts/build-host-app.sh >/dev/null
ln -s /Applications "$ROOT/Applications"

if [[ "$IDENTITY" == "-" ]]; then
    GATEKEEPER_EN="Not notarized: on first launch, approve it in System Settings > Privacy & Security > \"Open Anyway\"."
    GATEKEEPER_ID="Jika macOS menolak karena ad-hoc signed, klik Done lalu buka: System Settings > Privacy & Security > klik \"Open Anyway\"."
elif [[ -n "${NOTARY_PROFILE:-}" ]]; then
    GATEKEEPER_EN="Signed with Apple Developer ID and notarized."
    GATEKEEPER_ID="Sudah ditandatangani dengan Apple Developer ID dan dinotarisasi Apple."
else
    GATEKEEPER_EN="Signed with Apple Developer ID (local build, not notarized)."
    GATEKEEPER_ID="Ditandatangani dengan Apple Developer ID (build lokal, belum dinotarisasi)."
fi

DOCS="$ROOT/Extras"
mkdir -p "$DOCS"
cat > "$DOCS/README.txt" <<EOF
WiredDisplay $VERSION - use an iPad or Android device as a display for this Mac

1. Drag WiredDisplayHost to /Applications and open it.
   (/Applications is required by macOS for the built-in WiredDisplay Camera extension.)
   It lives in the menu bar (screen + USB icon); there is no Dock icon.
   On first launch, its Setup Assistant walks through permissions and optional extras.
2. Grant Screen Recording (required), and Accessibility if you want touch,
   stylus, or keyboard input from your iPad or Android device.
3. Connect over USB-C or encrypted local Wi-Fi:
   - iPad: plug in USB-C. A new iPad pairs over the cable once; then Auto or
     Wi-Fi in Settings > General works for it.
   - Android (USB-C AOA, no USB Debugging): plug in USB-C, open Settings >
     General, and click "Connect".
4. Optional extras (all managed from Settings...):
   - Settings > Audio: installs "iPad Speaker" and "iPad Microphone".
   - Settings > Camera: installs the native "WiredDisplay Camera" extension (no OBS needed).
   - Settings > Biometrics & Security: installs iPad Touch ID / Face ID for sudo, Lock Screen, and admin dialogs.

$GATEKEEPER_EN
EOF

cat > "$DOCS/PANDUAN-INSTALASI.txt" <<EOF
Panduan Instalasi WiredDisplay $VERSION (Mac + iPad / Android)
==============================================================

1. Instalasi di Mac (WiredDisplay-$VERSION.dmg)
----------------------------------------------
1. Tarik WiredDisplayHost.app ke folder /Applications (wajib di /Applications agar
   ekstensi kamera native WiredDisplay Camera dapat diaktifkan macOS).
2. Buka WiredDisplayHost.app. Saat pertama dibuka, Setup Assistant memandu
   izin, driver audio, kamera native, dan Touch ID (opsional).
   $GATEKEEPER_ID
3. Aktifkan izin macOS yang diminta:
   - Screen Recording (wajib agar layar Mac terkirim).
   - Accessibility (wajib untuk input sentuh, stylus, dan keyboard).
4. (Opsional) Dari Settings...:
   - Audio: pasang driver "iPad Speaker" & "iPad Microphone" lewat macOS Installer.
   - Camera: pasang ekstensi kamera native "WiredDisplay Camera" (tanpa OBS).
   - Biometrics & Security: pasang iPad Touch ID / Face ID untuk sudo, Lock Screen, dan dialog admin.

2. Instalasi di iPad (TestFlight)
---------------------------------
1. Pasang app TestFlight dari App Store di iPad.
2. Buka https://testflight.apple.com/join/Jv2ZT4GU di iPad lalu ketuk Install.

3. Cara Menghubungkan
---------------------
A. Lewat Kabel USB-C (Plug-and-Play):
   1. Colokkan kabel USB-C data antara Mac dan iPad.
   2. Pada koneksi pertama, cocokkan kode pairing 6 digit lalu tap Pair.

B. Lewat Wi-Fi Lokal Terenkripsi (setelah pernah dipasangkan lewat USB-C):
   1. Pastikan Mac dan iPad/Android berada di jaringan Wi-Fi yang sama.
   2. Di Mac, buka Settings > General, pilih Auto atau Wi-Fi.
EOF

# Volume icon: macOS's own removable-drive icon (taken from this Mac, not stored in the repo)
# with the app's artwork printed on its face. Then the window background (1x + 2x in one TIFF).
swift scripts/dmg/render-app-icon.swift "$ROOT/WiredDisplayHost.app" "$STAGE/app1024.png"
iconutil -c iconset /System/Library/Extensions/IOStorageFamily.kext/Contents/Resources/Removable.icns -o "$STAGE/drive.iconset"
python3 scripts/dmg/make-volume-icon.py "$STAGE/app1024.png" "$STAGE/drive.iconset/icon_512x512@2x.png" "$STAGE/volume.iconset"
iconutil -c icns "$STAGE/volume.iconset" -o "$ROOT/.VolumeIcon.icns"
mkdir -p "$ROOT/.background"
python3 scripts/dmg/make-background.py "$STAGE"
tiffutil -cathidpicheck "$STAGE/background.png" "$STAGE/background@2x.png" -out "$ROOT/.background/background.tiff" 2>/dev/null

DMG="dist/WiredDisplay-$VERSION.dmg"
rm -f "$DMG"
xattr -cr "$ROOT"
RW="$STAGE/rw.dmg"
VOLNAME="WiredDisplay $VERSION"
hdiutil create -quiet -volname "$VOLNAME" -srcfolder "$ROOT" -fs HFS+ -format UDRW -size 200m -ov "$RW"
# Mount where Finder sees it, mark the custom volume icon, and let Finder lay out the window:
# the main row (app -> Applications) on the drawn arrow, the extras row below the divider.
# Positions are icon centres in points and match scripts/dmg/make-background.py.
MOUNT="/Volumes/$VOLNAME"
[[ -d "$MOUNT" ]] && { echo "error: $MOUNT is already mounted; eject it first" >&2; exit 1; }
diskutil image attach --mountPoint "$MOUNT" "$RW" >/dev/null
SetFile -a C "$MOUNT" 2>/dev/null || true
osascript <<OSA
tell application "Finder"
    tell disk "$VOLNAME"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {200, 120, 840, 652}
        set opts to the icon view options of container window
        set arrangement of opts to not arranged
        set icon size of opts to 96
        set text size of opts to 12
        set background picture of opts to file ".background:background.tiff"
        set position of item "WiredDisplayHost.app" of container window to {170, 196}
        set position of item "Applications" of container window to {470, 196}
        set position of item "Extras" of container window to {150, 398}
        close
        open
        delay 1
        close
    end tell
end tell
OSA
rm -rf "$MOUNT/.fseventsd"
sync
diskutil eject "$MOUNT" >/dev/null
hdiutil convert -quiet "$RW" -format UDZO -imagekey zlib-level=9 -o "$DMG"

[ -n "$IDENTITY" ] && codesign --force "$TS_FLAG" --sign "$IDENTITY" "$DMG"
hdiutil verify -quiet "$DMG"
if [[ -n "${NOTARY_PROFILE:-}" && "$IDENTITY" != "-" ]]; then
    echo "submitting $DMG for Apple notarization (profile: $NOTARY_PROFILE)…"
    xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"
    xcrun stapler validate "$DMG"
fi
echo "built $DMG ($(du -h "$DMG" | cut -f1))"
