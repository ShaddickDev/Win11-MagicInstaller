#!/usr/bin/env python3
"""Installs Windows from a finished stick image in a virtual machine, with nobody touching it, and checks the result.

  sudo python3 scripts/test-full-install.py <stick.img> <out-dir> [--minutes 90] [--until desktop|apps|pe] [--tcg]

The machine has an empty 80 GB NVMe drive, UEFI and a network cable. The stick stays plugged in the whole time, as it
often does on a real desk. Nothing is added to the stick or to Windows for the test: progress is read from the virtual
drive while the machine runs. The out-dir gets a picture every 20 seconds (only when the screen changed), every setup
log, and result.txt. Exit code 0 means every check passed. Needs qemu-system-x86, ovmf, ntfs-3g (ntfscat) and fdisk.
"""
import argparse, hashlib, json, os, shutil, socket, subprocess, sys, time
from pathlib import Path

SCRIPTS = "Windows/Setup/Scripts"
EFI = "C12A7328-F81F-11D2-BA4B-00A0C93EC93B"
BASIC = "EBD0A0A2-B9E5-4433-87C0-68B6B72699C7"


def sh(*a):
    return subprocess.run(a, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)


class Qmp:
    def __init__(self, path):
        for _ in range(100):
            try:
                self.s = socket.socket(socket.AF_UNIX)
                self.s.connect(path)
                break
            except OSError:
                time.sleep(0.1)
        self.f = self.s.makefile("rwb")
        self.resets = 0
        self.f.readline()
        self.cmd("qmp_capabilities")

    def cmd(self, name, /, **args):
        self.f.write(json.dumps({"execute": name, "arguments": args}).encode() + b"\n")
        self.f.flush()
        while True:
            line = self.f.readline()
            if not line:
                raise EOFError
            r = json.loads(line)
            if r.get("event") == "RESET":
                self.resets += 1
            if "return" in r or "error" in r:
                return r


class Guest:
    """Reads files from the Windows partition of the running machine's drive (raw image, read only)."""
    def __init__(self, img):
        self.img = img

    def parts(self):
        try:
            return json.loads(sh("sfdisk", "-J", self.img).stdout)["partitiontable"]["partitions"]
        except (ValueError, KeyError):
            return []

    def _on(self, tool, *args):
        w = [p for p in self.parts() if p["type"] == BASIC]
        if not w:
            return None
        lo = sh("losetup", "-r", "-f", "--show", "-o", str(w[0]["start"] * 512), "--sizelimit", str(w[0]["size"] * 512), self.img).stdout.decode().strip()
        if not lo:
            return None
        try:
            r = sh(tool, "-f", *args, lo) if tool == "ntfsls" else sh(tool, "-f", lo, *args)
            return r.stdout if r.returncode == 0 else None
        finally:
            sh("losetup", "-d", lo)

    def read(self, path):
        return self._on("ntfscat", path)

    def ls(self, path):
        o = self._on("ntfsls", "-p", "/" + path)
        return [x.strip() for x in o.decode("utf-8", "replace").splitlines()] if o else []


