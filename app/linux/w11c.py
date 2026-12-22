#!/usr/bin/env python3
"""Win11 Custom helper for building the stick from Linux.

  w11c.py profile <kit dir>            the "Your PC" questions, saved to <kit dir>/profile.json
  w11c.py download <kit dir>           newest Windows 11 straight from Microsoft's update servers (.esd)
  w11c.py show <profile>              prints the saved answers
  w11c.py wifi <out dir>               this PC's saved Wi-Fi (iwd or NetworkManager) as Windows Wi-Fi profiles
  w11c.py target <profile> <stick dir> target.txt for the drive picked in profile.json (or none)
  w11c.py answer <profile> <in> <out>  fills the answer file with the profile
  w11c.py pc-check [out.json]          run on the PC Windows goes on (if it runs Linux now): its drives, the
                                       hardware that needs drivers and its Secure Boot, for building the stick elsewhere
"""
import glob, hashlib, json, os, re, shutil, subprocess, sys, time, urllib.request
import xml.etree.ElementTree as ET
from xml.sax.saxutils import escape

HERE = os.path.dirname(os.path.abspath(__file__))
DATA = json.load(open(os.path.join(HERE, "linux-data.json"), encoding="utf-8"))
BAD_USER = set('"/\\[]:|<>+=;,?*@')
RESERVED = {"administrator", "guest", "defaultaccount", "system", "network", "local", "user", "users", "admin",
            "con", "prn", "aux", "nul", "wdagutilityaccount"}


# Built-in optional installs offered during onboarding & Your PC (matched by firstlogon.ps1)
EXTRAS = [
    ("obs", "OBS Studio (Streamer Setup)", "GPU encoder (NVENC/AMF/QSV), 60s Replay Buffer, MKV→MP4, RNNoise mic & 3 scenes"),
    ("discord", "Discord with Sunbird", "installed through the Sunbird launcher"),
    ("spotify", "Spotify with Spicetify", "Spotify themed to match, plus Marketplace"),
    ("steam", "Steam", "Valve Steam gaming client"),
    ("hytale", "Hytale Launcher", "official Hytale launcher"),
    ("minecraft", "Minecraft (Prism + Java)", "Prism Launcher with Java 21 & Java 25 runtimes"),
    ("yubikey", "Yubico Authenticator", "with YubiKey SSH/FIDO helper on the desktop"),
    ("protonvpn", "Proton VPN", "official Proton AG VPN client"),
]

# Status bar layouts (matched by Set-Bar.ps1 and firstlogon.ps1)
BAR_LAYOUTS = [
    ("native-top", "Native Bar (Top)", "Instant full-featured Win32 AppBar at the top (fastest boot)"),
    ("native-bottom", "Native Bar (Bottom)", "Instant full-featured Win32 AppBar at the bottom"),
    ("native-left", "Native Bar (Left)", "Instant full-featured Win32 AppBar on the left"),
    ("native-right", "Native Bar (Right)", "Instant full-featured Win32 AppBar on the right"),
    ("islands-top", "Islands (Top)", "Three floating capsule islands along the top"),
    ("shibumi-top", "Shibumi (Top)", "Floating pills along the top"),
    ("shibumi-bottom", "Shibumi (Bottom)", "Floating pills along the bottom"),
    ("omarchy-top", "Flat Strip (Top)", "Flat full-width YASB strip along the top"),
    ("omarchy-bottom", "Flat Strip (Bottom)", "Flat full-width YASB strip along the bottom"),
    ("dock-bottom", "Dock (Bottom)", "Compact centered floating dock at the bottom"),
]

# Desktop color themes (matched by themes.json and Set-Theme.ps1)
THEMES = [
    ("nord", "Nord"),
    ("tokyo-night", "Tokyo Night"),
    ("catppuccin", "Catppuccin"),
    ("catppuccin-latte", "Catppuccin Latte"),
    ("gruvbox", "Gruvbox"),
    ("everforest", "Everforest"),
    ("kanagawa", "Kanagawa"),
    ("rose-pine", "Rose Pine"),
    ("matte-black", "Matte Black"),
    ("osaka-jade", "Osaka Jade"),
    ("ristretto", "Ristretto"),
    ("flexoki-light", "Flexoki Light"),
    ("ethereal", "Ethereal"),
    ("hackerman", "Hackerman"),
]

# Shell modes (matched by Set-Shell.ps1 and firstlogon.ps1)
SHELL_MODES = [
    ("minimal", "Stripped Explorer (recommended)", "Bare ~20 MB stub (no taskbar/icons/Widgets/Search); 100% gaming, Game Bar & anti-cheat safe"),
    ("custom", "Zero-Explorer Shell", "Unloads explorer.exe completely for Win11 Magic Install Shell.exe (~10 MB RAM)"),
    ("explorer", "Classic Windows Explorer", "Standard Windows shell with taskbar hidden"),
]

