#!/usr/bin/env python3
"""Verify a Mach-O embedded code signature (ad-hoc or CMS) structure and page hashes.

Usage: verify_codesig.py FILE
Exit 0 = structure + all code-page hashes valid.
"""
import hashlib
import struct
import sys

LC_SEGMENT_64 = 0x19
LC_CODE_SIGNATURE = 0x1D
PAGE_SIZE = 4096


def main():
    if len(sys.argv) < 2:
        raise SystemExit(__doc__)
    data = open(sys.argv[1], "rb").read()
    magic, cpu, sub, ft, ncmds, sizeofcmds, flags, res = struct.unpack_from("<8I", data, 0)
    if magic != 0xFEEDFACF:
        raise SystemExit("not a 64-bit Mach-O")
    off = 32
    sig = None
    linkedit = None
    for _ in range(ncmds):
        cmd, cs = struct.unpack_from("<II", data, off)
        if cmd == LC_CODE_SIGNATURE:
            sig = struct.unpack_from("<II", data, off + 8)
        if cmd == LC_SEGMENT_64:
            name = data[off + 8:off + 24].split(b"\0")[0].decode("ascii", "replace")
            if name == "__LINKEDIT":
                vmaddr, vmsize, fileoff, filesize = struct.unpack_from("<4Q", data, off + 24)
                linkedit = (vmaddr, vmsize, fileoff, filesize)
        off += cs
    if sig is None:
        print("FAIL: no LC_CODE_SIGNATURE")
        return 1
    doff, dsz = sig
    if doff + dsz > len(data):
        print("FAIL: LC_CODE_SIGNATURE extends past EOF")
        return 1
    if linkedit and not (linkedit[2] <= doff and doff + dsz <= linkedit[2] + linkedit[3]):
        print("FAIL: signature outside __LINKEDIT")
        return 1
    blob = data[doff:doff + dsz]
    magic_be, length, count = struct.unpack_from(">III", blob, 0)
    if magic_be != 0xFADE0CC0:
        print("FAIL: bad SuperBlob magic %#x" % magic_be)
        return 1
    if length != dsz:
        print("FAIL: SuperBlob length %d != LC datasize %d" % (length, dsz))
        return 1
    ok = True
    saw256 = False
    for i in range(count):
        t, o = struct.unpack_from(">II", blob, 12 + i * 8)
        bm, bl = struct.unpack_from(">II", blob, o)
        if bm != 0xFADE0C02:
            continue
        cd = blob[o:o + bl]
        (m, ln, ver, cflags, hash_off, ident_off, nspec, ncode, climit) = struct.unpack_from(">9I", cd, 0)
        hsize, htype, plat, psize = struct.unpack_from(">4B", cd, 36)
        ident = cd[ident_off:cd.index(b"\0", ident_off)].decode("utf-8", "replace")
        h = {1: hashlib.sha1, 2: hashlib.sha256}.get(htype)
        if h is None:
            print("  slot %#x: unsupported hashType %d" % (t, htype))
            continue
        if hsize != h().digest_size:
            print("FAIL: hashSize %d mismatch for hashType %d" % (hsize, htype))
            ok = False
            continue
        if climit != doff:
            print("FAIL: codeLimit %#x != sig offset %#x" % (climit, doff))
            ok = False
        n_expect = (climit + PAGE_SIZE - 1) // PAGE_SIZE
        if ncode != n_expect:
            print("FAIL: nCodeSlots %d != %d" % (ncode, n_expect))
            ok = False
        bad = 0
        for j in range(ncode):
            chunk = data[j * PAGE_SIZE:min((j + 1) * PAGE_SIZE, climit)]
            want = cd[hash_off + j * hsize:hash_off + (j + 1) * hsize]
            if h(chunk).digest() != want:
                bad += 1
        print("  CD(type=%#x) ver=%#x flags=%#x id=%s hash=%s nSpecial=%d nCode=%d codeLimit=%#x badPages=%d"
              % (t, ver, cflags, ident, "sha256" if htype == 2 else "sha1", nspec, ncode, climit, bad))
        if bad:
            ok = False
        if htype == 2:
            saw256 = True
    if not saw256:
        print("FAIL: no SHA-256 CodeDirectory")
        ok = False
    print("RESULT:", "OK" if ok else "FAIL")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
