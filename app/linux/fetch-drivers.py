#!/usr/bin/env python3
"""
fetch-drivers.py - finds this PC's Realtek Wi-Fi/Bluetooth, network and RAID/VMD storage
hardware (read from Linux sysfs) and downloads the matching Windows 11 x64 drivers from the
Microsoft Update Catalog into a $WinPEDriver$ folder, which Windows Setup loads automatically.

Usage: fetch-drivers.py OUTPUT_DIR
Only Python's standard library is used. Extraction uses bsdtar (libarchive) or cabextract.
"""
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.parse
import urllib.request
from datetime import datetime
from html import unescape
from pathlib import Path

CATALOG = "https://www.catalog.update.microsoft.com"
UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64)"

# Intel VMD / RST controllers (11th-15th gen & Core Ultra) and AMD RAID controllers.
# If Windows Setup can't see your NVMe drive, this is why.
INTEL_VMD = {
    "09ab", "201d", "28c0", "467f", "4c3d", "7d0b", "7e4d",
    "9a0b", "a77f", "a807", "ad0b", "b06f", "e30b",
}
AMD_RAID = {"7905", "7916", "7917", "43bd", "43c8"}


def read(p: Path) -> str:
    try:
        return p.read_text().strip().lower()
    except OSError:
        return ""


def detect() -> dict:
    """Return {hardware_id: description} for hardware worth fetching drivers for."""
    found = {}
    # USB: every Realtek device (Wi-Fi + Bluetooth dongles, card readers), plus any
    # wireless-class device (Bluetooth radios from other vendors).
    for dev in Path("/sys/bus/usb/devices").glob("*"):
        vid, pid = read(dev / "idVendor"), read(dev / "idProduct")
        if not vid or not pid:
            continue
        classes = {read(dev / "bDeviceClass")}
        classes |= {read(i / "bInterfaceClass") for i in dev.glob(f"{dev.name}:*")}
        name = read(dev / "product") or "USB device"
        if vid == "0bda" or "e0" in classes:
            hwid = f"USB\\VID_{vid.upper()}&PID_{pid.upper()}"
            found[hwid] = f"{name} ({vid}:{pid})"
    # PCI: network controllers (class 02xx) and RAID / VMD storage
    for dev in Path("/sys/bus/pci/devices").glob("*"):
        vid = read(dev / "vendor").replace("0x", "")
        did = read(dev / "device").replace("0x", "")
        cls = read(dev / "class").replace("0x", "")
        driver = (dev / "driver").resolve().name if (dev / "driver").exists() else ""
        is_net = cls.startswith("02")
        is_raid = cls.startswith("0104") or (vid == "1022" and did in AMD_RAID)
        is_vmd = (vid == "8086" and did in INTEL_VMD) or driver == "vmd"
        if is_net or is_raid or is_vmd:
            hwid = f"PCI\\VEN_{vid.upper()}&DEV_{did.upper()}"
            kind = "storage controller (RAID/VMD)" if (is_raid or is_vmd) else "network adapter"
            found[hwid] = f"{kind} ({vid}:{did})"
    return found


def http(url: str, data: bytes | None = None) -> bytes:
    req = urllib.request.Request(url, data=data, headers={"User-Agent": UA})
    for attempt in range(3):
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                return r.read()
        except Exception:
            if attempt == 2:
                raise
            time.sleep(3)
    return b""


def search(hwid: str) -> list[dict]:
    """Quoted search on the bare ID first (precise), then the full ID (fuzzy) as a fallback."""
    bare = hwid.split("\\", 1)[-1]
    seen, results = set(), []
    for q in (f'"{bare}"', hwid):
        for r in search_once(q):
            if r["id"] not in seen:
                seen.add(r["id"]); results.append(r)
        if results:
            break
    return results


