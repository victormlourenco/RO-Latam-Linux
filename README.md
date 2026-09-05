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

## Requirements

- x86_64 Linux with a Vulkan-capable GPU and driver (GE-Proton's Wine and
  DXVK both need it)
- python3 (used to patch `wintrust.dll`)
- ~10 GB free disk space (GE-Proton + the extracted client)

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
GE_PROTON_VERSION="GE-Proton11-7" ./install.sh
CLIENT_URL="https://ro1patch.gnjoylatam.com/LIVE/client/<build>.tar" ./install.sh
```

## The scripts

### `install.sh`

- Skips the GE-Proton download if `GE-Proton<version>-x86_64/files/bin/wine`
  already exists. Otherwise downloads with resume enabled, checks the
  sha512sum, extracts, and deletes the tarball.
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

Launches the game. Before starting it symlinks `tools/steam_stub/steam_stub.exe`
into the prefix as `steam.exe` (see below) and symlinks GE-Proton's
`libvkd3d-*.dll` files into the prefix's `system32`/`syswow64`.
`wined3d.dll` imports these at load time; they're real PE DLLs rather than
Wine's shimmed builtins, so they have to exist as actual files in the
prefix rather than just being reachable via `WINEDLLPATH`.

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

## Layout

```
GE-Proton<version>-x86_64/   downloaded GE-Proton build — Wine, bundled DXVK and vkd3d
wine/                        the Wine prefix; game installs to drive_c/Gravity/Ragnarok
downloads/                   client tarball while installing; removed when done
tools/
  steam_stub/
    steam_stub.exe   Steam stub — linked into the prefix as steam.exe
    steam_stub.c     source for the stub
  patch_wintrust.py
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
