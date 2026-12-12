#!/usr/bin/env bash
# Builds and signs app.wireddisplay.host.camera.systemextension (CoreMediaIO Camera Extension)
# into $OUT (default: build/camera-extension).
# Requires a Developer ID (or Mac Development) signing identity and provisioning profile.
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${OUT:-${REPO_ROOT}/build/camera-extension}"
PROFILE="${CAMERA_PROFILE:-${REPO_ROOT}/docs/evidence/profiles/WiredDisplayCamera.provisionprofile}"

if [[ ! -f "${PROFILE}" ]]; then
    echo "note: camera provisioning profile not found at ${PROFILE}; skipping CMIOExtension build" >&2
    exit 2
fi

# Extract Team ID and Bundle ID directly from the provisioning profile so no personal IDs are hardcoded.
PROFILE_PLIST="$(mktemp "${TMPDIR:-/tmp}/wd-cam-prof.XXXXXX.plist")"
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/wd-cam-stage.XXXXXX")"
trap 'rm -rf "${STAGE}" "${PROFILE_PLIST}"' EXIT

security cms -D -i "${PROFILE}" > "${PROFILE_PLIST}" 2>/dev/null
APP_ID="$(/usr/libexec/PlistBuddy -c "Print :Entitlements:com.apple.application-identifier" "${PROFILE_PLIST}")"
TEAM_ID="$(/usr/libexec/PlistBuddy -c "Print :Entitlements:com.apple.developer.team-identifier" "${PROFILE_PLIST}")"
BUNDLE_ID="${APP_ID#${TEAM_ID}.}"
VERSION="${VERSION:-$(sed -n 's/.*<key>CFBundleShortVersionString<\/key><string>\(.*\)<\/string>.*/\1/p' "${REPO_ROOT}/scripts/build-host-app.sh")}"
BUILD_NUM="${BUILD_NUM:-$(sed -n 's/.*<key>CFBundleVersion<\/key><string>\(.*\)<\/string>.*/\1/p' "${REPO_ROOT}/scripts/build-host-app.sh")}"

EXT="${STAGE}/${BUNDLE_ID}.systemextension"
mkdir -p "${EXT}/Contents/MacOS"

swiftc -O -target arm64-apple-macos14.0 \
    -framework CoreMediaIO -framework CoreMedia -framework CoreVideo \
    -framework CoreGraphics -framework Foundation \
    "${REPO_ROOT}/MacVirtualDevices/CameraExtension/WiredDisplayCameraExtension.swift" \
    -o "${EXT}/Contents/MacOS/${BUNDLE_ID}"
strip -S "${EXT}/Contents/MacOS/${BUNDLE_ID}"

cp "${PROFILE}" "${EXT}/Contents/embedded.provisionprofile"

cat > "${EXT}/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleDisplayName</key><string>WiredDisplay Camera</string>
  <key>CFBundleExecutable</key><string>${BUNDLE_ID}</string>
  <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>WiredDisplay Camera</string>
  <key>CFBundlePackageType</key><string>SYSX</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${BUILD_NUM}</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSSystemExtensionUsageDescription</key>
  <string>WiredDisplay uses this Camera Extension to make your iPad camera available as a native webcam in Zoom, Meet, FaceTime, and other apps.</string>
  <key>CMIOExtension</key>
  <dict>
    <key>CMIOExtensionMachServiceName</key>
    <string>${TEAM_ID}.${BUNDLE_ID}</string>
  </dict>
</dict>
</plist>
PLIST

HOST_BUNDLE_ID="${BUNDLE_ID%.camera}"
cat > "${STAGE}/entitlements.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>com.apple.security.app-sandbox</key><true/>
  <key>com.apple.security.application-groups</key>
  <array>
    <string>${TEAM_ID}.${HOST_BUNDLE_ID}</string>
  </array>
  <key>com.apple.application-identifier</key><string>${APP_ID}</string>
  <key>com.apple.developer.team-identifier</key><string>${TEAM_ID}</string>
</dict>
</plist>
PLIST

IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Developer ID Application/ {print $2; exit}')}"
IDENTITY="${IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')}"
if [[ -z "${IDENTITY}" || "${IDENTITY}" == "-" ]]; then
    echo "error: CMIOExtension requires a valid Developer ID or Apple Development certificate" >&2
    exit 1
fi

xattr -cr "${EXT}"
codesign --force --options runtime --timestamp --entitlements "${STAGE}/entitlements.plist" --sign "${IDENTITY}" "${EXT}"
codesign --verify --strict "${EXT}"

mkdir -p "${OUT}"
rm -rf "${OUT}/${BUNDLE_ID}.systemextension"
ditto "${EXT}" "${OUT}/${BUNDLE_ID}.systemextension"
echo "built ${OUT}/${BUNDLE_ID}.systemextension (signed with ${IDENTITY:0:8}…)"
