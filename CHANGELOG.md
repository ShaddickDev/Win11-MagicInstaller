# Changelog

## 2.9.26 — A Whole Install, Tested

- **Whole installs in a virtual machine (`full-install.yml`):** makes a real stick, installs Windows from it with nobody touching it, and checks the desktop and the apps. Once with internet, and once with the cable plugged in after setup.
- **Icons without internet:** the font with the bar's and dock's icons (JetBrainsMono Nerd Font, SIL Open Font License) now comes with the stick. Before, there were empty boxes until it was downloaded.
- **Start no longer opens over the setup window**, where it covered the Wi-Fi list (`specialize.ps1`, `SetupUI.cs`).
- **The screen stays on and the PC stays awake** while the setup window is up.
- **After an install without internet**, the theme gets one of its own wallpapers as soon as they are downloaded, unless you chose something else first (`Finish-Later.ps1`).

## 2.9.25 — Better Screenshots

- **Screenshot tool (`Capture.cs`):** drag a selection to move it, or its edges to resize it. Double-click inside it to copy. Text is typed right on the picture, and there is a Save button beside Copy.
- **Monitors with different scaling** are captured at their full resolution. The toolbar and magnifier follow the scaling of the main monitor, and the toolbar stays on the monitor of the selection.
- **"Restart the tiling desktop and bar"** in the settings app brings the bar back with our own window manager too. Before, it closed the bar and left it closed.
- **Control Panel no longer disappears for a moment** while the dock finds out whether a window can go to the Files app (`Dock.cs`).

## 2.9.24 — Things Open at Once

- **The launcher, the menus and the quick settings stay loaded (`Ready.cs`):** a small program keeps them ready in the background, so a shortcut or click no longer starts a program first. On Windows test machines their window is there after about 0.02 seconds instead of 0.11, and fully drawn after 0.06 to 0.08 instead of 0.14 to 0.24. It uses about 35 to 60 MB of memory and no processor time while nothing is open. If it isn't running, everything opens as before.
- **Folders and Settings pages open without PowerShell:** Super+E and the menu's folder and settings items waited for PowerShell to start, 1.4 to 1.8 seconds on a real PC. They now open directly.
- **The dock opens Store apps directly** instead of through a second Explorer.
- **The launcher shows its list first** and fills in the icons right after.
- **Explorer runs at normal priority again:** it was slowed down and its memory was emptied again and again, which made it, and everything it started, slow to respond.
- **What an update or setup starts for you runs at normal priority too**, instead of the low one of scheduled tasks.
- **Programs that start anti-cheat games are treated as games**, so they're never tiled.
- **New test:** `scripts/test-open-speed.ps1` presses the real shortcuts on Windows, times them, and fails when a menu doesn't come at once or doesn't get the keyboard.

## 2.9.23 — A Dock You Can Change, and One Shortcut for Explorer

- **Dock settings (`Dock.cs`):** right-click the dock, or System menu > Style > Dock, Alt+Tab & widgets. Changes show at once, and updates keep them.
- **Apps:** add programs, files, folders and websites, or drop them on the dock. Drag to change the order, and give each its own name and icon.
- **Look:** icon size, spacing, corners, opacity, icons that grow under the mouse, a bar over the whole edge, border, lines, dots and names, and your own colours.
- **Place:** any side of the screen, where on that side, how far from it, and on every screen or one.
- **Contents and behaviour:** launcher button, open apps, only this screen's windows, clock, music controls, when it hides, how long it waits, animation and middle click.
- **Widgets:** which ones, their corner and size, and a 12 or 24-hour clock.
- **Super+S is the only way into File Explorer (`Dock.cs`).** A folder that another program opens in Explorer goes to the Files app instead. Change the key, or switch this off, in System menu > Style > Dock, Alt+Tab & widgets.
- **Left alone:** open and save dialogs, Control Panel and other places Files can't show, and windows that were already open. Explorer keeps running underneath, as games expect.
- **No lock-out:** nothing is redirected when the Files app is missing, another program holds the shortcut, the dock isn't running or a game is full screen. Ctrl+Esc still opens the Start menu.
- **Clicking the screenshot pop-up (`Capture.cs`)** opens the Files app.

## 2.9.22 — An Install That Finishes by Itself

- **The new Windows starts even with the stick left in:** the installer now tells the PC to start the drive next. Before, a PC that tries USB first went back into the installer. If it still comes back to the stick, the installer hands over to the new Windows once by itself.
- **Drives that refuse Windows' own formatting:** the installer now has its own formatter for the Windows partition too, not only for the small boot partition.
- **Copying Windows tries again:** after a read or write error it waits for the stick, empties the partition and copies once more, up to three times. Making the drive bootable also gets three tries, and `autounattend.xml` is checked before anything is erased.
- **No internet no longer stops setup:** it waits 15 minutes, or until you press "Set up without internet". The apps install by themselves once the PC is online.
- **Apps that failed are tried again** at the next two sign-ins, instead of being left out.
- **Setup can't get stuck on a driver** that never finishes installing, and a PC with a wrong clock sets it from the web first, so downloads work.
- **Making the USB stick:** files that don't match after copying are copied once more before it gives up.
- **A quick update checks its own window manager:** a folder can hold one left over from an older version. The update now notices, says so and changes nothing.
- **A restart waits for apps that ask to save your work:** setup used to make Windows close every app after 2 seconds. New installs no longer do that, and a quick update puts Windows' own behaviour back, unless you chose other values.
- **Running setup again (`repair-setup.cmd`) brings every script up to date**, the window manager included, instead of a fixed list that had fallen behind.

## 2.9.21 — The Bar Does Everything Explorer's Taskbar Did

- **Tray icons on the native bar (`Bar.cs`):** Discord, Steam, OneDrive and the rest, with their own clicks and menus. The arrow shows the ones that don't fit. Explorer keeps getting them too, so nothing is lost when the bar closes.
- **Exactly centred:** every icon and text is placed by its visible pixels, not by its font's line height.
- **No more flicker:** menus, the dock, Alt+Tab, workspace and theme changes no longer make the bar blink, jump or lose its title.
- **No empty strip above the bar** after it restarts: it always sits right at the edge of the monitor.
- **Tooltips** on every icon, and scrolling on the volume changes it straight away.
- **The panel behind the icons (`QuickSettings.cs`)** has sliders for volume and brightness, and a Sound page to pick the output and set the volume of each program.
- **Bluetooth headphones connect and disconnect** from the list, which shows what is really connected.
- **Wi-Fi says when joining failed**, supports WPA3, and explains it when Windows hides the networks because Location is off.
- **Clicking another icon** while the panel is open switches the page instead of closing it.
- **New test:** `scripts/test-quick-settings.ps1` opens every page of the panel on Windows. The bar's test covers centring, tray icons and flicker.

## 2.9.20 — Themes Change in Well Under a Second