# Peripheral vendor catalog mirroring Scan-Hardware.ps1 for guided onboarding recommendations
PERIPHERAL_CATALOG = {
    "046D": ("Logitech", True, [
        ("Logitech.GHUB", "Logitech G HUB", "gaming mice, keyboards & headsets", True),
        ("Logitech.OptionsPlus", "Logitech Options+", "MX mice & productivity keyboards", False),
        ("Logitech.OnboardMemoryManager", "Logitech Onboard Memory Manager", "lightweight, no background bloat", False),
    ]),
    "1532": ("Razer", True, [("RazerInc.RazerInstaller.Synapse4", "Razer Synapse 4", "Razer mice, keyboards & headsets", True)]),
    "1B1C": ("Corsair", True, [("Corsair.iCUE.5", "Corsair iCUE 5", "Corsair peripherals, coolers & RGB", True)]),
    "1038": ("SteelSeries", True, [("SteelSeries.GG", "SteelSeries GG", "SteelSeries audio, mice & keyboards", True)]),
    "31E3": ("Wooting", True, [("Wooting.Wootility", "Wootility", "Wooting analog keyboards", True)]),
    "0FD9": ("Elgato", False, [("Elgato.StreamDeck", "Elgato Stream Deck", "Stream Deck & studio controls", True)]),
    "1E71": ("NZXT", True, [("NZXT.CAM", "NZXT CAM", "NZXT coolers, fans & lighting", True)]),
    "0B05": ("ASUS ROG/TUF", True, [("seerge.g-helper", "G-Helper", "lightweight ASUS ROG/TUF control", True)]),
    "0951": ("HyperX", True, [("9P1TBXR6QDCX", "HyperX NGENUITY", "HyperX headsets, mics & keyboards", True)]),
    "03F0": ("HyperX", True, [("9P1TBXR6QDCX", "HyperX NGENUITY", "HyperX headsets, mics & keyboards", True)]),
}


def usb_peripherals():
    """Connected USB peripherals [{vid, pid, name}] from Linux sysfs."""
    res, seen = [], set()
    for dev in sorted(glob.glob("/sys/bus/usb/devices/*")):
        try:
            vid = open(os.path.join(dev, "idVendor")).read().strip().upper()
            pid = open(os.path.join(dev, "idProduct")).read().strip().upper()
        except OSError:
            continue
        if not vid or not pid or (vid, pid) in seen:
            continue
        seen.add((vid, pid))
        prod = ""
        for fn in ("manufacturer", "product"):
            try:
                v = open(os.path.join(dev, fn), errors="ignore").read().strip()
                if v:
                    if not prod:
                        prod = v
                    elif not v.lower().startswith(prod.lower()):
                        prod = f"{prod} {v}".strip()
                    else:
                        prod = v
            except OSError:
                pass
        res.append({"vid": vid, "pid": pid, "name": prod or f"USB {vid}:{pid}"})
    return res


def motherboard_name():
    parts = []
    for fn in ("board_vendor", "board_name"):
        try:
            v = open(os.path.join("/sys/devices/virtual/dmi/id", fn), errors="ignore").read().strip()
            if v and v.lower() not in ("default string", "to be filled by o.e.m.", "none"):
                parts.append(v)
        except OSError:
            pass
    return " ".join(parts)


def scan_peripherals(chk=None):
    """Recommend verified peripheral winget apps from connected Linux USB gear or pc-check.json."""
    detected = {}
    if chk is not None:
        items = chk.get("peripherals") or []
        board = str(chk.get("motherboard") or chk.get("baseboard") or chk.get("board") or "")
    else:
        items = usb_peripherals()
        board = motherboard_name()
    for item in items:
        if isinstance(item, str):
            m = re.search(r"VID_([0-9A-Fa-f]{4})", item)
            vid, name = (m.group(1).upper(), item) if m else ("", "")
        else:
            vid = str(item.get("vid") or "").upper()
            if not vid:
                m = re.search(r"VID_([0-9A-Fa-f]{4})", str(item.get("id") or item.get("PNPDeviceID") or ""))
                vid = m.group(1).upper() if m else ""
            name = str(item.get("name") or item.get("device") or "")
        if vid in PERIPHERAL_CATALOG:
            detected.setdefault(vid, [])
            if name and name not in detected[vid]:
                detected[vid].append(name)
    if re.search(r"ASUS|ASUSTeK|ROG|TUF", board, re.I):
        detected.setdefault("0B05", []).append(board)
    if re.search(r"NZXT", board, re.I):
        detected.setdefault("1E71", []).append(board)
    recs, seen, any_rgb = [], set(), False
    for vid in sorted(detected):
        vendor, rgb, apps = PERIPHERAL_CATALOG[vid]
        any_rgb = any_rgb or rgb
        dev_str = ", ".join(detected[vid][:2]) or f"{vendor} device"
        for pid, name, desc, recommended in apps:
            if pid.lower() in seen:
                continue
            seen.add(pid.lower())
            recs.append({"id": pid, "name": name, "desc": desc, "vendor": vendor, "device": dev_str, "recommended": recommended})
    if any_rgb:
        for pid, name, desc, recommended in [
            ("WhirlwindFX.SignalRgb", "SignalRGB", "unified RGB control + desktop theme sync", True),
            ("OpenRGB.OpenRGB", "OpenRGB", "lightweight open-source RGB control", False),
        ]:
            if pid.lower() not in seen:
                seen.add(pid.lower())
                recs.append({"id": pid, "name": name, "desc": desc, "vendor": "Unified RGB", "device": "RGB peripherals detected", "recommended": recommended})
    return recs


