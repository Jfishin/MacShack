#!/bin/bash
set -euo pipefail
OUT="$SRCROOT/host/probe/out"; mkdir -p "$OUT"

# The library --on-device-sign-probe signs and loads (host/ShackSigner.mm).
xcrun --sdk iphoneos clang -target arm64-apple-ios26.0 -dynamiclib \
  -install_name @rpath/signing-fixture.dylib "$SRCROOT/host/probe/signing_fixture.c" -o "$OUT/signing-fixture.dylib"
codesign -f -s - "$OUT/signing-fixture.dylib"

# Copy into the app bundle's Resources.
mkdir -p "$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"
cp "$OUT/signing-fixture.dylib" "$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/"