- **Theme and wallpaper changes show almost at once (`ThemeSwitch.cs`):** the bar, borders, dock, wallpaper and Windows colours change first. On Windows test machines the bar took 1.7 to 5.9 seconds before and 0.1 to 0.8 now, with the same colours.
- **Slow programs no longer hold up the rest (`Set-Theme.ps1`):** Windows Terminal, Flow Launcher, the lock screen and Spotify follow in the background. Pick another theme meanwhile and the newest one wins.
- **Spotify keeps playing:** a theme change no longer restarts it. Its new colours show the next time you open it.
- **Flow Launcher only restarts when its look changed.**
- **The bar no longer misses a theme** when another program is reading its colour file at that moment.
- **Timings** of every change are in `~\.config\desktop-theme\theme-switch.log`.
- **New test:** `scripts/test-theme-switch.ps1` changes themes for real on Windows and fails when it gets slow.

## 2.9.19 — OBS Opens Without an Error, and Disk Layouts Try Again

- **Formatting the drive (`app/autowipe.cmd`):** when one disk layout fails and the next one starts, Windows can still be holding the drive letters. It then refused the new layout with "The specified drive letter is not free to be assigned". The letters are now freed and the same layout runs once more.
- **OBS opens without an error (`app/source/Setup-OBS.ps1`):** setup wrote OBS's settings as version 30's, so OBS 31 and later said "Unable to migrate global configuration - user configuration file already exists" at every start. New installs no longer cause it, and a quick update repairs a PC that has it. Your scenes and settings stay as they are.
- **OBS uses the graphics card after a quick update too:** when the card's driver wasn't in yet during setup, OBS was left on the slower CPU encoding. It now moves to the card, unless you changed the encoder yourself. An Intel Arc card is also chosen before the small AMD graphics inside a Ryzen.
- **A quick update refuses an older version (`app/source/Apply-Update.ps1`):** it says which version the PC has and changes nothing. `-AllowOlder` puts the older one on anyway, and the menu asks first.
- **Two updates can't run at once:** the second one stops and says so, instead of leaving a mix of both. An update that crashed doesn't block the next one.

## 2.9.18 — Windows Stay Where You Left Them

- **The window manager remembers your windows (`memory.rs`):** which screen, workspace and tile each one has, the sizes of the tiles, and which windows float. An update used to put everything on one workspace; now nothing moves.
- **After restarting the PC**, each program goes back to its old place when it opens again within ten minutes. The layout is saved just before Windows closes everything. With several windows of one program, titles decide which is which.
- The layout is kept on this PC only, in `%LOCALAPPDATA%\Win11MagicWM\layout.txt`.
- **Windows no longer overlap when a program refuses to get as small as its tile:** it gets the size it needs and its neighbours take the rest. Programs that together need more than the screen still overlap.

## 2.9.17 — Tiling That Works Like Hyprland