def inspect_usb(mountpoint):
    """Health & diagnostics report for a mounted WIN11CUSTOM USB stick."""
    info = {
        "mount": mountpoint, "ok": True, "issues": [], "warnings": [],
        "target": {}, "winpe_drivers": 0, "post_drivers": 0,
        "winget_apps": [], "installers": [], "wifi_files": 0,
        "swm_parts": 0, "boot2023": False, "autowipe_done": False,
        "last_log": "", "script_version": "", "xml_ok": False, "xml_size": 0,
    }
    if not mountpoint or not os.path.isdir(mountpoint):
        info["ok"] = False
        info["issues"].append("USB stick is not mounted.")
        return info
    # Boot files
    for rel in ("efi/boot/bootx64.efi", "efi/microsoft/boot/bcd", "boot/boot.sdi", "sources/boot.wim"):
        if not os.path.isfile(os.path.join(mountpoint, rel)):
            info["ok"] = False
            info["issues"].append(f"Missing boot file: {rel}")
    info["boot2023"] = os.path.isfile(os.path.join(mountpoint, "efi/boot/w11c-boot2023.txt"))
    # Install image
    sources = os.path.join(mountpoint, "sources")
    if os.path.isdir(sources):
        swms = [f for f in os.listdir(sources) if re.fullmatch(r"install\d*\.swm", f, re.I)]
        info["swm_parts"] = len(swms)
        if not swms and not any(os.path.isfile(os.path.join(sources, x)) for x in ("install.wim", "install.esd")):
            info["ok"] = False
            info["issues"].append("No install.swm / install.wim / install.esd in sources/")
    # autounattend.xml
    ax = os.path.join(mountpoint, "autounattend.xml")
    if os.path.isfile(ax):
        info["xml_size"] = os.path.getsize(ax)
        try:
            raw = open(ax, encoding="utf-8-sig").read()
            ET.fromstring(raw)
            unresolved = re.findall(r"__W11C_[A-Z0-9_]+__", raw)
            if unresolved:
                info["ok"] = False
                info["issues"].append("Unresolved placeholders in autounattend.xml: " + ", ".join(sorted(set(unresolved))))
            else:
                info["xml_ok"] = True
        except Exception as e:
            info["ok"] = False
            info["issues"].append(f"autounattend.xml is invalid XML: {e}")
    else:
        info["ok"] = False
        info["issues"].append("autounattend.xml is missing from the stick root.")
    # target.txt
    tp = os.path.join(mountpoint, "target.txt")
    if os.path.isfile(tp):
        for line in open(tp, encoding="utf-8", errors="ignore"):
            if "=" in line:
                k, v = line.strip().split("=", 1)
                info["target"][k.strip()] = v.strip()
    # Drivers
    pe_dir = os.path.join(mountpoint, "$WinPEDriver$")
    drv_dir = os.path.join(mountpoint, "Drivers")
    if os.path.isdir(pe_dir):
        info["winpe_drivers"] = sum(1 for _, _, fs in os.walk(pe_dir) for f in fs if f.lower().endswith(".inf"))
    if os.path.isdir(drv_dir):
        info["post_drivers"] = sum(1 for _, _, fs in os.walk(drv_dir) for f in fs if f.lower().endswith(".inf"))
    if info["winpe_drivers"] == 0:
        info["warnings"].append("No $WinPEDriver$ storage drivers on the stick (fine for standard NVMe/AHCI; required for Intel VMD/RST or AMD RAID).")
    # Apps
    apps_dir = os.path.join(mountpoint, "Apps")
    if os.path.isdir(apps_dir):
        wt = os.path.join(apps_dir, "winget.txt")
        if os.path.isfile(wt):
            info["winget_apps"] = [l.split("#", 1)[0].strip() for l in open(wt, encoding="utf-8-sig") if l.split("#", 1)[0].strip()]
        info["installers"] = sorted(f for f in os.listdir(apps_dir) if f.lower().endswith((".exe", ".msi", ".msix", ".msixbundle", ".appx", ".appxbundle")))
    # Wifi
    wdir = os.path.join(mountpoint, "Wifi")
    if os.path.isdir(wdir):
        info["wifi_files"] = len([f for f in os.listdir(wdir) if f.lower().endswith(".xml")])
    # which install script is on the stick
    ac = os.path.join(mountpoint, "autowipe.cmd")
    if os.path.isfile(ac):
        m = re.search(r'^set "AWVER=([\d.]+)"', open(ac, encoding="utf-8", errors="replace").read(), re.M)
        info["script_version"] = m[1] if m else ""
        if not m:
            info["ok"] = False
            info["issues"].append("The install script on the stick is from v2.9.6 or older. Build the stick again.")
    # autowipe status & last log
    info["autowipe_done"] = os.path.isfile(os.path.join(mountpoint, "autowipe.done"))
    ll = os.path.join(mountpoint, "autowipe-last.log")
    if os.path.isfile(ll):
        try:
            info["last_log"] = open(ll, encoding="utf-8", errors="replace").read()
            if "FAILED at" in info["last_log"]:
                info["ok"] = False
                code = re.search(r"Error code (W11M-E\d+)", info["last_log"])
                info["issues"].append(f"Last WinPE install failed{' with ' + code[1] if code else ''} (see autowipe-last.log below"
                                      + (", or paste autowipe-error.txt from the stick to an AI)." if code else ")."))
        except OSError:
            pass
    return info