def text(b):
    if not b:
        return ""
    if b[:2] == b"\xff\xfe":
        return b.decode("utf-16", "replace")
    return b.decode("utf-8-sig", "replace")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("stick"); ap.add_argument("out")
    ap.add_argument("--minutes", type=float, default=90)
    ap.add_argument("--until", choices=["pe", "desktop", "apps"], default="apps")
    ap.add_argument("--tcg", action="store_true", help="no hardware virtualisation: many times slower")
    ap.add_argument("--memory", default="5G")
    ap.add_argument("--nic", default="e1000e", help="the network card's model")
    ap.add_argument("--internet", choices=["yes", "later", "no"], default="yes",
                    help="later: the cable goes in once setup has finished without it; no: never")
    a = ap.parse_args()
    if a.internet == "no" and a.until == "apps":
        a.until = "desktop"             # the apps can't come without internet
    out = Path(a.out); shutil.rmtree(out, ignore_errors=True); (out / "screens").mkdir(parents=True); (out / "logs").mkdir()
    disk = str(out / "disk.img")
    subprocess.run(["truncate", "-s", "80G", disk], check=True)
    shutil.copy("/usr/share/OVMF/OVMF_VARS_4M.fd", out / "vars.fd")
    sock = str(out / "qmp.sock")
    net = ["-netdev", "user,id=n", "-device", f"{a.nic},netdev=n,id=cable"]
    q = subprocess.Popen(["qemu-system-x86_64", "-machine", "q35", "-m", a.memory, "-smp", str(os.cpu_count()),
                          *(["-accel", "tcg,thread=multi,tb-size=1024", "-cpu", "Nehalem"] if a.tcg else ["-accel", "kvm", "-cpu", "host,hv_relaxed,hv_vapic,hv_spinlocks=0x1fff,hv_time"]),
                          "-drive", "if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd",
                          "-drive", f"if=pflash,format=raw,file={out}/vars.fd",
                          "-drive", f"file={disk},if=none,id=d,format=raw,discard=unmap,cache=unsafe", "-device", "nvme,drive=d,serial=W11MTEST",
                          "-device", "qemu-xhci", "-drive", f"file={a.stick},if=none,id=u,format=raw,cache=unsafe", "-device", "usb-storage,drive=u,removable=on",
                          "-device", "usb-tablet", *net, "-rtc", "base=localtime", "-display", "none", "-vga", "std",
                          "-qmp", f"unix:{sock},server,nowait"], stderr=open(out / "qemu.log", "w"))
    m = Qmp(sock); g = Guest(disk)
    if a.internet != "yes":
        m.cmd("set_link", name="cable", up=False)
    t0 = time.time(); plugged = a.internet == "yes"; last_pic = ""; last_step = ""; seen = {}; state = "installer"
    log = open(out / "timeline.txt", "w")

    def note(s):
        line = f"{(time.time() - t0) / 60:6.1f} min  {s}"
        print(line, flush=True); log.write(line + "\n"); log.flush()

    n = 0; polled = 0
    try:
        while time.time() - t0 < a.minutes * 60:
            time.sleep(5)
            if q.poll() is not None:
                note("the virtual machine stopped by itself"); break
            if time.time() - polled < 20:
                continue
            polled = time.time()
            png = str(out / "now.png")
            m.cmd("screendump", filename=png, format="png")
            h = hashlib.md5(open(png, "rb").read()).hexdigest()
            if h != last_pic:
                last_pic = h; n += 1
                shutil.copy(png, out / "screens" / f"{n:04d}-{int(time.time() - t0):05d}s.png")
            if m.resets != seen.get("resets", 0):
                note(f"restart {m.resets}"); seen["resets"] = m.resets
            have = set(g.ls(SCRIPTS))
            for f in ("specialize.log", "firstlogon.log", "firstlogon.done", "finish-later.log", "update.done", "watchdog.log"):
                if f in have and f not in seen:
                    seen[f] = 1; note(f"{f} appeared")
            if "progress.json" in have:
                try:
                    p = json.loads(text(g.read(f"{SCRIPTS}/progress.json")))
                    step = f"{p['steps'][-1] if p['steps'] else ''} [{p['state']}] problems={p['problems']}"
                    if step != last_step:
                        last_step = step; note(step)
                except (ValueError, KeyError, IndexError, TypeError):
                    pass
            if "firstlogon.done" in have:
                state = "desktop"
                if a.until == "desktop" and "Finished" in last_step:
                    time.sleep(30); break
                if not plugged and a.internet == "later" and "Finished" in last_step:
                    plugged = True; m.cmd("set_link", name="cable", up=True); note("network cable plugged in")
                if "later.json" not in have:
                    state = "apps"; note("the background part has finished"); time.sleep(20); break
            if a.until == "pe" and m.resets:
                break
        note(f"stopping, reached: {state}")
        if a.until != "pe":
            m.cmd("send-key", keys=[{"type": "qcode", "data": "shift"}])        # the screen may have gone off by itself
            time.sleep(10)
            m.cmd("screendump", filename=str(out / "screens" / "final.png"), format="png")
            m.cmd("system_powerdown")
            try:
                q.wait(120)
            except subprocess.TimeoutExpired:
                note("Windows did not shut down in 2 minutes; switched off")
    except EOFError:
        note("lost the virtual machine")
    finally:
        if q.poll() is None:
            q.kill(); q.wait()

    bad = []

    def check(ok, what):
        print(("ok    " if ok else "FAIL  ") + what)
        (out / "result.txt").open("a").write(("ok    " if ok else "FAIL  ") + what + "\n")
        if not ok:
            bad.append(what)

    types = [p["type"] for p in g.parts()]
    check(types.count(EFI) == 1 and types.count(BASIC) == 1, "one EFI and one Windows partition")
    logs = {f"{SCRIPTS}/{f}" for f in g.ls(SCRIPTS) if f.rsplit(".", 1)[-1] in ("log", "done", "txt", "json", "err")}
    logs |= {"Windows/Panther/autowipe.log", "Windows/Panther/setupact.log", "Windows/Panther/setuperr.log", "Windows/Panther/UnattendGC/setupact.log",
             "Users/Test/Desktop/SETUP-PROBLEMS.txt", "Users/Test/AppData/Local/userphase.log", "Users/Test/.config/desktop-theme/bar.log"}
    for f in sorted(logs):
        b = g.read(f)
        if b is not None:
            (out / "logs" / f.replace("/", "_")).write_bytes(b)
    check("autowipe finished OK" in text(g.read("Windows/Panther/autowipe.log")), "Windows was copied and made bootable")
    if a.until != "pe":
        have = g.ls(SCRIPTS)
        check("specialize.ps1 finished" in text(g.read(f"{SCRIPTS}/specialize.log")), "the settings part ran to its end")
        check("firstlogon.done" in have, "the first sign-in setup finished")
        check("stepping in" not in text(g.read(f"{SCRIPTS}/watchdog.log")), "the watchdog never had to step in")
        for exe in ("Bar", "WM", "Launcher", "Menu", "Setup"):
            check(f"Win11 Magic Install {exe}.exe" in have, f"{exe} is there")
        check("JetBrainsMonoNerdFont-Regular.ttf" in g.ls("Windows/Fonts"), "the desktop's icon font is there")
        prob = text(g.read("Users/Test/Desktop/SETUP-PROBLEMS.txt")).strip()
        if a.until == "apps":
            check(state == "apps", "the apps and updates finished")
        if a.internet == "no":
            check(len(prob.splitlines()) == 1 and prob.startswith("No internet during setup"), "the only problem reported is the missing internet")
            prob = ""
        check(not prob, "no SETUP-PROBLEMS.txt" + (":\n        " + "\n        ".join(prob.splitlines()) if prob else ""))
    print(f"\n{len(bad)} check(s) failed" if bad else "\nEvery check passed.")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
