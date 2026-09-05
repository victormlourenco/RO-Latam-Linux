#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
ROOT="$(pwd)"

GE_PROTON_VERSION="${GE_PROTON_VERSION:-GE-Proton11-6}"
GE_PROTON_URL="${GE_PROTON_URL:-https://github.com/GloriousEggroll/proton-ge-custom/releases/download/$GE_PROTON_VERSION/$GE_PROTON_VERSION-x86_64.tar.gz}"
PROTON_TARBALL="$ROOT/$(basename "$GE_PROTON_URL")"
PROTON_DIR="$ROOT/${GE_PROTON_VERSION}-x86_64"
PROTON_ROOT="$PROTON_DIR/files"
WINE="$PROTON_ROOT/bin/wine"
WINE_DIR="$ROOT/wine"
GAME_DIR="$WINE_DIR/drive_c/Gravity/Ragnarok"

CLIENT_URL="${CLIENT_URL:-https://ro1patch.gnjoylatam.com/LIVE/client/LATAM_RO1_Live_20260601_091136.tar}"
DOWNLOAD_DIR="$ROOT/downloads"
TARBALL="$DOWNLOAD_DIR/$(basename "$CLIENT_URL")"

fail() {
    echo "error: $*" >&2
    echo
    read -r -p "Press Return to close..." || true
    exit 1
}

# download and extract GE-Proton if it isn't already here
if [[ -x "$WINE" ]]; then
    echo "==> $PROTON_DIR already installed"
else
    if [[ -f "$PROTON_TARBALL" ]]; then
        echo "==> resuming download: $PROTON_TARBALL"
    else
        echo "==> downloading $GE_PROTON_URL"
    fi
    curl -L --fail --retry 5 --retry-delay 5 --retry-all-errors -C - \
        -o "$PROTON_TARBALL" "$GE_PROTON_URL" || fail "GE-Proton download failed"

    echo "==> verifying checksum"
    checksum_url="${GE_PROTON_URL%.tar.gz}.sha512sum"
    expected="$(curl -sL --fail "$checksum_url" | awk '{ print $1 }')" || fail "could not fetch checksum from $checksum_url"
    [[ -n "$expected" ]] || fail "empty checksum from $checksum_url"
    actual="$(sha512sum "$PROTON_TARBALL" | awk '{ print $1 }')"
    if [[ "$actual" != "$expected" ]]; then
        rm -f "$PROTON_TARBALL"
        fail "GE-Proton checksum mismatch (expected $expected, got $actual) - file removed, run again"
    fi

    echo "==> extracting to $PROTON_DIR"
    tar -xzf "$PROTON_TARBALL" -C "$ROOT" || fail "GE-Proton extraction failed"

    echo "==> removing $PROTON_TARBALL"
    rm -f "$PROTON_TARBALL"
fi

echo "==> patching wintrust.dll (GameGuard WinVerifyTrust bypass)"
python3 "$ROOT/tools/patch_wintrust.py" patch \
    "$PROTON_ROOT/lib/wine/i386-windows/wintrust.dll" \
    "$PROTON_ROOT/lib/wine/x86_64-windows/wintrust.dll" || fail "failed to patch wintrust.dll"

export WINEPREFIX="$WINE_DIR"
export WINELOADER="$WINE"
export WINESERVER="$PROTON_ROOT/bin/wineserver"
export WINEDLLPATH="$PROTON_ROOT/lib/wine/x86_64-windows:$PROTON_ROOT/lib/wine/i386-windows:$PROTON_ROOT/lib/wine"
export PATH="$PROTON_ROOT/bin:$PATH"

# create the wine prefix if it does not exist yet
if [[ ! -d "$WINE_DIR/drive_c" ]]; then
    echo "==> creating wine prefix at $WINE_DIR"
    mkdir -p "$WINE_DIR"
    "$WINE" wineboot --init >/dev/null 2>&1 || fail "failed to initialize the wine prefix"
    "$WINESERVER" -w || true
else
    # wineboot copies wintrust.dll into the prefix at creation time, so a
    # prefix that already existed is still running the unpatched original.
    echo "==> re-patching existing wine prefix at $WINE_DIR"
    python3 "$ROOT/tools/patch_wintrust.py" patch \
        "$WINE_DIR/drive_c/windows/syswow64/wintrust.dll" \
        "$WINE_DIR/drive_c/windows/system32/wintrust.dll" || fail "failed to patch the wine prefix"
fi

# get expected size and md5 from the server
echo "==> querying $CLIENT_URL"
headers="$(curl -sIL --fail "$CLIENT_URL")" || fail "could not reach $CLIENT_URL"
remote_size="$(printf '%s' "$headers" | awk 'tolower($1) == "content-length:" { gsub(/\r/, "", $2); n = $2 } END { print n }')"
remote_md5="$(printf '%s' "$headers" | awk 'tolower($1) == "etag:" { gsub(/[\r"]/, "", $2); e = $2 } END { print e }')"
[[ -n "$remote_size" ]] || fail "server did not report the file size"

mkdir -p "$DOWNLOAD_DIR"

if [[ -f "$TARBALL" && "$(stat -c %s "$TARBALL")" == "$remote_size" ]]; then
    echo "==> download already complete: $TARBALL"
else
    echo "==> downloading client ($((remote_size / 1024 / 1024)) MB) - this may take a while"
    curl -L --fail --retry 5 --retry-delay 5 --retry-all-errors -C - \
        -o "$TARBALL" "$CLIENT_URL" || fail "client download failed"
    [[ "$(stat -c %s "$TARBALL")" == "$remote_size" ]] || fail "incomplete download - run again to resume"
fi

if [[ "$remote_md5" =~ ^[0-9a-f]{32}$ ]]; then
    echo "==> verifying integrity (md5)"
    local_md5="$(md5sum "$TARBALL" | awk '{ print $1 }')"
    if [[ "$local_md5" != "$remote_md5" ]]; then
        rm -f "$TARBALL"
        fail "md5 mismatch (expected $remote_md5, got $local_md5) - file removed, run again"
    fi
fi

echo "==> extracting to $GAME_DIR"
mkdir -p "$GAME_DIR"
tar -xf "$TARBALL" -C "$GAME_DIR" || fail "failed to extract $TARBALL"

echo "==> removing $DOWNLOAD_DIR"
rm -rf "$DOWNLOAD_DIR"

echo
echo "Installation complete at $GAME_DIR"
echo "Now run run.sh to play."
echo
read -r -p "Press Return to close..." || true