def ask(q, default=""):
    try:
        a = input(f"  {q}" + (f" [{default}]" if default else "") + ": ").strip()
    except EOFError:
        a = ""
    return a or default


def yes(q, default):
    a = ask(q + (" (Y/n)" if default else " (y/N)")).lower()
    return default if not a else a.startswith("y")


def pick(title, options, default=0):
    """options: list of display strings. Returns an index."""
    print(f"\n  {title}")
    for i, o in enumerate(options):
        print(f"   {i + 1:>2}) {o}")
    while True:
        a = ask("Number", str(default + 1))
        if a.isdigit() and 1 <= int(a) <= len(options):
            return int(a) - 1
        print("  Pick one of the numbers above.")


# ---------------------------------------------------------------- what this PC has
def disks():
    """Internal drives (never USB), with whether the running Linux is on it."""
    out = json.loads(subprocess.run(["lsblk", "-J", "-b", "-o", "NAME,PATH,TYPE,MODEL,SIZE,TRAN,RM,HOTPLUG,MOUNTPOINTS"],
                                    capture_output=True, text=True).stdout or "{}")
    res = []
    for d in out.get("blockdevices", []):
        if d.get("type") != "disk" or d.get("tran") == "usb" or d.get("rm") or d.get("hotplug"):
            continue
        if re.match(r"^(zram|loop|sr|ram)", d.get("name", "")):
            continue
        model = re.sub(r"\s+", " ", (d.get("model") or "").strip())
        if not model:
            continue
        mounts = []
        def walk(n):
            mounts.extend([m for m in (n.get("mountpoints") or []) if m])
            for c in n.get("children") or []:
                walk(c)
        walk(d)
        tran = (d.get("tran") or "").lower()
        bus = {"nvme": "NVMe", "sata": "SATA", "ata": "SATA", "sas": "SAS", "scsi": "SCSI", "mmc": "SD"}.get(tran, tran.upper() or "SATA")
        if d["name"].startswith("nvme"):
            bus = "NVMe"
        res.append({"model": model, "bus": bus, "size": int(d["size"]), "path": d["path"],
                    "linux": any(m in ("/", "/boot", "/efi", "/boot/efi", "/home") or m == "[SWAP]" for m in mounts)})
    return res


def monitors():
    """Monitor names from EDID, the same names Windows shows."""
    names = []
    for e in sorted(glob.glob("/sys/class/drm/card*-*/edid")):
        try:
            b = open(e, "rb").read()
            st = open(os.path.join(os.path.dirname(e), "status")).read().strip()
        except OSError:
            continue
        if len(b) < 128 or st != "connected":
            continue
        for off in (54, 72, 90, 108):
            if b[off:off + 3] == b"\0\0\0" and b[off + 3] == 0xFC:
                n = b[off + 5:off + 18].split(b"\n")[0].decode("ascii", "ignore").strip()
                if n and n not in names:
                    names.append(n)
    return names


def linux_tz():
    try:
        z = subprocess.run(["timedatectl", "show", "-p", "Timezone", "--value"], capture_output=True, text=True).stdout.strip()
        if z:
            return z
    except OSError:
        pass
    try:
        return os.path.realpath("/etc/localtime").split("zoneinfo/", 1)[1]
    except (IndexError, OSError):
        return "UTC"


def gb(size):
    return int(round(size / 1073741824.0))


def human(size):
    return f"{size / 1e12:.1f} TB" if size >= 1e12 else f"{size / 1e9:.0f} GB"


