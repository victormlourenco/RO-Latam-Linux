#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
ROOT="$(pwd)"

PROTON_ROOT="$ROOT/GE-Proton11-6-x86_64/files"
WINE="$PROTON_ROOT/bin/wine"
WINE_DIR="$ROOT/wine"
GAME_DIR="$WINE_DIR/drive_c/Gravity/Ragnarok"
STEAM_EXE="$ROOT/tools/steam_stub/steam_stub.exe"

fail() {
    echo "error: $*" >&2
    echo
    read -r -p "Press Return to close..."
    exit 1
}

[[ -x "$WINE" ]] || fail "GE-Proton wine not found at $WINE"
[[ -f "$STEAM_EXE" ]] || fail "steam stub not found at $STEAM_EXE"
[[ -d "$GAME_DIR" ]] || fail "game not found at $GAME_DIR — run install.sh first"

ln -sfn "$STEAM_EXE" "$WINE_DIR/drive_c/steam.exe"

for dll in libvkd3d-1.dll libvkd3d-shader-1.dll libvkd3d-utils-1.dll; do
    ln -sfn "$PROTON_ROOT/lib/vkd3d/x86_64-windows/$dll" "$WINE_DIR/drive_c/windows/system32/$dll"
    ln -sfn "$PROTON_ROOT/lib/vkd3d/i386-windows/$dll" "$WINE_DIR/drive_c/windows/syswow64/$dll"
done

export WINEPREFIX="$WINE_DIR"
export WINELOADER="$WINE"
export WINESERVER="$PROTON_ROOT/bin/wineserver"
export WINEDLLPATH="$PROTON_ROOT/lib/wine/x86_64-windows:$PROTON_ROOT/lib/wine/i386-windows:$PROTON_ROOT/lib/wine"
export PATH="$PROTON_ROOT/bin:$PATH"
export WINEDEBUG=-all

"$WINE" "$WINE_DIR/drive_c/steam.exe"
status=$?

if [[ $status -ne 0 ]]; then
    fail "game exited with status $status"
fi
