# Win11 Magic Install

Fast, hands-free Windows 11 Pro USB builder and tiling desktop setup.

## Download

| OS | File | Run |
|---|---|---|
| **Linux** | [`Win11-Magic-Install.run`](https://github.com/ShaddickDev/Win11-MagicInstaller/releases/latest/download/Win11-Magic-Install.run) | `chmod +x Win11-Magic-Install.run && ./Win11-Magic-Install.run` |
| **Windows** | [`Win11-Magic-Install.exe`](https://github.com/ShaddickDev/Win11-MagicInstaller/releases/latest/download/Win11-Magic-Install.exe) | Double-click `Win11-Magic-Install.exe` |

### CLI Download (Private Repo)

```bash
# Linux
gh release download --repo ShaddickDev/Win11-MagicInstaller -p 'Win11-Magic-Install.run' && chmod +x Win11-Magic-Install.run && ./Win11-Magic-Install.run
```

```powershell
# Windows
gh release download --repo ShaddickDev/Win11-MagicInstaller -p 'Win11-Magic-Install.exe'
.\Win11-Magic-Install.exe
```

## TL;DR

1. **Run the `.run` or `.exe`** — downloads Windows 11 automatically if no `.iso`/`.esd` is next to it, and guides you through account, region, drive, bar layout, and apps.
2. **Build USB stick** (8 GB+, ~2–3 min).
3. **Boot target PC from UEFI USB** — auto-picks the primary internal NVMe (skips USB drives, 10s countdown to cancel).
4. **Lands straight on your live desktop** (no extra reboot): **Rust Safe WM** (~4 MB RAM, zero global hooks, built-in Anti-Cheat Shield for Valorant/CoD/Secure Boot, BSP/Tall/Wide/Grid layouts), **Stripped Explorer** (~20 MB gaming-safe stub by default; Zero-Explorer mode also selectable), multi-edge Native Bar (workspaces, tray icons, audio visualiser, calendar, weather, CPU/RAM/Battery, media, quick folders, integrated Wi-Fi/Bluetooth/Sound/Notifications Quick Settings), themes, Chrome, and zero bloat.

- Need exact drivers / 2023 Secure Boot check for another PC? Run `Win11-Magic-Install.exe --check-pc` (Windows) or `./Win11-Magic-Install.run --check-pc` (Linux) on that PC first.

## Shortcuts

| Key | Action |
|---|---|
| `Super` / `Super+Space` | App launcher |
| `Super+Alt+Space` | System menu |
| `Super+A` | Quick Settings (Wi-Fi, Bluetooth, Audio, Brightness) |
| `Super+N` | Notifications |
| `Super+K` | Keybindings |
| `Super+Esc` | Power menu |
| `Super+1..0` | Workspaces |
| Drag a title bar or an edge | Move or resize a tile |
