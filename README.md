# Ragnarok Online LATAM on Linux

Runs the Ragnarok Online LATAM Windows client on Linux through a bundled
GE-Proton (Wine) prefix, with GE-Proton's bundled DXVK for Direct3D 9.

Everything lives inside this folder — GE-Proton, the Wine prefix, and the
game. Nothing is installed system-wide.

## Quick start

```
1. install.sh   ->  first time only (downloads GE-Proton + ~4.8 GB client)
2. run.sh       ->  every time you want to play
```

Both scripts wait for Return before closing on error, so you can read what
went wrong.

Alternatively, `make` packages both scripts into a single portable
`RO-Latam-Linux-x86_64.AppImage` — see [AppImage](#appimage) below.

## Requirements

- x86_64 Linux with a Vulkan-capable GPU and driver (GE-Proton's Wine and
  DXVK both need it)
- python3 (used to patch `wintrust.dll`)
- ~10 GB free disk space (GE-Proton + the extracted client)
- zenity (optional) — shows a progress dialog for the GE-Proton and client
  downloads when a display is available; falls back to curl's plain-text
  progress bar without it

## First-time setup

```sh
./install.sh
```

This does everything needed to get playable:

1. Downloads GE-Proton (if not already present) from
   [GloriousEggroll/proton-ge-custom](https://github.com/GloriousEggroll/proton-ge-custom),
   verifies it against the published `sha512sum`, and extracts it to
   `GE-Proton<version>-x86_64/`.
2. Patches `wintrust.dll` (see below) so GameGuard stops rejecting the game.
3. Creates the Wine prefix at `wine/` (via `wineboot --init`) if it doesn't
   exist yet.
4. Downloads the client tarball, verifies it, and extracts it to
   `wine/drive_c/Gravity/Ragnarok`.

To use a different GE-Proton build or a different client build without
editing the file:

```sh
GE_PROTON_VERSION="GE-Proton11-20" ./install.sh
CLIENT_URL="https://ro1patch.gnjoylatam.com/LIVE/client/<build>.tar" ./install.sh
```

## The scripts

### `tools/common.sh`

Shared functions used by `install.sh`, `run.sh`, and `appimage/AppRun`, so
the install/patch/launch logic exists in exactly one place instead of
being copied across all three. A caller sets `TOOLS_DIR` (where
`patch_wintrust.py`/`steam_stub/` live) and `BASE` (where GE-Proton, the
wine prefix, and the game get installed) before sourcing it, then calls
whichever of its functions it needs: `install_proton`, `patch_wintrust`,
`setup_wine_env`, `ensure_wine_prefix`, `game_installed`, `install_client`,
and `launch_game`. `install.sh` and `run.sh` both set `TOOLS_DIR`/`BASE` to
the repo checkout; `AppRun` splits them, since its own contents are
read-only (see [AppImage](#appimage)).

### `install.sh`

- Skips the GE-Proton download if `GE-Proton<version>-x86_64/files/bin/wine`
  already exists. Otherwise downloads with resume enabled, checks the
  sha512sum, extracts, and deletes the tarball.
- Both downloads show a zenity progress dialog when `zenity` and a display
  are available, tracking the destination file's size against the known
  total rather than parsing curl's own progress bar (which resets its
  percentage relative to the remaining bytes on a resumed download).
  Without `zenity`/a display it's curl's normal terminal progress bar.
- Patches `wintrust.dll` in the extracted GE-Proton. If the Wine prefix
  already existed from a previous run, also re-patches the copies inside it
  — `wineboot` copies these builtins into the prefix at creation time, so an
  existing prefix would otherwise keep running the unpatched original.
- Reads the expected size and MD5 for the client from the server's response
  headers, so a new patch URL keeps working without editing the verification
  data.
- Downloads the client to `downloads/` with resume enabled — an interrupted
  transfer continues where it stopped instead of restarting. A file that is
  already complete is not re-downloaded.
- Verifies the client's MD5 against the server's ETag. On mismatch the file
  is deleted so the next run fetches a clean copy.
- Extracts into `wine/drive_c/Gravity/Ragnarok`. The tarball has no
  top-level wrapper directory, so its contents land directly in the game
  folder.
- Deletes `downloads/` after a successful extraction. A failed extraction
  keeps the tarball so you can retry without re-downloading. Re-running
  `install.sh` after that point re-downloads the client from scratch, since
  `downloads/` is gone.

### `run.sh`

Checks that GE-Proton and the game are present, then calls `common.sh`'s
`launch_game`: symlinks `tools/steam_stub/steam_stub.exe` into the prefix
as `steam.exe` and symlinks GE-Proton's `libvkd3d-*.dll` files into the
prefix's `system32`/`syswow64`. `wined3d.dll` imports these at load time;
they're real PE DLLs rather than Wine's shimmed builtins, so they have to
exist as actual files in the prefix rather than just being reachable via
`WINEDLLPATH`.

### `tools/steam_stub`

A minimal stand-in for `steam.exe`, since the client refuses to start
without a Steam process present. `steam_stub.c` takes a single global
mutex (`Global\SteamDummyMonitor`) so only one copy ever does the waiting,
launches the game (`RAGNAROK_PATH`, or `C:\Gravity\Ragnarok\Ragnarok.exe`
if unset), then polls for `Ragexe.exe`, `Ragnarok.exe`, or `Setup.exe` and
exits once none of them are still running.

`steam_stub.exe` is committed prebuilt; rebuild it after editing the
source with a MinGW cross-compiler:

```sh
i686-w64-mingw32-gcc -O2 -mwindows -o tools/steam_stub/steam_stub.exe tools/steam_stub/steam_stub.c
```

### `tools/patch_wintrust.py`

Makes GE-Proton's `wintrust.dll` report every file as trusted. GameGuard
calls `WinVerifyTrust` to check Microsoft's signature on
`C:\windows\system32\ntdll.dll`; under Wine that file is Wine's own
unsigned reimplementation, so the call fails and GameGuard aborts. Wine's
system DLLs can never carry a Microsoft signature, so this check is a false
positive by construction — the patch rewrites `WinVerifyTrust` and
`WinVerifyTrustEx` to unconditionally return success.

Originals are saved next to each file as `<file>.proton-orig`; files that
already match are left alone, so it's safe to re-run. `install.sh` calls
this automatically, but it can also be run directly to inspect or undo the
patch:

```sh
python3 tools/patch_wintrust.py status
python3 tools/patch_wintrust.py restore
```

### `tools/bcrypt`

A `bcrypt.dll` for GE-Proton11-19 with one Wine fix. Since the 2026-12-22
client patch, the login imports an RSA public key and asks for its size with
`BCryptGetProperty(key, "KeyLength")`. Wine returns `STATUS_NOT_IMPLEMENTED`
for RSA keys, and the client reports that it cannot connect to the server
without ever opening a connection. The fix returns the key length in bits.

- `rsa-keylength.patch` — the source change, with a test
- `build.sh` — rebuilds both DLLs from the Wine commit GE-Proton11-19 uses
- `original.sha256` — the official DLLs the fix may replace

The DLLs only fit GE-Proton11-19: `install.sh` and `AppRun` skip them with a
warning on any other version. Originals are kept as `bcrypt.dll.proton-orig`.
Once GE-Proton ships this fix, this directory can be removed.

Pushing a `bcrypt-v*` tag runs `.github/workflows/bcrypt-release.yml`, which
rebuilds the DLLs from source and publishes them as a GitHub release.

## AppImage

`make` (or `appimage/build.sh` directly) packages the launcher as a single
portable `RO-Latam-Linux-x86_64.AppImage`, for handing to someone who
doesn't want to clone the repo and run two shell scripts:

```sh
make
./RO-Latam-Linux-x86_64.AppImage
```

The `Makefile` just wraps `appimage/build.sh`, rebuilding only when
`AppRun`, the desktop file/icon, or anything under `tools/` has changed.
`make clean` removes the built AppImage and the staging `appimage/build/`
directory (which also holds the cached `appimagetool` download).

The AppImage only bundles the small, static pieces — `AppRun`, all of
`tools/` (`common.sh`, `patch_wintrust.py`, `steam_stub.exe`) — since its
own contents are read-only and mounted at a throwaway path each launch.
GE-Proton and the game client still can't live inside it, so `AppRun`
calls the same `common.sh` functions `install.sh` and `run.sh` do, merged
into one entry point that downloads them into
`~/.local/share/ro-latam-linux/` on first launch (override with
`RO_LATAM_DATA_DIR`) and just plays on every launch after that. Everything
else — the GE-Proton download/checksum, the `wintrust.dll` patch, the
client download/verify/extract, the `vkd3d`/`steam.exe` symlinking — works
exactly like `install.sh`/`run.sh`, just against that directory instead of
the repo checkout. `GE_PROTON_VERSION`, `GE_PROTON_URL`, and `CLIENT_URL`
still work as overrides, same as with `install.sh`.

Since the AppImage is typically launched by double-clicking rather than
from a terminal, the zenity progress dialog for the two downloads (see
`install.sh` above) matters most here — install `zenity` if you want that
instead of the terminal-only fallback.

`build.sh` downloads `appimagetool` into `appimage/build/` (gitignored,
cached across builds) the first time it runs, then assembles
`appimage/build/AppDir/` from `appimage/AppRun`,
`appimage/ro-latam-linux.desktop`, `appimage/ro-latam-linux.png`, and a
copy of `tools/`. The icon is a placeholder — swap
`appimage/ro-latam-linux.png` for something better whenever you like.

## Layout

```
Makefile                     make / make clean build the AppImage
GE-Proton<version>-x86_64/   downloaded GE-Proton build — Wine, bundled DXVK and vkd3d
wine/                        the Wine prefix; game installs to drive_c/Gravity/Ragnarok
downloads/                   client tarball while installing; removed when done
tools/
  common.sh        shared install/patch/launch functions (see The scripts)
  steam_stub/
    steam_stub.exe   Steam stub — linked into the prefix as steam.exe
    steam_stub.c     source for the stub
  patch_wintrust.py
appimage/
  build.sh                  builds RO-Latam-Linux-x86_64.AppImage
  AppRun                    combined install+run entry point for the AppImage
  ro-latam-linux.desktop
  ro-latam-linux.png        placeholder icon
  build/                    appimagetool + staging AppDir (gitignored)
```

## Troubleshooting

**"GE-Proton wine not found"** — run `install.sh`; it downloads GE-Proton
automatically.

**"game not found — run install.sh first"** — the client isn't in
`wine/drive_c/Gravity/Ragnarok` yet.

**Download keeps failing** — just run `install.sh` again; both the
GE-Proton and client downloads resume.

**GameGuard complains about `ntdll.dll`** — re-run `install.sh`; it
re-applies the `wintrust.dll` patch.

**Starting over** — delete `wine/` and run `install.sh` again. This wipes
the prefix, the game, and any in-prefix settings.

## Credits

This setup is glue around other people's work:

- **GE-Proton** — [GloriousEggroll/proton-ge-custom](https://github.com/GloriousEggroll/proton-ge-custom)
  — the Wine build, with DXVK and vkd3d bundled in.
- **Wintrust patch** — [alexandrephz/ragnarok-no-linux](https://gitlab.com/alexandrephz/ragnarok-no-linux)
  — the GameGuard `WinVerifyTrust` workaround `tools/patch_wintrust.py` implements.
