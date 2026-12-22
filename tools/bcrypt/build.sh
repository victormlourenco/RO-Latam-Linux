#!/bin/bash
# Rebuild the patched bcrypt.dll files from the sources GE-Proton11-19 uses.
# Usage: tools/bcrypt/build.sh [output-dir]   (default: this directory)
# Needs: git, curl, autoconf, flex, bison, perl, python3, make, gcc,
#        gcc-mingw-w64-i686, gcc-mingw-w64-x86-64, libgnutls28-dev
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="$(mkdir -p "${1:-$HERE}" && cd "${1:-$HERE}" && pwd)"
WINE_COMMIT=7f082c6bc0fefc57c20b6081f65046a22ee8441e
GE_COMMIT=ba902ccae8f8a56cce149154490078c8f0b780be
GE_PATCH="https://raw.githubusercontent.com/GloriousEggroll/proton-ge-custom/$GE_COMMIT/patches/wine-hotfixes/pending/bcrypt-kdf-secret-append-for-le-mans-ultimate.patch"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

git init -q "$WORK/wine"
cd "$WORK/wine"
git fetch -q --depth 1 https://github.com/ValveSoftware/wine "$WINE_COMMIT"
git checkout -q FETCH_HEAD
curl -fsSL "$GE_PATCH" | git apply
git apply "$HERE/rsa-keylength.patch"

tools/make_requests
perl tools/make_specfiles
perl dlls/winevulkan/make_vulkan
autoreconf -f

mkdir "$WORK/build"
cd "$WORK/build"
"$WORK/wine/configure" --enable-archs=i386,x86_64 --without-x \
    --without-freetype --without-wayland --without-vulkan --disable-winevulkan
make -j"$(nproc)" dlls/bcrypt/i386-windows/bcrypt.dll dlls/bcrypt/x86_64-windows/bcrypt.dll

for pair in i386:i686 x86_64:x86_64; do
    arch="${pair%%:*}-windows"
    mkdir -p "$OUT/$arch"
    "${pair##*:}-w64-mingw32-strip" --strip-debug \
        -o "$OUT/$arch/bcrypt.dll" "dlls/bcrypt/$arch/bcrypt.dll"
done
echo "Built $OUT/{i386,x86_64}-windows/bcrypt.dll"
