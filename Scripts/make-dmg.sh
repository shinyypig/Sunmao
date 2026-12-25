#!/bin/bash
# Builds Sunmao and packs it into build/Sunmao-<version>.dmg, with a link to
# the Applications folder to drag it to, and a checksum next to it. The version
# is CFBundleShortVersionString in Resources/Info.plist.
#
# Refuses an ad-hoc signature: users would lose the permissions they granted
# with every update. See build-app.sh for the identity.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

if [ -n "$(git status --porcelain)" ]; then
    echo "error: there are changes that are not committed" >&2
    exit 1
fi

Scripts/build-app.sh
if codesign -dv build/Sunmao.app 2>&1 | grep -q "Signature=adhoc"; then
    echo "error: signed ad-hoc; a release needs a signing certificate" >&2
    exit 1
fi
codesign --verify --strict --deep build/Sunmao.app

VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" build/Sunmao.app/Contents/Info.plist)"
DMG="Sunmao-$VERSION.dmg"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
chmod 755 "$STAGE"
ditto build/Sunmao.app "$STAGE/Sunmao.app"
ln -s /Applications "$STAGE/Applications"

rm -f "build/$DMG" "build/$DMG.sha256"
hdiutil create -quiet -volname "Sunmao $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO "build/$DMG"
hdiutil verify -quiet "build/$DMG"
(cd build && shasum -a 256 "$DMG" > "$DMG.sha256")
echo "Packed build/$DMG"
cat "build/$DMG.sha256"
