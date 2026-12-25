#!/usr/bin/env python3
"""Insert LC_LOAD_DYLIB into a 64-bit Mach-O header, before LC_CODE_SIGNATURE.

LC_CODE_SIGNATURE stays the last load command (the layout every signer expects);
the header padding absorbs the new command without moving any segment data.

Usage: inject_lc_load_dylib.py INPUT OUTPUT DYLIB_LOAD_PATH [--timestamp TS]
"""
import struct
import sys

LC_SEGMENT_64 = 0x19
LC_LOAD_DYLIB = 0xC
LC_CODE_SIGNATURE = 0x1D


def main():
    args = sys.argv[1:]
    if len(args) < 3:
        raise SystemExit(__doc__)
    inp, outp, dylib_name = args[0], args[1], args[2]
    ts = 2
    if "--timestamp" in args:
        ts = int(args[args.index("--timestamp") + 1], 0)

    b = bytearray(open(inp, "rb").read())
    magic, cpu, sub, ft, ncmds, sizeofcmds, flags, res = struct.unpack_from("<8I", b, 0)
    if magic != 0xFEEDFACF:
        raise SystemExit("unsupported Mach-O magic %#x" % magic)

    cmds = []
    off = 32
    first_sec = 1 << 62
    for _ in range(ncmds):
        cmd, cs = struct.unpack_from("<II", b, off)
        if cs == 0:
            raise SystemExit("zero load command size")
        raw = bytes(b[off:off + cs])
        cmds.append((cmd, raw))
        if cmd == LC_SEGMENT_64:
            nsects = struct.unpack_from("<I", b, off + 64)[0]
            so = off + 72
            for j in range(nsects):
                foff = struct.unpack_from("<I", b, so + j * 80 + 48)[0]
                if foff > 0:
                    first_sec = min(first_sec, foff)
        off += cs

    # Idempotent: if the same dylib is already injected, copy through.
    for cmd, raw in cmds:
        if cmd == LC_LOAD_DYLIB:
            soff = struct.unpack_from("<I", raw, 8)[0]
            name = raw[soff:].split(b"\0", 1)[0].decode("utf-8", "replace")
            if name == dylib_name:
                open(outp, "wb").write(b)
                print("already present:", dylib_name, "->", outp)
                return

    name_bytes = dylib_name.encode("utf-8") + b"\0"
    cmdsize = (24 + len(name_bytes) + 7) & ~7
    new_cmd = struct.pack("<6I", LC_LOAD_DYLIB, cmdsize, 24, ts, 0x10000, 0x10000)
    new_cmd += name_bytes
    new_cmd += b"\0" * (cmdsize - len(new_cmd))

    # Keep LC_CODE_SIGNATURE last.
    idx = len(cmds)
    for i, (cmd, raw) in enumerate(cmds):
        if cmd == LC_CODE_SIGNATURE:
            idx = i
            break
    new_cmds = cmds[:idx] + [(LC_LOAD_DYLIB, new_cmd)] + cmds[idx:]
    new_sizeofcmds = sum(len(r) for _, r in new_cmds)
    new_end = 32 + new_sizeofcmds
    if new_end > first_sec:
        raise SystemExit("no header padding: new_end=%#x first_sec=%#x" % (new_end, first_sec))

    old_end = 32 + sizeofcmds
    b[32:32 + sizeofcmds] = b"\0" * sizeofcmds
    pos = 32
    for _, raw in new_cmds:
        b[pos:pos + len(raw)] = raw
        pos += len(raw)
    if new_end < old_end:
        b[new_end:old_end] = b"\0" * (old_end - new_end)

    struct.pack_into("<II", b, 16, ncmds + 1, sizeofcmds + cmdsize)
    open(outp, "wb").write(b)
    print("wrote", outp, "ncmds", ncmds + 1, "sizeofcmds", sizeofcmds + cmdsize,
          "cmd_index", idx, "(LC_CODE_SIGNATURE now index", idx + 1, ")",
          "first_sec", hex(first_sec), "dylib", dylib_name)


if __name__ == "__main__":
    main()
