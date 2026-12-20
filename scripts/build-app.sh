#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
EXEC_SOURCE_NAME="Notch"
APP_NAME="Noafana"
DISPLAY_NAME="NOAFANA"
BUNDLE_ID="com.tomas.noafana"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
LEGACY_BUNDLE="$BUILD_DIR/Notch.app"
LEGACY_YANA_BUNDLE="$BUILD_DIR/Yana.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
FRAMEWORKS_DIR="$CONTENTS_DIR/Frameworks"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

cd "$ROOT_DIR"

echo "Building $DISPLAY_NAME ($APP_NAME.app, release)..."
swift build -c release -Xlinker -dead_strip

BIN_DIR="$(swift build -c release --show-bin-path)"
BIN_PATH="$BIN_DIR/$EXEC_SOURCE_NAME"
BRIDGE_DYLIB="$BIN_DIR/libNotchMediaBridge.dylib"
if [[ ! -f "$BIN_PATH" ]]; then
    echo "Error: compiled binary not found at $BIN_PATH"
    exit 1
fi
if [[ ! -f "$BRIDGE_DYLIB" ]]; then
    echo "Error: MediaRemote bridge dylib not found at $BRIDGE_DYLIB"
    exit 1
fi

rm -rf "$LEGACY_BUNDLE" "$LEGACY_YANA_BUNDLE" "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$FRAMEWORKS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"
strip -x "$MACOS_DIR/$APP_NAME" || true

cp "$BRIDGE_DYLIB" "$FRAMEWORKS_DIR/libNotchMediaBridge.dylib"
strip -x "$FRAMEWORKS_DIR/libNotchMediaBridge.dylib" || true

ICON_FILE="$ROOT_DIR/assets/Noafana.icns"
ICON_PLIST_ENTRY=""
if [[ -f "$ICON_FILE" ]]; then
    cp "$ICON_FILE" "$RESOURCES_DIR/Noafana.icns"
    ICON_PLIST_ENTRY="    <key>CFBundleIconFile</key>
    <string>Noafana</string>"
fi

cat > "$CONTENTS_DIR/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>$DISPLAY_NAME</string>
    <key>CFBundleExecutable</key>
    <string>$APP_NAME</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
$ICON_PLIST_ENTRY
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAudioCaptureUsageDescription</key>
    <string>NOAFANA uses system audio only to drive the optional audio-reactive visualizer bars.</string>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
</dict>
</plist>
EOF

codesign --force --deep --sign - "$APP_BUNDLE"

echo "Built $APP_BUNDLE"
ls -lh "$MACOS_DIR/$APP_NAME"
