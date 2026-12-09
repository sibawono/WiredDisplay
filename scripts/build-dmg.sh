#!/bin/bash
# Builds dist/WiredDisplay-<version>.dmg: the host app and an Applications
# shortcut on a drawn background (scripts/dmg/make-background.py), and below
# them one "Extras" folder: SignRelay.app, README and Panduan Instalasi.
# The audio driver and iPad Touch ID / Face ID unlock are installed from the app
# itself (Setup Assistant on first launch, and the Audio and Touch ID & Security
# tabs), which carries them prebuilt; the DMG has no separate installer scripts.
#
# The window layout is set by Finder (AppleScript), so this needs a logged-in
# session; the first run asks once to let Terminal (or the agent) control Finder.
#
# Signing: ad-hoc (-) by default for public release DMGs (AGENTS.md). The DMG is
# NOT notarized: on another Mac, Gatekeeper asks the user to approve the app
# once (System Settings > Privacy & Security > Open Anyway).
# This script never uses sudo.
set -euo pipefail
cd "$(dirname "$0")/.."
export SIGN_IDENTITY="${SIGN_IDENTITY:--}"

VERSION="$(sed -n 's/.*<key>CFBundleShortVersionString<\/key><string>\(.*\)<\/string>.*/\1/p' scripts/build-host-app.sh)"
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/wd-dmg.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
ROOT="$STAGE/WiredDisplay"
mkdir -p "$ROOT" dist

# Host app, built and signed by the regular script into the staging folder.
INSTALL_DIR="$ROOT" ./scripts/build-host-app.sh >/dev/null
ln -s /Applications "$ROOT/Applications"

# Companion iPad IPA signer (SignRelay.app, a separate project), always on the disk so users can
# install the iPad app without third-party sideloading tools. A debug-stripped, ad-hoc-signed
# copy. Default: the SignRelay project's dist build; override with SIGN_RELAY_APP=/path/to/app.
SIGN_RELAY_APP="${SIGN_RELAY_APP:-$HOME/Documents/App sign helper/dist/SignRelay.app}"
if [[ ! -d "$SIGN_RELAY_APP" ]]; then
    echo "error: SignRelay.app not found: $SIGN_RELAY_APP (set SIGN_RELAY_APP)" >&2
    exit 1
fi
if true; then
    mkdir -p "$ROOT/Extras"
    ditto "$SIGN_RELAY_APP" "$ROOT/Extras/SignRelay.app"
    if [[ -f "$ROOT/Extras/SignRelay.app/Contents/MacOS/SignRelay" ]]; then
        strip -S "$ROOT/Extras/SignRelay.app/Contents/MacOS/SignRelay" 2>/dev/null || true
    fi
    xattr -cr "$ROOT/Extras/SignRelay.app"
    codesign --force --options runtime --timestamp=none --sign "$SIGN_IDENTITY" "$ROOT/Extras/SignRelay.app" >/dev/null 2>&1
    codesign --verify --strict "$ROOT/Extras/SignRelay.app"
fi

DOCS="$ROOT/Extras"
mkdir -p "$DOCS"
cat > "$DOCS/README.txt" <<EOF
WiredDisplay $VERSION - use an iPad or Android device as a display for this Mac

1. Drag WiredDisplayHost to Applications (or ~/Applications) and open it.
   It lives in the menu bar (screen + USB icon); there is no Dock icon.
   It adds itself to Login Items (menu: "Open at Login" to turn off).
   On first launch, its Setup Assistant walks through the permissions and
   the optional audio driver and Touch ID.
   SignRelay (in Extras on this disk): drag it to Applications too. It signs
   WiredDisplay-$VERSION.ipa with your Apple ID and installs it on the iPad.
2. Grant Screen Recording (required), and Accessibility if you want touch,
   stylus, or keyboard input from your iPad or Android device.
3. Connect over USB-C or encrypted local Wi-Fi:
   - iPad: plug in USB-C. A new iPad pairs over the cable once; then Auto or
     Wi-Fi in General > Connection works for it.
   - Android (USB-C AOA, no USB Debugging): plug in USB-C, open General >
     Android USB-C Devices in the Mac menu bar, and click "Connect".
   - Android (Wi-Fi): pair over USB-C first, then select Auto or Wi-Fi in
     General > Connection on the same local Wi-Fi network.