- **New windows split the tile you are in (`tree.rs`)**, along its longer side. Before, every window that opened or closed reshuffled the others. Now closing one gives its space to its neighbour, and a minimized window comes back to its place.
- **Tiles follow the mouse:** drag a title bar onto another tile, on either monitor, and it splits that one. Drag an edge and the neighbours resize too. A window that wanders off by itself is put back.
- **New windows open on the monitor you are using**, about 0.05 seconds after they appear instead of up to 0.2.
- **Switching workspaces keeps every window:** switching quickly could mix up the order, pull a window along or lose it. The window you used last gets the focus.
- **Full-screen video no longer switches tiling and shortcuts off.** Games still do, and are never touched. An unknown game that was tiled before it went full-screen could be moved afterwards; that is fixed.
- **File Explorer and Steam's main window are tiled**, Calculator, Settings and installers float, and programs running as administrator no longer leave a hole.
- **New shortcuts:** Super+J turns the split, Super+O floats, Super+Shift+plus and minus change the height, Super+Alt+left and right move a window to the other monitor, Super+Ctrl+Tab goes to the last workspace, Super+Shift+Alt+number sends a window away. The scratchpad is now Super+` (the key left of 1), which leaves Super+S free. Resizing works on the focused tile and repeats while held.
- **Monitors that sleep or are unplugged** get their windows back when they return.
- **Hidden windows come back** if the window manager is ever killed. Updates wait for it to close properly and retry until the new version is in place.
- **`state.json`** also lists every monitor and window, and shortcuts that another program holds.
- **New test:** `scripts/test-tiling.ps1` tiles, drags and switches real windows on Windows.

## 2.9.15 — A Dock, a New Alt+Tab and Desktop Widgets

- **Dock (`Dock.cs`):** pinned and open apps, music controls and the launcher, floating at the bottom of every screen. It hides when a window covers it and comes back when the mouse rests on the bottom edge. Right-click an app to pin it, and the start button for the dock's settings.
- **Alt+Tab:** a switcher in your theme's colours, with live previews and the last used window first. After an update it starts at the next sign-in.
- **Desktop widgets:** a clock, CPU and RAM on the wallpaper, under every window.
- **Made for gaming:** while a game is full screen, all of this hides and Alt+Tab is Windows' own. There are no keyboard or mouse hooks, and Explorer is no longer trimmed during a game (`Desktop-Shell.ps1`).
- **Switches:** System menu > Style > Dock, Alt+Tab & widgets.
- **New test:** `scripts/test-dock.ps1` uses the dock, Alt+Tab and widgets on Windows.

## 2.9.14 — Quick Updates and Shortcuts That Fit the Built-in Window Manager

- **Shortcuts list (`Keybinds.cs`):** picking a tiling shortcut sends it to the built-in window manager when that's the one running. It used to call komorebi, and nothing happened. Shortcuts that window manager doesn't have are hidden, and tools open directly instead of through cmd. `--print` no longer crashes without a console window.
- **Quick update (`Apply-Update.ps1`):** keeps your wallpaper instead of picking a random one. With the built-in window manager it no longer adds komorebi and whkd to sign-in, or reports them as missing.
- **Displays (`Set-Displays.ps1`):** the sign-in check counts its runs again, so it stops after ten. A variable clash sent the count to a path that doesn't exist. A new test checks every script for this.
- **Super+A:** the YASB bars no longer try to claim it; it opens Quick Settings.
- **Drivers (`Finish-Later.ps1`):** driver downloads have a time limit. A refused Intel download isn't reported when Windows already has an Intel graphics driver, and AMD's exit code 2 isn't when its chipset software is installed.

## 2.9.13 — A Better-Looking Native Bar, With a Visualiser

- **New look (`Bar.cs`):** rounded groups, a centred clock, the icon of the active window, and quieter colours for everything you only need now and then.
- **A small audio visualiser beside the clock** moves with whatever the PC is playing. Click it to play or pause, scroll on it for the volume. It listens to the PC's own sound, never the microphone, and only while something plays, so it doesn't keep the PC awake.
- **Clearer workspaces:** the current one is a filled pill, ones with windows are bright and empty ones are faint. Click to switch, or scroll on the bar.
- **Each monitor's bar shows and switches its own workspaces**, with komorebi and with window managers that report every monitor.
- **The volume is shown in percent**, a network cable has its own icon, and numbers no longer push their neighbours around.
- **The bar tries again when Explorer refuses it a place** or restarts without telling it.
- **`scripts/test-bar-and-lights.ps1`** now also tests workspaces, clicks and the visualiser on Windows, and leaves pictures of the bar.

## 2.9.12 — SignalRGB Loads the Updated Effect

- **An update to the lighting effect reaches your lights (`Sync-SignalRGB.ps1`):** SignalRGB keeps running the copy it loaded at start-up. After an update the old animation stayed on, which could pulse several times too fast on a high refresh rate screen. SignalRGB is now restarted once when the effect's code is newer than what it has loaded.
- **No blink from repeated syncs:** colours that are already on aren't sent again.

## 2.9.11 — Screenshots Without the Error Window

- **No more "Starting a second message loop" error (`Capture.cs`):** picking a region, a colour or text took the screenshot and then stopped with a .NET error instead of showing the "copied" pop-up. Until that error was closed, new region, colour and text captures did nothing.
- **The next screenshot can start straight away**, while the pop-up from the last one still shows.
- **New test:** `scripts/test-capture.ps1` uses the screenshot tool with the mouse on Windows.

## 2.9.10 — A Calmer Native Bar, and Lights That Follow the Theme

- **The native bar no longer blinks (`Bar.cs`):** every theme or wallpaper change took the bar away and put it back, so all windows jumped. It now recolours in place, and changing the edge moves it without a restart.
- **Full-screen video and games cover the bar**, per monitor, and it comes back afterwards.
- **A bar dragged to another edge stays there** after signing in again.
- **Text fits on monitors with different scaling**, and pop-ups open at the right size.
- **Faster and lighter:** workspace buttons update within about 0.2 seconds instead of 0.7, looking for the song that is playing no longer makes the bar stutter, `komorebic` isn't started over and over when komorebi isn't running, and the clock changes on the minute.
- **The bar claims its space properly when it starts before Explorer**, and writes errors to `~\.config\desktop-theme\bar.log`.
- **SignalRGB sync works the first time (`Sync-SignalRGB.ps1`):** SignalRGB only finds new effects when it starts, so it is restarted once when the effect is new. On a fresh install the effect is put back after SignalRGB's welcome screens.
- **Changing themes quickly ends on the right lights:** the syncs now take turns and use the theme that is on.
- **SignalRGB shows a tick when it is on** in the system menu, and both menus switch it to the state you picked instead of blindly flipping it.
- **SignalRGB is no longer started as administrator by setup**, the effect goes to the real Documents folder when OneDrive has moved it, and every sync is logged in `~\.config\desktop-theme\signalrgb-sync.log`.
- **New test:** `scripts/test-bar-and-lights.ps1` runs the real bar and the sync on Windows.

## 2.9.9 — A Smoother First Sign-In

- **The setup screen opens first:** the answer file starts it before the setup script has loaded, so the bare desktop shows for less time.
- **The desktop is ready before you see it:** the bar and window manager start behind the setup screen, which then fades out. The window manager took the setup screen for a full-screen game and hid the bar until a moment after it closed.
- **The progress bar moves evenly:** each step has its own share of the bar, based on how long it takes, and the bar keeps moving during long steps. Steps that only take a moment no longer flick past, and the "Step 20 of 22" counter is gone.
- **The password question doesn't cut you off:** it waited 15 seconds even if you were typing. It now counts down from 20 and starts again with each key you press, for up to 3 minutes. Background work finishes before it asks.
- **Discord and Spotify stay behind the setup screen:** setup gives their installers up to 60 more seconds, so their windows are less likely to pop up over the new desktop.
- **Desktop icons don't show once and then vanish** at the next sign-in on the stripped desktop.
- **`firstlogon.log` has the time of every step**, and the screen no longer mentions a restart that doesn't happen.
- **New tests** for the progress bar, the password countdown and the setup screen in `scripts/test-setup-steps.ps1`.

## 2.9.8 — Setup Finishes the Job

- **Apps no longer fail when Wi-Fi drops (`Finish-Later.ps1`):** Windows Update can swap the Wi-Fi driver while apps install. Apps that lose the connection now wait and try again for up to about 12 minutes, and anything still missing gets one more go after Windows Update has finished.
- **The terminal is set up again:** a harmless PowerShell warning ended that step early, so the Starship prompt, `z` jumps and the `update` command were never added.
- **YASB bar buttons work:** the logo, notifications, Wi-Fi, Bluetooth and theme buttons showed `Windows cannot find 'C:\Windows\Setup\Scripts\Win11'`.
- **No false komorebi and whkd warnings** when the built-in window manager is used.
- **Run setup again keeps the bar layout you picked** instead of going back to the one chosen on the stick.
- **OBS moves to the graphics card's encoder** once the graphics driver is in, unless OBS has been opened or changed.
- **Setup resumes after an early restart on a new account:** the registry key it relies on didn't exist yet.
- **`Set-Shell.ps1` no longer clears other settings** stored in the registry keys it writes to.
- **New tests:** `scripts/test-setup-steps.ps1` and `scripts/test-bar-commands.py`.

## 2.9.7 — Our Own EFI Formatter, and No More Old Files on the Stick

- **New `w11m-fat32.exe` (`app/source/Format-EFI.c`):** some NVMe drives (seen: DIGIERA CNV300512) answer `Incorrect function.` to Windows' own formatters. When those fail, this tests the drive with real writes and then writes the boot partition's FAT32 itself.
- **Old downloads can't replace newer files:** opening an old `.run` unpacked it over the newer installed copy, so the next stick got the old install script. The newer copy is now kept and opened.
- **A window that was already open makes way for a newer copy** instead of building sticks from its own older files.
- **The version is visible:** in the install log, the error report, next to the error code, in the builder's output and in the USB check.

## 2.9.6 — Partitioning in Microsoft's Documented Order

- **Rebuilt STEP 1 (`app/autowipe.cmd`)** after `W11M-E313` on a real NVMe drive:
  - Layout 1 is now Microsoft's order in a single `diskpart` script, with each partition formatted before it gets a letter.
  - Three fallbacks follow: EFI type set after formatting, 64 MB offset, and EFI at the end of the drive. The last two use `format` with `/X`, `/NoTrim` and a full (not quick) format.
  - `diskpart` scripts are 15 seconds apart, as Microsoft asks; they were about 2 seconds apart.
  - A layout whose `clean` or `create` failed is no longer formatted and counted as a format failure.
- **Fixed the EFI type going to the wrong partition:** it was set by partition number, but `convert gpt` can add a reserved partition that shifts the numbers. It is now set by drive letter.
- **New test `scripts/test-autowipe-disk.ps1`:** runs all four layouts through real `diskpart` and `format` on a virtual disk in CI.
- **New code `W11M-E316`:** the drive refused every format. `W11M-E313` now means only the boot partition was refused.
- The report also has the drive's attributes, the storage driver in use and every `format` exit code.

## 2.9.5 — Fix "The install script stopped unexpectedly" & Error Codes

- **Fixed the crash that stopped every v2.9.4 install right after the drive was erased (`app/autowipe.cmd`):** an unquoted `)` in three log lines ended an `if ( )` block early, so `cmd.exe` stopped the whole script.
- **Blank drives:** the script checks whether the drive has any partitions before it starts, logs the answer, and creates the layout even when a blank drive refuses `clean`.
- **Error codes:** every failure now shows a code (`W11M-E101` … `W11M-E601`), what went wrong and what to try, and saves `autowipe-error.txt` on the stick to paste to an AI. See `ERROR-CODES.md`.
- **Crash guard:** the install runs in a second `cmd.exe`. If it crashes, the step and `cmd.exe`'s own message are still reported (`W11M-E000` / `W11M-E001`) and the log is still copied to the stick.
- **Tests:** `scripts/test-autowipe.ps1` runs the script on real Windows in CI with fake disk tools.

## 2.9.4 — 3-Strategy NVMe Partition/Format Fallback & 24H2 HMB Fix

- **3-strategy UEFI partition & format fallback (`app/autowipe.cmd`):**
  - Strategy 1: Creates 512 MB primary partition, formats FAT32 first, then applies the UEFI System Partition GUID (`c12a7328-f81f-11d2-ba4b-00a0c93ec93b`).
  - Strategy 2: Shifts partitions 64 MB forward (`offset=65536`) to bypass bad Track 0 / early NAND blocks.
  - Strategy 3: Formats Windows NTFS first and places the 512 MB EFI partition at the end of the drive (valid per UEFI spec), logging `fsutil fsinfo sectorinfo` + NTFS write diagnostics if a drive rejects all writes.
- **Windows 11 24H2 DRAM-less NVMe stability fix:** Injects `HKLM\SYSTEM\ControlSet001\Control\StorPort\HmbAllocationPolicy = 2` (64 MB cap) into the installed Windows `SYSTEM` hive during Step 3 to prevent 24H2 HMB BSODs on DRAM-less NVMe SSDs.

## 2.9.3 — Fix NVMe `Incorrect function.` Format Error & `MODE=AUTO_NVME` Batch CRLF

- **Fixed `Incorrect function.` at 0% during WinPE EFI formatting on NVMe SSDs (`app/autowipe.cmd`):**
  - Disables WinPE TRIM/Deallocate (`fsutil behavior set DisableDeleteNotify 1`) before formatting so NVMe controllers that reject 24H2 WinPE DSM TRIM ioctls (e.g. Digiera/Maxio/Phison) never abort at 0%.
  - Creates GPT partitions (512 MB EFI + 16 MB MSR + primary) and assigns drive letters first, then formats EFI and Windows NTFS via `format.com` with 4-tier fallbacks (quick → non-quick non-TRIM 512 MB FAT32 → 4K cluster → `diskpart override`).
- **Fixed `MODE=AUTO_NVME` silently skipping `:auto_check_disk`:** converted `app/autowipe.cmd` to proper Windows `CRLF` (`\r\n`) line endings and added `.gitattributes` (`*.cmd text eol=crlf`) so `cmd.exe` `call :label` never breaks on Unix `LF`.

## 2.9.2 — Fix WinPE STEP 1 (`diskpart`) Failure on 4Kn NVMe & Fast Drives

- **Hardened `app/autowipe.cmd` Step 1 (`diskpart`):**
  - Increased EFI System Partition from `260 MB` → **`512 MB`** (fixes FAT32 format failure *"The volume size is too small"* on 4Kn / 4096-byte sector NVMe SSDs).
  - Split `clean` and `convert gpt` + partitioning into two phases with `online disk noerr`, `attributes disk clear readonly noerr`, VDS settle pause, and automatic retries.
  - Checked `diskpart list volume` before choosing `%SL%`/`%WL%` so RAW/unmounted volumes can never collide on drive letters, and added 6s settle + assign fallback for newly formatted volumes.
  - Captured `diskpart` stderr (`2>&1`) into `X:\autowipe.log` / `autowipe-last.log` and surfaced the exact error line right on the failure screen.

## 2.9.1 — Grey Out Built-In USB Kit & Auto-Configured Apps in Winget Store

- **Greyed-out built-in badges across both Linux (`gui.py`) and Windows (`AppStore.cs`):** Apps already baked into the USB kit (`Google Chrome`, `Git`, `Everything`, `Files`, `PowerShell 7`, `Starship`, `UniGetUI`, `PeaZip`, `Yazi`, etc.) and any app toggled ON in **Auto-configured apps** (`OBS Studio`, `Steam`, `Discord`, `Spotify`, `Prism Launcher`, `YubiKey`, `Proton VPN`) appear dimmed and non-clickable with a `Built-in` / `In Auto apps` badge in the curated card grid and live winget search, and are automatically skipped by 1-click preset packs and JSON imports.

## 2.9.0 — Preconfigured OBS Studio Streamer Pack & Separate Auto-Apps vs Winget Store Pages

- **Preconfigured OBS Studio Streamer Setup (`app/source/Setup-OBS.ps1`):**
  - Available as a 1-click toggle under **Auto-configured apps** (and also auto-applied if `OBSProject.OBSStudio` is queued via Winget).
  - Auto-detects GPU hardware encoder (`NVIDIA NVENC`, `AMD AMF`, `Intel QuickSync`, fallback `x264`) and primary monitor resolution → 1080p60 Lanczos output.
  - Skips first-run wizard, configures crash-proof **MKV with automatic MP4 remux**, **60-second Replay Buffer** (`Ctrl+Alt+F9`, 512 MB cap), **48 kHz audio + RNNoise mic suppression**, and a 3-scene starter collection (`Gaming` with anti-cheat-safe fullscreen Game Capture, `Desktop`, `BRB`), saving cleanly to `Videos\OBS`.
  - Adds **OBS Studio (Streamer / Replay Buffer)** and **Open OBS Recordings folder** to `Super+Alt+Space → Trigger`.
- **Cleanly separated Auto-Configured Apps & Winstall Winget Store (`app/linux/gui.py`):**
  - Split onboarding into **Step 5: Auto apps** (pre-configured apps + detected hardware peripherals) and **Step 6: Winget store** (winstall-style bulk picker + local installers).
  - Added dedicated **Auto-configured apps** and **Winstall App Store** tiles & status rows on the home dashboard, keeping PC settings, auto-configured apps, and bulk winget apps cleanly separated.

## 2.8.0 — Native 0-MB-Idle Screenshot, Annotate, Pin, OCR & Color Picker (`Capture.cs`)

- **New native capture tool (`app/source/Capture.cs` → `Win11 Magic Install Capture.exe`):**
  - **0 MB idle RAM** — replaces ShareX from default startup bloat (ShareX remains optional via the App Store), triggered directly by `win11-magic-wm.exe` with zero hooks.
  - **Instant frozen multi-monitor overlay (`Print` / `Super+Shift+S`):** automatic window hover-snap (via DWM extended frame bounds), 11×11 pixel magnifier loupe with `#RRGGBB` readout and live `W × H` pill.
  - **Live-themed inline annotation bar:** arrows (`A`), boxes (`R`), freehand pen (`P`), highlighter (`H`), numbered step callouts (`N`), pixelate/blur redaction (`B`), text labels (`T`), 5 color swatches, and `Ctrl+Z` undo — zero child HWNDs, zero GDI leaks.
  - **Pin to Screen (`Ctrl+P`):** borderless always-on-top floating reference window with drag-to-move, mousewheel zoom, and double-click copy.
  - **Built-in Windows OCR (`Super+Shift+O` / `--ocr`)** and **Eyedropper Color Picker (`Super+Shift+C` / `--color`)**, plus instant active-monitor (`Shift+Print`) and active-window (`Alt+Print`) captures with corner preview toast.

