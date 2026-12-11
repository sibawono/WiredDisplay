#!/bin/bash
# Builds WiredDisplayHost.app (menu-bar app, no Dock icon) into build/.
#
# Signed with the first "Apple Development" identity in the keychain so the
# app keeps a stable designated requirement (team + bundle ID): Screen
# Recording and Accessibility grants then survive rebuilds (RISKS R-15).
# Override with SIGN_IDENTITY="<sha1 or name>" or SIGN_IDENTITY=- (ad hoc).
#
# Not sandboxed (usbmuxd socket + private CGVirtualDisplay); not notarized.
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${CONFIG:-release}"
swift build -c "$CONFIG" --product WiredDisplayHost
BIN="$(swift build -c "$CONFIG" --show-bin-path)/WiredDisplayHost"

# Assemble and sign OUTSIDE the project: ~/Documents is synced by iCloud Drive
# here, which tags files with com.apple.fileprovider attributes that codesign
# rejects and creates "… 2.app" conflict copies.
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/wd-host-stage.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/WiredDisplayHost.app"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/WiredDisplayHost"
# No debug map in shipped binaries: it holds absolute build paths (the
# builder's home folder). Symbol names stay; only the debug entries go.
strip -S "$APP/Contents/MacOS/WiredDisplayHost"
mkdir -p "$APP/Contents/Resources/TouchID" "$APP/Contents/Resources/Audio"
cp macOSHost/Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns" # scripts/make-icons.sh
if [[ -f macOSHost/Resources/Assets.car ]]; then
  cp macOSHost/Resources/Assets.car "$APP/Contents/Resources/Assets.car"
fi
for icon_png in StatusIcon-Connected.png StatusIcon-Waiting.png StatusIcon-NoConnection.png; do
  if [[ -f "macOSHost/Resources/$icon_png" ]]; then
    cp "macOSHost/Resources/$icon_png" "$APP/Contents/Resources/$icon_png"
  fi
done
# The Setup Assistant's welcome photo (the iPad app's WelcomeHero, 1600 px JPEG).
cp macOSHost/Resources/WelcomeHero.jpg "$APP/Contents/Resources/WelcomeHero.jpg"

# The audio driver ("iPad Speaker", "iPad Microphone") and the scripts the
# Audio tab's Install / Uninstall buttons open in Terminal.
OUT="$STAGE/driver" ./scripts/build-audio-driver.sh >/dev/null
ditto "$STAGE/driver/WiredDisplayAudio.driver" "$APP/Contents/Resources/Audio/WiredDisplayAudio.driver"
cat > "$APP/Contents/Resources/Audio/InstallAudioDriver.command" <<'CMD'
#!/bin/bash
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
SRC="$DIR/WiredDisplayAudio.driver"
DEST=/Library/Audio/Plug-Ins/HAL/WiredDisplayAudio.driver
echo "WiredDisplay: install the audio driver"
echo
echo "Adds \"iPad Speaker\" and \"iPad Microphone\" to macOS Sound settings."
echo "macOS asks for your Mac password once. Mac sound stops for a second while Core Audio restarts."
echo
if [[ ! -d "$SRC" ]]; then
    echo "The driver is missing from WiredDisplayHost.app. Re-install the app, then try again."
    exit 1
fi
# Replace the whole bundle: copying over an older one could leave its files behind.
sudo rm -rf "$DEST"
sudo ditto "$SRC" "$DEST"
# Remove Gatekeeper quarantine inherited from downloaded DMGs so coreaudiod loads the HAL plugin.
sudo xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true
sudo chown -R root:wheel "$DEST"
sudo chmod -R a+rX "$DEST"
sudo killall coreaudiod || true
sleep 1.5
echo
if system_profiler SPAudioDataType 2>/dev/null | grep -q "iPad Speaker"; then
    echo "Done. Verified: \"iPad Speaker\" and \"iPad Microphone\" are active in Core Audio."
else
    echo "Done. Open the WiredDisplay menu bar panel (Audio tab) to confirm the driver is active."
    echo "If it still shows Not active, reboot your Mac once so Core Audio reloads HAL plugins."
fi
CMD
cat > "$APP/Contents/Resources/Audio/UninstallAudioDriver.command" <<'CMD'
#!/bin/bash
set -euo pipefail
DEST=/Library/Audio/Plug-Ins/HAL/WiredDisplayAudio.driver
echo "WiredDisplay: uninstall the audio driver"
echo
if [[ ! -d "$DEST" ]]; then
    echo "The audio driver is not installed. Nothing to remove."
    exit 0
