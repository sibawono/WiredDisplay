#!/bin/bash
# Builds dist/WiredDisplay-<version>.dmg: the host app, an Applications
# shortcut, and a README. The audio driver and iPad Touch ID / Face ID unlock
# are installed from the app itself (Audio and Touch ID & Security tabs), which
# carries them prebuilt; the DMG has no separate installer scripts.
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

# Optional companion iPad IPA signer (SignRelay.app): pass SIGN_RELAY_APP=/path/to/SignRelay.app
# to bundle a debug-stripped, ad-hoc-signed copy right inside the DMG so users can install the
# iPad IPA without searching for third-party sideloading tools.
if [[ -n "${SIGN_RELAY_APP:-}" ]]; then
    if [[ ! -d "$SIGN_RELAY_APP" ]]; then
        echo "error: SIGN_RELAY_APP not found: $SIGN_RELAY_APP" >&2
        exit 1
    fi
    ditto "$SIGN_RELAY_APP" "$ROOT/SignRelay.app"
    if [[ -f "$ROOT/SignRelay.app/Contents/MacOS/SignRelay" ]]; then
        strip -S "$ROOT/SignRelay.app/Contents/MacOS/SignRelay" 2>/dev/null || true
    fi
    xattr -cr "$ROOT/SignRelay.app"
    codesign --force --options runtime --timestamp=none --sign "$SIGN_IDENTITY" "$ROOT/SignRelay.app" >/dev/null 2>&1
    codesign --verify --strict "$ROOT/SignRelay.app"
fi

cat > "$ROOT/README.txt" <<EOF
WiredDisplay $VERSION - use an iPad or Android device as a display for this Mac

1. Drag WiredDisplayHost to Applications (or ~/Applications) and open it.
   It lives in the menu bar (screen + USB icon); there is no Dock icon.
   It adds itself to Login Items (menu: "Open at Login" to turn off).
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

cat > "$ROOT/PANDUAN-INSTALASI.txt" <<EOF
Panduan Instalasi WiredDisplay $VERSION (Mac + Android / iPad)
==============================================================

1. Instalasi di Mac (WiredDisplay-$VERSION.dmg)
----------------------------------------------
1. Tarik WiredDisplayHost.app ke folder Applications (atau ~/Applications).
2. Buka WiredDisplayHost.app.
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

# Volume icon.
cp macOSHost/Resources/AppIcon.icns "$ROOT/.VolumeIcon.icns"

DMG="dist/WiredDisplay-$VERSION.dmg"
rm -f "$DMG"
xattr -cr "$ROOT"
RW="$STAGE/rw.dmg"
hdiutil create -quiet -volname "WiredDisplay $VERSION" -srcfolder "$ROOT" -fs HFS+ -format UDRW -ov "$RW"
# Mark the volume as having a custom icon.
MOUNT="$STAGE/mnt"
diskutil image attach --nobrowse --mountPoint "$MOUNT" "$RW" >/dev/null
SetFile -a C "$MOUNT" 2>/dev/null || true
diskutil eject "$MOUNT" >/dev/null
hdiutil convert -quiet "$RW" -format UDZO -imagekey zlib-level=9 -o "$DMG"

IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')}"
[ -n "$IDENTITY" ] && codesign --force --timestamp=none --sign "$IDENTITY" "$DMG"
hdiutil verify -quiet "$DMG"
echo "built $DMG ($(du -h "$DMG" | cut -f1))"
