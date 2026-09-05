#!/usr/bin/env python3
"""Make Proton's wintrust.dll report every file as trusted.

Why: Ragnarok LATAM's GameGuard calls
    WinVerifyTrust(WINTRUST_ACTION_GENERIC_VERIFY_V2,
                   L"C:\\windows\\system32\\ntdll.dll")
Under Proton/Wine that file is Wine's own unsigned reimplementation, so the
call fails with TRUST_E_NOSIGNATURE (0x800b0100) and GameGuard aborts with
"Verify C:\\windows\\system32\\ntdll.dll". Wine's system DLLs can never carry
a Microsoft signature, so this check is a false positive by construction.

What this script does: for each target wintrust.dll it rewrites the first
bytes of the exported WinVerifyTrust and WinVerifyTrustEx functions to
`return 0` (ERROR_SUCCESS):

  i386 (stdcall, 3 args):  31 C0 C2 0C 00   xor eax,eax; ret 0x0c
  x86_64:                  31 C0 C3         xor eax,eax; ret

Originals are preserved next to each file as wintrust.dll.proton-orig.
Proton updates and Steam "verify integrity" will revert this patch; just
run `patch` again afterwards.

Usage:
  patch_proton_wintrust.py status  [wintrust.dll ...]
  patch_proton_wintrust.py patch   [wintrust.dll ...]
  patch_proton_wintrust.py restore [wintrust.dll ...]

With no file arguments the two DLLs of Proton 11.0 below are used.
The game prefix and default_pfx only contain symlinks to these files,
so patching them covers everything.
"""

import os
import shutil
import struct
import sys

PROTON = os.path.expanduser(
    "./GE-Proton11-6-x86_64/files"
)
DEFAULT_TARGETS = [
    os.path.join(PROTON, "lib/wine/i386-windows/wintrust.dll"),
    os.path.join(PROTON, "lib/wine/x86_64-windows/wintrust.dll"),
]

EXPORTS = ("WinVerifyTrust", "WinVerifyTrustEx")

RET_BYTES = {
    0x014C: b"\x31\xc0\xc2\x0c\x00",  # i386: xor eax,eax; ret 0x0c
    0x8664: b"\x31\xc0\xc3",          # x64:  xor eax,eax; ret
}
MACHINE_NAMES = {0x014C: "i386", 0x8664: "x86_64"}


def rva_to_offset(rva, sections):
    for va, vsize, raw_ptr, raw_size in sections:
        if va <= rva < va + max(vsize, raw_size):
            return raw_ptr + (rva - va)
    raise ValueError("RVA 0x%x not covered by any section" % rva)


def find_export(data, name):
    """Return (machine, file offset) of an exported function's code."""
    if data[:2] != b"MZ":
        raise ValueError("not an MZ file")
    pe = struct.unpack_from("<I", data, 0x3C)[0]
    if data[pe:pe + 4] != b"PE\0\0":
        raise ValueError("no PE signature")
    machine, num_sections = struct.unpack_from("<HH", data, pe + 4)
    opt_size = struct.unpack_from("<H", data, pe + 20)[0]
    opt = pe + 24
    magic = struct.unpack_from("<H", data, opt)[0]
    if magic == 0x10B:        # PE32
        dd_base = opt + 96
    elif magic == 0x20B:      # PE32+
        dd_base = opt + 112
    else:
        raise ValueError("unknown optional header magic 0x%x" % magic)
    if machine not in RET_BYTES:
        raise ValueError("unsupported machine 0x%x" % machine)
    export_rva, export_size = struct.unpack_from("<II", data, dd_base)

    sections = []
    sec_base = opt + opt_size
    num = struct.unpack_from("<H", data, pe + 6)[0]
    for i in range(num):
        off = sec_base + 40 * i
        vsize, va, raw_size, raw_ptr = struct.unpack_from("<IIII", data, off + 8)
        sections.append((va, vsize, raw_ptr, raw_size))

    exp = rva_to_offset(export_rva, sections)
    num_names = struct.unpack_from("<I", data, exp + 24)[0]
    funcs_rva = struct.unpack_from("<I", data, exp + 28)[0]
    names_rva = struct.unpack_from("<I", data, exp + 32)[0]
    ords_rva = struct.unpack_from("<I", data, exp + 36)[0]
    names_off = rva_to_offset(names_rva, sections)
    ords_off = rva_to_offset(ords_rva, sections)
    funcs_off = rva_to_offset(funcs_rva, sections)

    for i in range(num_names):
        nrva = struct.unpack_from("<I", data, names_off + 4 * i)[0]
        noff = rva_to_offset(nrva, sections)
        end = data.index(b"\0", noff)
        if data[noff:end] == name.encode("ascii"):
            ordinal = struct.unpack_from("<H", data, ords_off + 2 * i)[0]
            frva = struct.unpack_from("<I", data, funcs_off + 4 * ordinal)[0]
            if export_rva <= frva < export_rva + export_size:
                raise ValueError("%s is a forwarded export; refusing to patch" % name)
            return machine, rva_to_offset(frva, sections)
    raise ValueError("export %s not found" % name)