## 2.7.0 — Winstall-Style Bulk Winget App Store (Linux + Windows)

- **Shared curated catalog (`app/source/winstall-catalog.json`):** 76 verified `winget` apps across 7 categories (`Gaming`, `Browsers`, `Comms & Media`, `Dev Tools`, `Utilities`, `Creative & Docs`, `Security & VPN`) plus 4 1-click preset packs (`Gamer Pack`, `Developer Pack`, `Creator Pack`, `Clean Essentials`).
- **Winstall-style bulk picker in the Linux USB Builder & Onboarding (`app/linux/gui.py`):** 2-column visual card grid with click-to-toggle selection, category pills, 1-click packs, live search across 8,000+ winget packages, winstall.app JSON import/export, and generated `winget install` batch script modal with copy-to-clipboard.
- **Native Windows desktop App Store (`app/source/AppStore.cs` → `Win11 Magic Install Apps.exe`):** Strictly C# 5, live desktop theme sync, custom double-buffered 0-HWND card grid (~6 MB RAM, zero GDI/HWND leaks), 1-click packs, live `winget search`, winstall.app JSON import/export, script copy, and background silent batch installer with automatic MSI-busy retry — accessible from `Super+Alt+Space → Install → App Store` and `Super+Space → App Store`.

## 2.6.0 — Statically-Linked Rust CLI Backend (`win11-magic-cli`)

