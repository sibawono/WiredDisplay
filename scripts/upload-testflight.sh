#!/usr/bin/env bash
# Archives the iPad client (WiredDisplayClient) and uploads it directly to
# App Store Connect / TestFlight using Automatic signing.
#
# Usage:
#   DEVELOPMENT_TEAM=<TEAM_ID> scripts/upload-testflight.sh
# (Or leave DEVELOPMENT_TEAM unset to read it from docs/evidence/profiles/WiredDisplayHost.provisionprofile.)
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

BUNDLE_PREFIX="${WD_BUNDLE_PREFIX:-app.wireddisplay}"
TEAM_ID="${DEVELOPMENT_TEAM:-}"
if [[ -z "$TEAM_ID" && -f "docs/evidence/profiles/WiredDisplayHost.provisionprofile" ]]; then
    PROF_PLIST="$(mktemp "${TMPDIR:-/tmp}/wd-tf-prof.XXXXXX.plist")"
    security cms -D -i "docs/evidence/profiles/WiredDisplayHost.provisionprofile" > "$PROF_PLIST" 2>/dev/null
    TEAM_ID="$(/usr/libexec/PlistBuddy -c "Print :Entitlements:com.apple.developer.team-identifier" "$PROF_PLIST")"
    rm -f "$PROF_PLIST"
fi
if [[ -z "$TEAM_ID" ]]; then
    echo "error: set DEVELOPMENT_TEAM=<TEAM_ID>" >&2
    exit 1
fi

STAGE="$(mktemp -d "${TMPDIR:-/tmp}/wd-testflight.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
ARCHIVE="$STAGE/WiredDisplayClient.xcarchive"
EXPORT_PLIST="$STAGE/ExportOptions.plist"
EXPORT_DIR="$STAGE/export"

echo "Archiving WiredDisplayClient (${BUNDLE_PREFIX}.client, team ${TEAM_ID})…"
xcodebuild archive \
    -project iPadOSClient/WiredDisplayClient/WiredDisplayClient.xcodeproj \
    -scheme WiredDisplayClient \
    -configuration Release \
    -destination "generic/platform=iOS" \
    -archivePath "$ARCHIVE" \
    -allowProvisioningUpdates \
    DEVELOPMENT_TEAM="$TEAM_ID" \
    WD_BUNDLE_PREFIX="$BUNDLE_PREFIX" \
    CODE_SIGN_STYLE=Automatic

DEST="upload"
if [[ "${EXPORT_ONLY:-0}" == "1" ]]; then
    DEST="export"
fi

cat > "$EXPORT_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key>
    <string>app-store-connect</string>
    <key>destination</key>
    <string>${DEST}</string>
    <key>teamID</key>
    <string>${TEAM_ID}</string>
    <key>signingStyle</key>
    <string>automatic</string>
    <key>stripSwiftSymbols</key>
    <true/>
    <key>uploadSymbols</key>
    <true/>
</dict>
</plist>
PLIST

echo "Exporting / uploading to TestFlight (${DEST})…"
xcodebuild -exportArchive \
    -archivePath "$ARCHIVE" \
    -exportPath "$EXPORT_DIR" \
    -exportOptionsPlist "$EXPORT_PLIST" \
    -allowProvisioningUpdates

echo "Done! Check App Store Connect > TestFlight in ~5–10 minutes."
