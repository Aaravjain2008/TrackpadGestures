#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/TrackpadGestures.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

echo "Building TrackpadGestures (release)..."
swift build -c release --package-path "$ROOT_DIR" --product TrackpadGestures
BIN_DIR="$(swift build -c release --package-path "$ROOT_DIR" --show-bin-path)"
BINARY_PATH="$BIN_DIR/TrackpadGestures"

if [ ! -f "$BINARY_PATH" ]; then
    echo "Error: compiled binary not found at $BINARY_PATH" >&2
    exit 1
fi

rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$BINARY_PATH" "$MACOS_DIR/TrackpadGestures"
chmod +x "$MACOS_DIR/TrackpadGestures"
cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"
printf 'APPL????' > "$CONTENTS_DIR/PkgInfo"

echo "Ad-hoc signing $APP_BUNDLE..."
codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --verbose=2 "$APP_BUNDLE"

echo "Built: $APP_BUNDLE"