def search_once(query: str) -> list[dict]:
    html = http(f"{CATALOG}/Search.aspx?q={urllib.parse.quote(query)}").decode("utf-8", "replace")
    results = []
    for m in re.finditer(r'<tr id="([0-9a-f-]{36})_R\d+"(.*?)</tr>', html, re.S | re.I):
        uid, row = m.group(1), m.group(2)
        cells = [re.sub(r"\s+", " ", unescape(re.sub(r"<[^>]+>", " ", c))).strip()
                 for c in re.findall(r"<td[^>]*>(.*?)</td>", row, re.S)]
        text = " | ".join(cells)
        date = None
        dm = re.search(r"\b(\d{1,2})/(\d{1,2})/(\d{4})\b", text)
        if dm:
            try:
                date = datetime(int(dm.group(3)), int(dm.group(1)), int(dm.group(2)))
            except ValueError:
                date = None
        results.append({"id": uid, "text": text, "date": date or datetime(1970, 1, 1)})
    return results


# Driver classes we want for each kind of hardware. The catalog's text search is fuzzy
# (a Wi-Fi ID can also return camera drivers), so these go first and every download is
# checked for the exact hardware ID before it's kept.
WANTED = {
    "usb": ("- net -", "- bluetooth -", "wireless", "wlan", "wifi", "802.11"),
    "network adapter": ("- net -", "ethernet", "wireless", "wlan"),
    "storage": ("- scsiadapter -", "- hdc -", "- system -", "storage", "raid", "vmd", "rst"),
}


def rank(r: dict, kind: str = "usb") -> tuple:
    t = r["text"].lower()
    title = t.split("|")[1] if "|" in t else t
    wanted = any(w in title for w in WANTED.get(kind, ()))
    win = 2 if "windows 11" in t else (1 if "windows 10" in t else 0)
    arm = "arm64" in t
    return (not arm, wanted, win, r["date"])


def inf_text(inf: Path) -> str:
    raw = inf.read_bytes()
    try:
        return raw.decode("utf-16") if raw[:2] in (b"\xff\xfe", b"\xfe\xff") else raw.decode("latin-1")
    except Exception:
        return ""


def matches(folder: Path, hwid: str) -> bool:
    """True if an x64 .inf in the folder names this exact hardware ID."""
    want = hwid.lower()
    for inf in folder.rglob("*.inf"):
        t = inf_text(inf).lower()
        if want in t and "ntamd64" in t:
            return True
    return False


def download_urls(uid: str) -> list[str]:
    payload = json.dumps([{"size": 0, "languages": "", "uidInfo": uid, "updateID": uid}])
    body = urllib.parse.urlencode({"updateIDs": payload}).encode()
    page = http(f"{CATALOG}/DownloadDialog.aspx", body).decode("utf-8", "replace")
    return re.findall(r"downloadInformation\[\d+\]\.files\[\d+\]\.url\s*=\s*'([^']+)'", page)


def extract(cab: Path, dest: Path) -> bool:
    dest.mkdir(parents=True, exist_ok=True)
    for cmd in (["bsdtar", "-xf", str(cab), "-C", str(dest)],
                ["cabextract", "-q", "-d", str(dest), str(cab)],
                ["7z", "x", "-y", f"-o{dest}", str(cab)]):
        if shutil.which(cmd[0]) and subprocess.run(cmd, capture_output=True).returncode == 0:
            return True
    return False


