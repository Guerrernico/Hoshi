#!/bin/bash
#
# Builds an unsigned iOS .ipa for Hoshi. Meant to run on macOS (locally or in
# GitHub Actions, see .github/workflows/build-ipa.yml) since Xcode has no
# Windows/Linux toolchain.
#
# Signing is intentionally disabled: the resulting IPA must be re-signed with
# a tool such as AltStore/SideStore/Sideloadly before it can be installed on
# a device.

set -e

cd "$(dirname "$0")"

WORKING_LOCATION="$(pwd)"
PROJECT_NAME="Hoshi"
SCHEME="Hoshi"

mkdir -p build
cd build

BUILD_INVOCATION_DIR=$(mktemp -d "$WORKING_LOCATION/build/.ipa-build.XXXXXX")
trap 'rm -rf "$BUILD_INVOCATION_DIR"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

DERIVED_DATA_PATH="$BUILD_INVOCATION_DIR/DerivedData"
ARCHIVE_PATH="$BUILD_INVOCATION_DIR/$PROJECT_NAME.xcarchive"

xcodebuild archive \
    -project "$WORKING_LOCATION/$PROJECT_NAME.xcodeproj" \
    -scheme "$SCHEME" \
    -configuration Release \
    -archivePath "$ARCHIVE_PATH" \
    -destination "generic/platform=iOS" \
    -sdk iphoneos \
    -derivedDataPath "$DERIVED_DATA_PATH" \
    CODE_SIGN_IDENTITY="" \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGNING_ALLOWED=NO \
    ENABLE_USER_SCRIPT_SANDBOXING=NO \
    -skipPackagePluginValidation

if [ ! -d "$ARCHIVE_PATH" ]; then
    echo "Error: Archive failed to create at $ARCHIVE_PATH"
    exit 1
fi

APP_PATH="$ARCHIVE_PATH/Products/Applications/$PROJECT_NAME.app"
if [ ! -d "$APP_PATH" ]; then
    APP_PATH="$(find "$ARCHIVE_PATH/Products/Applications" -maxdepth 1 -type d -name "*.app" 2>/dev/null | head -n 1)"
    if [ -z "$APP_PATH" ] || [ ! -d "$APP_PATH" ]; then
        echo "Error: App not found at $ARCHIVE_PATH/Products/Applications"
        find "$ARCHIVE_PATH" -type d -name "*.app" 2>/dev/null || echo "No app bundles found"
        exit 1
    fi
fi

cd "$BUILD_INVOCATION_DIR"
mkdir Payload
cp -r "$APP_PATH" "Payload/$PROJECT_NAME.app"

if [ -f "Payload/$PROJECT_NAME.app/$PROJECT_NAME" ]; then
    strip "Payload/$PROJECT_NAME.app/$PROJECT_NAME" 2>/dev/null || true
fi

rm -rf "Payload/$PROJECT_NAME.app/_CodeSignature" 2>/dev/null || true
rm -f "Payload/$PROJECT_NAME.app/embedded.mobileprovision" 2>/dev/null || true

zip -qry "$PROJECT_NAME.ipa" Payload
mv -f "$PROJECT_NAME.ipa" "$WORKING_LOCATION/build/$PROJECT_NAME.ipa"

rm -rf Payload
rm -rf "$ARCHIVE_PATH"

echo "Built build/$PROJECT_NAME.ipa"
