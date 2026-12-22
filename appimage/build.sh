#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
APPIMAGE_DIR="$(pwd)"
ROOT="$(dirname "$APPIMAGE_DIR")"

APPIMAGETOOL_VERSION="${APPIMAGETOOL_VERSION:-1.9.1}"
APPIMAGETOOL_URL="https://github.com/AppImage/appimagetool/releases/download/$APPIMAGETOOL_VERSION/appimagetool-x86_64.AppImage"
APPIMAGETOOL="$APPIMAGE_DIR/build/appimagetool-x86_64.AppImage"

BUILD_DIR="$APPIMAGE_DIR/build"
APPDIR="$BUILD_DIR/AppDir"
OUTPUT="$ROOT/RO-Latam-Linux-x86_64.AppImage"

fail() {
    echo "error: $*" >&2
    exit 1
}

mkdir -p "$BUILD_DIR"

if [[ ! -x "$APPIMAGETOOL" ]]; then
    echo "==> downloading appimagetool $APPIMAGETOOL_VERSION"
    curl -L --fail --retry 5 --retry-delay 5 --retry-all-errors \
        -o "$APPIMAGETOOL" "$APPIMAGETOOL_URL" || fail "appimagetool download failed"
    chmod +x "$APPIMAGETOOL"
fi

echo "==> assembling AppDir"
rm -rf "$APPDIR"
mkdir -p "$APPDIR/tools"

cp "$APPIMAGE_DIR/AppRun" "$APPDIR/AppRun"
chmod +x "$APPDIR/AppRun"
cp "$APPIMAGE_DIR/ro-latam-linux.desktop" "$APPDIR/ro-latam-linux.desktop"
cp "$APPIMAGE_DIR/ro-latam-linux.png" "$APPDIR/ro-latam-linux.png"

cp "$ROOT/tools/common.sh" "$APPDIR/tools/common.sh"
cp "$ROOT/tools/patch_wintrust.py" "$APPDIR/tools/patch_wintrust.py"
cp -r "$ROOT/tools/bcrypt" "$APPDIR/tools/bcrypt"
cp -r "$ROOT/tools/steam_stub" "$APPDIR/tools/steam_stub"

echo "==> running appimagetool"
ARCH=x86_64 "$APPIMAGETOOL" "$APPDIR" "$OUTPUT" || fail "appimagetool failed"

echo
echo "Built $OUTPUT"
