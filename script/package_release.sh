#!/usr/bin/env bash
set -euo pipefail

APP_NAME="LosslessSwitcher"
DISPLAY_NAME="无损切换器"
BUNDLE_ID="com.codex.LosslessSwitcher"
MIN_SYSTEM_VERSION="14.0"
RELEASE_TAG="${RELEASE_TAG:-v0.1.0-beta.1}"
TAG_VERSION="${RELEASE_TAG#v}"
TAG_VERSION="${TAG_VERSION%%-*}"
VERSION="${VERSION:-$TAG_VERSION}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
ARCHITECTURE="$(uname -m)"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PACKAGE_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/losslessswitcher-package.XXXXXX")"
DIST_DIR="$PACKAGE_ROOT/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
APP_CONTENTS="$APP_BUNDLE/Contents"
APP_MACOS="$APP_CONTENTS/MacOS"
APP_RESOURCES="$APP_CONTENTS/Resources"
APP_BINARY="$APP_MACOS/$APP_NAME"
INFO_PLIST="$APP_CONTENTS/Info.plist"
ICON_SOURCE="$ROOT_DIR/Resources/AppIcon/AppIcon.icns"
LOCALIZATION_SOURCE="$ROOT_DIR/Resources/Localization/zh-Hans.lproj"
LOCALIZATION_DESTINATION="$APP_RESOURCES/zh-Hans.lproj"
DMG_STAGING="$DIST_DIR/dmg-root"
OUTPUT_BASENAME="$APP_NAME-$RELEASE_TAG-macos-$ARCHITECTURE"
DMG_PATH="$ROOT_DIR/outputs/$OUTPUT_BASENAME.dmg"
CHECKSUM_PATH="$ROOT_DIR/outputs/$OUTPUT_BASENAME.sha256"

cleanup() {
  rm -rf "$PACKAGE_ROOT"
}
trap cleanup EXIT

mkdir -p "$APP_MACOS" "$APP_RESOURCES" "$DMG_STAGING" "$ROOT_DIR/outputs"
rm -f "$DMG_PATH" "$CHECKSUM_PATH"

swift build -c release
BUILD_BINARY="$(swift build -c release --show-bin-path)/$APP_NAME"

/usr/bin/ditto --norsrc "$BUILD_BINARY" "$APP_BINARY"
chmod +x "$APP_BINARY"
/usr/bin/ditto --norsrc "$ICON_SOURCE" "$APP_RESOURCES/AppIcon.icns"
mkdir -p "$LOCALIZATION_DESTINATION"
/usr/bin/ditto --norsrc \
  "$LOCALIZATION_SOURCE/InfoPlist.strings" \
  "$LOCALIZATION_DESTINATION/InfoPlist.strings"

cat >"$INFO_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>$APP_NAME</string>
  <key>CFBundleDisplayName</key>
  <string>$DISPLAY_NAME</string>
  <key>CFBundleIdentifier</key>
  <string>$BUNDLE_ID</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleName</key>
  <string>$DISPLAY_NAME</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleDevelopmentRegion</key>
  <string>zh-Hans</string>
  <key>CFBundleLocalizations</key>
  <array>
    <string>zh-Hans</string>
  </array>
  <key>CFBundleShortVersionString</key>
  <string>$VERSION</string>
  <key>CFBundleVersion</key>
  <string>$BUILD_NUMBER</string>
  <key>LSMinimumSystemVersion</key>
  <string>$MIN_SYSTEM_VERSION</string>
  <key>NSAppleEventsUsageDescription</key>
  <string>LosslessSwitcher 需要读取并控制当前 Apple Music 曲目，用于匹配输出采样率和提供播放控制。</string>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
</dict>
</plist>
PLIST

xattr -cr "$APP_BUNDLE"
/usr/bin/codesign \
  --force \
  --sign "$SIGN_IDENTITY" \
  --timestamp=none \
  "$APP_BUNDLE"
/usr/bin/codesign --verify --deep --strict "$APP_BUNDLE"

/usr/bin/ditto --norsrc "$APP_BUNDLE" "$DMG_STAGING/$APP_NAME.app"
ln -s /Applications "$DMG_STAGING/Applications"

hdiutil create \
  -volname "$DISPLAY_NAME" \
  -srcfolder "$DMG_STAGING" \
  -ov \
  -format UDZO \
  "$DMG_PATH"

hdiutil verify "$DMG_PATH"

(
  cd "$ROOT_DIR/outputs"
  shasum -a 256 "$(basename "$DMG_PATH")" >"$(basename "$CHECKSUM_PATH")"
)

echo "DMG: $DMG_PATH"
echo "SHA-256: $CHECKSUM_PATH"