# ---------------------------------------------------------------- the "Your PC" questions
def profile(kit):
    path = os.path.join(kit, "profile.json")
    p = {}
    if os.path.exists(path):
        try:
            p = json.load(open(path, encoding="utf-8-sig"))
        except ValueError:
            p = {}
    print("\n  Your PC: what the new Windows is set up with. Enter keeps the value in [brackets].\n")
    while True:
        u = ask("Account name", p.get("user") or os.environ.get("SUDO_USER") or os.environ.get("USER", "")).strip()
        why = ("is empty" if not u else "is longer than 20 characters" if len(u) > 20 else
               "can't use " + " ".join(sorted(BAD_USER)) if set(u) & BAD_USER else
               "is a name Windows keeps for itself" if u.lower() in RESERVED or u.endswith(".") else "")
        if not why:
            break
        print(f"  That account name {why}.")
    host = re.sub(r"[^A-Z0-9-]", "", (p.get("pc") or os.uname().nodename.split(".")[0]).upper())[:15] or "WIN11-PC"
    while True:
        pc = ask("Computer name", host).upper()
        if re.fullmatch(r"[A-Z0-9-]{1,15}", pc) and not pc.isdigit():
            break
        print("  Up to 15 letters, numbers or dashes, and not only numbers.")

    locs = {n.lower(): (n, e) for n, e in DATA["locales"]}
    lang = os.environ.get("LANG", "en_GB.UTF-8").split(".")[0].replace("_", "-")
    cur = p.get("locale") or (lang if lang.lower() in locs else "en-GB")
    while True:
        a = ask("Region (like en-GB, de-DE, or a word to search)", cur)
        if a.lower() in locs:
            loc = locs[a.lower()][0]
            break
        allh = [(n, e) for n, e in DATA["locales"] if a.lower() in e.lower()]
        hits = allh[:20]
        if len(allh) > 20:
            print(f"  {len(allh)} match that; showing the first 20. Type more of the name (like English (United) to narrow it.")
        if not hits:
            print("  Nothing matches that. Try a language or country name.")
            continue
        loc = hits[pick("Which one?", [f"{e}  ({n})" for n, e in hits])][0]
        break
    geo = DATA["geo"].get(loc.split("-")[-1].upper())

    iana = linux_tz()
    wtz = p.get("tz") or DATA["tz"].get(iana) or "UTC"
    wins = sorted(set(DATA["tz"].values()))
    while True:
        a = ask(f"Time zone (Windows name; this PC is on {iana})", wtz)
        if a in wins:
            tz = a
            break
        if a in DATA["tz"]:
            tz = DATA["tz"][a]
            break
        hits = [w for w in wins if a.lower() in w.lower()][:20]
        if hits:
            tz = hits[pick("Which one?", hits)]
            break
        print("  Nothing matches that. Try a city like Europe/Berlin, or part of a name like Pacific.")

    ds = disks()
    opts = [
        "Let me choose in Windows Setup (nothing is erased by itself)",
        "Auto-pick on target PC (scans drives, favours NVMe)",
    ] + [
        f"{d['model']}  ·  {human(d['size'])}  ·  {d['bus']}  ·  {d['path']}" + ("  ·  THIS LINUX IS ON IT" if d["linux"] else "")
        for d in ds]
    curd = p.get("disk") or {}
    if curd.get("auto") == "nvme":
        di = 1
    else:
        di = next((i + 2 for i, d in enumerate(ds) if d["model"] == curd.get("model") and gb(d["size"]) == int(curd.get("sizeGB") or 0)), 0)
    k = pick("Install onto (this drive is erased by itself when the stick starts, after a countdown you can stop)", opts, di)
    disk = None
    if k == 1:
        disk = {"auto": "nvme"}
    elif k >= 2:
        d = ds[k - 2]
        same = [x for x in ds if x["model"] == d["model"] and x["bus"] == d["bus"]]
        if len(same) > 1:
            print("  Two drives here have that exact model, so the installer couldn't tell them apart. You'll pick it in Windows Setup instead.")
        else:
            if d["linux"]:
                print("\n  \033[1;33mThis is the drive the Linux you're using now is on. Installing Windows there erases this Linux.\033[0m")
                if ask("Type ERASE LINUX to really use it") != "ERASE LINUX":
                    print("  Okay: you'll pick the drive in Windows Setup instead.")
                    d = None
            if d:
                disk = {"model": d["model"], "bus": d["bus"], "sizeGB": gb(d["size"])}

    mons = monitors()
    main = ""
    if len(mons) > 1:
        mo = ["Keep Windows' own arrangement"] + mons
        mi = mo.index(p["mainScreen"]) if p.get("mainScreen") in mo else 0
        j = pick("Main screen", mo, mi)
        main = mons[j - 1] if j else ""

    bar_opts = [f"{title}  ({key})  —  {desc}" for key, title, desc in BAR_LAYOUTS]
    cur_bar = p.get("barLayout") or "native-top"
    bi = next((i for i, (k, _, _) in enumerate(BAR_LAYOUTS) if k == cur_bar), 0)
    bar_layout = BAR_LAYOUTS[pick("Status bar layout", bar_opts, bi)][0]
    srgb = yes("Sync RGB lighting with desktop theme (SignalRGB)?", bool(p.get("signalRgbSync", False)))
    dictation = yes("Enable offline voice dictation on AltGr (Handy)?", bool(p.get("dictation", False)))

    ex = p.get("extras") or []
    print("\n  Optional built-in apps (client mods break Discord's and Spotify's terms)")
    extras = [k for k, name, sub in EXTRAS if yes(f"{name} ({sub})?", k in ex)]

    out = dict(p)
    out.update({"user": u, "pc": pc, "locale": loc, "tz": tz, "mainScreen": main, "barLayout": bar_layout,
                "signalRgbSync": srgb, "dictation": dictation, "extras": extras})
    if geo:
        out["geo"] = geo
    out.pop("disk", None)
    if disk:
        out["disk"] = disk
    json.dump(out, open(path, "w", encoding="utf-8"), indent=2)
    disk_desc = ("auto-picks internal drive on target PC (favours NVMe)" if (disk and disk.get("auto") == "nvme")
                 else f"installs onto {disk['model']} ({disk['sizeGB']} GB)" if disk
                 else "you pick the drive in Windows Setup")
    print(f"\n  Saved: {u} on {pc}, {loc}, {tz}, {disk_desc}")