def backup_path(path):
    return path + ".proton-orig"


def cmd_status(path):
    with open(path, "rb") as f:
        data = f.read()
    print(os.path.basename(os.path.dirname(path)) + "/" + os.path.basename(path))
    for name in EXPORTS:
        machine, off = find_export(data, name)
        patch = RET_BYTES[machine]
        cur = data[off:off + len(patch)]
        state = "PATCHED" if cur == patch else "original"
        print("  %-16s %-7s off 0x%-8x bytes %s (%s)"
              % (name, MACHINE_NAMES[machine], off, cur.hex(), state))


def cmd_patch(path):
    with open(path, "rb") as f:
        data = f.read()

    patched = True
    for name in EXPORTS:
        machine, off = find_export(data, name)
        if data[off:off + len(RET_BYTES[machine])] != RET_BYTES[machine]:
            patched = False
    if patched:
        print("%s: already patched" % path)
        return

    bp = backup_path(path)
    if os.path.exists(bp):
        with open(bp, "rb") as f:
            if f.read() != data:
                # Proton was updated in place: the old backup no longer
                # matches the installed DLL. Refresh it so `restore` can
                # never roll back to a stale upstream version.
                shutil.copy2(path, bp)
                print("backup refreshed (new upstream version): %s" % bp)
    else:
        shutil.copy2(path, bp)
        print("backup written: %s" % bp)

    mode = os.stat(path).st_mode
    if not mode & 0o200:
        os.chmod(path, mode | 0o200)  # Proton ships these files read-only
    with open(path, "r+b") as f:
        out = bytearray(data)
        for name in EXPORTS:
            machine, off = find_export(data, name)
            patch = RET_BYTES[machine]
            out[off:off + len(patch)] = patch
            print("%s: %s patched (%s -> %s)"
                  % (path, name, data[off:off + len(patch)].hex(), patch.hex()))
        f.seek(0)
        f.write(out)
        f.truncate()


def cmd_restore(path):
    bp = backup_path(path)
    if not os.path.exists(bp):
        print("%s: no backup found" % path)
        return
    shutil.copy2(bp, path)
    print("%s: restored original" % path)


def main(argv):
    if len(argv) < 2 or argv[1] not in ("status", "patch", "restore"):
        sys.exit(__doc__)
    cmd = argv[1]
    targets = argv[2:] or DEFAULT_TARGETS
    action = {"status": cmd_status, "patch": cmd_patch, "restore": cmd_restore}[cmd]
    rc = 0
    for path in targets:
        try:
            action(path)
        except (OSError, ValueError) as exc:
            print("%s: ERROR: %s" % (path, exc))
            rc = 1
    return rc


if __name__ == "__main__":
    sys.exit(main(sys.argv))
