# Shared helpers for install.sh, run.sh, and appimage/AppRun.
#
# This file is meant to be sourced, not executed. Callers must set two
# variables before sourcing it:
#   TOOLS_DIR - read-only directory holding patch_wintrust.py, bcrypt/ and
#               steam_stub/
#   BASE      - writable directory GE-Proton, the wine prefix, and the
#               game get installed into

[[ -n "${TOOLS_DIR:-}" && -n "${BASE:-}" ]] \
    || { echo "common.sh: TOOLS_DIR and BASE must be set before sourcing" >&2; exit 1; }

GE_PROTON_VERSION="${GE_PROTON_VERSION:-GE-Proton11-19}"
GE_PROTON_URL="${GE_PROTON_URL:-https://github.com/GloriousEggroll/proton-ge-custom/releases/download/$GE_PROTON_VERSION/$GE_PROTON_VERSION-x86_64.tar.gz}"
PROTON_TARBALL="$BASE/$(basename "$GE_PROTON_URL")"
PROTON_DIR="$BASE/${GE_PROTON_VERSION}-x86_64"
PROTON_ROOT="$PROTON_DIR/files"
WINE="$PROTON_ROOT/bin/wine"
WINE_DIR="$BASE/wine"
GAME_DIR="$WINE_DIR/drive_c/Gravity/Ragnarok"
STEAM_EXE="$TOOLS_DIR/steam_stub/steam_stub.exe"

CLIENT_URL="${CLIENT_URL:-https://ro1patch.gnjoylatam.com/LIVE/client/LATAM_RO1_Live_20260601_091136.tar}"
DOWNLOAD_DIR="$BASE/downloads"
TARBALL="$DOWNLOAD_DIR/$(basename "$CLIENT_URL")"

fail() {
    echo "error: $*" >&2
    echo
    read -r -p "Press Return to close..." || true
    exit 1
}

HAVE_GUI=0
if command -v zenity >/dev/null 2>&1 && [[ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]]; then
    HAVE_GUI=1
fi

# download <url> <dest> <total-bytes-or-0> <zenity-label>
# Shows a zenity progress dialog (percentage-based if the size is known,
# otherwise a pulsating one) when a display is available; plain curl
# output otherwise. Progress is read from the destination file's size
# rather than curl's own progress bar, which resets its percentage
# relative to the remaining bytes on a resumed (-C -) download.
download() {
    local url="$1" dest="$2" total="$3" label="$4"
    local curl_args=(-L --fail --retry 5 --retry-delay 5 --retry-all-errors -C - -o "$dest" "$url")

    if [[ "$HAVE_GUI" -ne 1 ]]; then
        curl "${curl_args[@]}" || return $?
        return 0
    fi

    curl "${curl_args[@]}" >/dev/null 2>&1 &
    local curl_pid=$!

    if [[ "$total" -gt 0 ]]; then
        { while kill -0 "$curl_pid" 2>/dev/null; do
              local size pct
              size="$(stat -c %s "$dest" 2>/dev/null || echo 0)"
              pct=$(( size * 100 / total ))
              (( pct > 100 )) && pct=100
              echo "$pct"
              sleep 0.5
          done
          echo 100
        } | zenity --progress --title="Ragnarok Online LATAM" --text="$label" \
              --percentage=0 --auto-close --no-cancel 2>/dev/null || true
    else
        { while kill -0 "$curl_pid" 2>/dev/null; do sleep 0.5; done
        } | zenity --progress --title="Ragnarok Online LATAM" --text="$label" \
              --pulsate --auto-close --no-cancel 2>/dev/null || true
    fi

    wait "$curl_pid" || return $?
    return 0
}

# download and extract GE-Proton into $BASE if it isn't already there
install_proton() {
    if [[ -x "$WINE" ]]; then
        echo "==> $PROTON_DIR already installed"
        return
    fi

    if [[ -f "$PROTON_TARBALL" ]]; then
        echo "==> resuming download: $PROTON_TARBALL"
    else
        echo "==> downloading $GE_PROTON_URL"
    fi
    local proton_size
    proton_size="$(curl -sIL --fail "$GE_PROTON_URL" 2>/dev/null | awk 'tolower($1) == "content-length:" { gsub(/\r/, "", $2); n = $2 } END { print n+0 }')"
    download "$GE_PROTON_URL" "$PROTON_TARBALL" "$proton_size" "Downloading GE-Proton..." \
        || fail "GE-Proton download failed"

    echo "==> verifying checksum"
    local checksum_url expected actual
    checksum_url="${GE_PROTON_URL%.tar.gz}.sha512sum"
    expected="$(curl -sL --fail "$checksum_url" | awk '{ print $1 }')" || fail "could not fetch checksum from $checksum_url"
    [[ -n "$expected" ]] || fail "empty checksum from $checksum_url"
    actual="$(sha512sum "$PROTON_TARBALL" | awk '{ print $1 }')"
    if [[ "$actual" != "$expected" ]]; then
        rm -f "$PROTON_TARBALL"
        fail "GE-Proton checksum mismatch (expected $expected, got $actual) - file removed, run again"
    fi

    echo "==> extracting to $PROTON_DIR"
    tar -xzf "$PROTON_TARBALL" -C "$BASE" || fail "GE-Proton extraction failed"

    echo "==> removing $PROTON_TARBALL"
    rm -f "$PROTON_TARBALL"
}

# neutralize GameGuard's WinVerifyTrust check in the extracted GE-Proton
patch_wintrust() {
    echo "==> patching wintrust.dll (GameGuard WinVerifyTrust bypass)"
    python3 "$TOOLS_DIR/patch_wintrust.py" patch \
        "$PROTON_ROOT/lib/wine/i386-windows/wintrust.dll" \
        "$PROTON_ROOT/lib/wine/x86_64-windows/wintrust.dll" || fail "failed to patch wintrust.dll"
}