- **Replaced all 3 critical Python backend scripts (`build.py`, `w11c.py`, `fetch-drivers.py`) with a single statically-linked Rust ELF binary (`rust/win11-magic-cli` → `app/linux/win11-magic-cli`):**
  - Zero Python dependency for CLI USB creation (`make-usb.sh`), answer-file generation (`build-xml` / `answer`), `MODE=AUTO_NVME` target selection (`target`), Microsoft Update Catalog driver fetching & WinPE storage splitting (`fetch-drivers` / `split-drivers`), iwd/NetworkManager Wi-Fi carry-over (`wifi`), UEFI/Secure Boot `pc-check`, and Windows 11 ESD download with pure-Rust streaming SHA-256/SHA-1 verification (`download`).
  - Compiled statically with `x86_64-unknown-linux-musl` so it runs identically across Arch, Ubuntu, Fedora, Debian, NixOS, and live USBs with zero glibc or Python version drift.
  - `gui.py` (thin GTK 4 UI front-end) and `linux_launcher.c` (`--check-pc`) automatically delegate backend work to `win11-magic-cli`.

## 2.5.0 — Anti-Cheat-Safe Rust Window Manager Core (`win11-magic-wm.exe`)

- **New native Rust tiling WM & desktop core (`rust/win11-magic-wm` → `Win11 Magic Install WM.exe`):**
  - **100% Vanguard / Ricochet / FACEIT / EAC / BattlEye & Secure Boot safe:** eliminates all `SetWindowsHookEx(WH_KEYBOARD_LL)` / `WH_MOUSE_LL` / `SetWinEventHook` global hooks, DLL injection, overlay border windows, and third-party hook daemons (`komorebi`, `whkd`, `Desktop-Shell.ps1`). Uses only documented Win32 `RegisterHotKey` (`WM_HOTKEY`), passive `EnumWindows` reconciliation, and Windows 11 native DWM border coloring (`DWMWA_BORDER_COLOR`).
  - **Automatic Anti-Cheat Shield (Game Guard):** detects Valorant, Call of Duty, CS2/FACEIT, Fortnite, Apex, Tarkov, Rainbow Six, Rust, Helldivers 2, PUBG, Destiny 2, Overwatch, and any fullscreen/D3D game; instantly suspends tiling + hotkeys + hides the status bar until the game exits.
  - **Memory-safe Rust, ~3–5 MB RAM, zero memory leaks:** RAII Win32 `SafeHandle` (`Drop`) prevents handle leaks; bounded collections (`<=128` PID cache, `<=60` clipboard history) + periodic idle working-set trim; restores all hidden workspace windows cleanly on exit/sign-out.
  - **4 layouts + full workflow:** BSP, Tall, Wide, and Grid layouts + Monocle + 10 virtual workspaces (`1`–`9`, `0` Scratchpad) + Named Pipe IPC (`\\.\pipe\Win11MagicWM`) + `state.json` live integration with `Bar.cs`, `Shell.cs`, `Set-Theme.ps1`, and `Set-WM.ps1` (switch back to classic Komorebi anytime via `Super+Alt+Space → System`).

## 2.4.1 — 3-Stage Coordinated Bug Fix & Hardening Pass

- **Stage 1 (USB Builder, Onboarding & Launchers):**
  - `make-usb.sh`: fail on missing ISO (`die`), honor `W11C_ISO`, follow symlinked ISOs (`stat -L` / `find -L` / `ls -Lt`), quote paths in `wimlib-imagex`, flush/remount before USB verification, preserve all build env vars across `sudo`, fix `W11C_BOOT2023=1` font glob, and `chown` `profile.json` in cleanup.
  - `make-usb.ps1`: auto-initialize default `profile.json` on fresh Windows builds so USB creation never fails after extraction.
  - `gui.py` / `w11c.py` / `w11c-root.sh` / `fetch-drivers.py` / `check-pc.ps1`: clean dangling ISO symlinks, pass selected ISO to builder, prefer >=7 GB sticks, cancel stale timers on view switch, fix USB peripheral detection loop, add `cabextract`/`7z` fallback, query `efibootmgr` by `PARTUUID`, normalize HWID case, and skip inbox non-RAID storage controllers.
  - `linux_launcher.c` & `Win11MagicInstallLauncher.cs`: ignore `SIGPIPE`, retry `EINTR` on pipe writes, migrate legacy `Apps\winget.txt` before payload extraction, fix trailing-backslash argument quoting, and launch `check-pc.ps1` directly.
