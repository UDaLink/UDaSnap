#!/bin/bash
# Submit a Developer ID signed .app to Apple's notary service, then staple
# the ticket so the app works offline and passes Gatekeeper.
#
# Prerequisites:
#   xcrun notarytool store-credentials "UDaSnap Notary" ...
#   NOTARY_PROFILE="UDaSnap Notary" bash ./scripts/notarize.sh dist/UDaSnap.app
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${1:-$ROOT/dist/UDaSnap.app}"
PROFILE="${NOTARY_PROFILE:-}"

if [ ! -d "$APP" ]; then
    echo "!! App bundle not found: $APP"
    exit 1
fi
if [ -z "$PROFILE" ]; then
    echo "!! NOTARY_PROFILE is required (create it with 'xcrun notarytool store-credentials')."
    exit 1
fi

SIGN_INFO="$(codesign -dv --verbose=4 "$APP" 2>&1 || true)"
if ! printf '%s' "$SIGN_INFO" | grep -Fq "Authority=Developer ID Application"; then
    echo "!! $APP is not signed with a Developer ID Application certificate."
    exit 1
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT
ZIP="$TMP_DIR/UDaSnap-notarize.zip"
SUBMIT_JSON="$TMP_DIR/notarytool-submit.json"

echo "==> Creating notarization archive"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"

echo "==> Submitting to Apple notary service"
if ! xcrun notarytool submit "$ZIP" \
    --keychain-profile "$PROFILE" \
    --wait \
    --timeout 30m \
    --output-format json > "$SUBMIT_JSON"; then
    echo "!! notarytool submit failed"
    [ -f "$SUBMIT_JSON" ] && cat "$SUBMIT_JSON"
    exit 1
fi

STATUS="$(plutil -extract status raw -o - "$SUBMIT_JSON" 2>/dev/null || true)"
if [ "$STATUS" != "Accepted" ]; then
    echo "!! Notarization status: ${STATUS:-unknown}"
    cat "$SUBMIT_JSON"
    exit 1
fi

echo "==> Stapling notarization ticket"
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"

echo "==> Gatekeeper check"
spctl -a -vvv -t install "$APP"

echo "Done: $APP is signed, notarized, and stapled."
