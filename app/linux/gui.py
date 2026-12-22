#!/usr/bin/env python3
"""Win11 Custom for Linux: the same window as Win11 Custom.exe, for building the USB stick from Linux.

Start it with ./win11-custom in the main folder (or "Win11 Custom" in your app launcher after that).
It runs the same tools as the terminal version underneath: w11c.py for Your PC and the Windows download,
make-usb.sh for the build, w11c-root.sh for formatting a stick and restarting into it.
"""
import importlib.util, json, os, re, shutil, signal, sqlite3, subprocess, sys, threading, time, urllib.request, zipfile

import gi
gi.require_version("Gtk", "4.0")
gi.require_version("Gdk", "4.0")
from gi.repository import Gdk, Gio, GLib, Gtk, Pango  # noqa: E402

SELF = os.path.dirname(os.path.abspath(__file__))      # <folder>/app/linux
APPDIR = os.path.dirname(SELF)                          # <folder>/app
HERE = os.path.dirname(APPDIR)                          # <folder>: ISO, Apps, profile.json, log
WORK = os.path.join(HERE, ".work")
APPS = os.path.join(HERE, "Apps")
WINGET_TXT = os.path.join(APPS, "winget.txt")
PROFILE = os.path.join(HERE, "profile.json")
LOG = os.path.join(HERE, "make-usb.log")
CACHE = os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"), "win11-custom")
APP_ID = "dev.win11magic.App"
try:
    with open(os.path.join(HERE, ".version"), encoding="utf-8") as _f:
        VERSION = _f.read().strip()
except OSError:
    VERSION = ""
APP_NAME = "Win11 Magic Install"
INSTALLER_EXT = (".exe", ".msi", ".msix", ".msixbundle", ".appx", ".appxbundle")

_spec = importlib.util.spec_from_file_location("w11c", os.path.join(SELF, "w11c.py"))
w11c = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(w11c)

CSS = """
window, .page { background: #2e3440; color: #eceff4; }
.title { font-weight: 800; font-size: 17pt; color: #eceff4; }
.title-acc { font-weight: 800; font-size: 17pt; color: #88c0d0; }
.subtitle { color: #81a1c1; margin-left: 18px; }
.logo { background: #88c0d0; border-radius: 6px; min-width: 22px; min-height: 22px; }
.logo-in { background: #2e3440; border-radius: 3px; min-width: 10px; min-height: 10px; margin: 6px; }
.panel { background: #353c4a; border: 1px solid #3f4758; border-radius: 10px; padding: 16px 20px; }
.panel-title { color: #81a1c1; font-weight: 700; font-size: 9pt; letter-spacing: 1px; }
.row-key { color: #81a1c1; }
.row-val { color: #eceff4; }
.row-dim { color: #616e88; }
.dot-ok { color: #a3be8c; }
.dot-off { color: #616e88; }
.dot-warn { color: #ebcb8b; }
.rowlink { background: none; border: none; box-shadow: none; color: #88c0d0; padding: 0 4px; min-height: 0; }
.rowlink:hover { color: #8fbcbb; text-decoration: underline; }
.tile { background: #3b4252; border: none; border-radius: 8px; padding: 10px 14px; box-shadow: none; }
.tile:hover { background: #434c5e; }
.tile:disabled { background: #353c4a; }
.tile:disabled .tile-title, .tile:disabled .tile-sub { color: #616e88; }
.tile-title { color: #eceff4; font-size: 11pt; }
.tile-sub { color: #88c0d0; font-size: 9pt; }
.primary { background: #88c0d0; border-radius: 8px; padding: 12px 14px; border: none; box-shadow: none; }
.primary:hover { background: #8fbcbb; }
.primary .tile-title { color: #2e3440; font-weight: 800; font-size: 12.5pt; }
.primary .tile-sub { color: #3b4252; }
.primary:disabled { background: #4c566a; }
.small { background: #3b4252; border: none; border-radius: 8px; padding: 8px 14px; color: #eceff4; box-shadow: none; }
.small:hover { background: #434c5e; }
.btn-acc { background: #88c0d0; color: #2e3440; font-weight: 800; border-radius: 8px; padding: 8px 26px; border: none; box-shadow: none; }
.btn-acc:hover { background: #8fbcbb; }
.btn-acc:disabled { background: #4c566a; color: #2e3440; }
.btn-danger { background: #bf616a; color: #eceff4; font-weight: 800; border-radius: 8px; padding: 8px 26px; border: none; box-shadow: none; }
.btn-danger:disabled { background: #4c566a; color: #2e3440; }
.btn-plain { background: #3b4252; color: #eceff4; border-radius: 8px; padding: 8px 26px; border: none; box-shadow: none; }
.btn-plain:hover { background: #434c5e; }
.btn-add { background: #434c5e; color: #88c0d0; font-weight: 700; border-radius: 6px; padding: 2px 18px; border: none; box-shadow: none; }
.btn-add:disabled { background: transparent; color: #616e88; }
.btn-remove { background: #434c5e; color: #d08770; font-weight: 700; border-radius: 6px; padding: 2px 18px; border: none; box-shadow: none; }
.sheet-title { font-weight: 800; font-size: 17pt; color: #eceff4; }
.sheet-sub { color: #81a1c1; }
.field-label { color: #81a1c1; }
.section { font-weight: 800; font-size: 11.5pt; color: #eceff4; }
.warn { color: #ebcb8b; }
.bad { color: #bf616a; }
.good { color: #a3be8c; }
.muted { color: #81a1c1; }
.dim { color: #616e88; }
entry, dropdown > button, .search { background: #3b4252; color: #eceff4; border: 1px solid #434c5e; border-radius: 6px; min-height: 34px; box-shadow: none; }
entry:focus-within { border-color: #88c0d0; }
dropdown popover contents, popover contents { background: #3b4252; color: #eceff4; }
.listbox { background: #353c4a; border-radius: 8px; }
.listbox row { padding: 6px 14px; background: transparent; }
.listbox row:hover { background: #3b4252; }
.item-title { color: #eceff4; }
.item-sub { color: #616e88; font-size: 9pt; }
.check-tile { background: #3b4252; border: 1px solid #88c0d0; border-radius: 8px; padding: 10px 14px; }
.check-tile check { background: #4c566a; border: none; }
.check-tile check:checked { background: #88c0d0; color: #2e3440; }
.mono { font-family: monospace; }
.headbar { background: #3b4252; padding: 10px 22px; }
.head-right { color: #81a1c1; }
progressbar trough { background: #434c5e; min-height: 6px; border-radius: 3px; }
progressbar progress { background: #88c0d0; min-height: 6px; border-radius: 3px; }
progressbar.done progress { background: #a3be8c; }
progressbar.failed progress { background: #bf616a; }
.step-done { color: #616e88; }
.step-now { color: #eceff4; font-weight: 800; }
.step-next { color: #4c566a; }
.step-detail { color: #81a1c1; }
switch { background: #4c566a; }
.hero { font-weight: 800; font-size: 22pt; color: #eceff4; }
.num { background: #88c0d0; color: #2e3440; font-weight: 800; border-radius: 13px; min-width: 26px; min-height: 26px; }
.seg { min-height: 4px; border-radius: 2px; background: #434c5e; }
.seg-done { background: #5e81ac; }
.seg-now { background: #88c0d0; }
.seg-label { color: #616e88; font-size: 9pt; }
.seg-label-now { color: #eceff4; font-weight: 700; }
.choice { background: #3b4252; border: 1px solid #434c5e; border-radius: 10px; padding: 14px 16px; }
.choice:hover { background: #434c5e; }
.choice:checked { border-color: #88c0d0; background: #3b4252; }
.choice:disabled { opacity: 0.5; }
.choice radio, .choice check { background: #4c566a; border: none; }
.choice radio:checked, .choice check:checked { background: #88c0d0; color: #2e3440; }
switch:checked { background: #88c0d0; }
.pill { background: #3b4252; color: #d8dee9; border: 1px solid #434c5e; border-radius: 16px; padding: 4px 12px; font-size: 9.5pt; min-height: 26px; box-shadow: none; }
.pill:hover { background: #434c5e; color: #eceff4; }
.pill-on { background: #88c0d0; color: #2e3440; border: 1px solid #88c0d0; font-weight: 800; }
.pill-on:hover { background: #8fbcbb; color: #2e3440; }
.preset { background: #353c4a; color: #eceff4; border: 1px solid #4c566a; border-radius: 8px; padding: 5px 11px; font-size: 9pt; font-weight: 700; min-height: 28px; box-shadow: none; }
.preset:hover { background: #434c5e; border-color: #88c0d0; }
.preset-on { background: #34433d; color: #a3be8c; border: 1px solid #a3be8c; }
.preset-on:hover { background: #3c4f47; }
.wcard { background: #3b4252; border: 1px solid #434c5e; border-radius: 10px; padding: 10px 12px; box-shadow: none; }
.wcard:hover { background: #434c5e; border-color: #5e81ac; }
.wcard-on { background: #323d4c; border: 2px solid #88c0d0; padding: 9px 11px; }
.wcard-on:hover { background: #3a4759; border-color: #8fbcbb; }
.wcard-name { color: #eceff4; font-weight: 800; font-size: 10.5pt; }
.wcard-desc { color: #d8dee9; font-size: 9pt; }
.wcard-id { color: #81a1c1; font-family: monospace; font-size: 8.5pt; }
.wcard-cat { background: #2e3440; color: #88c0d0; border-radius: 5px; padding: 1px 6px; font-size: 8pt; font-weight: 700; }
.wcard-check { background: #88c0d0; color: #2e3440; border-radius: 9px; padding: 1px 7px; font-size: 8pt; font-weight: 800; }
.wcard-builtin { background: #292e39; border: 1px solid #3b4252; opacity: 0.58; }
.wcard-builtin:hover { background: #292e39; border-color: #3b4252; }
.wcard-builtin .wcard-name { color: #8c96a8; }
.wcard-builtin .wcard-desc { color: #616e88; }
.wcard-builtin .wcard-id { color: #546075; }
.wcard-lock { background: #3b4252; color: #a3be8c; border-radius: 9px; padding: 1px 7px; font-size: 8pt; font-weight: 700; }
.cart-bar { background: #353c4a; border: 1px solid #4c566a; border-radius: 10px; padding: 10px 14px; }
.codebox { background: #242933; color: #eceff4; font-family: monospace; font-size: 9.5pt; padding: 10px; border-radius: 8px; }
"""


# ---------------------------------------------------------------- small helpers
def human(b):
    return f"{b / 1073741824:.1f} GB" if b >= 1073741824 else f"{b / 1048576:.0f} MB"


def lbl(text="", cls=None, xalign=0.0, wrap=False, ellipsize=False, markup=False, sel=False):
    w = Gtk.Label(xalign=xalign)
    (w.set_markup if markup else w.set_text)(text)
    if wrap:
        w.set_wrap(True)
        w.set_wrap_mode(Pango.WrapMode.WORD_CHAR)
    if ellipsize:
        w.set_ellipsize(Pango.EllipsizeMode.END)
    if sel:
        w.set_selectable(True)
    for c in (cls or "").split():
        w.add_css_class(c)
    return w


def btn(text, cls, cb, sub=None, sens=True):
    b = Gtk.Button()
    if sub is None:
        b.set_label(text)
    else:
        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=1)
        box.append(lbl(text, "tile-title"))
        box.append(lbl(sub, "tile-sub", ellipsize=True))
        b.set_child(box)
        b._title, b._sub = box.get_first_child(), box.get_last_child()
    for c in cls.split():
        b.add_css_class(c)
    b.connect("clicked", lambda *_: cb())
    b.set_sensitive(sens)
    return b


def set_tile(b, title, sub, sens=True):
    b._title.set_text(title)
    b._sub.set_text(sub)
    b.set_sensitive(sens)


def vbox(sp=0, *kids, cls=None):
    b = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=sp)
    for k in kids:
        b.append(k)
    for c in (cls or "").split():
        b.add_css_class(c)
    return b


def hbox(sp=0, *kids, cls=None):
    b = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=sp)
    for k in kids:
        b.append(k)
    for c in (cls or "").split():
        b.add_css_class(c)
    return b


def spacer():
    s = Gtk.Box()
    s.set_hexpand(True)
    return s


def clear(box):
    while (c := box.get_first_child()) is not None:
        box.remove(c)