# ---------------------------------------------------------------- Windows download
PINNED = ("26300.9457.260913-1737.26h2_ge_release_svc_refresh_CLIENTCONSUMER_RET_x64FRE_en-gb.esd",
          "http://dl.delivery.mp.microsoft.com/filestreamingservice/files/2a0e5ba9-88b3-4255-b89c-6aab9dfdc7d0/26300.9457.260913-1737.26h2_ge_release_svc_refresh_CLIENTCONSUMER_RET_x64FRE_en-gb.esd",
          "sha256", "6c5d2f9a2916b3c580bf0f7b510535abfa3f192bdf638910661e343c3c9dd226", 6237917797)
CATALOGS = ["https://go.microsoft.com/fwlink/?LinkId=2156292",
            "https://download.microsoft.com/download/8e0c23e7-ddc2-45c4-b7e1-85a808b408ee/Products-Win11-24H2-6B.cab"]


def wanted_lang(kit):
    try:
        l = (json.load(open(os.path.join(kit, "profile.json"), encoding="utf-8-sig")).get("locale") or "").lower()
    except (OSError, ValueError):
        l = ""
    l = l or os.environ.get("LANG", "en_GB").split(".")[0].replace("_", "-").lower()
    return "en-gb" if l.startswith("en-") and l != "en-us" else l


def get_file(name, url, alg, want, size, kit):
    # Microsoft lists these as http:// and the update servers refuse HTTPS; the file is only kept if its
    # checksum matches the one from Microsoft's catalog (fetched over HTTPS) or built into this script.
    from urllib.parse import urlparse
    if not want:
        return "no checksum to check the download against"
    if not (urlparse(url).hostname or "").endswith(".microsoft.com"):
        return "the link pointed outside Microsoft"
    dest = os.path.join(kit, name)
    part = os.path.join(kit, ".work", name + ".download")
    os.makedirs(os.path.dirname(part), exist_ok=True)
    print(f"\n  Downloading {name} ({size / 1e9:.1f} GB) straight from Microsoft")
    for attempt in range(3):
        r = subprocess.run(["curl", "-fL", "-C", "-", "--retry", "5", "--retry-delay", "3", "--progress-bar", "-o", part, url])
        if r.returncode == 0:
            break
        if r.returncode == 33:   # range not supported: start again
            os.remove(part)
    else:
        return "the download kept stopping"
    print("  Checking the download against Microsoft's checksum")
    h = hashlib.new(alg)
    with open(part, "rb") as f:
        for b in iter(lambda: f.read(8 << 20), b""):
            h.update(b)
    if h.hexdigest().lower() != want.lower():
        os.remove(part)
        return "the download didn't match Microsoft's checksum"
    os.replace(part, dest)
    print(f"  Saved {dest}")
    return "ok"


