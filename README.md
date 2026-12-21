# Win11 Magic Install

Fast, hands-free Windows 11 Pro USB builder and tiling desktop setup.

## Download

Grab the latest single-file build from **[Releases](https://github.com/ShaddickDev/win11-magic-install/releases/latest)**:

| OS | File | Run |
|---|---|---|
| **Linux** | [`Win11-Magic-Install.run`](https://github.com/ShaddickDev/win11-magic-install/releases/latest/download/Win11-Magic-Install.run) | `chmod +x Win11-Magic-Install.run && ./Win11-Magic-Install.run` |
| **Windows** | [`Win11-Magic-Install.exe`](https://github.com/ShaddickDev/win11-magic-install/releases/latest/download/Win11-Magic-Install.exe) | Double-click `Win11-Magic-Install.exe` |
| **Portable** | [`Win11-Magic-Install.zip`](https://github.com/ShaddickDev/win11-magic-install/releases/latest/download/Win11-Magic-Install.zip) | Unzip anywhere |

### Quick CLI Download (Private Repo)

**Linux:**
```bash
gh release download --repo ShaddickDev/win11-magic-install -p 'Win11-Magic-Install.run' && chmod +x Win11-Magic-Install.run && ./Win11-Magic-Install.run
```

**Windows (PowerShell):**
```powershell
gh release download --repo ShaddickDev/win11-magic-install -p 'Win11-Magic-Install.exe'
.\Win11-Magic-Install.exe
```

## TL;DR

1. **Run the app** on Linux or Windows and step through the wizard (downloads Windows 11 automatically if no `.iso`/`.esd` is present).
2. **Plug in an 8 GB+ USB stick** and build (~2–3 min with `XPRESS` compression).
3. **Boot the target PC from UEFI USB** — auto-picks the primary internal NVMe (`MODE=AUTO_NVME`, never touches USB sticks, 10s countdown to cancel).
4. **Lands straight on your live desktop** (no extra reboot): `komorebi` tiling, `whkd` hotkeys, full-featured multi-edge Native Bar (workspaces, calendar, weather, CPU/RAM/Battery, media, quick folders, integrated Wi-Fi/Bluetooth/Notifications Quick Settings), themes, Chrome, and zero bloat — extra apps and updates finish silently in the background.

## Core Shortcuts

| Shortcut | Action |
|---|---|
| `Super` / `Super+Space` | App launcher |
| `Super+Alt+Space` | System menu (themes, bar layouts, updates, power) |
| `Super+A` | Quick Settings (Wi-Fi, Bluetooth, Audio, Brightness) |
| `Super+N` | Notifications |
| `Super+K` | Searchable keybindings |
| `Super+Esc` | Power menu |
| `Super+1..0` | Switch workspaces |

## Building on Another PC (Optional Hardware Check)

Download [`Check-This-PC.cmd`](https://github.com/ShaddickDev/win11-magic-install/releases/latest/download/Check-This-PC.cmd) and run it on the target PC first to bundle its exact Wi-Fi/storage drivers and 2023 Secure Boot status. Without it, the stick still auto-scans drives and favours NVMe.