def main() -> int:
    out = Path(sys.argv[1])
    out.mkdir(parents=True, exist_ok=True)
    check = os.environ.get("W11C_PC_CHECK")
    if check:
        # The stick is for another PC: its hardware comes from the pc-check.json made on that PC
        try:
            devices = {k.upper(): v for k, v in json.load(open(check, encoding="utf-8-sig")).get("hwids", {}).items()
                       if re.fullmatch(r"(PCI\\VEN_[0-9A-F]{4}&DEV_[0-9A-F]{4}|USB\\VID_[0-9A-F]{4}&PID_[0-9A-F]{4})", k, re.I)}
        except (OSError, ValueError) as e:
            print(f"  couldn't read {check}: {e}")
            return 0
        print(f"  Drivers for the other PC's hardware, from {Path(check).name}")
    else:
        devices = detect()
    if not devices:
        print("  No Realtek, network or RAID/VMD hardware found that needs extra drivers.")
        return 0
    ok, missing = [], []
    for hwid, desc in sorted(devices.items()):
        print(f"  {desc}: {hwid}")
        try:
            candidates = search(hwid)
        except Exception as e:
            print(f"    catalog search failed: {e}")
            missing.append(desc)
            continue
        if not candidates:
            print("    no driver in the Microsoft catalog (Windows probably has one built in)")
            continue
        kind = "storage" if "storage" in desc else ("network adapter" if desc.startswith("network") else "usb")
        candidates.sort(key=lambda r: rank(r, kind), reverse=True)
        got = False
        for c in candidates[:6]:
            try:
                urls = download_urls(c["id"])
            except Exception:
                continue
            for url in urls:
                with tempfile.TemporaryDirectory() as tmp:
                    cab = Path(tmp) / Path(urllib.parse.urlparse(url).path).name
                    try:
                        cab.write_bytes(http(url))
                    except Exception:
                        continue
                    folder = out / re.sub(r"[^A-Za-z0-9_.-]+", "_", f"{hwid}_{c['date']:%Y%m%d}")
                    if extract(cab, folder) and matches(folder, hwid):
                        print(f"    added: {c['text'].strip(' |')[:110]}")
                        got = True
                        break
                    shutil.rmtree(folder, ignore_errors=True)
            if got:
                break
        (ok if got else missing).append(desc)
        if not got:
            print("    could not get a usable x64 driver from the catalog (Windows may have one built in)")
    print(f"\n  Drivers added for {len(ok)} device(s).")
    if missing:
        print("  Not found: " + "; ".join(missing))
    return 0


BOOT_CLASSES = {"scsiadapter", "hdc"}
NON_WINPE_CLASSES = {"bluetooth", "net", "display", "audioendpoint", "media", "camera", "image", "printer"}


def driver_class(folder: Path) -> set:
    classes = set()
    for inf in folder.rglob("*.inf"):
        m = re.search(r'^\s*Class\s*=\s*"?([A-Za-z0-9_]+)"?', inf_text(inf), re.M | re.I)
        if m:
            classes.add(m.group(1).lower())
    return classes


def split(stage: Path) -> int:
    """Windows Setup force-installs everything in $WinPEDriver$ and aborts with 0xE0000219
    on drivers that have no service in WinPE (Bluetooth filters, Wi-Fi extensions, GPU...).
    So only storage controller drivers stay there (including multi-INF Intel VMD/RST packs
    that pair SCSIAdapter with Extension/SoftwareComponent INFs); everything else goes to
    Drivers\\ and is installed by specialize/firstlogon instead."""
    pe = stage / "$WinPEDriver$"
    later = stage / "Drivers"
    if not pe.is_dir():
        return 0
    later.mkdir(exist_ok=True)
    for folder in sorted(p for p in pe.iterdir() if p.is_dir()):
        cls = driver_class(folder)
        if (cls & BOOT_CLASSES) and not (cls & NON_WINPE_CLASSES):
            print(f"  setup-time storage driver: {folder.name} ({', '.join(sorted(cls))})")
        else:
            dest = later / folder.name
            shutil.rmtree(dest, ignore_errors=True)
            shutil.move(str(folder), str(dest))
            print(f"  after-setup driver: {folder.name} ({', '.join(sorted(cls)) or 'unknown'})")
    if not any(pe.iterdir()):
        pe.rmdir()
    if not any(later.iterdir()):
        later.rmdir()
    return 0


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--split":
        sys.exit(split(Path(sys.argv[2])))
    sys.exit(main())