def download(kit):
    lang = wanted_lang(kit)
    r = "not English (UK)"
    if lang == "en-gb":
        r = get_file(*PINNED, kit)
        if r == "ok":
            return 0
    print(f"  Newest release: {r}. Asking Microsoft's catalog.")
    work = os.path.join(kit, ".work")
    os.makedirs(work, exist_ok=True)
    cab = os.path.join(work, "products.cab")
    got = False
    for u in CATALOGS:
        try:
            with urllib.request.urlopen(u, timeout=60) as resp:
                if not (resp.url.split("/")[2].endswith(".microsoft.com")):
                    continue
                open(cab, "wb").write(resp.read())
                got = True
                break
        except OSError as e:
            print(f"  Catalog {u}: {e}")
    if not got:
        print("  Couldn't get Microsoft's catalog.")
        return 1
    extracted = False
    for cmd in (["bsdtar", "-xf", cab, "-C", work, "products.xml"],
                ["cabextract", "-q", "-F", "products.xml", "-d", work, cab],
                ["7z", "e", "-y", f"-o{work}", cab, "products.xml"]):
        if shutil.which(cmd[0]) and subprocess.run(cmd, capture_output=True).returncode == 0 and os.path.isfile(os.path.join(work, "products.xml")):
            extracted = True
            break
    if not extracted:
        print("  Couldn't unpack Microsoft's catalog (install libarchive/bsdtar, cabextract, or 7zip).")
        return 1
    files = [{c.tag: (c.text or "") for c in f} for f in ET.parse(os.path.join(work, "products.xml")).getroot().iter("File")]
    files = [f for f in files if f.get("Architecture") == "x64" and f.get("Edition") == "Professional" and "CLIENTCONSUMER" in f.get("FileName", "")]
    langs = [lang] + sorted({f["LanguageCode"] for f in files if f["LanguageCode"].startswith(lang.split("-")[0] + "-")}) + ["en-gb", "en-us"]
    pickf = next((f for l in langs for f in files if f["LanguageCode"] == l), None)
    if not pickf:
        print("  No 64-bit Pro download in Microsoft's catalog.")
        return 1
    alg, want = ("sha256", pickf["Sha256"]) if pickf.get("Sha256") else ("sha1", pickf.get("Sha1", ""))
    r = get_file(pickf["FileName"], pickf["FilePath"], alg, want, float(pickf.get("Size") or 0), kit)
    if r != "ok":
        print(f"  Microsoft's update servers didn't work: {r}.")
        print("  Instead: download the Windows 11 ISO from https://www.microsoft.com/software-download/windows11 into this folder.")
        return 1
    return 0


# ---------------------------------------------------------------- Wi-Fi
def wifi(outdir):
    nets = {}
    for f in glob.glob("/var/lib/iwd/*.psk"):
        ssid = os.path.basename(f)[:-4]
        if ssid.startswith("="):
            try:
                ssid = bytes.fromhex(ssid[1:]).decode("utf-8")
            except ValueError:
                continue
        pw = None
        for line in open(f, encoding="utf-8", errors="ignore"):
            if line.startswith("Passphrase="):
                pw = line.split("=", 1)[1].rstrip("\n")
        if pw:
            nets[ssid] = pw
    if shutil.which("nmcli"):
        r = subprocess.run(["nmcli", "-t", "-f", "NAME,TYPE", "connection", "show"], capture_output=True, text=True)
        for line in r.stdout.splitlines():
            name, _, typ = line.rpartition(":")
            if typ != "802-11-wireless":
                continue
            name = name.replace("\\:", ":")
            g = subprocess.run(["nmcli", "-s", "-g", "802-11-wireless.ssid,802-11-wireless-security.key-mgmt,802-11-wireless-security.psk",
                                "connection", "show", name], capture_output=True, text=True).stdout.splitlines()
            if len(g) >= 3 and g[1] in ("wpa-psk", "sae") and g[2]:
                nets[g[0]] = g[2]
    # the network this PC is on now comes first (Windows joins the first one it can see anyway)
    os.makedirs(outdir, exist_ok=True)
    for i, (ssid, pw) in enumerate(nets.items()):
        x = f"""<?xml version="1.0"?>
<WLANProfile xmlns="http://www.microsoft.com/networking/WLAN/profile/v1">
  <name>{escape(ssid)}</name>
  <SSIDConfig><SSID><name>{escape(ssid)}</name></SSID></SSIDConfig>
  <connectionType>ESS</connectionType>
  <connectionMode>auto</connectionMode>
  <MSM><security>
    <authEncryption><authentication>WPA2PSK</authentication><encryption>AES</encryption><useOneX>false</useOneX></authEncryption>
    <sharedKey><keyType>passPhrase</keyType><protected>false</protected><keyMaterial>{escape(pw)}</keyMaterial></sharedKey>
  </security></MSM>
</WLANProfile>
"""
        open(os.path.join(outdir, f"wifi{i + 1}.xml"), "w", encoding="utf-8").write(x)
    print(f"  Wi-Fi: {len(nets)} saved network(s) carried over" if nets else "  Wi-Fi: none saved on this PC (wired is fine)")


# ---------------------------------------------------------------- answer file and target
def load(p):
    try:
        return json.load(open(p, encoding="utf-8-sig"))
    except (OSError, ValueError):
        return {}


def answer(prof, src, dst):
    p = load(prof)
    q = {k: v for k, v in p.items() if k != "disk"}
    loc = p.get("locale") or "en-US"
    x = open(src, encoding="utf-8").read()
    for k, v in {"USER": p.get("user") or "User", "PC": p.get("pc") or "WIN11-PC", "LOCALE": loc,
                 "UILANG": os.environ.get("W11C_UILANG") or loc, "TZ": p.get("tz") or "UTC", "PROFILE": json.dumps(q)}.items():
        x = x.replace("__W11C_%s__" % k, escape(str(v)))
    leftover = re.findall(r"__W11C_[A-Z0-9_]+__", x)
    if leftover:
        raise ValueError(f"Unresolved placeholder(s) in answer file: {', '.join(sorted(set(leftover)))}")
    ET.fromstring(x)
    open(dst, "w", encoding="utf-8").write(x)


