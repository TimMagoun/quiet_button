#!/bin/sh
# Build + assemble + sign QuietButton.app into ~/Applications.
# Identity: the self-signed cert from scripts/SIGNING.md must exist in the
# login keychain BEFORE the first Accessibility grant (TCC follows identity).
set -eu

SIGN_IDENTITY="${SIGN_IDENTITY:-Tim Magoun Code}"
APP_NAME="QuietButton"
BUNDLE_ID="local.quietbutton"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
DEST="$HOME/Applications/$APP_NAME.app"

cd "$ROOT"
echo "== swift build -c release =="
swift build -c release

BIN_SRC="$(swift build -c release --show-bin-path)/$APP_NAME"
if [ ! -f "$BIN_SRC" ]; then
    echo "error: built binary not found at $BIN_SRC" >&2
    exit 1
fi

echo "== assembling $APP_BUNDLE =="
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$BIN_SRC" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
# App icon (mic with slash).
if [ -f "$ROOT/Resources/AppIcon.icns" ]; then
    cp "$ROOT/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

cat > "$APP_BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>$APP_NAME</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

echo "== codesign (identity: $SIGN_IDENTITY) =="
if ! security find-identity -v -p codesigning 2>/dev/null | grep -q "$SIGN_IDENTITY"; then
    echo "error: identity '$SIGN_IDENTITY' not found. See scripts/SIGNING.md" >&2
    exit 1
fi
codesign --force --deep --options runtime --timestamp=none \
    --sign "$SIGN_IDENTITY" --identifier "$BUNDLE_ID" "$APP_BUNDLE"
codesign --verify --verbose "$APP_BUNDLE"

echo "== installing to $DEST =="
mkdir -p "$(dirname "$DEST")"
rm -rf "$DEST"
cp -R "$APP_BUNDLE" "$DEST"
echo "installed: $DEST"
echo "first launch: open \"$DEST\" once, grant Accessibility when prompted."