fi
echo "Removes \"iPad Speaker\" and \"iPad Microphone\" from macOS Sound settings."
echo "macOS asks for your Mac password once. Mac sound stops for a second while Core Audio restarts."
echo
sudo rm -rf "$DEST"
sudo killall coreaudiod || true
echo
echo "Done. Open the WiredDisplay menu bar panel to see the driver's status."
CMD
chmod +x "$APP/Contents/Resources/Audio/InstallAudioDriver.command" "$APP/Contents/Resources/Audio/UninstallAudioDriver.command"

# Bundle prebuilt Touch ID / Face ID PAM + AuthorizationPlugin modules and scripts
# so users can install, repair, or uninstall directly from the menu-bar Touch ID tab.
OUT="$APP/Contents/Resources/TouchID" ./scripts/build-pam-modules.sh >/dev/null 2>&1
cp scripts/install-pam.sh scripts/uninstall-pam.sh "$APP/Contents/Resources/TouchID/"
cat > "$APP/Contents/Resources/TouchID/InstallTouchID.command" <<'CMD'
#!/bin/bash
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
KEY="$HOME/Library/Caches/dev.wireddisplay.host/last_biometric_key.b64"
echo "WiredDisplay — Install Touch ID / Face ID Integration"
echo
if [[ ! -s "$KEY" ]]; then
    echo "No enrolled iPad biometric key found yet."
    echo "Connect your iPad over USB-C, open Controls > More > Enroll Touch ID / Face ID Key, then run this again."
    echo
    exit 1
fi
echo "macOS will ask for your Mac password once to install the PAM and Lock Screen modules."
sudo bash "$DIR/install-pam.sh" --prebuilt "$DIR"
echo
echo "Done. Re-open the WiredDisplay menu bar panel to see the updated status."
CMD
cat > "$APP/Contents/Resources/TouchID/UninstallTouchID.command" <<'CMD'
#!/bin/bash
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
echo "WiredDisplay — Uninstall Touch ID / Face ID Integration"
echo
echo "macOS will ask for your Mac password once to remove the PAM and Lock Screen modules and restore original rules."
sudo bash "$DIR/uninstall-pam.sh"
echo
echo "Done. Re-open the WiredDisplay menu bar panel to see the updated status."
CMD
chmod +x "$APP/Contents/Resources/TouchID/InstallTouchID.command" "$APP/Contents/Resources/TouchID/UninstallTouchID.command"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>dev.wireddisplay.host</string>
  <key>CFBundleName</key><string>WiredDisplayHost</string>
  <key>CFBundleDisplayName</key><string>WiredDisplay</string>
  <key>CFBundleExecutable</key><string>WiredDisplayHost</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIconName</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.5.16</string>
  <key>CFBundleVersion</key><string>27</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSMicrophoneUsageDescription</key>
  <string>WiredDisplay records the "iPad Speaker" loopback device to send Mac audio to your iPad. It does not record your Mac's own microphone.</string>
</dict>
</plist>
PLIST

# Hardened runtime blocks audio input unless the app declares it (D-017).
cat > "$STAGE/entitlements.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>com.apple.security.device.audio-input</key><true/>
</dict>
</plist>
PLIST

IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')}"
IDENTITY="${IDENTITY:--}"
# Extended attributes (provenance, Finder info) make codesign refuse the bundle.
xattr -cr "$APP"
codesign --force --options runtime --timestamp=none --entitlements "$STAGE/entitlements.plist" --sign "$IDENTITY" "$APP"
codesign --verify --strict "$APP"
echo "built $APP (signed with ${IDENTITY:0:8}…)"
codesign -dr - "$APP" 2>&1 | sed -n 's/^designated => /designated requirement: /p'

# Install outside TCC-protected folders (BUG-023): creating a VideoToolbox
# encoder walks the folders around the app bundle, and inside ~/Documents that
# blocks on a "access your Documents folder" prompt, hanging the host.
INSTALL_DIR="${INSTALL_DIR:-$HOME/Applications}"
mkdir -p "$INSTALL_DIR"
if pgrep -x WiredDisplayHost >/dev/null; then echo "note: WiredDisplayHost is running; quit it before launching the new build"; fi
rm -rf "$INSTALL_DIR/WiredDisplayHost.app"
ditto "$APP" "$INSTALL_DIR/WiredDisplayHost.app"
echo "installed $INSTALL_DIR/WiredDisplayHost.app — run it with: open \"$INSTALL_DIR/WiredDisplayHost.app\""