def target(prof, stick):
    t = os.path.join(stick, "target.txt")
    if os.path.exists(t):
        os.remove(t)
    d = load(prof).get("disk") or {}
    if d.get("auto") == "nvme":
        open(t, "w", encoding="ascii", newline="\r\n").write("MODE=AUTO_NVME\n")
        print("  Install onto: Auto-pick on target PC (scans internal drives, favours NVMe; 10s countdown to stop)")
        return
    if not d.get("model") or not d.get("sizeGB"):
        print("  Install onto: you pick the drive in Windows Setup")
        return
    model = re.sub(r"\s+", " ", re.sub(r"[^A-Za-z0-9 ._-]", " ", str(d["model"]))).strip()
    bus = re.sub(r"[^A-Za-z0-9]", "", str(d.get("bus") or ""))
    open(t, "w", encoding="ascii", newline="\r\n").write(f"MODEL={model}\nBUS={bus}\nSIZEGB={int(d['sizeGB'])}\n")
    print(f"  Install onto: {model}, {bus}, {int(d['sizeGB'])} GB (erased by itself when the stick starts, after a countdown you can stop)")


# ---------------------------------------------------------------- the other PC's check, made on a PC running Linux
def pc_check(out):
    import importlib.util
    spec = importlib.util.spec_from_file_location("fd", os.path.join(HERE, "fetch-drivers.py"))
    fd = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(fd)
    efi = "/sys/firmware/efi/efivars/"
    def var(name):
        try:
            return open(efi + name, "rb").read()
        except OSError:
            return None
    sb = var("SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c")
    db = var("db-d719b2cb-3d3a-4596-a3bc-dad00e67656f")
    dbx = var("dbx-d719b2cb-3d3a-4596-a3bc-dad00e67656f")
    ds = disks()
    warn = []
    if not os.path.isdir("/sys/firmware/efi"):
        warn.append("This PC started in legacy BIOS mode. Switch the firmware to UEFI (turn off CSM) before booting the stick.")
    hw = fd.detect()
    if not any(v.startswith("network") for v in hw.values()):
        warn.append("No network adapter was found. The new Windows will start offline: plug in Ethernet.")
    r = {"version": 2, "source": "linux", "checked": time.strftime("%Y-%m-%dT%H:%M:%S"), "pc": os.uname().nodename.split(".")[0].upper()[:15],
         "firmware": "UEFI" if os.path.isdir("/sys/firmware/efi") else "Legacy",
         "secureBoot": (sb[-1] == 1) if sb else None,
         "db2023": (b"Windows UEFI CA 2023" in db) if db else None,
         "dbx2011Revoked": (b"Windows Production PCA 2011" in dbx) if dbx else None,
         "disks": [{"model": d["model"], "bus": d["bus"], "sizeGB": gb(d["size"]), "windows": False, "linux": d["linux"]} for d in ds],
         "hwids": hw, "peripherals": usb_peripherals(), "motherboard": motherboard_name(),
         "monitors": monitors(), "warnings": warn}
    if db is None and os.path.isdir("/sys/firmware/efi") and os.geteuid() != 0:
        warn.append("Run it with sudo to read the Secure Boot certificates too.")
    out = out or os.path.join(os.path.dirname(os.path.dirname(HERE)), "pc-check.json")
    json.dump(r, open(out, "w", encoding="utf-8"), indent=2)
    print(f"  Saved {out}: {len(ds)} drive(s), {len(hw)} device(s) that may need drivers")
    for w in warn:
        print("  ! " + w)


if __name__ == "__main__":
    a = sys.argv[1:]
    if not a:
        sys.exit(__doc__)
    c = a[0]
    if c == "profile":
        profile(a[1])
    elif c == "download":
        sys.exit(download(a[1]))
    elif c == "show":
        p = load(a[1]); d = p.get("disk") or {}
        print("\n  Your PC: %s on %s, %s, %s" % (p.get("user"), p.get("pc"), p.get("locale"), p.get("tz")))
        print("  Install onto: " + (
            "Auto-pick on target PC (favours NVMe), erased by itself after a countdown" if d.get("auto") == "nvme"
            else "%s (%s GB), erased by itself after a countdown" % (d["model"], d["sizeGB"]) if d.get("model")
            else "you pick the drive in Windows Setup"))
        print("  Custom installs: " + (", ".join(p.get("extras") or []) or "none"))
    elif c == "wifi":
        wifi(a[1])
    elif c == "answer":
        answer(a[1], a[2], a[3])
    elif c == "target":
        target(a[1], a[2])
    elif c == "pc-check":
        pc_check(a[1] if len(a) > 1 else "")
    else:
        sys.exit(__doc__)
