#!/bin/bash
# Draws Resources/AppIcon.icns and docs/icon.png from the mark in Sources/Sunmao/UI/JointMark.swift.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

mkdir "$WORK/AppIcon.iconset"
cp "$ROOT/Scripts/make-icon.swift" "$WORK/main.swift"
swiftc -o "$WORK/make-icon" "$WORK/main.swift" "$ROOT/Sources/Sunmao/UI/JointMark.swift"
"$WORK/make-icon" "$WORK/AppIcon.iconset" "$ROOT/docs/icon.png"
iconutil -c icns -o "$ROOT/Resources/AppIcon.icns" "$WORK/AppIcon.iconset"
echo "Wrote Resources/AppIcon.icns and docs/icon.png"
