#!/usr/bin/env python3
"""Prints what test-full-install.py kept into the job's log, for whoever can read the log but not the artifact.

  python3 scripts/show-full-install.py <out-dir>

The sheet of pictures is a JPEG in base64, on the lines that start with SHEET:
  grep '^SHEET ' job.log | cut -d' ' -f2 | base64 -d > sheet.jpg
"""
import base64, re, subprocess, sys
from pathlib import Path

NOISE = re.compile(r"^(PS|>> )?>?TerminatingError\((Invoke-WebRequest|Get-Item)\)|^\s*$|\d+\.\d%")
out = Path(sys.argv[1])

for name in ("autowipe.log", "specialize.log", "firstlogon.log", "watchdog.log", "finish-later.log", "SETUP-PROBLEMS.txt", "bar.log",
             "userphase.log", "setuperr.log", "progress.json", "later.json"):
    for f in sorted(out.glob(f"logs/*{name}")):
        b = f.read_bytes()
        t = b.decode("utf-16" if b[:2] == b"\xff\xfe" else "utf-8-sig", "replace").replace("\r", "\n")
        lines = [x[:300] for x in t.split("\n") if not NOISE.search(x)]
        print(f"::group::{f.name}")
        print("\n".join(lines[-600:]))
        print("::endgroup::")

pics = sorted(p for p in (out / "screens").glob("0*.png"))
if pics:
    half = [p for p in pics if int(p.stem.split("-")[1][:-1]) > 0][len(pics) // 2:]   # the desktop part is the interesting half
    pick = pics[::max(1, len(pics) // 10)][:10] + half[::max(1, len(half) // 20)][:20] + pics[-2:]
    pick = sorted(set(pick))
    args = [x for p in pick for x in ("-label", p.stem, str(p))]
    subprocess.run(["montage", *args, "-tile", "4x", "-geometry", "800x500+4+4", "-quality", "60", "/tmp/sheet.jpg"], check=True)
    b = base64.b64encode(Path("/tmp/sheet.jpg").read_bytes()).decode()
    print("::group::Pictures")
    for i in range(0, len(b), 4000):
        print("SHEET " + b[i:i + 4000])
    print("::endgroup::")