- **Stage 2 (WinPE, Specialize, Firstlogon & Finish-Later):**
  - `autowipe.cmd`: fail-closed disk erase confirmation with flush retry and exclude `WIN11CUSTOM` / USB sticks from target disk auto-selection.
  - `specialize.ps1` / `EdgeGuard.ps1` / `Build-Tools.ps1` / `Set-Autostart.ps1` / `userphase.ps1`: install staged drivers even if USB is unplugged after WinPE, wait for GC finalizers before hive unload, guard `EdgeGuard` until `firstlogon.done`, async stderr drain in `Build-Tools.ps1`, avoid duplicate `whkd`/`yasb` in `custom` shell mode, and preserve theme wallpaper in `userphase.ps1`.
  - `firstlogon.ps1` / `SetupUI.cs` / `Finish-Later.ps1`: atomic wallpaper download, wait cleanly on Edge/bloat jobs, avoid duplicate helper launches, hide password prompt while offline Wi-Fi picker is active, update live-desktop status copy, serialize MSI-busy (`1618`) winget retries, split post-app configuration into isolated blocks, register `Files` for `Win+E`, and guard duplicate scheduled tasks.
- **Stage 3 (Desktop Shell, Bar, QuickSettings & Tools):**
  - `Set-Shell.ps1` / `Launch-AsUser.ps1` / `Apply-Update.ps1` / `Open-Path.ps1`: never spawn `Shell.exe`, `explorer.exe`, or apps elevated (one-shot Limited scheduled task fallback), atomic `.tmp`→`.req` IPC queue writes, relaunch `Shell.exe --canvas-only` after updates, and sanitize trailing backslashes on drive roots.
  - `Desktop-Shell.ps1`: fix `Super+Alt+Space` / `Super+Ctrl+V` modifier tracking, launch `QuickSettings.exe` unelevated, ignore `Win11MagicShellCanvas` in Super+drag, and dispose `Process[]` handles.
  - `Launcher.cs` / `Menu.cs` / `Keybinds.cs` / `ThemeMenu.cs`: fix `IApplicationActivationManager` COM ABI (`void` + `ReleaseComObject`), use `-EncodedCommand` for `wt.exe` commands containing `;`, send real `Win+.` via `keybd_event`, fix `cmd.exe /c` outer-quote stripping, and add toggle-close IPC to `ThemeMenu` & `QuickSettings`.
  - `Bar.cs` / `QuickSettings.cs` / `Shell.cs` / `Set-Bar.ps1` / `Set-Theme.ps1` / `Set-Weather.ps1` / `Notify-Bar.ps1`: recover AppBar on `TaskbarCreated`, restore SPI work area cleanly, render weather/volume/brightness glyphs with `fIcon`, thread-safe weather updates, DPI scaling + HWND/GDI font & region leak fixes, unelevated `netsh user=current` Wi-Fi profile add, accurate Bluetooth radio detection, non-blocking power plan scan, proper JSON object parsing for notifications, and persistent drag-to-edge bar positioning.

## 2.4.0 — Stripped Explorer Mode (Gaming-Safe Default)

- **Stripped Explorer (`minimal` — new default in onboarding & `Set-Shell.ps1`):** keeps bare `explorer.exe` alive only as an invisible ~20 MB OS compatibility stub (`BelowNormal` priority, working set trimmed, desktop icons & taskbar animations/thumbnails/previews/Jump Lists disabled, and `Widgets`, `WidgetService`, `SearchHost`, `StartMenuExperienceHost`, `CrossDeviceResume`, `PhoneExperienceHost` continuously suppressed by `Desktop-Shell.ps1`), keeping kernel anti-cheats, Xbox Game Bar, `Win+.` emoji, tray apps, and installers 100% intact.
- **All 3 shell modes selectable anytime** in Onboarding Step 4, `Super+Alt+Space → System`, or `Set-Shell.ps1 -Mode minimal|custom|explorer|toggle`.

## 2.3.0 — Complete Explorer-Free Functionality Across Every App

- **Zero accidental `explorer.exe` spawns:** added an unelevated IPC launch queue (`%LOCALAPPDATA%\Win11MagicShell\launch\*.req` + `Local\Win11MagicShellLaunch`) and `RunOnce` execution directly inside `Shell.cs` (`Win11 Magic Install Shell.exe`), backed by shared `Launch-AsUser.ps1` and `Open-Path.ps1` helpers.
- **Native UWP / Store app activation without Explorer (`Launcher.cs`):** activates UWP/MSIX apps directly via Windows COM `IApplicationActivationManager` (`CLSID {45BA127D-10A8-46EA-8AB7-56EA9078943C}`), launches `ms-settings:` URIs directly, and opens folders in `Files` (or Terminal fallback).
- **Hotkeys, Settings, Screenshots, Folders & Theme switching 100% Explorer-free:** updated `Desktop-Shell.ps1` (`StartAsUser` grabs the unelevated user token from `Win11 Magic Install Shell.exe` when Explorer is absent; `PrintScreen` launches `ms-screenclip:` directly), `Bar.cs` (`OpenFolder` opens `Files`), `menu.txt`, `whkdrc`, all 7 YASB configs, `Set-Bar.ps1`, `Set-Theme.ps1`, `Set-Weather.ps1`, `Setup-Extras.ps1`, `Finish-Later.ps1`, `Apply-Update.ps1`, `Win11Custom.ps1`, and `firstlogon.ps1`.

## 2.2.0 — Default Complete Guided Onboarding & Auto-ISO Discovery

- **Guided onboarding opens by default:** launching the app opens straight into the full step-by-step setup experience with a live readiness check (Windows 11 image, USB stick, saved profile) and a 1-click **Jump to Build USB** shortcut for returning users (`--dashboard` opens the advanced dashboard directly).
- **Shell Mode & Starting Theme in onboarding:** Step 4 now lets you pick **Lean Custom Shell** vs **Classic Windows Explorer** and choose any of the 14 starting color themes (`profile.json` → `firstlogon.ps1`).
- **Auto-discovers existing Windows 11 ISOs/ESDs in `~/Downloads`:** automatically symlinks existing Windows 11 images so you never re-download 6 GB unnecessarily (`make-usb.sh` updated with `find -L`).

## 2.1.0 — Lean Custom Shell (Explorer-Free Mode)

- **Replaces `explorer.exe` with `Win11 Magic Install Shell.exe` (`Shell.cs` + `Set-Shell.ps1`):**
  - Registers per-user `Winlogon\Shell` and unloads `explorer.exe`, `StartMenuExperienceHost`, `SearchHost`, `Widgets`, `WidgetService`, and `ShellExperienceHost` for near-zero OS shell footprint.
  - Hosts a bottom-most per-monitor desktop wallpaper canvas (live-reloads on theme/wallpaper switch), right-click desktop menu, and self-healing supervisor for `komorebi`, `whkd`, `Bar.exe`/`YASB`, `Notify-Bar.ps1`, and `Desktop-Shell.ps1`.
  - Updated `Bar.cs` to reserve/restore screen work areas directly via Win32 `SPI_SETWORKAREA` whenever `explorer.exe` isn't running.
  - Instant 1-click switch between **Lean Custom Shell** and **Classic Windows Explorer** in `Super+Alt+Space → System` or via `Set-Shell.ps1 -Mode custom|explorer|toggle`.

