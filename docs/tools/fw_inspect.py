#!/usr/bin/env python3
"""Offline inspector for MuteMe firmware .hex files (Intel HEX).

Usage:
    python3 fw_inspect.py <file.hex> [<file.hex> ...]
    python3 fw_inspect.py --diff A.hex B.hex

Prints memory regions, instruction words (PIC16 enhanced midrange, little
endian), non-empty ranges, and (for two files) word-level differences.
Stdlib only. Run from anywhere; do not run code from untrusted dirs —
this file is yours, the .hex files are data and are only parsed as text.
"""
import collections
import sys


def load_words(path):
    mem = {}
    ext = 0
    rectypes = collections.Counter()
    with open(path, encoding="ascii", errors="replace") as f:
        for line in f:
            line = line.strip()
            if not line.startswith(":"):
                continue
            b = bytes.fromhex(line[1:])
            n, addr, typ = b[0], (b[1] << 8) | b[2], b[3]
            data = b[4:4 + n]
            rectypes[typ] += 1
            if typ == 0:  # data
                for i, v in enumerate(data):
                    mem[ext + addr + i] = v
            elif typ == 4:  # extended linear address
                ext = ((data[0] << 8) | data[1]) << 16
            elif typ == 2:  # extended segment address
                ext = ((data[0] << 8) | data[1]) << 4
    words = {a: mem[a] | (mem[a + 1] << 8)
             for a in sorted(mem) if a % 2 == 0 and a + 1 in mem}
    return mem, words, rectypes


def ranges(addrs):
    out = []
    if not addrs:
        return out
    s = p = addrs[0]
    for a in addrs[1:]:
        if a != p + 1:
            out.append((s, p))
            s = a
        p = a
    out.append((s, p))
    return out


def summarize(path):
    mem, words, rectypes = load_words(path)
    addrs = sorted(mem)
    print(f"=== {path}: {len(mem)} bytes, {len(words)} words, "
          f"0x{addrs[0]:X}..0x{addrs[-1]:X}, record types {dict(rectypes)}")
    print("  ranges:", [(hex(a), hex(b)) for a, b in ranges(addrs)])
    for lo, hi, label in [(0x1000, 0x1022, "entry code"),
                          (0x1ff0, 0x2014, "flash end / user-id-vector area"),
                          (0x31c0, 0x3200, "table tail (RETLW k)"),
                          (0x3ff0, 0x4000, "last flash page"),
                          (0x10000, 0x10014, "config words")]:
        vals = [f"{a:X}:{words[a]:04X}" for a in sorted(words) if lo <= a < hi]
        if vals:
            print(f"  {label}:", " ".join(vals))
    cfg = [words[a] for a in sorted(words) if a >= 0x8000]
    print(f"  high-address (>=0x8000) config words: {len(cfg)} "
          f"-> {[hex(c) for c in cfg]}")
    return words


def diff(a_path, b_path):
    _, wa, _ = load_words(a_path)
    _, wb, _ = load_words(b_path)
    keys = sorted(set(wa) | set(wb))
    d = [k for k in keys if wa.get(k) != wb.get(k)]
    groups = []
    for k in d:
        if groups and k - groups[-1][1] <= 2:
            groups[-1][1] = k
        else:
            groups.append([k, k])
    print(f"{a_path} vs {b_path}: {len(d)} words differ in {len(groups)} ranges:")
    for x, y in groups:
        print(f"  0x{x:04X}..0x{y:04X}")


if __name__ == "__main__":
    args = sys.argv[1:]
    if args and args[0] == "--diff":
        diff(args[1], args[2])
    else:
        for p in args:
            summarize(p)
