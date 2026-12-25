#!/usr/bin/env python3
"""Ad-hoc sign a 64-bit little-endian Mach-O (arm64 iOS dylib) on Linux.

Produces a SuperBlob with SHA-1 + SHA-256 CodeDirectories (flags = CS_ADHOC),
appends it to the file, adds/updates LC_CODE_SIGNATURE and grows __LINKEDIT.
This mirrors what `ldid -S` / `codesign -s -` do for an ad-hoc signature.

Usage: adhoc_sign.py FILE [--identifier IDENT]
"""
import hashlib
import os
import struct
import sys

MH_MAGIC_64 = 0xFEEDFACF
LC_SEGMENT_64 = 0x19
LC_CODE_SIGNATURE = 0x1D
CSMAGIC_EMBEDDED_SIGNATURE = 0xFADE0CC0
CSMAGIC_CODEDIRECTORY = 0xFADE0C02
CSSLOT_CODEDIRECTORY = 0
CSSLOT_ALTERNATE_CODEDIRECTORIES = 0x1000
CS_ADHOC = 0x2
CD_VERSION = 0x20400
PAGE_SIZE = 4096


def align(x, a):
    return (x + a - 1) & ~(a - 1)


def parse(data):
    magic, cpu, sub, ft, ncmds, sizeofcmds, flags, res = struct.unpack_from("<8I", data, 0)
    if magic != MH_MAGIC_64:
        raise SystemExit("not a 64-bit Mach-O: %#x" % magic)
    cmds = []
    off = 32
    for _ in range(ncmds):
        cmd, cs = struct.unpack_from("<II", data, off)
        if cs < 8 or off + cs > 32 + sizeofcmds:
            raise SystemExit("bad load command at %#x" % off)
        cmds.append([cmd, off, cs])
        off += cs
    return ncmds, sizeofcmds, cmds


def uleb(n):
    out = bytearray()
    while True:
        b = n & 0x7F
        n >>= 7
        if n:
            out.append(b | 0x80)
        else:
            out.append(b)
            return bytes(out)


def build_code_directory(ident, code_limit, hash_type, hash_size):
    n_code = (code_limit + PAGE_SIZE - 1) // PAGE_SIZE
    ident_b = ident.encode("utf-8") + b"\0"
    ident_off = 88
    hash_off = align(ident_off + len(ident_b), 8)
    length = hash_off + n_code * hash_size

    out = bytearray()
    out += struct.pack(">IIIIIIIII", CSMAGIC_CODEDIRECTORY, length, CD_VERSION, CS_ADHOC,
                       hash_off, ident_off, 0, n_code, code_limit)
    out += struct.pack(">4B", hash_size, hash_type, 0, 12)  # pageSize = 2^12
    out += struct.pack(">III", 0, 0, 0)  # spare2, scatterOffset, teamOffset (version 0x20100+)
    out += struct.pack(">I", 0)          # spare3 (version 0x20300+)
    out += struct.pack(">Q", 0)          # codeLimit64
    out += struct.pack(">QQQ", 0, 0, 0)  # execSegBase, execSegLimit, execSegFlags
    assert len(out) == ident_off, len(out)
    out += ident_b
    out += b"\0" * (hash_off - len(out))
    out += b"\0" * (n_code * hash_size)  # hashes filled later
    assert len(out) == length
    return out, hash_off, n_code


def fill_hashes(cd, hash_off, hash_size, code, code_limit):
    n_code = (code_limit + PAGE_SIZE - 1) // PAGE_SIZE
    h = hashlib.sha1 if hash_size == 20 else hashlib.sha256
    for i in range(n_code):
        chunk = code[i * PAGE_SIZE:(i + 1) * PAGE_SIZE]
        cd[hash_off + i * hash_size:hash_off + (i + 1) * hash_size] = h(chunk).digest()


def build_superblob(ident, code, code_limit):
    cd1, ho1, _ = build_code_directory(ident, code_limit, 1, 20)
    cd256, ho256, _ = build_code_directory(ident, code_limit, 2, 32)
    fill_hashes(cd1, ho1, 20, code, code_limit)
    fill_hashes(cd256, ho256, 32, code, code_limit)
    header_len = 12 + 2 * 8
    off1 = header_len
    off256 = off1 + len(cd1)
    total = off256 + len(cd256)
    sb = bytearray()
    sb += struct.pack(">III", CSMAGIC_EMBEDDED_SIGNATURE, total, 2)
    sb += struct.pack(">II", CSSLOT_CODEDIRECTORY, off1)
    sb += struct.pack(">II", CSSLOT_ALTERNATE_CODEDIRECTORIES, off256)
    sb += cd1
    sb += cd256
    assert len(sb) == total
    return bytes(sb)


