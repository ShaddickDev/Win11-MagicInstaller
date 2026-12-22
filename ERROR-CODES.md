# Install error codes

When the install from the USB stick stops, the window shows a code such as `W11M-E303`, and the stick gets two files:

- `autowipe-error.txt`: a report with the code, the step, the drive, what was on it before and the full log. **Paste this to an AI.**
- `autowipe-last.log`: the log on its own.

If the stick can't be written to, both are in `X:\` until the PC restarts (Shift+F10 opens a command prompt).

The codes are set in `app/autowipe.cmd` (`:explain`).

## The script itself

| Code | Problem | What to try |
|---|---|---|
| `W11M-E000` | The install script crashed before the drive was touched. | This is a bug in autowipe.cmd, not your PC. |
| `W11M-E001` | The install script crashed after erasing had started. | This is a bug in autowipe.cmd, not your PC. |

## Before a drive is chosen: the stick or how it was started

| Code | Problem | What to try |
|---|---|---|
| `W11M-E101` | This PC started the stick in legacy BIOS mode, not UEFI. | Restart, open the boot menu and pick the stick's UEFI: entry. |
| `W11M-E102` | The stick has no Windows image on it. | Rebuild the stick in the Win11 Magic Install app. |
| `W11M-E103` | Windows 11 Pro isn't in the stick's image. | Rebuild the stick in the Win11 Magic Install app. |

## Finding the drive

| Code | Problem | What to try |
|---|---|---|
| `W11M-E201` | Windows Setup can't see any drive except the USB stick. | Turn off Intel VMD/RST or RAID in the BIOS, or rebuild the stick after running Check This PC.cmd so storage drivers are included. Check the drive is seated. |
| `W11M-E202` | The internal drives found are too small or not usable. Windows needs 64 GB. | Fit a bigger drive, or check Intel VMD/RAID in the BIOS if one is missing. |
| `W11M-E203` | The drive picked in the app isn't in this PC. | Choose a drive yourself, or rebuild the stick for this PC. |
| `W11M-E204` | More than one drive matches the one picked in the app. | Choose the drive yourself. |
| `W11M-E205` | No drive, or incomplete drive details, were saved on the stick. | Choose the drive yourself, or pick one in the app and rebuild the stick. |
| `W11M-E206` | This stick has installed Windows once already. | Choose the drive yourself, or delete autowipe.done from the stick. |

## Partitioning and formatting

| Code | Problem | What to try |
|---|---|---|
| `W11M-E301` | The drive could not be cleaned. | Turn the PC fully off and on, then try again. If it repeats, try another drive. |
| `W11M-E302` | The drive is write protected. | Remove its write protection or security lock in the BIOS or the maker's tool. A worn-out SSD also locks itself this way. |
| `W11M-E303` | The drive reported a hardware or connection error. | Reseat the drive or its cable and try again. If it repeats, the drive is probably failing. |
| `W11M-E304` | The drive disappeared during the install. | Turn the PC fully off, reseat the drive and update the BIOS. |
| `W11M-E311` | The new partitions could not be created on the drive. | Turn the PC fully off and on, then try again. If it repeats, try another drive. |
| `W11M-E312` | The partitions never showed up as volumes, so they could not be formatted. | Turn the PC fully off and on, then try again. |
| `W11M-E313` | The boot partition could not be formatted in any of 4 layouts, though the Windows partition could. | Turn the PC fully off and on, then try again. If it repeats, update the SSD firmware. |
| `W11M-E314` | The drive refused to format the Windows partition, with Windows' formatters and with ours. | Update the SSD firmware and BIOS, or try another drive. |
| `W11M-E315` | The partitions were formatted but could not be opened. | Turn the PC fully off and on, then try again. |
| `W11M-E316` | The drive refused every format. | Turn off Intel VMD/RAID in the BIOS, update the SSD firmware and turn the PC fully off and on. If it repeats, the drive is probably failing. |

## Copying Windows

| Code | Problem | What to try |
|---|---|---|
| `W11M-E401` | Copying Windows onto the drive failed three times. | Try again. If it repeats, rebuild the stick. |
| `W11M-E402` | The Windows image on the stick is damaged. | Rebuild the stick, on another USB stick if it repeats. |
| `W11M-E403` | The drive ran out of space while copying Windows. | Choose a drive of 64 GB or more. |
| `W11M-E404` | The stick or the drive stopped responding while copying Windows. | Use another USB port, then another stick. If it repeats, the drive may be failing. |

## Settings

| Code | Problem | What to try |
|---|---|---|
| `W11M-E501` | The settings file autounattend.xml is missing from the stick or could not be copied. A missing file is noticed before anything is erased. | Keep the stick plugged in, or rebuild it. |

## Making it bootable

| Code | Problem | What to try |
|---|---|---|
| `W11M-E601` | Windows was copied but could not be made bootable. | Try again. If it repeats, update the BIOS and rebuild the stick. |

`E203` to `E206` don't stop the install: the drive list opens so you can choose, with the code in the note above it.

## Blank drives

A new or wiped drive needs no preparation. The script reads the drive's partition list first and records the answer as
"Drive before install" in the report, then creates the layout Windows needs (EFI, MSR, Windows) on any drive, blank or not.
