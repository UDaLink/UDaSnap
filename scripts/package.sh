#!/bin/bash
# Create the release zip and SHA-256 file from dist/UDaSnap.app.
# PACKAGE_LABEL controls the asset suffix (default: unsigned; release: notarized).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/dist/UDaSnap.app"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
LABEL="${PACKAGE_LABEL:-unsigned}"
case "$LABEL" in
    *[!A-Za-z0-9._-]*)
        echo "!! PACKAGE_LABEL may only contain letters, numbers, dot, underscore, and hyphen."
        exit 1
        ;;
esac
ZIP="UDaSnap-${VERSION}-macos-universal-${LABEL}.zip"

ditto -c -k --sequesterRsrc --keepParent "$APP" "$ROOT/dist/$ZIP"
(cd "$ROOT/dist" && shasum -a 256 "$ZIP" > SHA256SUMS.txt)

echo "Created dist/$ZIP"
echo "Created dist/SHA256SUMS.txt"
