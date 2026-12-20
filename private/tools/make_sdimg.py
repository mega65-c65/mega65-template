"""make_sdimg.py OUT [MB] [FOLDER ...] - a blank SD card image for testing SD writes:
an MBR with one FAT32 partition (type $0C, from sector 2048), SPC sectors a cluster
(env SDIMG_SPC, default 8 as MEGA65 cards use; 1 = many small clusters), two
mirrored FATs, FSInfo, and empty folders in the root (default: GAMES).
Xemu needs at least 64 MB (the default); mega65-emu takes any size.
Check it afterwards with fat32img.py.
"""
import os
import struct
import sys


def make(out, mb=64, folders=("GAMES",)):
    total = mb * 2048
    start = 2048
    plen = total - start
    res = 32
    spc = int(os.environ.get("SDIMG_SPC", "8"))
    clus = (plen - res) // spc              # a first guess, then shrink to fit the FATs
    while True:
        fatsz = ((clus + 2) * 4 + 511) // 512
        c2 = (plen - res - 2 * fatsz) // spc
        if c2 == clus:
            break
        clus = c2
    d = bytearray(total * 512)
    # MBR
    e = 446
    d[e + 4] = 0x0C
    struct.pack_into("<II", d, e + 8, start, plen)
    d[510:512] = b"\x55\xaa"
    p = start * 512
    b = bytearray(512)
    b[0:3] = b"\xeb\x58\x90"
    b[3:11] = b"MSWIN4.1"
    struct.pack_into("<HBHBHHBHHHII", b, 11, 512, spc, res, 2, 0, 0, 0xF8, 0, 63, 255, start, plen)
    struct.pack_into("<IHHIHH", b, 36, fatsz, 0, 0, 2, 1, 6)
    b[64] = 0x80
    b[66] = 0x29
    struct.pack_into("<I", b, 67, 0x12345678)
    b[71:82] = b"SDTEST     "
    b[82:90] = b"FAT32   "
    b[510:512] = b"\x55\xaa"
    d[p:p + 512] = b
    d[p + 6 * 512:p + 7 * 512] = b          # the backup boot sector
    fsi = bytearray(512)
    struct.pack_into("<I", fsi, 0, 0x41615252)
    struct.pack_into("<III", fsi, 484, 0x61417272, clus - 1 - len(folders), 3 + len(folders))
    struct.pack_into("<I", fsi, 508, 0xAA550000)
    d[p + 512:p + 1024] = fsi
    fat = p + res * 512
    data = fat + 2 * fatsz * 512
    ents = [0x0FFFFFF8, 0x0FFFFFFF, 0x0FFFFFFF] + [0x0FFFFFFF] * len(folders)
    for n in range(2):
        for i, v in enumerate(ents):
            struct.pack_into("<I", d, fat + n * fatsz * 512 + 4 * i, v)

    def entry(name, attr, cl):
        e = bytearray(32)
        e[0:11] = name.encode()
        e[11] = attr
        date = (46 << 9) | (1 << 5) | 1
        struct.pack_into("<HH", e, 16, date, date)
        struct.pack_into("<HHH", e, 20, cl >> 16, 0, date)
        struct.pack_into("<H", e, 26, cl & 0xFFFF)
        return e

    root = data                             # cluster 2
    d[root:root + 32] = entry("SDTEST     ", 0x08, 0)
    for i, f in enumerate(folders):
        cl = 3 + i
        d[root + 32 * (i + 1):root + 32 * (i + 2)] = entry(f.upper().ljust(11)[:11], 0x10, cl)
        o = data + (cl - 2) * 512 * spc
        d[o:o + 32] = entry(".          ", 0x10, cl)
        d[o + 32:o + 64] = entry("..         ", 0x10, 0)
    open(out, "wb").write(d)


if __name__ == "__main__":
    a = sys.argv[1:]
    make(a[0], int(a[1]) if len(a) > 1 else 64, a[2:] or ("GAMES",))
