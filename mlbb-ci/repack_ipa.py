#!/usr/bin/env python3
"""Rebuild MLBB IPA with patched UnityFramework + embedded dylib, stripping old signatures.

Usage: repack_ipa.py ORIG_IPA PATCHED_UNITYFRAMEWORK DYLIB OUT_IPA

Before writing, checks that:
  * the injected UnityFramework has LC_LOAD_DYLIB pointing at @loader_path/../libqingzhou.dylib
    and LC_CODE_SIGNATURE is the last load command;
  * the dylib carries LC_CODE_SIGNATURE (ad-hoc or otherwise) so it stays loadable even if a
    re-sign tool skips loose dylibs.
After writing, verifies the two replaced entries via the zip central directory.
"""
import hashlib
import os
import shutil
import struct
import sys
import zipfile

orig, patched, dylib, out = sys.argv[1:5]
UF = "Payload/legends.app/Frameworks/UnityFramework.framework/UnityFramework"
DY = "Payload/legends.app/Frameworks/libqingzhou.dylib"
LC_LOAD_DYLIB = 0xC
LC_CODE_SIGNATURE = 0x1D


def copy_info(info: zipfile.ZipInfo, compress=zipfile.ZIP_DEFLATED):
    zi = zipfile.ZipInfo(info.filename, info.date_time)
    zi.compress_type = compress
    zi.external_attr = info.external_attr
    zi.internal_attr = info.internal_attr
    zi.create_system = info.create_system
    zi.comment = info.comment
    return zi


def copy_stream(zin, zout, info):
    zi = copy_info(info)
    with zin.open(info, "r") as src, zout.open(zi, "w") as dst:
        shutil.copyfileobj(src, dst, 1 << 20)


def add_file(zout, path, arcname, mode=0o100755, mtime=(2026, 12, 25, 0, 0, 0)):
    zi = zipfile.ZipInfo(arcname, mtime)
    zi.compress_type = zipfile.ZIP_DEFLATED
    zi.external_attr = mode << 16
    zi.create_system = 3
    with open(path, "rb") as src, zout.open(zi, "w") as dst:
        shutil.copyfileobj(src, dst, 1 << 20)


def load_commands(data):
    magic, cpu, sub, ft, ncmds, sizeofcmds, flags, res = struct.unpack_from("<8I", data, 0)
    if magic != 0xFEEDFACF:
        raise SystemExit("not a 64-bit Mach-O")
    cmds = []
    off = 32
    for _ in range(ncmds):
        cmd, cs = struct.unpack_from("<II", data, off)
        cmds.append((cmd, off, cs))
        off += cs
    return cmds


def check_inputs():
    uf = open(patched, "rb").read()
    cmds = load_commands(uf)
    names = []
    for cmd, off, cs in cmds:
        if cmd == LC_LOAD_DYLIB:
            soff = struct.unpack_from("<I", uf, off + 8)[0]
            names.append(uf[off + soff:off + cs].split(b"\0", 1)[0].decode("utf-8", "replace"))
    if "@loader_path/../libqingzhou.dylib" not in names:
        raise SystemExit("patched UnityFramework lacks LC_LOAD_DYLIB @loader_path/../libqingzhou.dylib")
    if cmds[-1][0] != LC_CODE_SIGNATURE:
        raise SystemExit("LC_CODE_SIGNATURE is not the last load command in patched UnityFramework")

    dy = open(dylib, "rb").read()
    dcmds = load_commands(dy)
    if not any(c[0] == LC_CODE_SIGNATURE for c in dcmds):
        raise SystemExit("dylib has no LC_CODE_SIGNATURE; ad-hoc sign it before packing (tools/adhoc_sign.py)")
    print("inputs OK: UF cmds=%d dylib cmds=%d dylib=%d bytes sha256=%s"
          % (len(cmds), len(dcmds), len(dy), hashlib.sha256(dy).hexdigest()))


def verify_output():
    z = zipfile.ZipFile(out)
    names = set(z.namelist())
    if DY not in names or UF not in names:
        raise SystemExit("repacked IPA is missing UF or dylib")
    uf = z.read(UF)
    dy = z.read(DY)
    if not any(c[0] == LC_CODE_SIGNATURE for c in load_commands(dy)):
        raise SystemExit("dylib inside IPA lacks LC_CODE_SIGNATURE")
    print("output OK: entries=%d UF_sha256=%s dylib_sha256=%s"
          % (len(names), hashlib.sha256(uf).hexdigest(), hashlib.sha256(dy).hexdigest()))


def main():
    check_inputs()
    if os.path.exists(out):
        os.remove(out)
    zin = zipfile.ZipFile(orig, "r")
    zout = zipfile.ZipFile(out, "w", allowZip64=True, compression=zipfile.ZIP_DEFLATED, compresslevel=6)
    skipped = 0
    for info in zin.infolist():
        name = info.filename
        if name == UF or name == DY:
            skipped += 1
            continue
        if "/_CodeSignature/" in name:
            skipped += 1
            continue
        if info.is_dir():
            zi = copy_info(info, zipfile.ZIP_STORED)
            zout.writestr(zi, b"")
            continue
        copy_stream(zin, zout, info)
    # add patched UnityFramework with the original entry metadata
    uf_info = zin.getinfo(UF)
    zi = copy_info(uf_info)
    with open(patched, "rb") as src, zout.open(zi, "w") as dst:
        shutil.copyfileobj(src, dst, 1 << 20)
    # add ad-hoc signed dylib
    add_file(zout, dylib, DY)
    zout.close()
    zin.close()
    print("wrote", out, "size", os.path.getsize(out), "skipped", skipped)
    verify_output()


if __name__ == "__main__":
    main()
