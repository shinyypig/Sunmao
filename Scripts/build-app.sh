#!/bin/bash
# Builds Sunmao and assembles a signed build/Sunmao.app. Needs only the
# Swift toolchain (Command Line Tools are enough, Xcode is not required).
#
#   Scripts/build-app.sh            release build
#   Scripts/build-app.sh debug      debug build
#
# Signing: macOS ties granted permissions (Accessibility, Screen Recording)
# to the code signature. With a stable identity they survive rebuilds; with
# ad-hoc signing they are lost on every build. Set SUNMAO_SIGN_IDENTITY to
# the name of a code signing certificate in your keychain (default:
# "Sunmao Dev"). If it is not found, the script falls back to ad-hoc.
set -euo pipefail

CONFIG="${1:-release}"
IDENTITY="${SUNMAO_SIGN_IDENTITY:-Sunmao Dev}"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$ROOT/build/Sunmao.app"

cd "$ROOT"
swift build -c "$CONFIG"
BIN="$(swift build -c "$CONFIG" --show-bin-path)/Sunmao"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/Sunmao"
# Debug symbols name every source file by its path on this Mac.
if [ "$CONFIG" = release ]; then strip -S "$APP/Contents/MacOS/Sunmao"; fi
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
mkdir -p "$APP/Contents/Resources"
cp -R "$ROOT/Resources/"*.lproj "$APP/Contents/Resources/"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/"

# The build number is the number of commits.
if BUILD="$(git rev-list --count HEAD 2>/dev/null)"; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD" "$APP/Contents/Info.plist"
fi

# No -v: a self-signed certificate is listed as untrusted, yet signs fine and
# gives the stable signature that permissions are tied to.
if security find-identity -p codesigning | grep -Fq "\"$IDENTITY\""; then
    codesign --force --sign "$IDENTITY" "$APP"
    echo "Signed with identity: $IDENTITY"
else
    codesign --force --sign - "$APP"
    echo "warning: signing identity \"$IDENTITY\" not found; signed ad-hoc." >&2
    echo "warning: granted permissions will be lost on the next build." >&2
fi

echo "Built $APP"
