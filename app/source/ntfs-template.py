#!/usr/bin/env python3
"""Writes ntfs-template.h for Format-EFI.c: an empty 64 MB NTFS file system, for 512-byte and for 4096-byte sectors.

  python3 app/source/ntfs-template.py app/source/ntfs-template.h      (needs mkntfs, from the ntfs-3g package)

Almost all of an empty file system is zeros, so only the 4 KB blocks with something in them are kept (about 500 KB).
"""
import os, subprocess, sys, tempfile

SIZE, B = 64 << 20, 4096
blocks, out = [], ["/* made by ntfs-template.py, not edited by hand */"]
index = {}
for sector in (512, 4096):
    with tempfile.NamedTemporaryFile() as t:
        t.truncate(SIZE)
        subprocess.run(["mkntfs", "-F", "-Q", "-T", "-c", "4096", "-s", str(sector), "-p", "2048", "-H", "255", "-S", "63",
                        "-L", "Windows", t.name], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                       env={**os.environ, "PATH": os.environ["PATH"] + ":/usr/sbin:/sbin"})
        data = open(t.name, "rb").read()
    if data[3:11] != b"NTFS    " or int.from_bytes(data[11:13], "little") != sector:
        sys.exit("mkntfs did not make the file system asked for")
    runs = []        # first block, how many, what: -1 zeros, -2 0xFF bytes, else the number of the first data block
    for i in range(SIZE // B):
        b = data[i * B:i * B + B]
        if not any(b):
            k = -1
        elif b == b"\xff" * B:
            k = -2
        else:
            if b not in index:
                index[b] = len(blocks); blocks.append(b)
            k = index[b]
        if k < 0 and runs and runs[-1][2] == k:
            runs[-1][1] += 1
        else:
            runs.append([i, 1, k])
    out.append(f"static const struct ntfs_run ntfs_runs_{sector}[] = {{ " + ", ".join(f"{{{a},{n},{k}}}" for a, n, k in runs) + " };")
out.append(f"static const unsigned char ntfs_blocks[{len(blocks)}][4096] = {{")
for b in blocks:
    out.append("{" + ",".join(map(str, b.rstrip(b"\0"))) + "},")
out.append("};")
open(sys.argv[1], "w").write("\n".join(out) + "\n")
print(f"wrote {sys.argv[1]}: {len(blocks)} blocks")