def open_path(p):
    try:
        subprocess.Popen(["xdg-open", p], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
    except OSError:
        pass


def load_profile():
    try:
        return json.load(open(PROFILE, encoding="utf-8-sig"))
    except (OSError, ValueError):
        return {}


def out(argv, timeout=15):
    """stdout of a system tool, or "" if it's missing or fails (swapon, findmnt... can live in /usr/sbin)."""
    exe = shutil.which(argv[0]) or shutil.which(argv[0], path="/usr/sbin:/sbin:/usr/bin:/bin")
    if not exe:
        return ""
    try:
        return subprocess.run([exe] + argv[1:], capture_output=True, text=True, timeout=timeout).stdout
    except (OSError, subprocess.TimeoutExpired):
        return ""


# ---------------------------------------------------------------- what's here: ISO, sticks, apps, last build
def find_isos():
    found = []
    def scan(d):
        try:
            for n in os.listdir(d):
                p = os.path.join(d, n)
                nl = n.lower()
                if os.path.isfile(p) and nl.endswith((".iso", ".esd")) and not nl.endswith("-custom.iso"):
                    found.append(p)
        except OSError:
            pass
    scan(HERE)
    if not found:
        # Auto-discover Windows 11 ISOs/ESDs in Downloads so users never re-download 6 GB unnecessarily
        dl = os.path.expanduser("~/Downloads")
        for sub in (dl, os.path.join(dl, "win11-custom"), os.path.join(dl, "win11-magic-install")):
            if not os.path.isdir(sub) or os.path.realpath(sub) == os.path.realpath(HERE):
                continue
            try:
                for n in os.listdir(sub):
                    p = os.path.join(sub, n)
                    nl = n.lower()
                    if not (os.path.isfile(p) and nl.endswith((".iso", ".esd")) and not nl.endswith("-custom.iso")):
                        continue
                    if os.path.getsize(p) < 3_000_000_000:
                        continue
                    if not (nl.endswith(".esd") or any(k in nl for k in ("win11", "win_11", "windows", "clientconsumer", "24h2", "25h2", "26h2"))):
                        continue
                    dst = os.path.join(HERE, n)
                    if os.path.lexists(dst) and not os.path.exists(dst):
                        try:
                            os.unlink(dst)
                        except OSError:
                            pass
                    if not os.path.exists(dst):
                        try:
                            os.symlink(p, dst)
                            found.append(dst)
                            continue
                        except OSError:
                            pass
                    found.append(p)
            except OSError:
                pass
    return sorted(found, key=lambda p: os.path.getmtime(p), reverse=True)


def system_disks():
    res = set()
    for mp in ("/", "/boot", "/boot/efi", "/efi", "/home"):
        src = out(["findmnt", "-no", "SOURCE", mp]).strip()
        src = re.sub(r"\[.*", "", src)
        if not src:
            continue
        r = out(["lsblk", "-lnspo", "NAME,TYPE", src])
        res |= {l.split()[0] for l in r.splitlines() if l.split()[1:] == ["disk"]}
    sw = out(["swapon", "--noheadings", "--show=NAME"]).split()
    for s in sw:
        r = out(["lsblk", "-lnspo", "NAME,TYPE", s])
        res |= {l.split()[0] for l in r.splitlines() if l.split()[1:] == ["disk"]}
    return res


def find_sticks():
    """USB sticks this PC can safely erase: the same rule as make-usb.sh, 8 GB or bigger."""
    try:
        tree = json.loads(out(["lsblk", "-J", "-b", "-p", "-o", "NAME,TYPE,TRAN,RM,HOTPLUG,SIZE,VENDOR,MODEL,LABEL,PARTUUID,FSTYPE,MOUNTPOINTS"]) or "{}")
    except ValueError:
        return []
    sysd = system_disks()
    res = []
    for d in tree.get("blockdevices", []):
        size = int(d.get("size") or 0)
        if d.get("type") != "disk" or size <= 0:
            continue
        if not (d.get("tran") == "usb" or d.get("rm") in (True, 1, "1") or d.get("hotplug") in (True, 1, "1")):
            continue
        if re.match(r"^/dev/(zram|loop|sr)", d["name"]) or d["name"] in sysd:
            continue
        name = " ".join(x for x in ((d.get("vendor") or "").strip(), (d.get("model") or "").strip()) if x) or "USB drive"
        parts = d.get("children") or []
        mounts = [m for p in parts for m in (p.get("mountpoints") or []) if m]
        res.append({"dev": d["name"], "size": size, "name": re.sub(r"\s+", " ", name),
                    "labels": [p.get("label") for p in parts if p.get("label")],
                    "partuuids": [(p.get("partuuid") or "").lower() for p in parts if p.get("partuuid")],
                    "mounts": mounts,
                    "built": any(p.get("label") == "WIN11CUSTOM" for p in parts)})
    return res


def find_built_mount():
    """Return mountpoint of a plugged-in WIN11CUSTOM USB stick, if mounted."""
    for s in find_sticks():
        if s["built"] and s.get("mounts"):
            return s["mounts"][0]
    u = os.environ.get("USER", "")
    for p in (f"/run/media/{u}/WIN11CUSTOM", f"/media/{u}/WIN11CUSTOM", "/mnt/WIN11CUSTOM"):
        if os.path.isdir(p):
            return p
    return None


def stick_label(s):
    return f"{s['name']}  ·  {human(s['size'])}  ({os.path.basename(s['dev'])})"


def my_apps():
    inst = []
    try:
        inst = sorted(f for f in os.listdir(APPS) if f.lower().endswith(INSTALLER_EXT))
    except OSError:
        pass
    return inst, winget_ids()


def winget_ids():
    try:
        lines = open(WINGET_TXT, encoding="utf-8-sig").read().splitlines()
    except OSError:
        return []
    return [l.split("#", 1)[0].strip() for l in lines if l.split("#", 1)[0].strip()]


def save_winget_ids(ids, names):
    os.makedirs(APPS, exist_ok=True)
    head = ["# Extra apps to install from winget at first sign-in: one winget ID per line.",
            "# Lines starting with # are ignored. The Your apps page in the app keeps this up to date."]
    body = [i + (f"    # {names[i]}" if names.get(i) else "") for i in ids]
    open(WINGET_TXT, "w", encoding="utf-8").write("\n".join(head + body) + "\n")


WINSTALL_CATALOG = os.path.join(APPDIR, "source", "winstall-catalog.json")
_WINSTALL_CACHE = None

# Core packages baked into firstlogon.ps1 (always installed by the USB kit)
KIT_BUILTIN_IDS = {
    "Google.Chrome",
    "Git.Git",
    "voidtools.Everything",
    "FilesCommunity.Files",
    "Microsoft.PowerShell",
    "Starship.Starship",
    "Devolutions.UniGetUI",
    "topgrade-rs.topgrade",
    "Giorgiotani.Peazip",
    "xanderfrangos.twinkletray",
    "sxyazi.yazi",
    "jqlang.jq",
    "sharkdp.fd",
    "BurntSushi.ripgrep.MSVC",
    "junegunn.fzf",
    "ajeetdsouza.zoxide",
    "oschwartz10612.Poppler",
    "Gyan.FFmpeg",
}

# Mapping from Auto-configured apps toggles (profile.json extras) -> winget IDs
EXTRA_TO_WINGET = {
    "obs": ("OBSProject.OBSStudio",),
    "discord": ("Discord.Discord",),
    "spotify": ("Spotify.Spotify",),
    "steam": ("Valve.Steam",),
    "hytale": ("HypixelStudios.Hytale",),
    "minecraft": ("PrismLauncher.PrismLauncher", "EclipseAdoptium.Temurin.25.JRE", "EclipseAdoptium.Temurin.21.JRE"),
    "yubikey": ("Yubico.Authenticator",),
    "protonvpn": ("Proton.ProtonVPN",),
}


def builtin_winget_map():
    """Return {lowercase_winget_id: badge_label} for apps already baked into the USB kit or Auto-configured apps."""
    m = {pid.lower(): "Built-in" for pid in KIT_BUILTIN_IDS}
    for a in load_winstall_catalog().get("apps", []):
        if a.get("builtin"):
            m[a["id"].lower()] = "Built-in"
    for ex in (load_profile().get("extras") or []):
        for pid in EXTRA_TO_WINGET.get(ex, ()):
            m.setdefault(pid.lower(), "In Auto apps")
    return m


def load_winstall_catalog():
    global _WINSTALL_CACHE
    if _WINSTALL_CACHE is not None:
        return _WINSTALL_CACHE
    try:
        with open(WINSTALL_CATALOG, encoding="utf-8-sig") as f:
            data = json.load(f)
        if isinstance(data, dict) and isinstance(data.get("apps"), list):
            _WINSTALL_CACHE = data
            return data
    except (OSError, ValueError):
        pass
    _WINSTALL_CACHE = {"categories": [], "presets": [], "apps": []}
    return _WINSTALL_CACHE


def parse_winstall_json(text):
    """Parse winstall.app exported JSON ({"apps":[{"_id":"..."}]} or string/object lists)."""
    data = json.loads(text)
    raw = data.get("apps") or data.get("packages") or [] if isinstance(data, dict) else (data if isinstance(data, list) else [])
    found, seen = [], set()
    for item in raw:
        if isinstance(item, str):
            pid, name = item.strip(), ""
        elif isinstance(item, dict):
            pid = str(item.get("_id") or item.get("id") or item.get("PackageIdentifier") or "").strip()
            name = str(item.get("name") or item.get("Name") or "").strip()
        else:
            continue
        if pid and re.fullmatch(r"[A-Za-z0-9][\w.+-]*\.[\w.+-]+", pid) and pid.lower() not in seen:
            seen.add(pid.lower())
            found.append((pid, name))
    return found


def export_winstall_json(ids, names):
    """Export queued apps in winstall.app-compatible JSON pack format."""
    pack = {
        "name": "Win11 Magic Install Pack",
        "apps": [{"_id": pid, "name": names.get(pid, pid)} for pid in ids],
    }
    return json.dumps(pack, indent=2) + "\n"


def build_winget_script(ids):
    """Generate a winstall.app-style winget bulk install command."""
    if not ids:
        return "# Select apps first to generate a winget bulk install command."
    flags = "--exact --silent --accept-package-agreements --accept-source-agreements"
    one_liner = " && ".join(f'winget install --id "{pid}" {flags}' for pid in ids)
    lines = [
        "# PowerShell / CMD bulk install (winstall style):",
        "",
        one_liner,
        "",
        "# Or line-by-line PowerShell script:",
    ] + [f'winget install --id "{pid}" {flags}' for pid in ids]
    return "\n".join(lines) + "\n"


def last_build():
    try:
        l = open(os.path.join(WORK, "last-build"), encoding="utf-8").read().splitlines()
        return {"when": int(l[0]), "iso": l[1], "isostat": l[2], "dev": l[3], "name": l[4], "size": int(l[5]), "partuuid": l[6]}
    except (OSError, ValueError, IndexError):
        return None


def iso_stat(p):
    st = os.stat(p)
    return f"{st.st_size} {int(st.st_mtime)}"


def watcher_on():
    return out(["systemctl", "--user", "is-enabled", "win11-usb-watch.path"]).strip() == "enabled"


PC_CHECK = os.path.join(HERE, "pc-check.json")


def load_check():
    """pc-check.json: made on the PC Windows goes on (Check This PC.cmd), so a stick built elsewhere fits it."""
    try:
        c = json.load(open(PC_CHECK, encoding="utf-8-sig"))
        return c if isinstance(c, dict) and isinstance(c.get("disks"), list) else None
    except (OSError, ValueError):
        return None


def boot2023(c):
    """Start the stick with the 2023-signed boot manager when the other PC trusts it (or has revoked the 2011 one)."""
    return bool(c and (c.get("db2023") or c.get("dbx2011Revoked")))


def check_summary(c):
    sb = "Secure Boot off" if c.get("secureBoot") is False else (
        "Secure Boot on, 2023 certificate trusted" if c.get("db2023") else "Secure Boot on, 2011 certificate")
    when = (c.get("checked") or "")[:10]
    return (f"{c.get('pc', 'The other PC')}, checked {when}: {len(c.get('disks') or [])} drive(s), "
            f"{len(c.get('hwids') or {})} device(s) get their drivers, {sb}")


def is_uefi():
    return os.path.isdir("/sys/firmware/efi")


def has_battery():
    try:
        return any(n.startswith("BAT") for n in os.listdir("/sys/class/power_supply"))
    except OSError:
        return False


# ---------------------------------------------------------------- winget search, from winget's own package index
class Winget:
    """winget isn't on Linux, so the search reads the same index winget downloads (source2.msix, a SQLite file)."""
    SOURCES = ["https://cdn.winget.microsoft.com/cache/source2.msix", "https://cdn.winget.microsoft.com/cache/source.msix"]

    def __init__(self):
        self.db = os.path.join(CACHE, "winget-index.db")
        self.lock = threading.Lock()

    def ready(self):
        return os.path.exists(self.db) and time.time() - os.path.getmtime(self.db) < 86400

    def fetch(self):
        with self.lock:
            if self.ready():
                return None
            os.makedirs(CACHE, exist_ok=True)
            err = "no index"
            for url in self.SOURCES:
                try:
                    tmp = os.path.join(CACHE, "source.msix")
                    req = urllib.request.Request(url, headers={"User-Agent": "win11-custom"})
                    with urllib.request.urlopen(req, timeout=60) as r, open(tmp, "wb") as f:
                        shutil.copyfileobj(r, f)
                    with zipfile.ZipFile(tmp) as z:
                        n = next(x for x in z.namelist() if x.lower().endswith("index.db"))
                        with z.open(n) as src, open(self.db + ".new", "wb") as dst:
                            shutil.copyfileobj(src, dst)
                    os.replace(self.db + ".new", self.db)
                    os.remove(tmp)
                    return None
                except (OSError, StopIteration, zipfile.BadZipFile) as e:
                    err = str(e)
            return err if not os.path.exists(self.db) else None    # an older index still works

    def search(self, q):
        err = self.fetch()
        if err:
            raise OSError(err)
        con = sqlite3.connect(f"file:{self.db}?mode=ro", uri=True)
        try:
            tabs = {r[0] for r in con.execute("select name from sqlite_master where type='table'")}
            like = f"%{q}%"
            if "packages" in tabs:
                cols = {r[1] for r in con.execute("pragma table_info(packages)")}
                ver = "latest_version" if "latest_version" in cols else ("version" if "version" in cols else "''")
                mon = "moniker" if "moniker" in cols else "''"
                rows = con.execute(f"select id, name, {ver}, {mon} from packages where id like ? or name like ? or {mon} like ? limit 400",
                                   (like, like, like)).fetchall()
            else:   # the older index layout
                rows = con.execute("""select i.id, n.name, max(v.version), coalesce(m.moniker, '') from manifest x
                    join ids i on i.rowid = x.id join names n on n.rowid = x.name join versions v on v.rowid = x.version
                    left join monikers m on m.rowid = x.moniker
                    where i.id like ? or n.name like ? or m.moniker like ? group by i.id limit 400""", (like, like, like)).fetchall()
        finally:
            con.close()
        ql = q.lower()

        def rank(r):
            i, n, _, m = (str(x or "").lower() for x in r)
            tier = 0 if ql in (i, n, m) else 1 if n.startswith(ql) or m.startswith(ql) or i.split(".")[-1].startswith(ql) else 2
            return (tier, i.count("."), len(i), len(n))    # Mozilla.Firefox before Mozilla.Firefox.af
        return [(r[0], r[1], r[2] or "") for r in sorted(rows, key=rank)[:30]]


# ---------------------------------------------------------------- running the tools, as you or as root
class Runner:
    """Runs a command, feeding every output line (split on \\r and \\n) to on_line, then on_end(returncode)."""

    def __init__(self, argv, on_line, on_end, stdin_text=None, env=None):
        self.p = subprocess.Popen(argv, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                  env=env, start_new_session=True)
        if stdin_text is not None:
            try:
                self.p.stdin.write(stdin_text.encode())
            except OSError:
                pass
        try:
            self.p.stdin.close()
        except OSError:
            pass
        self.on_line, self.on_end = on_line, on_end
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        buf = b""
        while True:
            chunk = self.p.stdout.read1(65536) if hasattr(self.p.stdout, "read1") else self.p.stdout.read(4096)
            if not chunk:
                break
            buf += chunk
            parts = re.split(rb"[\r\n]", buf)
            buf = parts.pop()
            for line in parts:
                t = re.sub(r"\x1b\[[0-9;]*[A-Za-z]", "", line.decode("utf-8", "replace")).rstrip()
                if t:
                    GLib.idle_add(self.on_line, t)
        if buf.strip():
            GLib.idle_add(self.on_line, buf.decode("utf-8", "replace").strip())
        rc = self.p.wait()
        GLib.idle_add(self.on_end, rc)

    def stop(self):
        try:
            os.killpg(self.p.pid, signal.SIGTERM)    # sudo passes it on to the script, which cleans up
        except (OSError, ProcessLookupError):
            try:
                self.p.terminate()
            except OSError:
                pass


def sudo_argv(args, env):
    """argv that runs args as root with env set; sudo reads the password from stdin."""
    pre = [] if os.geteuid() == 0 else ["sudo", "-S", "-p", "", "--"]
    return pre + ["env"] + [f"{k}={v}" for k, v in env.items()] + args


def sudo_needs_password():
    if os.geteuid() == 0:
        return False
    return subprocess.run(["sudo", "-n", "true"], capture_output=True).returncode != 0


def sudo_check(pw):
    r = subprocess.run(["sudo", "-S", "-k", "-p", "", "-v"], input=(pw + "\n").encode(), capture_output=True)
    return r.returncode == 0


# ---------------------------------------------------------------- the window
BUILD_STEPS = [(0.12, "Reading the ISO"), (0.45, "Keeping only Windows 11 Pro"), (0.55, "Splitting it into pieces under 4 GB"),
               (0.64, "Adding the answer file, your apps and the drivers"), (0.94, "Formatting and copying to the stick"),
               (1.0, "Checking every file on the stick")]
DOWNLOAD_STEPS = [(0.02, "Asking Microsoft for the newest Windows 11"), (0.97, "Downloading it"),
                  (1.0, "Checking it against Microsoft's checksum")]
FORMAT_STEPS = [(0.3, "Unmounting the stick"), (0.5, "Erasing it"), (1.0, "Making one partition, exFAT")]


class Win(Gtk.ApplicationWindow):
    def __init__(self, app):
        super().__init__(application=app, title=APP_NAME)
        self.set_default_size(820, 680)
        self.password = None
        self.stick = None          # the stick picked on the home page (dev path)
        self.sticks = []
        self.job = None
        self.after_profile = None  # what to do once Your PC is saved (Build asks for it first)
        self.winget = Winget()
        self.detail, self.p_title, self.p_state, self.dl_file, self.dl_size = "", "", "done", None, 0

        self.stack = Gtk.Stack(transition_type=Gtk.StackTransitionType.CROSSFADE, transition_duration=120)
        self.stack.add_css_class("page")
        self.set_child(self.stack)
        self.stack.add_named(self.home_page(), "home")
        self.stack.add_named(self.progress_page(), "progress")
        self.pc_box = self.sheet("pc")
        self.auto_apps_box = self.sheet("autoapps")
        self.apps_box = self.sheet("apps")
        self.ask_box = self.sheet("ask")
        self.usb_box = self.sheet("usbcheck")
        self.return_page = "home"   # where "Go back" on a question goes: the dashboard or the guided setup
        self.wz_step = 0
        self.stack.add_named(self.wizard_page(), "wizard")
        self.refresh()
        GLib.timeout_add_seconds(2, self.tick_home)
        GLib.timeout_add(500, self.tick_progress)

    # ------------------------------------------------ page scaffolding
    def sheet(self, name):
        """A page like the Windows app's dialogs: centred, 700 px wide, scrolls if the window is small."""
        inner = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=10)
        inner.set_size_request(680, -1)
        inner.set_halign(Gtk.Align.CENTER)
        inner.set_margin_top(26)
        inner.set_margin_bottom(26)
        inner.set_margin_start(26)
        inner.set_margin_end(26)
        sc = Gtk.ScrolledWindow(hscrollbar_policy=Gtk.PolicyType.NEVER)
        sc.set_child(inner)
        self.stack.add_named(sc, name)
        return inner

    def go(self, name):
        if getattr(self, "a_timer", None):
            GLib.source_remove(self.a_timer)
            self.a_timer = None
        self.stack.set_visible_child_name(name)
        if name == "home":
            self.return_page = "home"
            self.refresh()

    def header(self, right_text=""):
        logo = Gtk.Box()
        logo.add_css_class("logo")
        logo.set_valign(Gtk.Align.CENTER)
        inn = Gtk.Box()
        inn.add_css_class("logo-in")
        logo.append(inn)
        h = hbox(10, logo, lbl("Win11", "title"), lbl("Magic Install", "title-acc"))
        h.get_last_child().set_margin_start(-4)
        right = lbl(right_text, "subtitle")
        h.append(right)
        return h, right

    # ------------------------------------------------ home
    def home_page(self):
        outer = Gtk.ScrolledWindow(hscrollbar_policy=Gtk.PolicyType.NEVER)
        page = vbox(14)
        page.set_size_request(720, -1)
        page.set_halign(Gtk.Align.CENTER)
        for m in ("top", "bottom", "start", "end"):
            getattr(page, f"set_margin_{m}")(20)
        outer.set_child(page)
        h, _ = self.header("USB builder")
        page.append(h)

        # status panel
        panel = vbox(8, cls="panel")
        panel.append(lbl("STATUS", "panel-title"))
        grid = Gtk.Grid(column_spacing=14, row_spacing=10)
        panel.append(grid)
        self.rows = {}
        for i, (key, text) in enumerate([("iso", "Windows ISO"), ("usb", "USB stick"), ("autoapps", "Auto apps"),
                                         ("apps", "Winget store"), ("pc", "Built for"), ("last", "Last build"), ("watch", "Watcher")]):
            k = lbl(text, "row-key")
            k.set_size_request(100, -1)
            dot = lbl("●", "dot-off")
            val = lbl("", "row-val", ellipsize=True)
            val.set_ellipsize(Pango.EllipsizeMode.MIDDLE)
            val.set_hexpand(True)
            grid.attach(k, 0, i, 1, 1)
            grid.attach(dot, 1, i, 1, 1)
            grid.attach(val, 2, i, 1, 1)
            self.rows[key] = (dot, val)
        self.row_link = {}
        for key, text, cb, i in [("usb", "Switch", self.switch_stick, 1), ("autoapps", "Edit", self.open_auto_apps, 2),
                                 ("apps", "Edit", self.open_apps, 3), ("pc", "Edit", self.open_pc, 4),
                                 ("watch", "Open folder", lambda: open_path(HERE), 6)]:
            b = btn(text, "rowlink", cb)
            grid.attach(b, 3, i, 1, 1)
            self.row_link[key] = b
        page.append(panel)

        self.t_build = btn("Build the USB stick", "primary", self.start_build, sub="about 10 minutes")
        page.append(self.t_build)
        g = Gtk.Grid(column_spacing=12, row_spacing=12, column_homogeneous=True)
        self.t_download = btn("Download Windows 11", "tile", self.start_download, sub="newest, from Microsoft")
        self.t_restart = btn("Restart into the installer", "tile", self.ask_restart, sub="build a stick first", sens=False)
        self.t_auto_apps = btn("Auto-configured apps", "tile", self.open_auto_apps, sub="OBS streamer, Steam, Discord, Spotify...")
        self.t_apps = btn("Winstall App Store", "tile", self.open_apps, sub="bulk winget packs, search, JSON import")
        self.t_pc = btn("Your PC", "tile", self.open_pc, sub="account, region, drive to install on")
        self.t_format = btn("Format USB stick", "tile", self.ask_format, sub="clean and empty, exFAT")
        self.t_watch = btn("Folder watcher is off", "tile", self.toggle_watch, sub="on: dropping an ISO in starts a build")
        for i, t in enumerate([self.t_download, self.t_restart, self.t_auto_apps, self.t_apps, self.t_pc, self.t_format, self.t_watch]):
            g.attach(t, i % 2, i // 2, 1, 1)
        page.append(g)
        page.append(hbox(10, btn("Guided setup", "small", lambda: self.open_wizard(0)),
                         btn("Check USB stick", "small", self.open_usb_check),
                         btn("Read me", "small", lambda: open_path(os.path.join(HERE, "README.md"))),
                         btn("Log", "small", self.open_log),
                         btn("Apps folder", "small", lambda: (os.makedirs(APPS, exist_ok=True), open_path(APPS)))))
        return outer

    def open_log(self):
        if not os.path.exists(LOG):
            open(LOG, "a").close()
        open_path(LOG)

    def tick_home(self):
        page = self.stack.get_visible_child_name()
        if page == "home" and self.is_active():
            self.refresh()
        elif page == "wizard" and self.wz_step == len(self.WZ_STEPS) - 1:
            self.sticks = find_sticks()             # a stick plugged in shows up by itself
            devs = [s["dev"] for s in self.sticks]
            if self.stick not in devs:
                good = [s["dev"] for s in self.sticks if s["size"] >= 7_000_000_000]
                self.stick = good[0] if good else (devs[0] if devs else None)
            self.wz_draw_sticks()
        return True

    def set_row(self, key, state, text):
        dot, val = self.rows[key]
        for c in ("dot-ok", "dot-off", "dot-warn"):
            dot.remove_css_class(c)
        dot.add_css_class({"ok": "dot-ok", "off": "dot-off", "warn": "dot-warn"}[state])
        val.set_text(text)

    def refresh(self):
        isos = find_isos()
        self.iso = isos[0] if isos else None
        if self.iso:
            self.set_row("iso", "ok", f"{os.path.basename(self.iso)}   {human(os.path.getsize(self.iso))}")
        else:
            self.set_row("iso", "off", "None yet: download it, or drop a Windows 11 ISO in the folder")
        self.sticks = find_sticks()
        devs = [s["dev"] for s in self.sticks]
        if self.stick not in devs:
            good = [s["dev"] for s in self.sticks if s["size"] >= 7_000_000_000]
            self.stick = good[0] if good else (devs[0] if devs else None)
        cur = self.cur_stick()
        if cur and cur["size"] < 7_000_000_000:
            self.set_row("usb", "warn", f"{stick_label(cur)}: too small, needs 8 GB")
        elif cur:
            self.set_row("usb", "ok", stick_label(cur) + (f"   ({len(devs)} plugged in)" if len(devs) > 1 else ""))
        else:
            self.set_row("usb", "off", "Plug in a USB stick (8 GB or bigger)")
        self.row_link["usb"].set_visible(len(devs) > 1)
        inst, ids = my_apps()
        p = load_profile()
        ex_names = {k: n for k, n, _ in w11c.EXTRAS}
        ex_sel = [ex_names[x] for x in (p.get("extras") or []) if x in ex_names]
        self.set_row("autoapps", "ok" if ex_sel else "off",
                     ", ".join(ex_sel) if ex_sel else "None selected (OBS streamer, Steam, Discord, Spotify...)")
        self.set_row("apps", "ok" if inst or ids else "off",
                     f"{len(ids)} winget app{'s' * (len(ids) != 1)}, {len(inst)} local installer{'s' * (len(inst) != 1)}")
        if p.get("user"):
            chk = load_check() if p.get("forOtherPc") else None
            d = p.get("disk") or {}
            drive = ("auto-pick NVMe" if d.get("auto") == "nvme"
                     else f"onto {d['model']}" if d.get("model")
                     else "drive picked in Setup")
            where = (f"{chk.get('pc', 'another PC')}, checked" if chk else "another PC, not checked") if p.get("forOtherPc") else "this PC"
            self.set_row("pc", "ok" if chk or not p.get("forOtherPc") or d.get("auto") == "nvme" else "warn", f"{p['user']}  ·  {where}  ·  {drive}")
        else:
            self.set_row("pc", "warn", "Not set up yet: press Build, or Guided setup below")
        lb = last_build()
        ok_lb = lb and self.iso and lb["iso"] == os.path.basename(self.iso) and lb["isostat"] == iso_stat(self.iso)
        if ok_lb:
            self.set_row("last", "ok", f"{time.strftime('%a %d %b, %H:%M', time.localtime(lb['when']))}, on {lb['name']} ({human(lb['size'])})")
        else:
            self.set_row("last", "off", "None for this ISO yet")
        on = watcher_on()
        self.set_row("watch", "ok" if on else "off", "On: dropping an ISO into the folder starts a build" if on else "Off")
        set_tile(self.t_watch, f"Folder watcher is {'on' if on else 'off'}",
                 "off: ISOs you drop in wait for you" if on else "on: dropping an ISO in starts a build")
        stage_key = ""
        try:
            stage_key = open(os.path.join(WORK, "stage.built"), encoding="utf-8").read().strip()
        except OSError:
            pass
        reuse = bool(self.iso and stage_key == f"{os.path.basename(self.iso)} {iso_stat(self.iso)}")
        if not self.iso:
            set_tile(self.t_build, "Build the USB stick", "downloads Windows 11 first (about 6 GB), then builds")
        else:
            set_tile(self.t_build, "Build the USB stick", "reuses the image from last time, about 3 minutes" if reuse else "about 10 minutes")
        built = self.built_stick()
        if built and is_uefi():
            set_tile(self.t_restart, "Restart into the installer", f"{built['name']}, this once only")
        else:
            set_tile(self.t_restart, "Restart into the installer",
                     "build a stick first" if not built else "this PC doesn't start in UEFI mode", sens=False)
        set_tile(self.t_format, "Format USB stick", "clean and empty, exFAT", sens=bool(cur))

    def cur_stick(self):
        return next((s for s in self.sticks if s["dev"] == self.stick), None)

    def built_stick(self):
        lb = last_build()
        for s in self.sticks:
            if s["built"] or (lb and lb["partuuid"] and lb["partuuid"] in s["partuuids"]):
                return s
        return None

    def switch_stick(self):
        devs = [s["dev"] for s in self.sticks]
        if devs:
            self.stick = devs[(devs.index(self.stick) + 1) % len(devs)] if self.stick in devs else devs[0]
            self.refresh()

    # ------------------------------------------------ generic question page
    def ask(self, title, lines, yes, on_yes, no="Go back", danger=False, type_word=None, extra=None):
        b = self.ask_box
        clear(b)
        b.append(lbl(title, "sheet-title"))
        for text, cls in lines:
            b.append(lbl(text, cls or "row-val", wrap=True))
        entry = None
        yes_b = btn(yes, "btn-danger" if danger else "btn-acc", lambda: None)
        if type_word:
            b.append(lbl(f'Type {type_word} to go ahead.', "warn"))
            entry = Gtk.Entry()
            entry.set_margin_top(4)
            b.append(entry)
            yes_b.set_sensitive(False)
            entry.connect("changed", lambda e: yes_b.set_sensitive(e.get_text().strip().upper() == type_word))
            entry.connect("activate", lambda e: yes_b.emit("clicked") if yes_b.get_sensitive() else None)
        if extra:
            b.append(extra)
        yes_b.connect("clicked", lambda *_: on_yes())
        row = hbox(12, spacer(), btn(no, "btn-plain", lambda: self.go(self.return_page)), yes_b)
        row.set_margin_top(14)
        b.append(row)
        self.go("ask")
        if entry:
            entry.grab_focus()

    def message(self, title, lines, then=None, button="OK"):
        self.ask(title, lines, button, then or (lambda: self.go(self.return_page)), no="Back")

    def with_root(self, then):
        """Asks for your Linux password once (like the admin prompt on Windows), then runs then()."""
        if self.password is not None or not sudo_needs_password():
            then()
            return
        pw = Gtk.PasswordEntry(show_peek_icon=True)
        err = lbl("", "bad")

        def ok():
            if sudo_check(pw.get_text()):
                self.password = pw.get_text()
                then()
            else:
                err.set_text("That password didn't work. Try again.")
                pw.set_text("")
                pw.grab_focus()
        pw.connect("activate", lambda *_: ok())
        self.ask("Your password", [("Building the stick needs root, like the admin prompt on Windows. "
                                    "Type your Linux password; it's only kept while this window is open.", "sheet-sub")],
                 "Continue", ok, extra=vbox(6, pw, err))
        pw.grab_focus()

    # ------------------------------------------------ build
    def start_build(self, from_watcher=False):
        if self.job:
            self.go("progress")
            return
        self.refresh()
        if not load_profile().get("user"):
            self.open_wizard(1)
            return
        if not self.iso:
            self.start_download(then_build=True)
            return
        s = self.cur_stick()
        if not s:
            self.message("Plug in the USB stick", [("Plug in a USB stick of 8 GB or bigger, then press Build again. "
                                                    "Everything on it will be erased.", "row-val")])
            return
        if s["size"] < 7_000_000_000:
            self.message("That stick is too small", [(f"{stick_label(s)} is under 8 GB. Use a bigger stick.", "row-val")])
            return
        lines = [("Everything on this stick will be erased.", "bad"), (f"Stick    {stick_label(s)}", "row-val")]
        if s["labels"]:
            lines.append((f"Holds    {', '.join(s['labels'])}", "muted"))
        lines.append((f"ISO      {os.path.basename(self.iso)}", "muted"))
        p = load_profile()
        chk = load_check() if p.get("forOtherPc") else None
        if chk:
            if chk.get("dbx2011Revoked") and not chk.get("db2023"):
                self.message("That PC can't start a Windows stick yet", [
                    ("Its firmware revoked Microsoft's 2011 boot certificate but doesn't trust the 2023 one, so with Secure Boot on "
                     "no Windows installer can start. Update its firmware (BIOS), run Check This PC.cmd again, then build.", "row-val")])
                return
            lines.append((f"For      {chk.get('pc', 'the other PC')}: its drivers, "
                          f"{'2023' if boot2023(chk) else '2011'}-signed boot manager", "muted"))
        elif p.get("forOtherPc"):
            if (p.get("disk") or {}).get("auto") == "nvme":
                lines.append(("For      another PC, not checked: auto-picks internal drive (favours NVMe, 10s countdown), no extra drivers", "muted"))
            else:
                lines.append(("For      another PC, not checked: no extra drivers, you pick the drive in Windows Setup", "warn"))
        if from_watcher:
            lines.insert(0, ("A new Windows ISO arrived in the folder.", "muted"))
        self.ask("Erase and write", lines, "Erase and build", lambda: self.with_root(lambda: self.run_build(s)),
                 danger=True, type_word="ERASE")

    def run_build(self, s):
        p = load_profile()
        env = {"W11C_GUI": "1", "W11C_ASKED": "1", "USB_DEVICE": s["dev"], "W11C_ERASE": f"ERASE {s['dev']}",
               "W11C_ISO": self.iso or "", "HOME": os.path.expanduser("~"), "PYTHONUNBUFFERED": "1"}
        chk = load_check() if p.get("forOtherPc") else None
        if chk:
            env["W11C_PC_CHECK"] = PC_CHECK
            if boot2023(chk):
                env["W11C_BOOT2023"] = "1"
        elif p.get("forOtherPc"):
            env["W11C_NODRIVERS"] = "1"
        argv = sudo_argv(["bash", os.path.join(SELF, "make-usb.sh")], env)
        self.begin("Writing your installer", "Stick ready", BUILD_STEPS,
                   [("ISO", f"{os.path.basename(self.iso)}  ({human(os.path.getsize(self.iso))})"), ("Stick", stick_label(s))],
                   "Don't unplug the stick while this runs.", argv, self.build_done, root=True)

    def build_done(self, ok, why):
        lb = last_build()
        if ok:
            p = load_profile()
            chk = load_check() if p.get("forOtherPc") else None
            who = (chk or {}).get("pc") or ("the other PC" if p.get("forOtherPc") else "this PC")
            d = p.get("disk") or {}
            drive = ("It scans internal drives on that PC (favouring NVMe) and installs automatically after a 10-second countdown."
                     if d.get("auto") == "nvme"
                     else f"It installs onto {d['model']} by itself, after a 10 second countdown." if d.get("model")
                     else "Windows Setup asks which drive to use.")
            if p.get("forOtherPc"):
                sub = (f"Next, on {who}: plug the stick into a USB port on the back, turn it on and press the boot menu key "
                       f"(F12, F11, F8 or Esc, depending on the maker), then pick the UEFI entry for the stick. {drive} "
                       "Secure Boot can stay on. About 20 minutes later you're at the desktop.")
            else:
                sub = (f"Press Restart into the installer, or pick the stick's UEFI entry in the boot menu (F12, F11, F8 or Esc). "
                       f"{drive} Secure Boot can stay on.")
            self.p_end("Done. Your stick is ready.", sub,
                       restart=bool(lb) and is_uefi() and not p.get("forOtherPc"))
        else:
            st = self.stick_state.replace("The USB stick was not touched.", "The USB stick wasn't touched.")
            self.p_end(why or "The build stopped.", (st + " " if st else "") + "The log has every step.", failed=True)

    # ------------------------------------------------ download
    def start_download(self, then_build=False):
        if self.job:
            self.go("progress")
            return
        self.dl_then_build = then_build
        self.dl_file, self.dl_size = None, 0
        env = dict(os.environ, PYTHONUNBUFFERED="1")
        rust_cli = os.path.join(SELF, "win11-magic-cli")
        if os.path.isfile(rust_cli) and os.access(rust_cli, os.X_OK):
            argv = [rust_cli, "download", HERE]
        else:
            argv = [sys.executable, "-I", "-u", os.path.join(SELF, "w11c.py"), "download", HERE]
        self.begin("Downloading Windows 11", "Download finished", DOWNLOAD_STEPS,
                   [("From", "Microsoft's update servers, checked against Microsoft's checksum"),
                    ("To", HERE)], "About 6 GB. It carries on where it stopped if you close this.", argv, self.download_done, env=env)

    def download_done(self, ok, why):
        if ok and self.dl_then_build:
            self.job = None
            self.refresh()
            self.start_build()
            return
        if ok:
            self.p_end("Windows 11 is downloaded.", "Next, build the USB stick." if self.return_page == "wizard"
                       else "Press Build the USB stick on the home page next.")
        else:
            self.p_end(why or "The download stopped.",
                       "Or download the Windows 11 ISO yourself from microsoft.com/software-download/windows11 into the folder.",
                       failed=True)

    # ------------------------------------------------ format
    def ask_format(self):
        s = self.cur_stick()
        if not s:
            return
        lines = [("Everything on it is erased, and it becomes one clean, empty drive called USB: exFAT, so it works on "
                  "Windows, Mac, Linux and TVs, and holds files over 4 GB.", "row-val"),
                 (f"Stick    {stick_label(s)}", "row-val")]
        if s["labels"]:
            lines.append((f"Holds    {', '.join(s['labels'])}", "muted"))
        self.ask("Format USB stick", lines, "Erase and format", lambda: self.with_root(lambda: self.run_format(s)),
                 danger=True, type_word="ERASE")

    def run_format(self, s):
        argv = sudo_argv(["bash", os.path.join(SELF, "w11c-root.sh"), "format", s["dev"]], {})
        self.begin("Formatting the USB stick", "Stick formatted", FORMAT_STEPS, [("Stick", stick_label(s))],
                   "Don't unplug the stick while this runs.", argv,
                   lambda ok, why: self.p_end("The stick is clean and empty.", "exFAT, labelled USB.") if ok
                   else self.p_end(why or "Formatting stopped.", "The log has the details.", failed=True), root=True)

    # ------------------------------------------------ restart into the stick
    def ask_restart(self):
        s = self.built_stick()
        if not s:
            return
        self.ask("Restart into the installer",
                 [("Restart into the Windows installer on the stick?", "section"),
                  (f"Stick    WIN11CUSTOM · {stick_label(s)}", "row-val"),
                  ("Boots    the stick, this once only (or the firmware menu, if the PC won't take that)", "row-val"),
                  ("Save your work first. With the stick in, the installer wipes the drive you picked after 10 seconds "
                   "unless you press N.", "warn")],
                 "Yes, restart now", lambda: self.with_root(lambda: self.run_restart(s)))

    def run_restart(self, s):
        argv = sudo_argv(["bash", os.path.join(SELF, "w11c-root.sh"), "restart", s["dev"]], {})
        self.begin("Restarting", "Restarting", [(1.0, "Pointing this PC at the stick, then restarting")], [("Stick", stick_label(s))],
                   "Restarting in 5 seconds.", argv,
                   lambda ok, why: None if ok else self.p_end(why or "Couldn't restart.", "Restart yourself and pick the stick in the boot menu.",
                                                              failed=True), root=True)

    # ------------------------------------------------ watcher
    def toggle_watch(self):
        on = watcher_on()
        r = subprocess.run(["bash", os.path.join(SELF, "make-usb.sh"), "--unwatch" if on else "--watch"], capture_output=True, text=True)
        self.refresh()
        if r.returncode or (not on and not watcher_on()):
            self.message("Folder watcher", [((r.stdout + r.stderr).strip() or "Couldn't change the folder watcher.", "row-val")])

    # ------------------------------------------------ the progress page (build, download, format)
    def progress_page(self):
        page = vbox(0)
        bar = hbox(10, cls="headbar")
        h, self.p_right = self.header("")
        h.remove(self.p_right)
        bar.append(h)
        bar.append(spacer())
        bar.append(self.p_right)
        self.p_right.add_css_class("head-right")
        page.append(bar)
        body = vbox(10)
        for m, v in (("top", 30), ("start", 50), ("end", 50), ("bottom", 20)):
            getattr(body, f"set_margin_{m}")(v)
        body.set_vexpand(True)
        self.p_info = Gtk.Grid(column_spacing=18, row_spacing=6)
        body.append(self.p_info)
        pb_row = hbox(20)
        pb_row.set_margin_top(30)
        self.p_bar = Gtk.ProgressBar()
        self.p_bar.set_hexpand(True)
        self.p_bar.set_valign(Gtk.Align.CENTER)
        self.p_pct = lbl("0%", "row-val mono", xalign=1)
        self.p_pct.set_size_request(50, -1)
        pb_row.append(self.p_bar)
        pb_row.append(self.p_pct)
        body.append(pb_row)
        self.p_steps = vbox(8)
        self.p_steps.set_margin_top(24)
        body.append(self.p_steps)
        self.p_note = lbl("", "dim", wrap=True)
        self.p_note.set_margin_top(18)
        body.append(self.p_note)
        self.p_result = lbl("", "good section", wrap=True, sel=True)
        self.p_result_sub = lbl("", "muted", wrap=True, sel=True)
        self.p_result.set_margin_top(14)
        body.append(self.p_result)
        body.append(self.p_result_sub)
        self.p_tail = lbl("", "dim mono", ellipsize=True)
        self.p_tail.set_margin_top(10)
        body.append(self.p_tail)
        page.append(body)
        self.p_buttons = hbox(12)
        for m, v in (("start", 30), ("end", 30), ("bottom", 20)):
            getattr(self.p_buttons, f"set_margin_{m}")(v)
        page.append(self.p_buttons)
        return page

    def begin(self, title, done_title, steps, info, note, argv, on_done, root=False, env=None):
        self.p_title, self.p_done_title, self.p_stepdefs = title, done_title, steps
        self.frac, self.seg, self.t0, self.p_state = 0.0, (0.0, steps[0][0], steps[0][1]), time.time(), "running"
        self.stopped_why, self.tail, self.stick_state = "", [], ""
        self.on_done = on_done
        clear(self.p_info)
        for i, (k, v) in enumerate(info):
            self.p_info.attach(lbl(k, "row-key"), 0, i, 1, 1)
            self.p_info.attach(lbl(v, "row-val", ellipsize=True), 1, i, 1, 1)
        for c in ("done", "failed"):
            self.p_bar.remove_css_class(c)
        self.p_note.set_text(note)
        self.p_note.set_visible(True)
        self.p_result.set_text("")
        self.p_result_sub.set_text("")
        self.p_tail.set_text("")
        clear(self.p_buttons)
        self.p_buttons.append(spacer())
        self.p_cancel = btn("Stop", "btn-plain", self.stop_job)
        self.p_buttons.append(self.p_cancel)
        self.p_buttons.append(btn("Log", "btn-plain", self.open_log))
        self.draw_progress()
        self.go("progress")
        try:
            self.job = Runner(argv, self.on_line, self.on_end, stdin_text=(self.password + "\n") if root and self.password else None, env=env)
        except OSError as e:
            self.job = None
            self.on_end(127, str(e))

    def on_line(self, t):
        if t.startswith("@@P "):
            parts = t.split(" ", 3)
            try:
                a, b = float(parts[1]), float(parts[2])
            except (IndexError, ValueError):
                return
            self.seg = (a, b, parts[3] if len(parts) > 3 else "")
            self.frac = max(self.frac, a)
            self.detail = ""
            self.draw_progress()
            return
        if t.startswith("Stopped:"):
            self.stopped_why = t[len("Stopped:"):].strip()
        if t.startswith("The USB stick "):
            self.stick_state = t
        m = re.match(r"\s*Downloading (\S+) \(([\d.]+) GB\)", t)
        if m:
            self.dl_file, self.dl_size = m.group(1), float(m.group(2)) * 1e9
            self.seg = (0.02, 0.97, "Downloading it")
        elif "Checking the download" in t:
            self.seg = (0.97, 1.0, "Checking it against Microsoft's checksum")
            self.frac = max(self.frac, 0.97)
        pm = re.search(r"(?<![\d.])(\d{1,3}(?:\.\d+)?)%", t)
        if pm and not t.startswith("  Downloading"):
            pct = min(100.0, float(pm.group(1)))
            a, b, _ = self.seg
            self.frac = max(self.frac, a + (b - a) * pct / 100)
        elif not t.startswith("#"):
            self.tail = (self.tail + [t])[-3:]
        self.draw_progress()

    def on_end(self, rc, err=None):
        self.job = None
        ok = rc == 0 and not self.stopped_why
        if ok:
            self.frac = 1.0
        why = self.stopped_why or err or ("Stopped." if rc in (-15, 143) else
                                          ("The password wasn't accepted." if rc == 1 and not self.tail else ""))
        self.draw_progress()
        self.on_done(ok, why)
        return False

    def stop_job(self):
        if self.job:
            self.stopped_why = "Stopped. The stick may be half written: build it again before you use it."
            self.job.stop()

    def tick_progress(self):
        if self.job and self.p_state == "running":
            a, b, _ = self.seg
            # no real progress from this step: ease towards its end, so the bar keeps moving
            if self.frac < b - 0.004:
                self.frac += (b - self.frac) * 0.004
            if self.dl_size_known():
                part = os.path.join(WORK, self.dl_file + ".download")
                try:
                    got = os.path.getsize(part)
                    self.frac = max(self.frac, 0.02 + 0.95 * min(1.0, got / self.dl_size))
                    self.detail = f"{got / 1e9:.1f} of {self.dl_size / 1e9:.1f} GB"
                except OSError:
                    pass
            self.draw_progress()
        return True

    def dl_size_known(self):
        return getattr(self, "dl_file", None) and getattr(self, "dl_size", 0) and self.p_title.startswith("Downloading")

    def draw_progress(self):
        el = int(time.time() - self.t0)
        clock = f"{el // 3600}:{el % 3600 // 60:02d}:{el % 60:02d}" if el >= 3600 else f"{el // 60:02d}:{el % 60:02d}"
        title = {"running": self.p_title, "done": self.p_done_title, "failed": "Stopped"}[self.p_state]
        self.p_right.set_text(f"{title} · {clock}")
        self.p_bar.set_fraction(min(1.0, self.frac))
        self.p_pct.set_text(f"{int(self.frac * 100)}%")
        self.set_title(f"{APP_NAME} {int(self.frac * 100)}%" if self.p_state == "running" else f"{APP_NAME} {VERSION}".strip())
        clear(self.p_steps)
        cur = 0
        while cur < len(self.p_stepdefs) - 1 and self.frac >= self.p_stepdefs[cur][0]:
            cur += 1
        for i, (_, name) in enumerate(self.p_stepdefs):
            if self.p_state == "done" or i < cur:
                self.p_steps.append(hbox(10, lbl("●", "dot-ok"), lbl(name, "step-done")))
            elif i == cur:
                now = self.seg[2] or name
                if self.p_state == "failed":
                    self.p_steps.append(hbox(10, lbl("✕", "bad"), lbl(now, "step-now")))
                else:
                    self.p_steps.append(hbox(10, lbl("▸", "title-acc"), lbl(now, "step-now")))
                if now != name and self.p_state != "failed":
                    d = lbl(name, "step-detail")
                    d.set_margin_start(24)
                    self.p_steps.append(d)
                det = getattr(self, "detail", "")
                if det and self.p_state == "running":
                    d = lbl(det, "step-detail")
                    d.set_margin_start(24)
                    self.p_steps.append(d)
            else:
                self.p_steps.append(hbox(10, lbl("·", "step-next"), lbl(name, "step-next")))
        if self.p_state == "running":
            self.p_tail.set_text("\n".join(t[:110] for t in self.tail))

    def p_end(self, result, sub, failed=False, restart=False):
        self.p_state = "failed" if failed else "done"
        if failed:
            self.p_bar.add_css_class("failed")
        else:
            self.p_bar.add_css_class("done")
            self.frac = 1.0
            self.p_tail.set_text("")
        self.p_note.set_visible(False)
        for c in ("good", "bad"):
            self.p_result.remove_css_class(c)
        self.p_result.add_css_class("bad" if failed else "good")
        self.p_result.set_text(result)
        self.p_result_sub.set_text(sub)
        self.draw_progress()
        clear(self.p_buttons)
        self.p_buttons.append(spacer())
        self.p_buttons.append(btn("Log", "btn-plain", self.open_log))
        if restart:
            self.refresh()
            self.p_buttons.append(btn("Restart into the installer", "btn-plain", self.ask_restart))
        if self.return_page == "wizard" and (failed or self.p_done_title != "Stick ready"):
            self.p_buttons.append(btn("Back to setup", "btn-acc", lambda: self.open_wizard(self.wz_step)))
        else:
            self.p_buttons.append(btn("Home", "btn-acc", lambda: self.go("home")))
        try:
            subprocess.Popen(["notify-send", "-a", APP_NAME, "-i", "drive-removable-media", self.p_title if failed else self.p_done_title, result],
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        except OSError:
            pass

    # ------------------------------------------------ USB health & diagnostics
    def open_usb_check(self):
        b = self.usb_box
        clear(b)
        b.append(lbl("USB stick check & diagnostics", "sheet-title"))
        b.append(lbl("Checks a built WIN11CUSTOM stick for boot files, answer-file errors, storage drivers and the last WinPE install log.", "sheet-sub", wrap=True))
        mp = find_built_mount()
        if not mp:
            b.append(lbl("No mounted WIN11CUSTOM USB stick found. Plug in your stick (or mount it in your file manager) and press Refresh.", "warn", wrap=True))
            b.append(hbox(12, spacer(), btn("Refresh", "btn-plain", self.open_usb_check), btn("Done", "btn-acc", lambda: self.go(self.return_page))))
            self.go("usbcheck")
            return
        info = w11c.inspect_usb(mp)
        card = vbox(8, cls="panel")
        card.append(lbl("STICK HEALTH", "panel-title"))
        status_txt = "✓  Ready for unattended install" if info["ok"] else "✕  Issues found on this stick"
        card.append(lbl(status_txt, "good section" if info["ok"] else "bad section"))
        t = info["target"]
        tgt_txt = ("Auto-pick on target PC (scans internal drives, favours NVMe)" if t.get("MODE", "").upper() == "AUTO_NVME"
                   else f"{t['MODEL']}  ·  {t.get('BUS', '?')}  ·  {t.get('SIZEGB', '?')} GB" if t.get("MODEL")
                   else "None (you pick the drive in Setup)")
        rows = [
            ("Mount", mp),
            ("Boot manager", "2023-signed (KB5025885)" if info["boot2023"] else "2011-signed"),
            ("Install script", f"v{info['script_version']}" if info["script_version"] else "Old (no version)"),
            ("Windows image", f"{info['swm_parts']} split install.swm part(s)"),
            ("Answer file", f"Valid XML ({human(info['xml_size'])})" if info["xml_ok"] else "Missing or invalid"),
            ("Target drive", tgt_txt),
            ("WinPE drivers", f"{info['winpe_drivers']} .inf in $WinPEDriver$  ·  {info['post_drivers']} .inf in Drivers\\"),
            ("Your apps", f"{len(info['winget_apps'])} winget app(s), {len(info['installers'])} installer file(s)"),
            ("Wi-Fi carried", f"{info['wifi_files']} profile(s) queued"),
            ("Installed once", "Yes (autowipe.done present)" if info["autowipe_done"] else "No (ready for auto-install)"),
        ]
        grid = Gtk.Grid(column_spacing=14, row_spacing=6)
        for i, (k, v) in enumerate(rows):
            kl = lbl(k, "row-key")
            kl.set_size_request(115, -1)
            vl = lbl(v, "row-val", wrap=True, sel=True)
            vl.set_hexpand(True)
            grid.attach(kl, 0, i, 1, 1)
            grid.attach(vl, 1, i, 1, 1)
        card.append(grid)
        for iss in info["issues"]:
            card.append(lbl("✕  " + iss, "bad", wrap=True))
        for w in info["warnings"]:
            card.append(lbl("!  " + w, "warn", wrap=True))
        b.append(card)
        if info["last_log"]:
            lc = vbox(6, cls="panel")
            lc.append(lbl("LAST WINPE LOG (autowipe-last.log)", "panel-title"))
            tv = Gtk.TextView(editable=False, monospace=True)
            tv.get_buffer().set_text(info["last_log"][-12000:])
            sc = Gtk.ScrolledWindow(min_content_height=180, max_content_height=260)
            sc.set_child(tv)
            lc.append(sc)
            b.append(lc)
        b.append(hbox(12, spacer(), btn("Refresh", "btn-plain", self.open_usb_check), btn("Done", "btn-acc", lambda: self.go(self.return_page))))
        self.go("usbcheck")

    # ------------------------------------------------ guided setup (onboarding)
    WZ_STEPS = ["Welcome", "Which PC", "You", "Drive", "Desktop", "Auto apps", "Winget store", "Make the stick"]

    def wizard_page(self):
        page = vbox(0)
        bar = hbox(10, cls="headbar")
        h, self.wz_right = self.header("")
        h.remove(self.wz_right)
        bar.append(h)
        bar.append(spacer())
        bar.append(self.wz_right)
        self.wz_right.add_css_class("head-right")
        page.append(bar)
        self.wz_segs = hbox(6)
        self.wz_segs.set_homogeneous(True)
        for m, v in (("top", 14), ("start", 40), ("end", 40)):
            getattr(self.wz_segs, f"set_margin_{m}")(v)
        page.append(self.wz_segs)
        sc = Gtk.ScrolledWindow(hscrollbar_policy=Gtk.PolicyType.NEVER)
        sc.set_vexpand(True)
        self.wz_body = vbox(10)
        for m, v in (("top", 22), ("bottom", 20), ("start", 40), ("end", 40)):
            getattr(self.wz_body, f"set_margin_{m}")(v)
        sc.set_child(self.wz_body)
        self.wz_scroll = sc
        page.append(sc)
        foot = vbox(6)
        for m, v in (("start", 30), ("end", 30), ("bottom", 18), ("top", 6)):
            getattr(foot, f"set_margin_{m}")(v)
        self.wz_err = lbl("", "bad", wrap=True)
        foot.append(self.wz_err)
        self.wz_foot = hbox(12)
        foot.append(self.wz_foot)
        page.append(foot)
        return page

    def open_wizard(self, step=0):
        self.return_page = "wizard"
        self.wz_step = step
        self.wz_draw()
        self.go("wizard")

    def wz_leave(self):
        self.return_page = "home"
        self.go("home")

    def wz_draw(self):
        if getattr(self, "a_timer", None):
            GLib.source_remove(self.a_timer)
            self.a_timer = None
        n = self.wz_step
        clear(self.wz_segs)
        for i, name in enumerate(self.WZ_STEPS):
            seg = vbox(5)
            seg.set_hexpand(True)
            line = Gtk.Box()
            line.add_css_class("seg")
            line.add_css_class("seg-done" if i < n else "seg-now" if i == n else "seg-next")
            seg.append(line)
            t = lbl(name, "seg-label" + (" seg-label-now" if i == n else ""), ellipsize=True)
            seg.append(t)
            self.wz_segs.append(seg)
        self.wz_right.set_text("" if n == 0 else f"Step {n} of {len(self.WZ_STEPS) - 1}")
        self.wz_segs.set_visible(n > 0)
        clear(self.wz_body)
        clear(self.wz_foot)
        self.wz_err.set_text("")
        self.wz_next = None          # returns an error text, or None to move on
        try:
            [self.wz_welcome, self.wz_which, self.wz_you, self.wz_drive, self.wz_desktop,
             self.wz_auto_apps, self.wz_winget, self.wz_stick][n]()
        except Exception:          # never leave a blank page with no way out
            import traceback
            tb = traceback.format_exc()
            sys.stderr.write(tb)
            clear(self.wz_foot)
            self.wz_next = None
            self.wz_body.append(lbl("This step hit a problem. Go back, or use the dashboard instead.", "bad", wrap=True))
            self.wz_body.append(lbl(tb.strip().splitlines()[-1], "dim mono", wrap=True, sel=True))
            self.wz_buttons("Dashboard", on_next=self.wz_leave)
        self.wz_scroll.get_vadjustment().set_value(0)

    def wz_buttons(self, next_text="Next", next_cls="btn-acc", on_next=None, back=True):
        if back and self.wz_step > 0:
            self.wz_foot.append(btn("Back", "btn-plain", lambda: self.wz_go(self.wz_step - 1, check=False)))
        else:
            self.wz_foot.append(btn("Skip to the dashboard", "small", self.wz_leave))
        self.wz_foot.append(spacer())
        if self.wz_step > 0:
            self.wz_foot.append(btn("Dashboard", "small", self.wz_leave))
        b = btn(next_text, next_cls, on_next or (lambda: self.wz_go(self.wz_step + 1)))
        self.wz_foot.append(b)
        return b

    def wz_go(self, step, check=True):
        if check and self.wz_next:
            why = self.wz_next()
            if why:
                self.wz_err.set_text(why)
                return
        self.wz_step = max(0, min(step, len(self.WZ_STEPS) - 1))
        self.wz_draw()

    def wz_title(self, title, sub):
        self.wz_body.append(lbl(title, "sheet-title", wrap=True))
        s = lbl(sub, "sheet-sub", wrap=True)
        s.set_margin_bottom(8)
        self.wz_body.append(s)

    def wz_save(self, **kv):
        p = load_profile()
        for k, v in kv.items():
            if v is None:
                p.pop(k, None)
            else:
                p[k] = v
        json.dump(p, open(PROFILE, "w", encoding="utf-8"), indent=2)

    # 0 ---------------------------------------------------------------- welcome
    def wz_welcome(self):
        b = self.wz_body
        self.refresh()
        p = load_profile()
        hello = lbl("Welcome to Win11 Magic Install", "hero", wrap=True)
        hello.set_margin_top(10)
        b.append(hello)
        b.append(lbl("Build a fast, self-installing Windows 11 Pro USB stick with your lean custom desktop, multi-edge bar, theme, drivers, and apps.",
                     "sheet-sub", wrap=True))

        # Live readiness panel so the user immediately sees what is already ready
        ready = vbox(8, cls="panel")
        ready.append(lbl("READY CHECK", "panel-title"))
        rgrid = Gtk.Grid(column_spacing=14, row_spacing=8)
        iso_txt = f"{os.path.basename(self.iso)}  ({human(os.path.getsize(self.iso))})" if self.iso else "Auto-downloads Windows 11 from Microsoft (~6 GB)"
        s = self.cur_stick()
        usb_txt = stick_label(s) if s else "Plug in an 8 GB+ USB stick (can plug in at the last step)"
        prof_txt = (f"{p['user']}  ·  {p.get('pc', 'WIN11')}  ·  {p.get('theme', 'nord')}  ·  {p.get('barLayout', 'native-top')}"
                    if p.get("user") else "Pre-filled with smart defaults — takes ~20 seconds")
        for idx, (rk, ok_dot, rv) in enumerate([
                ("Windows 11", "ok" if self.iso else "warn", iso_txt),
                ("USB stick", "ok" if (s and s["size"] >= 7_000_000_000) else "off", usb_txt),
                ("Setup", "ok" if p.get("user") else "warn", prof_txt)]):
            kl = lbl(rk, "row-key")
            kl.set_size_request(95, -1)
            dot = lbl("●", f"dot-{ok_dot}")
            vl = lbl(rv, "row-val", ellipsize=True)
            vl.set_hexpand(True)
            rgrid.attach(kl, 0, idx, 1, 1)
            rgrid.attach(dot, 1, idx, 1, 1)
            rgrid.attach(vl, 2, idx, 1, 1)
        ready.append(rgrid)
        b.append(ready)

        mp = find_built_mount()
        if mp and os.path.isfile(os.path.join(mp, "autowipe-last.log")):
            alert = vbox(6, cls="panel")
            alert.append(lbl("LAST USB INSTALL LOG FOUND", "panel-title"))
            alert.append(lbl("Your plugged-in WIN11CUSTOM stick has a WinPE log from the last boot (autowipe-last.log).", "warn", wrap=True))
            alert.append(hbox(10, spacer(), btn("Inspect USB stick & log", "small", self.open_usb_check)))
            b.append(alert)

        steps = vbox(10, cls="panel")
        steps.set_margin_top(6)
        for num, (t, s_txt) in enumerate([
                ("Target PC & drive", "This PC or Another PC — auto-scans internal drives and favours NVMe"),
                ("Account & region", "Pre-filled local account, PC name, language, and time zone"),
                ("Desktop, shell & theme", "Stripped Explorer (gaming-safe), Native Bar, starting theme, RGB sync & dictation"),
                ("Apps & build", "One-click apps + hardware gear detection, builds USB in ~2–3 minutes")], 1):
            n = lbl(str(num), "num", xalign=0.5)
            n.set_valign(Gtk.Align.START)
            steps.append(hbox(14, n, vbox(1, lbl(t, "item-title section"), lbl(s_txt, "item-sub", wrap=True))))
        b.append(steps)
        b.append(lbl("Nothing is erased until the last step (requires typing ERASE). You can go back at any point.", "dim", wrap=True))

        self.wz_foot.append(btn("Advanced dashboard", "small", self.wz_leave))
        self.wz_foot.append(spacer())
        if p.get("user"):
            self.wz_foot.append(btn("Jump to Build USB", "btn-plain", lambda: self.wz_go(len(self.WZ_STEPS) - 1, check=False)))
        self.wz_foot.append(btn("Start guided setup →" if not p.get("user") else "Review & customize →", "btn-acc", lambda: self.wz_go(1)))

    # 1 ---------------------------------------------------------------- which PC
    def wz_which(self):
        b = self.wz_body
        p = load_profile()
        other = p.get("forOtherPc", has_battery() and not p.get("disk"))
        self.wz_title("Which PC is Windows going on?", "The stick is set up for one PC: its drive, its drivers and its Secure Boot.")
        here = self.choice("This PC", "the one you're using now. It goes back to Linux until you boot the stick.", not other)
        there = self.choice("Another PC", "like your desktop. Build here, then carry the stick over.", other)
        there.set_group(here)
        g = Gtk.Grid(column_spacing=14, column_homogeneous=True)
        g.attach(here, 0, 0, 1, 1)
        g.attach(there, 1, 0, 1, 1)
        b.append(g)
        box = vbox(8, cls="panel")
        box.set_margin_top(8)
        b.append(box)
        chk = load_check()

        def draw(*_):
            clear(box)
            if not there.get_active():
                box.set_visible(False)
                return
            box.set_visible(True)
            if chk:
                box.append(lbl("✓  Checked", "good section"))
                box.append(lbl(check_summary(chk), "row-val", wrap=True))
                for w in chk.get("warnings") or []:
                    box.append(lbl("! " + str(w), "warn", wrap=True))
                if chk.get("dbx2011Revoked") and not chk.get("db2023"):
                    box.append(lbl("That PC revoked the 2011 certificate but doesn't trust the 2023 one, so no Windows stick can "
                                   "start with Secure Boot on. Update its firmware (BIOS) first, then check it again.", "bad", wrap=True))
                box.append(hbox(10, spacer(), btn("Read a newer check…", "small", lambda: self.import_check(then=lambda: self.open_wizard(1)))))
            else:
                box.append(lbl("Check that PC first (recommended)", "section"))
                for i, t in enumerate([
                        "Copy this folder to a USB stick, or just the file Check This PC.cmd.",
                        "On that PC, while it still has Windows, double-click Check This PC.cmd. It changes nothing.",
                        "It saves pc-check.json next to itself and on every USB stick plugged in.",
                        "Bring the stick back here and press Read the check."], 1):
                    box.append(hbox(10, lbl(f"{i}.", "muted"), lbl(t, "row-val", wrap=True)))
                box.append(lbl("Checking that PC adds its exact network/storage drivers and 2023 Secure Boot check. Without it, the stick "
                               "can still scan drives on that PC and automatically favour its NVMe drive (with a 10-second countdown).", "dim", wrap=True))
                box.append(hbox(10, spacer(), btn("Read the check…", "btn-acc", lambda: self.import_check(then=lambda: self.open_wizard(1)))))
        there.connect("toggled", draw)
        draw()

        def nxt():
            o = there.get_active()
            if o != bool(p.get("forOtherPc")):
                self.wz_save(forOtherPc=o, disk=None, mainScreen="")     # drives differ between PCs
            else:
                self.wz_save(forOtherPc=o)
            return None
        self.wz_next = nxt
        self.wz_buttons()

    # 2 ---------------------------------------------------------------- you
    def wz_you(self):
        b = self.wz_body
        p = load_profile()
        chk = load_check() if p.get("forOtherPc") else None
        self.wz_title("You and your region", "Your Windows account, the PC's name, and the language and time zone Windows starts in.")
        g = Gtk.Grid(column_spacing=16, row_spacing=6, column_homogeneous=True)
        user = Gtk.Entry(text=p.get("user") or os.environ.get("USER", ""))
        pc = Gtk.Entry(text=self.default_pc_name(p, chk))
        pc.set_max_length(15)
        region, locs = self.region_dropdown(p)
        tz, tzs, iana = self.tz_dropdown(p)
        for col, row, w in [(0, 0, lbl("Account name", "field-label")), (1, 0, lbl("Computer name", "field-label")),
                            (0, 1, user), (1, 1, pc),
                            (0, 2, lbl("Region (formats, keyboard, Windows language)", "field-label")),
                            (1, 2, lbl(f"Time zone (this PC is on {iana})", "field-label", ellipsize=True)),
                            (0, 3, region), (1, 3, tz)]:
            g.attach(w, col, row, 1, 1)
        g.get_child_at(0, 2).set_margin_top(10)
        g.get_child_at(1, 2).set_margin_top(10)
        b.append(g)
        b.append(lbl("The account is a local one with no password, signed in automatically. You can add a password or a "
                     "Microsoft account in Windows later.", "dim", wrap=True))

        def nxt():
            why = self.check_names(user.get_text().strip(), pc.get_text().strip().upper())
            if why:
                return why
            loc = locs[region.get_selected()][0]
            geo = w11c.DATA["geo"].get(loc.split("-")[-1].upper())
            self.wz_save(user=user.get_text().strip(), pc=pc.get_text().strip().upper(), locale=loc,
                         tz=tzs[tz.get_selected()], **({"geo": geo} if geo else {}))
            return None
        self.wz_next = nxt
        user.connect("activate", lambda *_: pc.grab_focus())
        pc.connect("activate", lambda *_: self.wz_go(self.wz_step + 1))
        self.wz_buttons()
        user.grab_focus()

    # 3 ---------------------------------------------------------------- drive
    def wz_drive(self):
        b = self.wz_body
        p = load_profile()
        o = bool(p.get("forOtherPc"))
        chk = load_check() if o else None
        who = (chk or {}).get("pc") or ("the other PC" if o else "this PC")
        self.wz_title(f"Where does Windows go on {who}?",
                      "Auto-pick scans the target PC's internal drives and favours NVMe, or pick a specific drive — always with a 10-second countdown to stop.")
        dl = self.drive_list(o, chk)
        curd = p.get("disk") or {}
        pick0 = "Let me choose in Windows Setup (nothing is erased by itself)"
        pick_auto = "Auto-pick on target PC (scans internal drives, favours NVMe)"
        if curd.get("auto") == "nvme":
            sel = 1
        else:
            sel = next((i + 2 for i, d in enumerate(dl) if d["model"] == curd.get("model") and d["sizeGB"] == int(curd.get("sizeGB") or 0)), 0)
            if not curd and o:
                sel = 2 if len(dl) == 1 else 1   # another PC: exact single drive if checked, otherwise smart NVMe auto-pick
        disk = self.dropdown([pick0, pick_auto] + [self.drive_text(d, o) for d in dl], sel)
        il = lbl("Install onto", "field-label")
        b.append(il)
        b.append(disk)
        warn = lbl("", "warn", wrap=True)
        b.append(warn)
        erase_linux = Gtk.Entry(placeholder_text="Type ERASE LINUX")
        b.append(erase_linux)
        if o and not chk:
            b.append(lbl("Tip: Check This PC.cmd wasn't loaded, so that PC's exact drives aren't listed here — Auto-pick (NVMe) "
                         "will scan its drives live when the stick boots. Go back to Which PC if it needs custom Wi-Fi/VMD drivers.", "muted", wrap=True))
        mons = [str(m) for m in ((chk or {}).get("monitors") or [])] if o else w11c.monitors()
        keep = "Keep Windows' own arrangement"
        mon = self.dropdown([keep] + mons, (mons.index(p["mainScreen"]) + 1) if p.get("mainScreen") in mons else 0)
        if len(mons) > 1:
            ml = lbl("Main screen (where the taskbar and new windows go)", "field-label")
            ml.set_margin_top(12)
            b.append(ml)
            b.append(mon)

        def sync(*_):
            k = disk.get_selected()
            d = dl[k - 2] if k >= 2 else None
            erase_linux.set_visible(bool(d and d["linux"]))
            warn.set_visible(True)
            if k == 1:
                warn.set_text("When the stick boots, it scans internal drives (never USB sticks), favours NVMe (then RAID/SCSI, then SATA), "
                              "and shows the exact chosen drive with a 10-second countdown before erasing anything.")
            elif d and d.get("windows"):
                warn.set_text("Windows is on this drive now. Everything on it is erased when the stick boots (10 second "
                              "countdown to stop it). Back up anything you want to keep, and your BitLocker recovery key if it has one.")
            elif d and d["linux"]:
                warn.set_text("This is the drive the Linux you're using now is on. Installing Windows there erases this Linux.")
            elif d:
                warn.set_text("Everything on this drive is erased when the stick boots (10 second countdown to stop it).")
            else:
                warn.set_text("You pick the drive in Windows Setup. Nothing is erased by itself.")
        disk.connect("notify::selected", sync)
        sync()

        def nxt():
            k = disk.get_selected()
            dsk = None
            if k == 1:
                dsk = {"auto": "nvme"}
            elif k >= 2:
                d = dl[k - 2]
                if len([x for x in dl if x["model"] == d["model"] and x["bus"] == d["bus"]]) > 1:
                    return "Two drives there have that exact model, so the installer couldn't tell them apart. Pick 'Auto-pick' or 'Let me choose in Windows Setup'."
                if d["linux"] and erase_linux.get_text().strip().upper() != "ERASE LINUX":
                    return "Type ERASE LINUX to really install onto the drive this Linux is on, or pick another drive."
                dsk = {"model": d["model"], "bus": d["bus"], "sizeGB": d["sizeGB"]}
            m = mon.get_selected()
            self.wz_save(disk=dsk, mainScreen="" if m == 0 or m > len(mons) else mons[m - 1])
            return None
        self.wz_next = nxt
        self.wz_buttons()

    # 4 ---------------------------------------------------------------- desktop & look
    def wz_desktop(self):
        b = self.wz_body
        p = load_profile()
        self.wz_title("Desktop, shell & theme",
                      "Choose your shell mode, starting theme, and bar style. Everything can be changed live anytime with Super+Alt+Space.")

        b.append(lbl("Desktop shell mode", "field-label"))
        cur_sh = (p.get("shellMode") or "minimal").lower()
        if cur_sh not in ("minimal", "custom", "explorer"):
            cur_sh = "minimal"
        sh_min = self.choice("Stripped Explorer (recommended)", "Bare ~20 MB OS stub (no taskbar, desktop icons, Widgets, SearchHost or Start bloat). 100% gaming, Game Bar & anti-cheat compatible.", cur_sh == "minimal")
        sh_custom = self.choice("Zero-Explorer Custom Shell", "Unloads explorer.exe completely (~10 MB RAM). Switch back in 1 click anytime.", cur_sh == "custom")
        sh_exp = self.choice("Classic Windows Explorer", "Standard Windows Explorer shell with taskbar hidden.", cur_sh == "explorer")
        sh_custom.set_group(sh_min)
        sh_exp.set_group(sh_min)
        sg = vbox(8, sh_min, hbox(12, sh_custom, sh_exp))
        sh_custom.set_hexpand(True)
        sh_exp.set_hexpand(True)
        b.append(sg)

        dg = Gtk.Grid(column_spacing=14, row_spacing=6, column_homogeneous=True)
        dg.set_margin_top(10)
        theme_dd, theme_keys = self.theme_dropdown(p)
        bar_dd, bar_keys = self.bar_dropdown(p)
        dg.attach(lbl("Starting color theme", "field-label"), 0, 0, 1, 1)
        dg.attach(lbl("Status bar layout", "field-label"), 1, 0, 1, 1)
        dg.attach(theme_dd, 0, 1, 1, 1)
        dg.attach(bar_dd, 1, 1, 1, 1)
        b.append(dg)

        desc_l = lbl("", "muted", wrap=True)
        b.append(desc_l)
        descs = {k: d for k, _, d in w11c.BAR_LAYOUTS}

        def sync_bar(*_):
            k = bar_keys[bar_dd.get_selected()]
            desc_l.set_text(f"{k}: {descs.get(k, '')}")
        bar_dd.connect("notify::selected", sync_bar)
        sync_bar()

        ft = lbl("Smart features", "section")
        ft.set_margin_top(10)
        b.append(ft)
        srgb = self.check_tile("SignalRGB theme sync", "Automatically syncs your RGB keyboards, mice and fans to your active desktop theme", bool(p.get("signalRgbSync", False)))
        dict_t = self.check_tile("Offline voice dictation (AltGr)", "Installs Handy (local Whisper/Parakeet) — tap Right Alt anywhere to dictate with no cloud", bool(p.get("dictation", False)))
        g = Gtk.Grid(column_spacing=12, row_spacing=10, column_homogeneous=True)
        g.attach(srgb, 0, 0, 1, 1)
        g.attach(dict_t, 1, 0, 1, 1)
        b.append(g)

        def nxt():
            sh_mode = "minimal" if sh_min.get_active() else ("custom" if sh_custom.get_active() else "explorer")
            self.wz_save(shellMode=sh_mode,
                         theme=theme_keys[theme_dd.get_selected()],
                         barLayout=bar_keys[bar_dd.get_selected()],
                         signalRgbSync=srgb.get_active(),
                         dictation=dict_t.get_active())
            return None
        self.wz_next = nxt
        self.wz_buttons()

    # 5 ---------------------------------------------------------------- auto-configured apps & peripherals
    def wz_auto_apps(self):
        b = self.wz_body
        p = load_profile()
        chk = load_check() if p.get("forOtherPc") else None
        self.wz_title("Auto-configured apps", "Apps here aren't just installed — setup pre-configures them automatically "
                      "(OBS GPU encoder + 60s Replay Buffer + scenes, themed Spotify, Sunbird Discord, Java runtimes, peripheral suites).")
        cg, tiles = self.extras_grid(p.get("extras") or [])
        b.append(cg)
        b.append(lbl("OBS Studio automatically detects NVIDIA NVENC / AMD AMF / Intel QSV, enables MKV→MP4 auto-remux & 60s Replay Buffer (Ctrl+Alt+F9). "
                     "Discord/Sunbird and Spotify/Spicetify use community mods.", "dim", wrap=True))

        # Connected hardware peripheral recommendations (mirroring Scan-Hardware.ps1)
        recs = w11c.scan_peripherals(chk if p.get("forOtherPc") else None)
        if recs:
            ps = lbl("Recommended for your detected hardware", "section")
            ps.set_margin_top(10)
            b.append(ps)
            pbox = Gtk.ListBox(selection_mode=Gtk.SelectionMode.NONE)
            pbox.add_css_class("listbox")

            def draw_recs():
                clear(pbox)
                ids = winget_ids()
                for r in recs:
                    have = r["id"] in ids
                    add = btn("✓ Added" if have else "+ Add", "btn-remove" if have else "btn-add",
                              lambda pid=r["id"], nm=r["name"]: (self.toggle_winget_quiet(pid, nm), draw_recs()))
                    pbox.append(self.item(f"{r['name']}  ({r['vendor']})", f"{r['desc']}  ·  detected: {r['device']}", add))
            draw_recs()
            b.append(pbox)

        def nxt():
            self.wz_save(extras=[k for k, c in tiles.items() if c.get_active()])
            return None
        self.wz_next = nxt
        self.wz_buttons()

    # 6 ---------------------------------------------------------------- winstall winget app store
    def wz_winget(self):
        b = self.wz_body
        self.a_on_change = None
        self.wz_title("Winstall App Store (winget)", "Pick any extra Windows apps visually or apply a 1-click pack. "
                      "Everything installs silently via winget at first sign-in — completely separate from your auto-configured apps.")
        self.open_apps(box=b, wizard=True)
        self.wz_next = lambda: None
        self.wz_buttons()

    def toggle_winget_quiet(self, pid, name):
        ids = winget_ids()
        names = {}
        try:
            for line in open(WINGET_TXT, encoding="utf-8-sig"):
                m = re.match(r"\s*([^#\s]+)\s*#\s*(.+)", line)
                if m:
                    names[m.group(1)] = m.group(2).strip()
        except OSError:
            pass
        if pid in ids:
            ids = [i for i in ids if i != pid]
        else:
            ids.append(pid)
            if name:
                names[pid] = name
        save_winget_ids(ids, names)

    # 7 ---------------------------------------------------------------- make the stick
    def wz_stick(self):
        b = self.wz_body
        self.refresh()
        p = load_profile()
        o = bool(p.get("forOtherPc"))
        chk = load_check() if o else None
        self.wz_title("Make the stick", "Check it's all right, plug in a USB stick of 8 GB or bigger, and build.")

        rev = vbox(8, cls="panel")
        rev.append(lbl("YOUR WINDOWS", "panel-title"))
        grid = Gtk.Grid(column_spacing=14, row_spacing=8)
        inst, ids = my_apps()
        names = {k: n for k, n, _ in w11c.EXTRAS}
        extras = ", ".join(names[x] for x in p.get("extras") or [] if x in names)
        bar_titles = {k: t for k, t, _ in w11c.BAR_LAYOUTS}
        theme_titles = {k: t for k, t in w11c.THEMES}
        bar_cur = p.get("barLayout") or "native-top"
        theme_cur = p.get("theme") or "nord"
        sh_raw = (p.get("shellMode") or "minimal").lower()
        shell_cur = {"minimal": "Stripped Explorer (gaming-safe)", "custom": "Zero-Explorer Shell", "explorer": "Classic Explorer"}.get(sh_raw, "Stripped Explorer (gaming-safe)")
        desk_bits = [shell_cur, theme_titles.get(theme_cur, theme_cur), bar_titles.get(bar_cur, bar_cur)]
        if p.get("signalRgbSync"):
            desk_bits.append("SignalRGB sync")
        if p.get("dictation"):
            desk_bits.append("AltGr dictation")
        cur_d = p.get("disk") or {}
        drive_rev = ("Auto-pick on target PC (favours NVMe), 10s countdown" if cur_d.get("auto") == "nvme"
                     else f"{cur_d['model']} ({cur_d['sizeGB']} GB), erased by itself" if cur_d.get("model")
                     else "picked in Windows Setup")
        rows = [
            ("PC", (((chk or {}).get("pc") or "another PC") + (", checked" if chk else ", not checked")) if o else "this PC", 1),
            ("Account", f"{p['user']}  ·  computer name {p.get('pc', '')}" if p.get("user") else "not set yet", 2),
            ("Region", f"{p['locale']}  ·  {p.get('tz', 'UTC')}" if p.get("locale") else "not set yet", 2),
            ("Drive", drive_rev, 3),
            ("Desktop", "  ·  ".join(desk_bits), 4),
            ("Auto apps", extras if extras else "none selected", 5),
            ("Winget store", f"{len(ids)} winget app{'s' * (len(ids) != 1)}, {len(inst)} local installer{'s' * (len(inst) != 1)}", 6),
        ]
        if chk:
            rows.append(("Boot", f"{'2023' if boot2023(chk) else '2011'}-signed boot manager, with that PC's drivers", 1))
        for i, (k, v, step) in enumerate(rows):
            kl = lbl(k, "row-key")
            kl.set_size_request(70, -1)
            vl = lbl(v, "row-val", ellipsize=True)
            vl.set_hexpand(True)
            grid.attach(kl, 0, i, 1, 1)
            grid.attach(vl, 1, i, 1, 1)
            grid.attach(btn("Edit", "rowlink", lambda s=step: self.wz_go(s, check=False)), 2, i, 1, 1)
        rev.append(grid)
        b.append(rev)

        st = vbox(6, cls="panel")
        st.append(lbl("USB STICK", "panel-title"))
        self.wz_sticks = vbox(6)
        st.append(self.wz_sticks)
        b.append(st)
        win = vbox(6, cls="panel")
        win.append(lbl("WINDOWS 11", "panel-title"))
        if self.iso:
            win.append(lbl(f"✓  {os.path.basename(self.iso)}   {human(os.path.getsize(self.iso))}", "row-val", ellipsize=True))
        else:
            win.append(lbl("Not downloaded yet. Building downloads the newest Windows 11 from Microsoft first (about 6 GB) and "
                           "checks it. Or drop your own Windows 11 ISO into the folder.", "row-val", wrap=True))
            win.append(hbox(10, spacer(), btn("Open folder", "small", lambda: open_path(HERE)),
                            btn("Download now", "small", lambda: self.start_download())))
        b.append(win)

        self.wz_seen = None
        self.wz_build = self.wz_buttons("Erase and build", "btn-danger", self.wz_go_build)
        self.wz_draw_sticks()

    def wz_draw_sticks(self):
        devs = tuple((s["dev"], s["size"]) for s in self.sticks)
        if devs == self.wz_seen:
            return
        self.wz_seen = devs
        clear(self.wz_sticks)
        if not self.sticks:
            self.wz_sticks.append(lbl("Plug in a USB stick of 8 GB or bigger. It shows here by itself. Everything on it is erased.",
                                      "muted", wrap=True))
            self.wz_build.set_sensitive(False)
            return
        first = None
        for s in self.sticks:
            small = s["size"] < 7_000_000_000
            sub = ("too small, needs 8 GB" if small else
                   ("holds " + ", ".join(s["labels"]) if s["labels"] else "empty or unnamed") + ", erased when you build")
            c = self.choice(stick_label(s), sub, s["dev"] == self.stick)
            c.set_sensitive(not small)
            if first:
                c.set_group(first)
            first = first or c
            c.connect("toggled", lambda w, d=s["dev"], ok=not small: w.get_active() and (setattr(self, "stick", d), self.wz_build.set_sensitive(ok)))
            self.wz_sticks.append(c)
        cur = self.cur_stick()
        self.wz_build.set_sensitive(bool(cur and cur["size"] >= 7_000_000_000))

    def wz_go_build(self):
        p = load_profile()
        if not p.get("user") or not p.get("locale"):
            self.wz_err.set_text("Your account and region aren't set yet. Press Edit next to them.")
            return
        self.start_build()

    # ---------------------------------------------------------------- shared pieces
    def choice(self, title, sub, on):
        """A big selectable card (a radio button); set_group() to make a set."""
        c = Gtk.CheckButton()
        t = vbox(2, lbl(title, "item-title section", wrap=True), lbl(sub, "item-sub", wrap=True))
        t.set_margin_start(8)
        t.set_hexpand(True)
        c.set_child(t)
        c.add_css_class("choice")
        c.set_active(on)
        return c

    def default_pc_name(self, p, chk):
        return re.sub(r"[^A-Z0-9-]", "", (p.get("pc") or (chk or {}).get("pc") or os.uname().nodename.split(".")[0]).upper())[:15] or "WIN11-PC"

    def check_names(self, u, name):
        why = ("is empty" if not u else "is longer than 20 characters" if len(u) > 20 else
               "can't use " + " ".join(sorted(w11c.BAD_USER)) if set(u) & w11c.BAD_USER else
               "is a name Windows keeps for itself" if u.lower() in w11c.RESERVED or u.endswith(".") else "")
        if why:
            return f"That account name {why}."
        if not re.fullmatch(r"[A-Z0-9-]{1,15}", name) or name.isdigit():
            return "Computer name: up to 15 letters, numbers or dashes, and not only numbers."
        return None

    def theme_dropdown(self, p):
        keys = [k for k, _ in w11c.THEMES]
        cur = (p.get("theme") or "nord").lower()
        idx = keys.index(cur) if cur in keys else 0
        items = [(title, f"{k} {title}") for k, title in w11c.THEMES]
        return self.dropdown(items, idx), keys

    def bar_dropdown(self, p):
        keys = [k for k, _, _ in w11c.BAR_LAYOUTS]
        cur = p.get("barLayout") or "native-top"
        idx = keys.index(cur) if cur in keys else 0
        items = [(f"{title}  —  {desc}", f"{k} {title} {desc}") for k, title, desc in w11c.BAR_LAYOUTS]
        return self.dropdown(items, idx), keys

    def region_dropdown(self, p):
        locs = w11c.DATA["locales"]                      # [[code, English name], ...]
        lang = os.environ.get("LANG", "en_GB.UTF-8").split(".")[0].replace("_", "-").lower()
        want = (p.get("locale") or lang).lower()
        li = next((i for i, (n, _) in enumerate(locs) if n.lower() == want), next((i for i, (n, _) in enumerate(locs) if n.lower() == "en-gb"), 0))
        return self.dropdown([f"{e}  ({n})" for n, e in locs], li), locs

    def tz_dropdown(self, p):
        iana = w11c.linux_tz()
        tzs = sorted(set(w11c.DATA["tz"].values()))
        wtz = p.get("tz") or w11c.DATA["tz"].get(iana) or "UTC"
        cities = {}
        big = ("Europe/", "America/", "Asia/", "Australia/", "Africa/")
        for z, w in sorted(w11c.DATA["tz"].items(), key=lambda kv: (not kv[0].startswith(big), kv[0])):
            c = z.split("/")[-1].replace("_", " ")
            if "/" in z and not z.startswith("Etc/") and c not in cities.setdefault(w, []):
                cities[w].append(c)
        # shows a few cities; searching finds any of them (type london, berlin, ...)
        d = self.dropdown([(w + (f"  ·  {', '.join(cities[w][:3])}" if cities.get(w) else ""), w + " " + " ".join(cities.get(w, [])))
                           for w in tzs], tzs.index(wtz) if wtz in tzs else 0)
        return d, tzs, iana

    def drive_list(self, other, chk):
        if not other:
            return [dict(d, sizeGB=w11c.gb(d["size"]), windows=False) for d in w11c.disks()]
        # the other PC's drives, as its own Windows named them (the same names the installer on the stick sees)
        return [{"model": str(d.get("model", "")), "bus": str(d.get("bus", "")), "sizeGB": int(d.get("sizeGB") or 0), "linux": False,
                 "windows": bool(d.get("windows"))} for d in ((chk or {}).get("disks") or []) if d.get("model") and d.get("sizeGB")]

    def drive_text(self, d, other):
        size = f"{d['sizeGB']} GB" if other else human(d["size"])
        return f"{d['model']}  ·  {size}  ·  {d['bus']}" + ("  ·  Windows is on it now" if d.get("windows") else "") + \
            ("  ·  this Linux is on it now" if d.get("linux") else "")

    # ------------------------------------------------ Your PC
    def open_pc(self, note=None):
        b = self.pc_box
        clear(b)
        p = load_profile()
        b.append(lbl("Your PC", "sheet-title"))
        b.append(lbl(note or "How the next USB stick sets Windows up. Saved next to the app, so you only do this once.", "sheet-sub", wrap=True))

        other = Gtk.Switch(valign=Gtk.Align.CENTER)
        other.set_active(p.get("forOtherPc", has_battery() and not p.get("disk")))
        b.append(hbox(14, vbox(1, lbl("The stick is for another PC", "item-title"),
                                lbl("Building on this laptop for your desktop? Turn this on. This PC's drives, screens and "
                                    "drivers are left out; the other PC's check below fills them in.", "item-sub", wrap=True)), other))
        b.get_last_child().get_first_child().set_hexpand(True)
        chk = load_check()
        other_box = vbox(6, cls="panel")
        if chk:
            other_box.append(lbl(check_summary(chk), "row-val", wrap=True))
            for w in chk.get("warnings") or []:
                other_box.append(lbl("! " + str(w), "warn", wrap=True))
            if chk.get("dbx2011Revoked") and not chk.get("db2023"):
                other_box.append(lbl("That PC revoked the 2011 certificate but doesn't trust the 2023 one, so no Windows stick can start "
                                     "with Secure Boot on. Update its firmware (BIOS) first, then check it again.", "bad", wrap=True))
        else:
            other_box.append(lbl("Not checked yet. For a stick that fits that PC first time (its drive, its network and storage "
                                 "drivers, its Secure Boot), run Check This PC.cmd from this kit on that PC while it still has "
                                 "Windows. It changes nothing and saves pc-check.json, on any USB stick that's plugged in too.",
                                 "muted", wrap=True))
        other_box.append(hbox(10, spacer(), btn("Read the other PC's check…", "small", lambda: self.import_check(other.get_active()))))
        b.append(other_box)

        g = Gtk.Grid(column_spacing=16, row_spacing=6, column_homogeneous=True)
        user = Gtk.Entry(text=p.get("user") or os.environ.get("USER", ""))
        host = re.sub(r"[^A-Z0-9-]", "", (p.get("pc") or (chk or {}).get("pc") or os.uname().nodename.split(".")[0]).upper())[:15] or "WIN11-PC"
        pc = Gtk.Entry(text=host)
        pc.set_max_length(15)
        g.attach(lbl("Account name", "field-label"), 0, 0, 1, 1)
        g.attach(lbl("Computer name", "field-label"), 1, 0, 1, 1)
        g.attach(user, 0, 1, 1, 1)
        g.attach(pc, 1, 1, 1, 1)

        locs = w11c.DATA["locales"]                      # [[code, English name], ...]
        lang = os.environ.get("LANG", "en_GB.UTF-8").split(".")[0].replace("_", "-").lower()
        want = (p.get("locale") or lang).lower()
        li = next((i for i, (n, _) in enumerate(locs) if n.lower() == want), next((i for i, (n, _) in enumerate(locs) if n.lower() == "en-gb"), 0))
        region = self.dropdown([f"{e}  ({n})" for n, e in locs], li)
        iana = w11c.linux_tz()
        tzs = sorted(set(w11c.DATA["tz"].values()))
        wtz = p.get("tz") or w11c.DATA["tz"].get(iana) or "UTC"
        cities = {}
        big = ("Europe/", "America/", "Asia/", "Australia/", "Africa/")
        for z, w in sorted(w11c.DATA["tz"].items(), key=lambda kv: (not kv[0].startswith(big), kv[0])):
            c = z.split("/")[-1].replace("_", " ")
            if "/" in z and not z.startswith("Etc/") and c not in cities.setdefault(w, []):
                cities[w].append(c)
        # shows a few cities; searching finds any of them (type london, berlin, ...)
        tz = self.dropdown([(w + (f"  ·  {', '.join(cities[w][:3])}" if cities.get(w) else ""), w + " " + " ".join(cities.get(w, [])))
                            for w in tzs], tzs.index(wtz) if wtz in tzs else 0)
        g.attach(lbl("Region (formats, keyboard, Windows language)", "field-label"), 0, 2, 1, 1)
        g.attach(lbl(f"Time zone (this PC is on {iana})", "field-label", ellipsize=True), 1, 2, 1, 1)
        g.attach(region, 0, 3, 1, 1)
        g.attach(tz, 1, 3, 1, 1)
        for w in (g.get_child_at(0, 2), g.get_child_at(1, 2), g.get_child_at(0, 0), g.get_child_at(1, 0)):
            w.set_margin_top(8)
        b.append(g)

        curd = p.get("disk") or {}
        pick0 = "Let me choose in Windows Setup (nothing is erased by itself)"
        pick_auto = "Auto-pick on target PC (scans internal drives, favours NVMe)"
        # this PC's drives
        ds = [dict(d, sizeGB=w11c.gb(d["size"])) for d in w11c.disks()]
        sel_here = 1 if curd.get("auto") == "nvme" else next(
            (i + 2 for i, d in enumerate(ds) if d["model"] == curd.get("model") and d["sizeGB"] == int(curd.get("sizeGB") or 0)), 0)
        disk_here = self.dropdown([pick0, pick_auto] + [f"{d['model']}  ·  {human(d['size'])}  ·  {d['bus']}" + ("  ·  this Linux is on it now" if d["linux"] else "")
                                                        for d in ds], sel_here)
        # the other PC's drives, as its own Windows named them (the same names the installer on the stick sees)
        dso = [{"model": str(d.get("model", "")), "bus": str(d.get("bus", "")), "sizeGB": int(d.get("sizeGB") or 0), "linux": False,
                "windows": bool(d.get("windows"))} for d in ((chk or {}).get("disks") or []) if d.get("model") and d.get("sizeGB")]
        sel_other = 1 if curd.get("auto") == "nvme" else next(
            (i + 2 for i, d in enumerate(dso) if d["model"] == curd.get("model") and d["sizeGB"] == int(curd.get("sizeGB") or 0)),
            (1 if not curd else 0))
        disk_other = self.dropdown([pick0, pick_auto] + [f"{d['model']}  ·  {d['sizeGB']} GB  ·  {d['bus']}" + ("  ·  Windows is on it now" if d["windows"] else "")
                                                         for d in dso], sel_other)
        disk_l = lbl("Install onto", "field-label")
        disk_l.set_margin_top(8)
        disk_warn = lbl("", "warn", wrap=True)
        erase_linux = Gtk.Entry(placeholder_text="Type ERASE LINUX")
        b.append(disk_l)
        b.append(disk_here)
        b.append(disk_other)
        b.append(disk_warn)
        b.append(erase_linux)

        mons_here = w11c.monitors()
        mons_other = [str(m) for m in ((chk or {}).get("monitors") or [])]
        keep = "Keep Windows' own arrangement"
        mon_here = self.dropdown([keep] + mons_here, (mons_here.index(p["mainScreen"]) + 1) if p.get("mainScreen") in mons_here else 0)
        mon_other = self.dropdown([keep] + mons_other, (mons_other.index(p["mainScreen"]) + 1) if p.get("mainScreen") in mons_other else 0)
        mon_l = lbl("Main screen", "field-label")
        mon_l.set_margin_top(8)
        b.append(mon_l)
        b.append(mon_here)
        b.append(mon_other)

        def cur():
            """(drive list, drive dropdown, monitor list, monitor dropdown) for the PC the stick is for"""
            o = other.get_active()
            return (dso, disk_other, mons_other, mon_other) if o else (ds, disk_here, mons_here, mon_here)

        def sync(*_):
            o = other.get_active()
            other_box.set_visible(o)
            dl, disk, ml, mon = cur()
            disk_here.set_visible(not o)
            disk_other.set_visible(o)
            mon_here.set_visible(not o and len(mons_here) > 1)
            mon_other.set_visible(o and len(mons_other) > 1)
            mon_l.set_visible(len(ml) > 1)
            k = disk.get_selected()
            d = dl[k - 2] if k >= 2 else None
            erase_linux.set_visible(bool(d and d["linux"]))
            disk_warn.remove_css_class("muted")
            disk_warn.add_css_class("warn")
            if k == 1:
                disk_warn.set_text("When the stick boots on the target PC, it scans internal drives (never USB sticks), favours NVMe "
                                   "(then RAID/SCSI, then SATA), and shows a 10-second countdown with the exact drive before erasing it.")
            elif d and d.get("windows"):
                disk_warn.set_text("Windows is on this drive on that PC now. Everything on it is erased when the stick boots "
                                   "(10 second countdown to stop it). Back up anything you want to keep first.")
            elif d and d["linux"]:
                disk_warn.set_text("This is the drive the Linux you're using now is on. Installing Windows there erases this Linux.")
            elif d:
                disk_warn.set_text("Everything on the picked drive is erased when the stick boots (10 second countdown to stop it).")
            else:
                disk_warn.remove_css_class("warn")
                disk_warn.add_css_class("muted")
                disk_warn.set_text("You pick the drive in Windows Setup. Nothing is erased by itself.")
        other.connect("notify::active", sync)
        disk_here.connect("notify::selected", sync)
        disk_other.connect("notify::selected", sync)
        sync()

        dk = lbl("Desktop & smart features", "section")
        dk.set_margin_top(12)
        b.append(dk)
        bar_dd, bar_keys = self.bar_dropdown(p)
        b.append(lbl("Status bar layout", "field-label"))
        b.append(bar_dd)
        srgb = self.check_tile("SignalRGB theme sync", "Sync RGB lighting to the active desktop theme", bool(p.get("signalRgbSync", False)))
        dict_t = self.check_tile("Offline voice dictation (AltGr)", "Handy offline Whisper/Parakeet dictation", bool(p.get("dictation", False)))
        fg = Gtk.Grid(column_spacing=12, row_spacing=10, column_homogeneous=True)
        fg.attach(srgb, 0, 0, 1, 1)
        fg.attach(dict_t, 1, 0, 1, 1)
        b.append(fg)

        err = lbl("", "bad", wrap=True)
        b.append(err)

        def save():
            u = user.get_text().strip()
            why = ("is empty" if not u else "is longer than 20 characters" if len(u) > 20 else
                   "can't use " + " ".join(sorted(w11c.BAD_USER)) if set(u) & w11c.BAD_USER else
                   "is a name Windows keeps for itself" if u.lower() in w11c.RESERVED or u.endswith(".") else "")
            if why:
                err.set_text(f"That account name {why}.")
                return
            name = pc.get_text().strip().upper()
            if not re.fullmatch(r"[A-Z0-9-]{1,15}", name) or name.isdigit():
                err.set_text("Computer name: up to 15 letters, numbers or dashes, and not only numbers.")
                return
            o = other.get_active()
            dl, disk, ml, mon = cur()
            k = disk.get_selected()
            dsk = None
            if k == 1:
                dsk = {"auto": "nvme"}
            elif k >= 2:
                d = dl[k - 2]
                if len([x for x in dl if x["model"] == d["model"] and x["bus"] == d["bus"]]) > 1:
                    err.set_text("Two drives here have that exact model, so the installer couldn't tell them apart. Pick 'Auto-pick' or 'Let me choose in Windows Setup'.")
                    return
                if d["linux"] and erase_linux.get_text().strip().upper() != "ERASE LINUX":
                    err.set_text("Type ERASE LINUX to really install onto the drive this Linux is on, or pick another drive.")
                    return
                dsk = {"model": d["model"], "bus": d["bus"], "sizeGB": d["sizeGB"]}
            loc = locs[region.get_selected()][0]
            out = dict(p)
            out.update({"user": u, "pc": name, "locale": loc, "tz": tzs[tz.get_selected()],
                        "mainScreen": "" if mon.get_selected() == 0 or mon.get_selected() > len(ml) else ml[mon.get_selected() - 1],
                        "barLayout": bar_keys[bar_dd.get_selected()],
                        "signalRgbSync": srgb.get_active(),
                        "dictation": dict_t.get_active(),
                        "forOtherPc": o})
            geo = w11c.DATA["geo"].get(loc.split("-")[-1].upper())
            if geo:
                out["geo"] = geo
            out.pop("disk", None)
            if dsk:
                out["disk"] = dsk
            json.dump(out, open(PROFILE, "w", encoding="utf-8"), indent=2)
            then, self.after_profile = self.after_profile, None
            self.go("home")
            if then:
                then()

        def cancel():
            self.after_profile = None
            self.go("home")
        row = hbox(12, spacer(), btn("Cancel", "btn-plain", cancel), btn("Save", "btn-acc", save))
        row.set_margin_top(10)
        b.append(row)
        self.go("pc")
        user.grab_focus()

    def import_check(self, keep_other=True, then=None):
        # Check This PC.cmd also saves the file on every plugged-in stick: look there first, like the Windows app
        import glob
        u = os.environ.get("USER", "")
        found = [f for pat in (f"/run/media/{u}/*/pc-check.json", f"/media/{u}/*/pc-check.json", "/mnt/*/pc-check.json",
                               f"/run/media/{u}/*/*/pc-check.json", f"/media/{u}/*/*/pc-check.json")
                 for f in glob.glob(pat)]
        cur = os.path.getmtime(PC_CHECK) if os.path.exists(PC_CHECK) else 0
        found = sorted((f for f in found if os.path.getmtime(f) > cur), key=os.path.getmtime, reverse=True)
        if found and self.read_check_file(found[0], then):
            return
        d = Gtk.FileDialog(title="Read the other PC's check (pc-check.json)")
        f = Gtk.FileFilter()
        f.set_name("pc-check.json")
        f.add_pattern("*.json")
        fl = Gio.ListStore.new(Gtk.FileFilter)
        fl.append(f)
        d.set_filters(fl)

        def done(dlg, res):
            try:
                src = dlg.open_finish(res).get_path()
            except (GLib.Error, AttributeError):
                return                      # closed the picker
            if not self.read_check_file(src, then):
                self.message("That isn't a PC check", [("Pick the pc-check.json that Check This PC.cmd saved on the other PC.", "row-val")])
        d.open(self, None, done)

    def read_check_file(self, src, then):
        try:
            c = json.load(open(src, encoding="utf-8-sig"))
            assert isinstance(c, dict) and isinstance(c.get("disks"), list) and "hwids" in c
        except (OSError, ValueError, AssertionError):
            return False
        json.dump(c, open(PC_CHECK, "w", encoding="utf-8"), indent=2)
        p = load_profile()
        if not p.get("forOtherPc"):
            p.pop("disk", None)
            p["mainScreen"] = ""
        p["forOtherPc"] = True
        json.dump(p, open(PROFILE, "w", encoding="utf-8"), indent=2)
        if then:
            then()
        else:
            self.open_pc(note=f"Read the check from {c.get('pc', 'the other PC')}. Pick the drive Windows goes on, then Save.")
        return True

    def dropdown(self, items, sel):
        """A searchable list; an item is a string, or (what it shows, what searching matches)."""
        items = [i if isinstance(i, tuple) else (i, i) for i in items]
        d = Gtk.DropDown.new_from_strings([f"{a}\t{b}" for a, b in items])
        d.set_enable_search(True)
        d.set_expression(Gtk.PropertyExpression.new(Gtk.StringObject, None, "string"))
        f = Gtk.SignalListItemFactory()
        f.connect("setup", lambda _f, li: li.set_child(lbl("", ellipsize=True)))
        f.connect("bind", lambda _f, li: li.get_child().set_text(li.get_item().get_string().split("\t", 1)[0]))
        d.set_factory(f)
        try:
            d.set_search_match_mode(Gtk.StringFilterMatchMode.SUBSTRING)
        except AttributeError:      # GTK before 4.12
            pass
        d.set_selected(max(0, sel))
        return d

    def extras_grid(self, ex):
        """The custom-install tiles (Discord, Spotify); returns (grid, {key: tile})."""
        g = Gtk.Grid(column_spacing=12, row_spacing=10, column_homogeneous=True)
        tiles = {}
        for i, (k, name, sub) in enumerate(w11c.EXTRAS):
            t = self.check_tile(name, sub, k in ex)
            g.attach(t, i % 2, i // 2, 1, 1)
            tiles[k] = t
        return g, tiles

    def check_tile(self, title, sub, on):
        c = Gtk.CheckButton()
        c.set_active(on)
        t = vbox(1, lbl(title, "item-title section"), lbl(sub, "item-sub", wrap=True))
        t.set_margin_start(8)
        c.set_child(t)          # the whole tile is the checkbox, like the Windows app
        c.add_css_class("check-tile")
        c._check = c
        return c

    # ------------------------------------------------ Auto-configured apps (dedicated page, separate from Winget store)
    def open_auto_apps(self):
        b = self.auto_apps_box
        clear(b)
        p = load_profile()
        chk = load_check() if p.get("forOtherPc") else None
        b.append(lbl("Auto-configured apps", "sheet-title"))
        b.append(lbl("These apps receive full automatic setup on first boot — GPU encoder & Replay Buffer for OBS, themes for Spotify, Sunbird for Discord, Java runtimes for Minecraft, and hardware peripheral tools.",
                     "sheet-sub", wrap=True))
        cg, tiles = self.extras_grid(p.get("extras") or [])
        b.append(cg)
        b.append(lbl("OBS Studio automatically detects NVIDIA NVENC / AMD AMF / Intel QSV, enables MKV→MP4 auto-remux, 60s Replay Buffer (Ctrl+Alt+F9), RNNoise mic filter & 3 scenes (Gaming / Desktop / BRB).",
                     "dim", wrap=True))

        recs = w11c.scan_peripherals(chk if p.get("forOtherPc") else None)
        if recs:
            ps = lbl("Detected hardware peripherals", "section")
            ps.set_margin_top(10)
            b.append(ps)
            pbox = Gtk.ListBox(selection_mode=Gtk.SelectionMode.NONE)
            pbox.add_css_class("listbox")

            def draw_recs():
                clear(pbox)
                ids = winget_ids()
                for r in recs:
                    have = r["id"] in ids
                    add = btn("✓ Added" if have else "+ Add", "btn-remove" if have else "btn-add",
                              lambda pid=r["id"], nm=r["name"]: (self.toggle_winget_quiet(pid, nm), draw_recs()))
                    pbox.append(self.item(f"{r['name']}  ({r['vendor']})", f"{r['desc']}  ·  detected: {r['device']}", add))
            draw_recs()
            b.append(pbox)

        def save():
            out = load_profile()
            out["extras"] = [k for k, c in tiles.items() if c.get_active()]
            json.dump(out, open(PROFILE, "w", encoding="utf-8"), indent=2)
            self.go("home")

        row = hbox(12, spacer(), btn("Open Winstall Winget Store", "btn-plain", lambda: (save(), self.open_apps())),
                   btn("Save", "btn-acc", save))
        row.set_margin_top(12)
        b.append(row)
        self.go("autoapps")

    # ------------------------------------------------ Your apps (winstall.app-style bulk winget picker)
    def open_apps(self, box=None, wizard=False):
        b = box or self.apps_box
        if not wizard:
            self.a_on_change = None
            clear(b)
            b.append(lbl("Winstall App Store", "sheet-title"))
            b.append(lbl("Pick apps visually or apply a 1-click pack — everything installs silently via winget at first sign-in. Supports winstall.app JSON packs and full live winget search.",
                         "sheet-sub", wrap=True))

        self.a_catalog = load_winstall_catalog()
        self.a_cat_by_id = {a["id"]: a for a in self.a_catalog.get("apps", [])}
        self.a_names = {a["id"]: a["name"] for a in self.a_catalog.get("apps", [])}
        try:
            for line in open(WINGET_TXT, encoding="utf-8-sig"):
                m = re.match(r"\s*([^#\s]+)\s*#\s*(.+)", line)
                if m:
                    self.a_names[m.group(1)] = m.group(2).strip()
        except OSError:
            pass
        self.a_cat = "All"
        self.a_query = ""
        self.a_last = []
        self.a_seq = getattr(self, "a_seq", 0)

        # Winstall cart / batch action bar
        self.a_cart_lbl = lbl("", "section")
        self.a_cart_lbl.set_hexpand(True)
        self.a_cart_lbl.set_valign(Gtk.Align.CENTER)
        self.a_btn_script = btn("View script", "small", self.show_winget_script)
        self.a_btn_import = btn("Import JSON", "small", self.import_winstall_pack)
        self.a_btn_export = btn("Export JSON", "small", self.export_winstall_pack)
        self.a_btn_clear = btn("Clear", "btn-remove", self.clear_all_winget)
        cart = hbox(8, self.a_cart_lbl, self.a_btn_script, self.a_btn_import, self.a_btn_export, self.a_btn_clear, cls="cart-bar")
        b.append(cart)

        # 1-click preset packs row
        if self.a_catalog.get("presets"):
            self.a_presets_box = Gtk.FlowBox(selection_mode=Gtk.SelectionMode.NONE, homogeneous=False,
                                             column_spacing=8, row_spacing=6, max_children_per_line=4)
            b.append(vbox(4, lbl("1-click packs", "panel-title"), self.a_presets_box))
        else:
            self.a_presets_box = None

        # Search bar + direct winget ID button
        q = Gtk.Entry(placeholder_text="Filter curated apps or search 8,000+ winget packages (e.g. firefox, obs, Valve.Steam)")
        q.set_hexpand(True)
        self.a_entry = q
        sb = btn("Search", "btn-acc", lambda: None)
        b.append(hbox(10, q, sb))

        # Category filter pills
        self.a_pills_box = Gtk.FlowBox(selection_mode=Gtk.SelectionMode.NONE, homogeneous=False,
                                       column_spacing=6, row_spacing=6, max_children_per_line=10)
        b.append(self.a_pills_box)

        # 2-column visual app card grid
        self.a_grid = Gtk.FlowBox(selection_mode=Gtk.SelectionMode.NONE, homogeneous=True,
                                  min_children_per_line=1, max_children_per_line=2,
                                  column_spacing=8, row_spacing=8)
        self.a_grid.set_valign(Gtk.Align.START)
        grid_h = 250 if wizard else 310
        gs = Gtk.ScrolledWindow(hscrollbar_policy=Gtk.PolicyType.NEVER, min_content_height=grid_h, max_content_height=grid_h)
        gs.set_child(self.a_grid)
        b.append(gs)

        # Live full-catalog winget search results (visible when searching >= 2 chars)
        self.a_hint = lbl("Type to search the full Microsoft winget repository (8,000+ apps).", "dim", wrap=True)
        self.a_results = Gtk.ListBox(selection_mode=Gtk.SelectionMode.NONE)
        self.a_results.add_css_class("listbox")
        rs = Gtk.ScrolledWindow(hscrollbar_policy=Gtk.PolicyType.NEVER, min_content_height=150, max_content_height=170)
        rs.set_child(self.a_results)
        self.a_live_box = vbox(6, lbl("Full winget repository results", "panel-title"), self.a_hint, rs)
        self.a_live_box.set_visible(False)
        b.append(self.a_live_box)

        # Selected apps list (quick remove) + custom installer files
        self.a_added_t = lbl("", "section")
        b.append(self.a_added_t)
        self.a_added = Gtk.ListBox(selection_mode=Gtk.SelectionMode.NONE)
        self.a_added.add_css_class("listbox")
        b.append(self.a_added)

        self.a_inst_t = lbl("", "section")
        self.a_inst_t.set_hexpand(True)
        b.append(hbox(10, self.a_inst_t, btn("Add installer file", "small", self.add_installer)))
        self.a_inst = Gtk.ListBox(selection_mode=Gtk.SelectionMode.NONE)
        self.a_inst.add_css_class("listbox")
        b.append(self.a_inst)

        if not wizard:
            row = hbox(12, spacer(), btn("Open Apps folder", "btn-plain", lambda: (os.makedirs(APPS, exist_ok=True), open_path(APPS))),
                       btn("Done", "btn-acc", lambda: self.go("home")))
            row.set_margin_top(10)
            b.append(row)

        def go(*_):
            txt = q.get_text().strip()
            self.a_query = txt
            self.draw_winstall_grid()
            self.search_apps(txt)

        q.connect("activate", go)
        sb.connect("clicked", go)
        if getattr(self, "a_timer", None):
            GLib.source_remove(self.a_timer)
        self.a_timer = None

        def typed(*_):
            self.a_query = q.get_text().strip()
            self.draw_winstall_grid()
            if self.a_timer:
                GLib.source_remove(self.a_timer)
            self.a_timer = GLib.timeout_add(300, lambda: (setattr(self, "a_timer", None), self.search_apps(self.a_query), False)[-1])

        q.connect("changed", typed)
        self.refresh_winstall_ui()
        if not wizard:
            self.go("apps")
        q.grab_focus()
        threading.Thread(target=self.winget.fetch, daemon=True).start()   # warm the index while you type

    def refresh_winstall_ui(self):
        self.draw_winstall_presets()
        self.draw_winstall_pills()
        self.draw_winstall_grid()
        self.draw_added()

    def draw_winstall_presets(self):
        if not getattr(self, "a_presets_box", None):
            return
        clear(self.a_presets_box)
        ids = set(winget_ids())
        bmap = builtin_winget_map()
        for pr in self.a_catalog.get("presets", []):
            papps = [pid for pid in pr.get("apps", []) if pid.lower() not in bmap]
            all_on = bool(papps) and all(pid in ids for pid in papps)
            prefix = "✓ " if all_on else "+ "
            pb = btn(f"{prefix}{pr['name']} ({len(papps)})", "preset preset-on" if all_on else "preset",
                     lambda papps=papps: self.toggle_preset(papps), sens=bool(papps))
            pb.set_tooltip_text(pr.get("desc", ""))
            self.a_presets_box.append(pb)

    def draw_winstall_pills(self):
        if not getattr(self, "a_pills_box", None):
            return
        clear(self.a_pills_box)
        ids = winget_ids()
        cats = ["All", f"Selected ({len(ids)})"] + list(self.a_catalog.get("categories", []))
        for c in cats:
            key = "Selected" if c.startswith("Selected (") else c
            on = (self.a_cat == key)
            pb = btn(c, "pill pill-on" if on else "pill", lambda key=key: self.set_winstall_cat(key))
            self.a_pills_box.append(pb)

    def set_winstall_cat(self, cat):
        self.a_cat = cat
        self.draw_winstall_pills()
        self.draw_winstall_grid()

    def draw_winstall_grid(self):
        if not getattr(self, "a_grid", None):
            return
        clear(self.a_grid)
        ids = winget_ids()
        id_set = set(ids)
        bmap = builtin_winget_map()
        q = (getattr(self, "a_query", "") or "").lower()
        apps = list(self.a_catalog.get("apps", []))
        if self.a_cat == "Selected":
            # Include both curated and custom selected apps
            items = []
            for pid in ids:
                if pid in self.a_cat_by_id:
                    items.append(self.a_cat_by_id[pid])
                else:
                    items.append({"id": pid, "name": self.a_names.get(pid, pid), "cat": "Custom", "desc": "Queued via winget"})
        else:
            items = [a for a in apps if self.a_cat == "All" or a.get("cat") == self.a_cat]

        if q:
            items = [a for a in items if q in a["name"].lower() or q in a["id"].lower()
                     or q in a.get("desc", "").lower() or q in a.get("cat", "").lower()]

        for a in items:
            pid, name = a["id"], a["name"]
            bi = bmap.get(pid.lower())
            on = (not bi) and (pid in id_set)
            head = hbox(6, lbl(name, "wcard-name", ellipsize=True))
            head.get_first_child().set_hexpand(True)
            head.append(lbl(a.get("cat", ""), "wcard-cat"))
            if bi:
                head.append(lbl(bi, "wcard-lock"))
            elif on:
                head.append(lbl("✓ Added", "wcard-check"))
            card_body = vbox(3, head, lbl(a.get("desc", ""), "wcard-desc", ellipsize=True), lbl(pid, "wcard-id", ellipsize=True))
            card = Gtk.Button()
            card.set_child(card_body)
            card.add_css_class("wcard")
            if bi:
                card.add_css_class("wcard-builtin")
                card.set_sensitive(False)
                card.set_tooltip_text(f"{name} ({pid}) — Already included ({bi}).")
            else:
                if on:
                    card.add_css_class("wcard-on")
                card.set_tooltip_text(f"{name} ({pid})\n{a.get('desc', '')}\nClick to {'remove' if on else 'select'}")
                card.connect("clicked", lambda *_, pid=pid, name=name: self.toggle_winget(pid, name))
            self.a_grid.append(card)

        if not items:
            msg = "No selected apps yet — click any card or 1-click pack." if self.a_cat == "Selected" else \
                  f"No curated apps match '{self.a_query}'. Check the full winget results below."
            self.a_grid.append(lbl(msg, "dim", wrap=True))

    def toggle_winget(self, pid, name):
        if pid in winget_ids():
            self.remove_winget(pid)
        else:
            self.add_winget(pid, name)

    def toggle_preset(self, papps):
        bmap = builtin_winget_map()
        papps = [pid for pid in papps if pid.lower() not in bmap]
        if not papps:
            return
        ids = winget_ids()
        all_on = bool(papps) and all(pid in ids for pid in papps)
        if all_on:
            rem = set(papps)
            ids = [i for i in ids if i not in rem]
        else:
            for pid in papps:
                if pid not in ids:
                    ids.append(pid)
                    if pid in self.a_cat_by_id:
                        self.a_names[pid] = self.a_cat_by_id[pid]["name"]
        save_winget_ids(ids, self.a_names)
        self.refresh_winstall_ui()
        if self.a_last:
            self.show_results(self.a_seq, self.a_query, self.a_last, None, redraw=True)
        if getattr(self, "a_on_change", None):
            self.a_on_change()

    def clear_all_winget(self):
        if not winget_ids():
            return
        save_winget_ids([], self.a_names)
        self.refresh_winstall_ui()
        if self.a_last:
            self.show_results(self.a_seq, self.a_query, self.a_last, None, redraw=True)
        if getattr(self, "a_on_change", None):
            self.a_on_change()

    def show_winget_script(self):
        ids = winget_ids()
        script = build_winget_script(ids)
        win = Gtk.Window(transient_for=self, modal=True, title=f"Winget Bulk Install Script ({len(ids)} apps)",
                         default_width=680, default_height=420)
        tv = Gtk.TextView(editable=False, wrap_mode=Gtk.WrapMode.WORD_CHAR)
        tv.add_css_class("codebox")
        tv.get_buffer().set_text(script)
        sc = Gtk.ScrolledWindow()
        sc.set_vexpand(True)
        sc.set_child(tv)
        status = lbl(f"{len(ids)} winget package{'s' if len(ids) != 1 else ''} ready — auto-installed at first sign-in or copy to run on any Windows PC.", "dim", wrap=True)

        def copy_cmd():
            cb = Gdk.Display.get_default().get_clipboard()
            cb.set(script)
            status.set_text("Copied winget bulk script to clipboard.")

        body = vbox(10, status, sc, hbox(10, spacer(), btn("Copy script", "btn-acc", copy_cmd), btn("Close", "btn-plain", win.close)))
        body.set_margin_top(16); body.set_margin_bottom(16); body.set_margin_start(18); body.set_margin_end(18)
        win.set_child(body)
        win.present()

    def import_winstall_pack(self):
        d = Gtk.FileDialog(title="Import winstall.app JSON pack")
        f = Gtk.FileFilter()
        f.set_name("Winstall JSON packs (*.json)")
        f.add_suffix("json")
        fl = Gio.ListStore.new(Gtk.FileFilter)
        fl.append(f)
        d.set_filters(fl)

        def done(dlg, res):
            try:
                gfile = dlg.open_finish(res)
            except GLib.Error:
                return
            path = gfile.get_path() if gfile else None
            if not path:
                return
            try:
                pairs = parse_winstall_json(open(path, encoding="utf-8-sig").read())
            except (OSError, ValueError) as ex:
                self.a_cart_lbl.set_text(f"Import failed: {ex}")
                return
            if not pairs:
                self.a_cart_lbl.set_text("No valid winget IDs found in that JSON file.")
                return
            ids = winget_ids()
            bmap = builtin_winget_map()
            added, skipped = 0, 0
            for pid, name in pairs:
                if pid.lower() in bmap:
                    skipped += 1
                    continue
                if pid not in ids:
                    ids.append(pid)
                    added += 1
                if name and pid not in self.a_names:
                    self.a_names[pid] = name
            save_winget_ids(ids, self.a_names)
            self.refresh_winstall_ui()
            if getattr(self, "a_on_change", None):
                self.a_on_change()
            note = f", skipped {skipped} built-in" if skipped else ""
            self.a_cart_lbl.set_text(f"{len(ids)} apps queued  (imported +{added} from JSON{note})")

        d.open(self, None, done)

    def export_winstall_pack(self):
        ids = winget_ids()
        if not ids:
            self.a_cart_lbl.set_text("Select at least one app before exporting a pack.")
            return
        d = Gtk.FileDialog(title="Export winstall.app JSON pack", initial_name="winstall-pack.json")

        def done(dlg, res):
            try:
                gfile = dlg.save_finish(res)
            except GLib.Error:
                return
            path = gfile.get_path() if gfile else None
            if not path:
                return
            try:
                with open(path, "w", encoding="utf-8") as fh:
                    fh.write(export_winstall_json(ids, self.a_names))
                self.a_cart_lbl.set_text(f"Exported {len(ids)} apps to {os.path.basename(path)}")
            except OSError as ex:
                self.a_cart_lbl.set_text(f"Export failed: {ex}")

        d.save(self, None, done)

    def item(self, title, sub, button=None):
        r = hbox(10)
        t = vbox(1, lbl(title, "item-title", ellipsize=True), lbl(sub, "item-sub", ellipsize=True))
        t.set_hexpand(True)
        r.append(t)
        if button:
            button.set_valign(Gtk.Align.CENTER)
            r.append(button)
        return r

    def search_apps(self, q):
        clear(self.a_results)
        if len(q) < 2:
            self.a_last = []
            if getattr(self, "a_live_box", None):
                self.a_live_box.set_visible(False)
            self.a_hint.set_text("Type to search the full Microsoft winget repository (8,000+ apps).")
            return
        if getattr(self, "a_live_box", None):
            self.a_live_box.set_visible(True)
        self.a_hint.set_text(f"Searching full winget repository for {q}…")
        self.a_seq = getattr(self, "a_seq", 0) + 1
        seq = self.a_seq

        def work():
            try:
                res, e = self.winget.search(q), None
            except (OSError, sqlite3.Error) as ex:
                res, e = [], str(ex)
            GLib.idle_add(self.show_results, seq, q, res, e)
        threading.Thread(target=work, daemon=True).start()

    def show_results(self, seq, q, res, e, redraw=False):
        if seq != self.a_seq:
            return False
        clear(self.a_results)
        self.a_last = res
        ids = winget_ids()
        if e:
            self.a_hint.set_text(f"Couldn't search: {e}. If you know the exact winget ID (like Mozilla.Firefox), type it and press Enter.")
        elif redraw:
            pass
        elif not res:
            self.a_hint.set_text(f"No extra packages found for {q}.")
        else:
            self.a_hint.set_text(f"Showing {len(res)} packages from the full winget catalog:")
        if not res and re.fullmatch(r"[A-Za-z0-9][\w.+-]*\.[\w.+-]+", q):
            res = [(q, "use this exact winget ID", "")]
        bmap = builtin_winget_map()
        for pid, name, ver in res:
            bi = bmap.get(pid.lower())
            if bi:
                add = btn(bi, "btn-add", lambda: None, sens=False)
            else:
                have = pid in ids
                add = btn("✓ Added" if have else "+ Add", "btn-remove" if have else "btn-add",
                          lambda pid=pid, name=name: self.toggle_winget(pid, name))
            self.a_results.append(self.item(name, f"{pid}" + (f"  ·  {ver}" if ver else ""), add))
        return False

    def add_winget(self, pid, name):
        ids = winget_ids()
        if pid not in ids:
            ids.append(pid)
            if name and name != "use this exact winget ID":
                self.a_names[pid] = name
            save_winget_ids(ids, self.a_names)
        if self.a_last:
            self.show_results(self.a_seq, self.a_query, self.a_last, None, redraw=True)
        self.refresh_winstall_ui()
        if getattr(self, "a_on_change", None):
            self.a_on_change()

    def remove_winget(self, pid):
        save_winget_ids([i for i in winget_ids() if i != pid], self.a_names)
        if self.a_last:
            self.show_results(self.a_seq, self.a_query, self.a_last, None, redraw=True)
        self.refresh_winstall_ui()
        if getattr(self, "a_on_change", None):
            self.a_on_change()

    def draw_added(self):
        inst, ids = my_apps()
        if getattr(self, "a_cart_lbl", None):
            self.a_cart_lbl.set_text(f"{len(ids)} app{'s' if len(ids) != 1 else ''} queued for silent winget install" if ids else "Pick apps below or apply a 1-click pack")
            self.a_btn_export.set_sensitive(bool(ids))
            self.a_btn_clear.set_sensitive(bool(ids))
        self.a_added_t.set_text(f"Selected winget queue  ({len(ids)})")
        clear(self.a_added)
        for i in ids:
            self.a_added.append(self.item(self.a_names.get(i, i), f"{i}  ·  winget", btn("Remove", "btn-remove", lambda i=i: self.remove_winget(i))))
        if not ids:
            self.a_added.append(self.item("Nothing queued yet. Click any app card or 1-click pack above.", ""))
        self.a_inst_t.set_text(f"Local installer files  ({len(inst)})")
        clear(self.a_inst)
        for f in inst:
            size = human(os.path.getsize(os.path.join(APPS, f)))
            self.a_inst.append(self.item(f, f"installer file  ·  {size}", btn("Remove", "btn-remove", lambda f=f: self.remove_installer(f))))
        if not inst:
            self.a_inst.append(self.item("No local installer files. Add .exe, .msi or .msix installers you trust.", ""))

    def add_installer(self):
        d = Gtk.FileDialog(title="Add installer files")
        f = Gtk.FileFilter()
        f.set_name("Windows installers")
        for e in INSTALLER_EXT:
            f.add_suffix(e[1:])
        fl = Gio.ListStore.new(Gtk.FileFilter)
        fl.append(f)
        d.set_filters(fl)

        def done(dlg, res):
            try:
                files = dlg.open_multiple_finish(res)
            except GLib.Error:
                return
            os.makedirs(APPS, exist_ok=True)
            for i in range(files.get_n_items()):
                src = files.get_item(i).get_path()
                if src and src.lower().endswith(INSTALLER_EXT):
                    dst = os.path.join(APPS, os.path.basename(src))
                    if os.path.abspath(src) != os.path.abspath(dst):
                        shutil.copy2(src, dst)
            self.draw_added()
        d.open_multiple(self, None, done)

    def remove_installer(self, f):
        try:
            os.remove(os.path.join(APPS, f))
            if os.path.exists(os.path.join(APPS, os.path.splitext(f)[0] + ".args")):
                os.remove(os.path.join(APPS, os.path.splitext(f)[0] + ".args"))
        except OSError:
            pass
        self.draw_added()


class App(Gtk.Application):
    def __init__(self):
        super().__init__(application_id=APP_ID, flags=Gio.ApplicationFlags.HANDLES_COMMAND_LINE)
        self.win = None
        self.relaunch = None        # another copy of the app that takes over when this one closes

    def do_startup(self):
        Gtk.Application.do_startup(self)
        css = Gtk.CssProvider()
        css.load_from_string(CSS) if hasattr(css, "load_from_string") else css.load_from_data(CSS.encode())
        Gtk.StyleContext.add_provider_for_display(Gdk.Display.get_default(), css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION)
        s = Gtk.Settings.get_default()
        if s:
            s.set_property("gtk-application-prefer-dark-theme", True)

    def do_command_line(self, cl):
        args = cl.get_arguments()[1:]
        first = not self.win
        # Opening a newer copy only reaches the window that is already open, and that one would go on building
        # sticks from its own older files. So this window makes way, unless it is in the middle of something.
        copy = next((a[7:] for a in args if a.startswith("--copy=")), "")
        args = [a for a in args if not a.startswith("--copy=")]
        here, _, ver = copy.partition("|")
        if self.win and copy and (here, ver) != (HERE, VERSION) and self.win.p_state != "running":
            self.relaunch = [os.path.join(here, "app", "linux", "gui.py"), *args]
            self.quit()
            return 0
        if not self.win:
            self.win = Win(self)
        self.win.present()
        if "--from-watcher" in args:
            GLib.timeout_add(300, lambda: (self.win.start_build(from_watcher=True), False)[-1])
        elif "--download" in args:
            GLib.timeout_add(300, lambda: (self.win.start_download(), False)[-1])
        elif "--build" in args:
            GLib.timeout_add(300, lambda: (self.win.start_build(), False)[-1])
        elif "--dashboard" in args or "--home" in args:
            self.win.go("home")
        elif "--page" in args and args.index("--page") + 1 < len(args):     # for screenshots: --page pc|apps|usbcheck|setup0..6
            pg = args[args.index("--page") + 1]
            GLib.timeout_add(300, lambda: ({"pc": self.win.open_pc, "autoapps": self.win.open_auto_apps, "apps": self.win.open_apps, "usbcheck": self.win.open_usb_check,
                                            **{f"setup{i}": (lambda i=i: self.win.open_wizard(i)) for i in range(len(Win.WZ_STEPS))}}.get(pg, lambda: None)(), False)[-1])
        elif first:
            self.win.open_wizard(0)          # default opening: complete guided onboarding
        return 0


if __name__ == "__main__":
    app = App()
    code = app.run([*sys.argv, f"--copy={HERE}|{VERSION}"])
    if app.relaunch and os.path.isfile(app.relaunch[0]):
        os.execv(sys.executable, [sys.executable, "-I", *app.relaunch])
    sys.exit(code)