# Install the bcrypt.dll that answers KeyLength for RSA keys, which the login
# needs since the 2026-12-22 client patch. Only files matching the official
# GE-Proton build in tools/bcrypt/original.sha256 are replaced, so any other
# GE-Proton version is left untouched.
patch_bcrypt() {
    local src="$TOOLS_DIR/bcrypt" sum rel arch target current
    while read -r sum rel; do
        arch="${rel%%/*}"
        local targets=("$PROTON_ROOT/lib/wine/$rel")
        # an existing prefix may hold its own copies of Wine's builtins
        case "$arch" in
            i386-windows)   targets+=("$WINE_DIR/drive_c/windows/syswow64/bcrypt.dll") ;;
            x86_64-windows) targets+=("$WINE_DIR/drive_c/windows/system32/bcrypt.dll") ;;
        esac
        for target in "${targets[@]}"; do
            [[ -f "$target" && ! -L "$target" ]] || continue
            if cmp -s "$src/$rel" "$target"; then
                echo "==> bcrypt.dll already patched: $target"
                continue
            fi
            current="$(sha256sum "$target" | awk '{ print $1 }')"
            if [[ "$current" != "$sum" ]]; then
                echo "warning: $target is not the bcrypt.dll this fix was built for - skipping" >&2
                continue
            fi
            echo "==> patching $target (RSA KeyLength)"
            cp -p "$target" "$target.proton-orig" || fail "failed to back up $target"
            cp --remove-destination "$src/$rel" "$target" || fail "failed to patch $target"
        done
    done < "$src/original.sha256"
}

setup_wine_env() {
    export WINEPREFIX="$WINE_DIR"
    export WINELOADER="$WINE"
    export WINESERVER="$PROTON_ROOT/bin/wineserver"
    export WINEDLLPATH="$PROTON_ROOT/lib/wine/x86_64-windows:$PROTON_ROOT/lib/wine/i386-windows:$PROTON_ROOT/lib/wine"
    export PATH="$PROTON_ROOT/bin:$PATH"
}

# create the wine prefix if it does not exist yet
ensure_wine_prefix() {
    if [[ ! -d "$WINE_DIR/drive_c" ]]; then
        echo "==> creating wine prefix at $WINE_DIR"
        mkdir -p "$WINE_DIR"
        "$WINE" wineboot --init >/dev/null 2>&1 || fail "failed to initialize the wine prefix"
        "$WINESERVER" -w || true
    else
        # wineboot copies wintrust.dll into the prefix at creation time, so a
        # prefix that already existed is still running the unpatched original.
        echo "==> re-patching existing wine prefix at $WINE_DIR"
        python3 "$TOOLS_DIR/patch_wintrust.py" patch \
            "$WINE_DIR/drive_c/windows/syswow64/wintrust.dll" \
            "$WINE_DIR/drive_c/windows/system32/wintrust.dll" || fail "failed to patch the wine prefix"
    fi
}

game_installed() {
    [[ -d "$GAME_DIR" && -n "$(ls -A "$GAME_DIR" 2>/dev/null)" ]]
}

# download, verify, and extract the game client into $GAME_DIR
install_client() {
    echo "==> querying $CLIENT_URL"
    local headers remote_size remote_md5
    headers="$(curl -sIL --fail "$CLIENT_URL")" || fail "could not reach $CLIENT_URL"
    remote_size="$(printf '%s' "$headers" | awk 'tolower($1) == "content-length:" { gsub(/\r/, "", $2); n = $2 } END { print n }')"
    remote_md5="$(printf '%s' "$headers" | awk 'tolower($1) == "etag:" { gsub(/[\r"]/, "", $2); e = $2 } END { print e }')"
    [[ -n "$remote_size" ]] || fail "server did not report the file size"

    mkdir -p "$DOWNLOAD_DIR"

    if [[ -f "$TARBALL" && "$(stat -c %s "$TARBALL")" == "$remote_size" ]]; then
        echo "==> download already complete: $TARBALL"
    else
        echo "==> downloading client ($((remote_size / 1024 / 1024)) MB) - this may take a while"
        download "$CLIENT_URL" "$TARBALL" "$remote_size" "Downloading Ragnarok Online client..." \
            || fail "client download failed"
        [[ "$(stat -c %s "$TARBALL")" == "$remote_size" ]] || fail "incomplete download - run again to resume"
    fi

    if [[ "$remote_md5" =~ ^[0-9a-f]{32}$ ]]; then
        echo "==> verifying integrity (md5)"
        local local_md5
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
}

# symlink the steam stub and vkd3d into the prefix, then launch the game
launch_game() {
    [[ -f "$STEAM_EXE" ]] || fail "steam stub not found at $STEAM_EXE"

    ln -sfn "$STEAM_EXE" "$WINE_DIR/drive_c/steam.exe"

    local dll
    for dll in libvkd3d-1.dll libvkd3d-shader-1.dll libvkd3d-utils-1.dll; do
        ln -sfn "$PROTON_ROOT/lib/vkd3d/x86_64-windows/$dll" "$WINE_DIR/drive_c/windows/system32/$dll"
        ln -sfn "$PROTON_ROOT/lib/vkd3d/i386-windows/$dll" "$WINE_DIR/drive_c/windows/syswow64/$dll"
    done

    export WINEDEBUG=-all

    "$WINE" "$WINE_DIR/drive_c/steam.exe"
    local status=$?

    if [[ $status -ne 0 ]]; then
        fail "game exited with status $status"
    fi
}
