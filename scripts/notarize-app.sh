#!/usr/bin/env bash
# Submits an app bundle (default: /Applications/WiredDisplayHost.app) to Apple Notarization
# and staples the ticket so macOS sysextd & Gatekeeper accept Developer ID System Extensions.
set -euo pipefail
APP="${1:-/Applications/WiredDisplayHost.app}"
PROFILE="${NOTARY_PROFILE:-wireddisplay-notary}"

if [[ ! -d "$APP" ]]; then
    echo "error: app not found: $APP" >&2
    exit 1
fi

STAGE="$(mktemp -d "${TMPDIR:-/tmp}/wd-notarize.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
ZIP="$STAGE/WiredDisplayHost.zip"

echo "Zipping $APP…"
ditto -c -k --keepParent "$APP" "$ZIP"

echo "Submitting to Apple Notarization (profile: $PROFILE)…"
xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait

echo "Stapling notarization ticket to $APP…"
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
spctl --assess --type execute -vv "$APP"
echo "Done! $APP is notarized and ready for System Extensions."
