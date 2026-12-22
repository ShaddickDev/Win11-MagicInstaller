#!/usr/bin/env python3
"""Every program a YASB bar button starts must survive YASB's own command splitting.

YASB 2.0.9 (src/core/widgets/base.py, _run_callback) splits a callback with the regex below and strips the quotes.
An empty "" swallows the next opening quote, so a path with spaces after it is cut at the first space.
"""
import re
import sys
from pathlib import Path

SPLIT = re.compile(r'".+?"|[^ ]+')
ROOT = Path(__file__).resolve().parent.parent / "app/source/config/yasb"
bad, seen = [], 0
for cfg in sorted(ROOT.rglob("config.yaml")):
    for num, line in enumerate(cfg.read_text(encoding="utf-8").splitlines(), 1):
        m = re.search(r'on_(?:left|middle|right): "(exec .*)"\s*$', line)
        if not m or "Win11 Magic Install" not in m[1]:
            continue
        seen += 1
        args = [a.strip('"') for a in SPLIT.findall(m[1].replace('\\"', '"').replace("\\\\", "\\"))]
        if not re.fullmatch(r"C:\\Windows\\Setup\\Scripts\\Win11 Magic Install \w+\.exe", args[1]):
            bad.append(f"{cfg.relative_to(ROOT)}:{num}: YASB would run {args[1:]}")
print("\n".join(bad) or f"OK: {seen} bar buttons")
sys.exit(bool(bad) or not seen)
