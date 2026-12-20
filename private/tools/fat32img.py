"""fat32img.py - look inside an SD card image (MBR + FAT32 partitions), read only.

    python fat32img.py IMG ls [PATH]          list a folder ("" = the root)
    python fat32img.py IMG get PATH OUT       copy a file out
    python fat32img.py IMG check              FAT 1 = FAT 2, every chain ends, no
                                              cluster in two files, lost clusters counted
    python fat32img.py IMG part N ...         use the N-th FAT32 partition (default 0)

For checking what lib/files/sdwrite.asm wrote. 8.3 names only (long names are skipped).
"""
import struct
import sys


class Fat32:
    def __init__(self, path, part=0):
        self.d = open(path, "rb").read()
        mbr = self.d[:512]
        assert mbr[510:512] == b"\x55\xaa", "no MBR signature"
        parts = []
        for i in range(4):
            e = mbr[446 + 16 * i:446 + 16 * i + 16]
            if e[4] in (0x0B, 0x0C):
                parts.append(struct.unpack_from("<I", e, 8)[0])
        self.p = parts[part] * 512
        b = self.d[self.p:self.p + 512]
        self.bps, self.spc, self.res, self.nfat = struct.unpack_from("<HBHB", b, 11)
        self.total = struct.unpack_from("<I", b, 32)[0]
        self.fatsz = struct.unpack_from("<I", b, 36)[0]
        self.root = struct.unpack_from("<I", b, 44)[0]
        self.fsinfo = struct.unpack_from("<H", b, 48)[0]
        self.fat = self.p + self.res * 512
        self.data = self.fat + self.nfat * self.fatsz * 512
        self.nclus = (self.total - (self.data - self.p) // 512) // self.spc + 2

    def fat_entry(self, c, n=0):
        return struct.unpack_from("<I", self.d, self.fat + n * self.fatsz * 512 + 4 * c)[0] & 0x0FFFFFFF

    def chain(self, c):
        out = []
        while 2 <= c < 0x0FFFFFF8:
            if c in out or c >= self.nclus:
                raise ValueError("bad chain at %d" % c)
            out.append(c)
            c = self.fat_entry(c)
        return out

    def cluster(self, c):
        o = self.data + (c - 2) * self.spc * 512
        return self.d[o:o + self.spc * 512]

    def entries(self, c):
        raw = b"".join(self.cluster(x) for x in self.chain(c))
        for i in range(0, len(raw), 32):
            e = raw[i:i + 32]
            if e[0] == 0:
                break
            if e[0] == 0xE5 or e[11] == 0x0F or e[11] & 0x08:
                continue
            name = e[0:8].decode("latin-1").rstrip()
            ext = e[8:11].decode("latin-1").rstrip()
            cl = struct.unpack_from("<H", e, 20)[0] << 16 | struct.unpack_from("<H", e, 26)[0]
            yield {"name": name + ("." + ext if ext else ""), "attr": e[11],
                   "cluster": cl, "size": struct.unpack_from("<I", e, 28)[0],
                   "date": struct.unpack_from("<H", e, 24)[0]}

    def find(self, path):
        c = self.root
        ent = None
        for part in [p for p in path.replace("\\", "/").split("/") if p]:
            for e in self.entries(c):
                if e["name"].upper() == part.upper():
                    ent = e
                    c = e["cluster"] or self.root
                    break
            else:
                raise FileNotFoundError(path)
        return c, ent

    def read(self, path):
        _, e = self.find(path)
        raw = b"".join(self.cluster(x) for x in self.chain(e["cluster"]))
        return raw[:e["size"]]


def main():
    a = sys.argv[1:]
    part = 0
    if len(a) > 2 and a[1] == "part":
        part = int(a[2])
        del a[1:3]
    f = Fat32(a[0], part)
    cmd = a[1] if len(a) > 1 else "ls"
    if cmd == "ls":
        c, _ = f.find(a[2] if len(a) > 2 else "")
        for e in f.entries(c):
            d = e["date"]
            print("%-12s %s %9d  cluster %-6d %04d-%02d-%02d" % (
                e["name"], "<DIR>" if e["attr"] & 0x10 else "     ", e["size"], e["cluster"],
                1980 + (d >> 9), d >> 5 & 15, d & 31))
    elif cmd == "get":
        open(a[3], "wb").write(f.read(a[2]))
    elif cmd == "check":
        bad = 0
        for c in range(2, f.nclus):
            if f.fat_entry(c, 0) != f.fat_entry(c, 1):
                print("FATs differ at cluster", c)
                bad += 1
        owner = {}

        def walk(c, path):
            nonlocal bad
            for e in f.entries(c):
                if e["name"] in (".", ".."):
                    continue
                p = path + "/" + e["name"]
                if e["cluster"]:
                    try:
                        ch = f.chain(e["cluster"])
                    except ValueError as x:
                        print(p, x)
                        bad += 1
                        continue
                    for x in ch:
                        if x in owner:
                            print("cluster %d in %s and %s" % (x, owner[x], p))
                            bad += 1
                        owner[x] = p
                    if not e["attr"] & 0x10 and len(ch) * f.spc * 512 < e["size"]:
                        print(p, "chain shorter than its size")
                        bad += 1
                if e["attr"] & 0x10:
                    walk(e["cluster"], p)
        for x in f.chain(f.root):
            owner[x] = "/"
        walk(f.root, "")
        used = sum(1 for c in range(2, f.nclus) if f.fat_entry(c))
        print("clusters %d, used %d, in files %d, lost %d; problems %d" % (
            f.nclus - 2, used, len(owner), used - len(owner), bad))
        sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