4. Optional, from the menu bar panel (each asks for your Mac password once):
   - Audio tab > Install Audio Driver: adds "iPad Speaker" and
     "iPad Microphone". The tab shows whether it is installed, needs an
     update, or is not active yet, and has Uninstall.
   - Touch ID & Security tab > Install Touch ID: the iPad answers sudo, the
     Lock Screen and admin dialogs. First tap Controls > More > Enroll on
     the iPad. The tab also has Uninstall.
   Uninstall both there before you delete the app.

Not notarized: on first launch, approve it in System Settings >
Privacy & Security > "Open Anyway".
EOF

cat > "$DOCS/PANDUAN-INSTALASI.txt" <<EOF
Panduan Instalasi WiredDisplay $VERSION (Mac + Android / iPad)
==============================================================

1. Instalasi di Mac (WiredDisplay-$VERSION.dmg)
----------------------------------------------
1. Tarik WiredDisplayHost.app ke folder Applications (atau ~/Applications).
2. Buka WiredDisplayHost.app. Saat pertama dibuka, Setup Assistant memandu
   izin, driver audio dan Touch ID (opsional).
   SignRelay (di folder Extras pada disk ini): tarik ke Applications. App ini menandatangani
   WiredDisplay-$VERSION.ipa dengan Apple ID Anda dan memasangnya di iPad.
   Jika macOS menolak karena ad-hoc signed, klik Done lalu buka:
   System Settings > Privacy & Security > klik "Open Anyway".
3. Aktifkan izin macOS yang diminta:
   - Screen Recording (wajib agar layar Mac terkirim).
   - Accessibility (wajib untuk input sentuh, stylus, dan keyboard).
   Setelah memberi izin, tutup lalu buka ulang WiredDisplayHost.
4. (Opsional) Dari panel menu bar, masing-masing meminta password Mac sekali:
   - Tab Audio > Install Audio Driver: menambah "iPad Speaker" dan
     "iPad Microphone". Tab ini menunjukkan status driver (terpasang, perlu
     update, atau belum aktif) dan punya tombol Uninstall.
   - Tab Touch ID & Security > Install Touch ID: iPad menjawab sudo, Lock Screen
     dan dialog admin. Ketuk dulu Controls > More > Enroll di iPad.
   Copot keduanya dari tab tersebut sebelum menghapus app.

2. Instalasi di Android (WiredDisplay-$VERSION-android.apk)
----------------------------------------------------------
1. Kirim file WiredDisplay-$VERSION-android.apk ke tablet/HP Android (Android 8.0+).
2. Tap file APK di File Manager. Izinkan "Install unknown apps" bila diminta.
3. Buka WiredDisplay di Android lalu tap "Start Connecting".

3. Cara Menghubungkan
---------------------
A. Lewat Kabel USB-C (Plug-and-Play AOA, tanpa USB Debugging):
   1. Colokkan kabel USB-C data antara Mac dan Android.
   2. Di menu bar Mac, buka WiredDisplay > General, pilih USB-C atau Auto.
   3. Pada kartu "Android USB-C Devices", klik "Connect" di samping perangkat Anda.
   4. Setujui dialog izin USB Accessory di Android (tap OK).
   5. Pada koneksi pertama, cocokkan kode pairing 6 digit lalu tap Pair.

B. Lewat Wi-Fi Lokal Terenkripsi (setelah pernah dipasangkan lewat USB-C):
   1. Pasangkan dulu sekali lewat kabel USB-C (cara A). Perangkat baru tidak
      bisa dipasangkan lewat Wi-Fi.
   2. Pastikan Mac dan Android berada di jaringan Wi-Fi yang sama.
   3. Di menu bar Mac, buka WiredDisplay > General, pilih Auto atau Wi-Fi.
   4. Pastikan aplikasi WiredDisplay di Android sedang terbuka di layar depan.

4. Tips
-------
- Ketuk tombol bulat Controls di Android untuk mengatur Display Space,
  Quality, Brightness, Volume Mac, Speaker/Mic, Quick Actions, dan Soft Keyboard.
- Secara default input dimatikan demi keamanan; aktifkan "Allow Input from iPad"
  di tab Input pada menu bar Mac untuk menggunakan sentuhan/stylus/keyboard.
- Jika Wi-Fi tidak tersambung, matikan VPN / AP Isolation atau gunakan kabel USB-C.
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

IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')}"
[ -n "$IDENTITY" ] && codesign --force --timestamp=none --sign "$IDENTITY" "$DMG"
hdiutil verify -quiet "$DMG"
echo "built $DMG ($(du -h "$DMG" | cut -f1))"