def main():
    args = sys.argv[1:]
    if not args:
        raise SystemExit(__doc__)
    path = args[0]
    ident = os.path.basename(path)
    if "--identifier" in args:
        ident = args[args.index("--identifier") + 1]

    data = bytearray(open(path, "rb").read())
    ncmds, sizeofcmds, cmds = parse(data)

    sig_cmd = next((c for c in cmds if c[0] == LC_CODE_SIGNATURE), None)
    if sig_cmd is not None:
        dataoff, datasize = struct.unpack_from("<II", data, sig_cmd[1] + 8)
        # The old signature must live at the tail so truncating is safe.
        if dataoff < 32 + sizeofcmds or dataoff > len(data) or dataoff + datasize > len(data) + 16:
            raise SystemExit("existing LC_CODE_SIGNATURE is not at EOF; refusing to re-sign")
        if dataoff < len(data) and dataoff + datasize < len(data):
            raise SystemExit("unexpected trailing data after existing signature")
        del data[dataoff:]
        dataoff_field_off = sig_cmd[1] + 8
    else:
        # Find room: end of load commands must stay below the first section's file offset.
        first_sec = 1 << 62
        linkedit = None
        for cmd, off, cs in cmds:
            if cmd == LC_SEGMENT_64:
                segname = bytes(data[off + 8:off + 24]).split(b"\0")[0].decode("ascii", "replace")
                vmaddr, vmsize, fileoff, filesize = struct.unpack_from("<4Q", data, off + 24)
                nsects = struct.unpack_from("<I", data, off + 64)[0]
                if segname == "__LINKEDIT":
                    linkedit = [off, vmaddr, vmsize, fileoff, filesize]
                for j in range(nsects):
                    so = off + 72 + j * 80
                    sfoff = struct.unpack_from("<I", data, so + 48)[0]
                    if sfoff > 0:
                        first_sec = min(first_sec, sfoff)
        end = 32 + sizeofcmds
        new_end = align(end, 8) + 16
        if new_end > first_sec:
            raise SystemExit("no room in Mach-O header for LC_CODE_SIGNATURE")
        data[end:new_end] = b"\0" * (new_end - end)
        struct.pack_into("<IIII", data, end, LC_CODE_SIGNATURE, 16, 0, 0)
        struct.pack_into("<II", data, 16, ncmds + 1, new_end - 32)
        sig_cmd = [LC_CODE_SIGNATURE, end, 16]
        cmds.append(sig_cmd)
        dataoff_field_off = end + 8

    # Locate __LINKEDIT now (it may follow the command we just added).
    linkedit = None
    for cmd, off, cs in cmds:
        if cmd == LC_SEGMENT_64:
            segname = bytes(data[off + 8:off + 24]).split(b"\0")[0].decode("ascii", "replace")
            if segname == "__LINKEDIT":
                linkedit = [off, *struct.unpack_from("<4Q", data, off + 24)]
    if linkedit is None:
        raise SystemExit("no __LINKEDIT segment")

    signature_off = align(len(data), 16)
    data += b"\0" * (signature_off - len(data))

    # Two-pass: blob size is independent of hash contents; write datasize into the
    # header (which is covered by the hashes) before computing the final blob.
    blob = build_superblob(ident, data, signature_off)
    struct.pack_into("<II", data, dataoff_field_off, signature_off, len(blob))

    seg_off, seg_vmaddr, seg_vmsize, seg_fileoff, seg_filesize = linkedit
    new_filesize = signature_off + len(blob) - seg_fileoff
    new_vmsize = seg_vmsize + (new_filesize - seg_filesize)
    if new_vmsize < new_filesize:
        new_vmsize = align(new_filesize, PAGE_SIZE)
    struct.pack_into("<Q", data, seg_off + 32, new_vmsize)   # vmsize
    struct.pack_into("<Q", data, seg_off + 48, new_filesize)  # filesize

    blob = build_superblob(ident, data, signature_off)
    data += blob

    with open(path, "wb") as f:
        f.write(data)
    print("ad-hoc signed %s: identifier=%s codeLimit=%#x blob=%d bytes total=%d bytes"
          % (path, ident, signature_off, len(blob), len(data)))


if __name__ == "__main__":
    main()