## 2.0.2 — Instant Live Desktop & Zero Extra Reboot

- **No extra reboot after first sign-in:** `firstlogon.ps1` launches the full tiled desktop (`Desktop-Shell`, `komorebi`, `whkd`, `Notify-Bar`, active bar) and starts `Finish-Later.ps1` live immediately instead of forcing a reboot.
- **Fast specialize pass (~10s):** moved the 34-app provisioned Store-package removal loop out of blocking `specialize.ps1` into `Finish-Later.ps1` background cleanup.
- **Instant full-featured default bar (`native-top`):** defaults to the zero-download native AppBar (with workspaces, calendar, weather, CPU/RAM/Battery, media controls, quick folders, and QuickSettings Wi-Fi/BT/Notifications), eliminating YASB install latency at first sign-in while keeping all YASB layouts selectable.
- **Clean unified UI naming:** replaced third-party brand strings in menus, launcher, keybinds, setup screen, and bar pickers with clean system labels while preserving all legacy layout aliases.

## 2.0.1 — Native Bar Full Feature Parity & Backwards Compatibility

- **Native Bar (`Bar.cs`) now has full YASB feature parity across all 4 screen edges (`top`, `bottom`, `left`, `right`):**
  - **Inline Calendar popup** on clock left-click (themed month grid with week numbers, Prev/Next/Today buttons, Esc/click-outside dismiss; right-click still opens Windows Clock).
  - **Live Weather readout & Forecast Card** sharing the exact same `YASB_WEATHER_API_KEY` / `YASB_WEATHER_LOCATION` env vars from `Set-Weather.ps1` (`Set-Weather.ps1 -Restart` now live-reloads Native Bar too).
  - **Live CPU / RAM / Battery stats** (`GetSystemTimes` + `GlobalMemoryStatusEx` + `PowerStatus`, left-click opens Task Manager, right-click toggles Performance Mode).
  - **Now Playing / Media controls** (`⏮ ⏯ ⏭` + active track title for Spotify, YouTube / YouTube Music, Apple Music, Tidal, VLC, foobar2000, MusicBee).
  - **Quick Folders / Home popup menu** matching YASB's `home` widget (User Home, Downloads, Documents, Pictures, Wallpapers, System Menu).
- **Full backwards compatibility:**
  - `Set-Bar.ps1` accepts legacy/shorthand layout names (`default`, `yasb`, `native`, `shibumi`, `omarchy`, `islands`, `dock`, `top`, `bottom`, `left`, `right`) and gracefully falls back to the matching Native Bar edge (`top`/`bottom`) if `yasb.exe` isn't installed yet without overwriting the saved YASB choice.
  - Both single-file launchers (`Win11-Magic-Install.exe` and `Win11-Magic-Install.run`) automatically migrate legacy `Win11 Custom` user files (`profile.json`, `pc-check.json`, `Apps/`) on first run, and `Win11-Magic-Install.run` installs both `win11-magic-install` and `win11-custom` symlinks.
  - Added real `.NET Framework 4.x csc.exe` Windows compilation verification for all 8 C# 5 desktop tools (`Bar.cs`, `QuickSettings.cs`, etc.) in GitHub Actions CI.

## 2.0.0 — Win11 Magic Install

