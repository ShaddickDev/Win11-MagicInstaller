# Win11 Magic Install — Remote Development Status & Roadmap

This repository is the canonical source of truth for **Win11 Magic Install** (formerly Win11 Custom).
Keeping it on GitHub allows Antigravity Remote Agents (`antigravity.google`) and any Linux/Windows machine to continue development without losing progress if an OS reinstall breaks.

## Completed in v2.0.0
- Merged all 60 embedded Windows scripts/C# tools/YASB layouts from the Dec 21 Win11 Magic Install build into `app/source/` and regenerated `app/autounattend.xml` via `app/source/build.py`.
- Fixed WinPE unattended install & driver-setup failures:
  - `app/autowipe.cmd`: `drvload` `$WinPEDriver$` before `diskpart`, copy `Drivers\` and `Apps\` to `Windows\Setup\` before reboot, fallback `/ForceUnsigned` on DISM `/Add-Driver`, accept `SCSI` bus reporting for NVMe HBAs, write `X:\aw-done`, and always save `autowipe-last.log` to the USB stick.
  - `app/linux/make-usb.sh` & `app/make-usb.ps1`: fixed `.esd` mount precedence bug, upgraded `aw-start.cmd` (`v3`), fixed multi-INF & quoted `Class="SCSIAdapter"` classification into `$WinPEDriver$`, and added XML/placeholder validation before USB copy.
  - `app/linux/fetch-drivers.py` & `app/check-pc.ps1`: expanded Intel VMD (11th–15th gen / Core Ultra) & AMD RAID detection and captured USB peripherals + motherboard into `pc-check.json`.
- Upgraded Linux GTK 4 app (`./win11-magic-install`, `app/linux/gui.py`, `app/linux/w11c.py`) with 7-step guided onboarding (Welcome, Which PC, You, Drive, Desktop & Bar Style, Apps & Peripherals, Make the stick) plus a built-in **Check USB stick** diagnostics screen.

## Next Milestones
1. Rebuild the Windows 11 Pro USB stick with the fixed `v2.0.0` image and verify end-to-end unattended install on `TULIP` (checking `autowipe-last.log` if anything skips/fails).
2. Port the new 7-step onboarding wizard (Desktop & Bar style + Hardware Peripheral Scanner + USB Health Diagnostics) into the native Windows GUI (`Win11 Magic Install.exe`) for full Windows/Linux parity.
3. Add automated CI syntax/XML/build checks (GitHub Actions: `build.py`, `py_compile`, `bash -n`, `autounattend.xml` schema check, and release `.zip` packaging).
4. Optional QEMU/OVMF headless boot smoke test for `autounattend.xml` + `boot.wim` + `autowipe.cmd`.