- **Unattended WinPE install & driver setup fixes (`autowipe.cmd`, `make-usb.sh`, `make-usb.ps1`, `fetch-drivers.py`):**
  - **Smart cross-PC auto-pick (`MODE=AUTO_NVME`):** when building a USB on another computer (with or without `Check This PC.cmd`), selecting **Auto-pick on target PC (favours NVMe)** (now the default for "Another PC") scans all internal drives live in WinPE, excludes the boot stick and all USB/SD/MMC drives, ranks **NVMe > RAID/SCSI (VMD) > SATA**, picks the primary NVMe automatically, and displays the exact chosen drive with a 10-second countdown to cancel or switch drives.
  - **Pre-load WinPE storage drivers immediately (`drvload`)** from `$WinPEDriver$` before `diskpart` scans disks, so Intel VMD/RST and AMD RAID NVMe drives are visible instead of falling through to Windows Setup's "Install driver to show hardware" screen.
  - **Copy `Drivers\` and `Apps\` onto `Windows\Setup\` before rebooting** in `autowipe.cmd` Step 3, so unplugging the USB stick when the screen goes dark no longer drops drivers or `winget.txt` apps.
  - **Fixed storage driver classification (`$WinPEDriver$` vs `Drivers\`):** both Windows (`make-usb.ps1`) and Linux (`fetch-drivers.py`) now inspect every `.inf` in a driver folder, strip quotes on `Class="SCSIAdapter"`, expand Intel VMD (11th–15th gen / Core Ultra) + AMD RAID PCI IDs, and stop misrouting multi-INF storage packs out of `$WinPEDriver$`.
  - **Persistent WinPE diagnostics (`autowipe-last.log`):** every `SKIP`, `FAIL`, and `DONE` copies `X:\autowipe.log` (including full `diskpart` details and exact failing step) back onto the USB stick so failures are immediately diagnosable.
  - **Fixed `aw-start.cmd` (`v3`) & `make-usb.sh` `.esd` precedence bug:** waits up to 3 minutes, uses `start "" /wait` with `autowipe.cmd` fallback, prevents `X:\setup.exe` from flashing during reboot (`X:\aw-done`), and validates zero unresolved `__W11C_*__` placeholders + well-formed XML before writing `autounattend.xml`.
- **Omarchy-speed install pipeline (`make-usb.sh`, `make-usb.ps1`, `specialize.ps1`, `firstlogon.ps1`, `Finish-Later.ps1`):**
  - **USB build (~3–4× faster):** switched `.esd`/`.wim` exports from `LZX`/`max` to `XPRESS`/`fast` (~6 min → ~35s, and ~2× faster `DISM /Apply-Image` in WinPE), made the 8.4 GB `-custom.iso` write opt-in (`W11C_SAVE_ISO=1`), replaced double-pass USB read verification with a single-pass integrity verify + byte-for-byte check on boot/unattended files, and enabled `/MT:8` multi-threaded copy on Windows.
  - **WinPE & Specialize (~1–2 min faster):** 1s WinPE USB polling, skipped duplicate USB driver/app copies when `autowipe.cmd` already staged them, and deferred slow `Remove-WindowsCapability` / `Disable-WindowsOptionalFeature` calls out of the blocking specialize pass.
  - **First sign-in to live tiled desktop (~1–2 min instead of ~12–15 min):** installs only the 4–5 tiny core shell packages synchronously (`komorebi`, `whkd`, `yasb` [skipped on native bar], `JetBrainsMonoNerdFont`, `Chrome`, concurrency 10), moves Store-app bloat & OneDrive uninstall to non-blocking background execution, trims blocking waits (`wallJob` 3s, `RemoveEdge` 4s, password auto-timeout 45s), and streams all heavy secondary apps (`Files`, `PowerShell 7`, `Git`, `PeaZip`, `ShareX`, `Twinkle Tray`, `Flow Launcher`, `Yazi`, `Everything`, games, `winget.txt`) silently in the background via `Finish-Later.ps1` with full post-install configuration.
- **Full Win11 Magic Install desktop suite (`build.py` — 61 embedded files):**
  - Merged all Dec 21 upgrades (`Bar.cs`, `Launcher.cs`, `Keybinds.cs`, `Set-Bar.ps1`, 6 YASB layouts + 4 native bar edges, `Scan-Hardware.ps1`, `Sync-SignalRGB.ps1`, `Toggle-Transparency.ps1`, `SetupUI.cs`) and added integrated **`QuickSettings.cs`** (themed Control Center anchored to the active bar for Wi-Fi scan/connect, Bluetooth, Notifications feed, Audio/Brightness, and quick toggles; `Super+A` / `Super+N` or bar icons).
- **Upgraded 7-Step Guided Onboarding & USB Health Diagnostics (`gui.py`, `w11c.py`, `check-pc.ps1`):**
  - New **Desktop & bar style** onboarding step (10 bar layouts, SignalRGB theme sync, offline AltGr voice dictation via Handy).
  - Upgraded **Apps & peripherals** step with all 7 built-in toggles (Discord + Sunbird, Spotify + Spicetify, Steam, Hytale, Minecraft / Prism + Java, Yubico Authenticator, Proton VPN) and live USB hardware peripheral recommendations.
  - New **Check USB stick** diagnostics sheet showing boot manager cert (2011 vs 2023), `$WinPEDriver$` / `Drivers\` counts, `target.txt`, `autounattend.xml` validity, `Apps/winget.txt`, and `autowipe-last.log`.

## 1.1.0

- **Guided setup in the Windows app:** six steps (Welcome, Which PC, You, Drive, Apps, Make the stick), the same as the Linux app. It opens by itself the first time, and from the Guided setup button after that. Every step saves as you go, "Another PC" reads the check from Check This PC.cmd (it finds it on a plugged-in stick by itself), and the last step shows every choice with an Edit button before Erase and build. When the stick is ready, the app says what happens next and offers Restart into the installer.
- **Guided setup in the Linux app:** the same six steps as the Windows app, opening by itself the first time. "Read the check" finds pc-check.json on a plugged-in stick by itself, the last step finds the USB stick as you plug it in, and a stick for another PC ends with what to do on that PC.
- **Win11 Custom for Linux:** the same app as `Win11 Custom.exe`, in a window: status panel, Build the USB stick, Download Windows 11, Restart into the installer, Your apps (winget search from winget's own package list), Your PC, Format USB stick, Folder watcher, Read me, Log and Apps folder. Start it with `./win11-custom`; it adds itself to the app launcher. It asks for your password once, like the admin prompt on Windows, and shows the same progress steps.
- **Build on one PC, install on another:** `Check This PC.cmd` (or `w11c.py pc-check` on Linux), run on the PC Windows goes on, saves that PC's drives, the hardware IDs that need drivers and its Secure Boot state. A stick built for it gets that PC's network, Wi-Fi, Bluetooth and RAID/VMD drivers from the Microsoft Update Catalog (not the building PC's), and its drive list for Install onto, named as the installer sees them. The Windows app does the same now: a stick for another PC gets that PC's drivers from the catalog, and the build stops with a clear message if that PC has revoked the 2011 certificate but doesn't trust the 2023 one yet.
- **Secure Boot 2023 certificates:** a stick for a PC that trusts "Windows UEFI CA 2023" (or has revoked the 2011 certificate) starts with the 2023-signed boot manager from Windows' own boot image, like Microsoft's `Make2023BootableMedia.ps1`, and the automatic install sets the new Windows up with it (`bcdboot /bootex`).
- **Linux builds hand their files back to you:** `.work`, the log and the custom ISO were left owned by root after a build, so the next download as you failed. Fixed.
- **Drivers no longer force a full rebuild:** switching between this PC's drivers and another PC's reuses the Windows image and only swaps the drivers.

## 1.0.0 (first public release)

- **Your PC page:** account name, computer name, region, time zone, the drive to install on (or choose in Windows Setup) and main screen. Saved in `profile.json` in the app's folder.
- **Your apps page:** results appear as you type; add apps with one click, add installer files, remove anything. Added apps and installer files are listed separately. No text files to edit.
- **Add ISO:** pick an ISO you downloaded, or drag it onto the window. It stays where it is; nothing is copied.
- **Only the apps you add:** games, chat, music and the rest are no longer built in; add them in Your apps. Spotify is installed as you, Yubico Authenticator gets its SSH helper. Discord with Sunbird and Spotify with Spicetify are optional tiles on Your PC.
- **Safe automatic install:** the installer only erases the drive you picked (same model, connection and size), after a 10-second countdown. Nothing picked means Windows' normal disk screen.
- **Windows download in your language**, from Microsoft's update servers (the Media Creation Tool's source) with checksum checks. Fixed: these downloads always failed before, because the app forced HTTPS, which those servers refuse.
- **The stick always starts.** Fixed: a stick built from Microsoft's download stopped at a blue Recovery screen (winload.efi, 0xc000000f), because the installer's start-up image was built from the wrong part of the download. The right part is now picked by its exact name, the start-up image is checked before the stick is written, and the start-up files are checked by SHA-256 after copying.
- **The automatic install really runs.** Fixed: the drive check used a tool that isn't inside Windows Setup, so it never found the drive and always fell back to Windows' own disk screen. The installer window also waits up to a minute for the stick to appear. Tested start to finish in a virtual PC with Secure Boot on.
- **Build the stick from Linux, start to finish.** `make-usb.sh` now asks the same Your PC questions as the app (account, computer name, region, time zone, the drive to install onto, main screen, custom installs), downloads Windows 11 from Microsoft when there is no ISO, makes the stick start in the Nord installer window, carries over your Wi-Fi from iwd or NetworkManager, and can restart straight into the stick. It works however you start it (from the main folder or from inside `app/linux`).
- **Hardware detected per PC:** Intel graphics driver only with Intel graphics, MSI Center and the AMD chipset driver only on MSI boards.
- **Monitors:** your main screen if you pick one, otherwise Windows' own arrangement. New windows open on the screen your mouse is on.
- **Setup always finishes:** a watchdog, time limits on every step, and anything slow carries on in the background after the restart.
- **Only the exe:** the app's files now live in `%LOCALAPPDATA%\Win11 Custom` instead of a folder next to the exe. An old folder is moved over and removed automatically.
- The app no longer flickers while it checks for ISOs and USB sticks.
