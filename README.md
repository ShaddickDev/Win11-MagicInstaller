# Win11 Custom

**A Hyprland-style Windows 11 Pro, installed by itself from one USB stick.** Win11 Custom is one Windows app (`Win11 Custom.exe`) that downloads Windows 11 from Microsoft, turns it into a custom installer on a USB stick, and sets the new PC up the moment it boots: no setup questions, no bloat, no Edge, and a tiling desktop with a bar, launcher and themes.

> **Read this first.** Win11 Custom erases drives: the USB stick when it builds it, and, if you pick one, the drive you chose to install Windows on. Back up first. It isn't made by or affiliated with Microsoft, and it comes with no warranty (see [LICENSE](LICENSE)). You need your own Windows 11 Pro licence; a PC that already ran Windows 11 Pro or Home-upgraded-to-Pro activates by itself.

## Quick start

1. Download **`Win11 Custom.exe`** from the release and double-click it. Say Yes to the admin prompt. (Windows may say *Windows protected your PC*, because the exe isn't code-signed: click *More info* > *Run anyway*.)
2. Click **Your PC** and pick your account name, computer name, region, time zone and, if you want it fully automatic, the drive to install Windows on.
3. Click **Your apps** to add the apps you want (Steam, Discord, Spotify, VLC, anything on winget): start typing a name and click Add, or add installers you've downloaded (you can also drag installers onto the app's window).
4. Plug in a USB stick (8 GB or bigger) and click **Download Windows 11**. Already have an ISO? Click **Add ISO** in the status card, or drag the ISO onto the app's window (or onto the exe). Then **Build the USB stick** and type `ERASE`.
5. Boot the PC from the stick (or click **Restart into the installer**). Walk away: about half an hour later you're on the finished desktop.

## What you get

- A local account with the name you picked. There's no Microsoft account, no network screen and no OOBE questions, and none of the "Hi" or "We're getting things ready" screens.
- Preinstalled apps removed: Clipchamp, News, Weather, Xbox app, Teams, Outlook, Copilot, Office hub, Solitaire, To Do, Phone Link, Family, Quick Assist, Dev Home and the rest. Start has no pinned "install this" tiles, no recommendations and no web search. Widgets, Copilot, OneDrive and ads are all off.
- **Edge removed**, plus three layers that stop it coming back:
  1. Edge Update policies block every Edge channel from installing or updating.
  2. `msedge.exe` is blocked from starting even if Windows Update puts it back on disk.
  3. An `EdgeGuard` task checks at every sign-in and uninstalls Edge again if it has returned.

  The **WebView2** runtime is kept and stays on the newest version, because apps that show web UI need it.
- First sign-in installs **Google Chrome, Git, komorebi, whkd, YASB, Flow Launcher, Files, ShareX, Everything, PowerShell 7, Twinkle Tray, UniGetUI** and the JetBrainsMono Nerd Font plus **the apps you added** in *Your apps*.
- **Files** replaces Explorer as the file manager. Folders, Super+E and Win+E open in Files (tabs, panes, previews; it follows the dark theme and accent colour). Turn it off in Files > Settings > Advanced.
- **Yazi**, the terminal file manager many Hyprland users run, with the community **Nord** flavor and its helpers (PeaZip's 7z engine, fd, ripgrep, fzf, zoxide, jq, Poppler for PDFs, FFmpeg for video thumbnails). Super+Shift+E opens it.
- **Intel graphics (only on PCs that have it):** the newest Intel Arc & Iris Xe driver with **Intel Graphics Software** is downloaded straight from intel.com, its Intel Corporation signature checked, and installed silently. Intel Graphics Software then tells you about new drivers.
- **PeaZip** for archives (instead of 7-Zip).
- **MSI motherboards:** MSI Center, and the newest AMD chipset driver from amd.com on AMD systems, both signature checked. Windows Update drivers are pulled in on first sign-in on every PC.
- **Custom installs** (tiles on *Your PC*): **Discord with Sunbird** (Discord through the Sunbird launcher) and **Spotify with Spicetify** (themed to match your theme, plus Marketplace).
- **Apps you add get extra care:** Spotify is installed as you (it refuses admin installs), Yubico Authenticator comes with an SSH-key helper on the desktop, and Proton VPN's signature is checked after install.
- **Monitors:** every screen runs at its native resolution and highest refresh rate. If you picked a main screen on *Your PC*, it becomes the main one on the right with the others to its left; otherwise Windows' own arrangement is kept. Run Start > *Desktop* > *Fix displays* to put this back after you change something.
- **New windows open on the screen your mouse is on.**
- **Apps come preconfigured, with no first-run wizards:**
  - **Flow Launcher:** Nord Darker theme, no welcome wizard, no sounds, opens empty on the screen your mouse is on, with a 24-hour clock.
  - **Chrome:** uBlock Origin Lite is installed for you, Chrome doesn't keep running after you close it, and there are no promo tabs, usage reports or Privacy Sandbox ad prompts. Chrome will say it's "managed", which just means these settings are applied.
  - **Terminal:** opens PowerShell 7 with the Starship prompt, zoxide (`z <folder>` jumps there), history suggestions as you type, Up/Down that search your history, and the Nord colours and Nerd Font.
  - **Git:** `main` as the default branch, prunes deleted branches, sets up remotes on first push, and remembers conflict fixes.
- **Brightness:** Windows' own brightness slider only works on laptop screens, so desktop monitors get **Twinkle Tray**, which talks to them over DDC/CI. Click *Brightness* in the bar's Control Center, or Twinkle Tray's icon in the tray, for a slider per monitor. DDC/CI has to be switched on in each monitor's own menu (it usually is by default).
- **Bluetooth in the bar:** click the Bluetooth icon to switch Bluetooth on or off and to connect headphones and other devices. Middle-click it for Bluetooth settings.
- **Every bar widget works on its own, with no Windows flyouts:** the Wi-Fi icon opens the bar's own network list, where you pick and join networks. Middle-click it to switch Wi-Fi on or off. The Bluetooth icon has its own device list and on/off switch, and middle-click switches Bluetooth. Volume, media, calendar, tray, wallpapers and notifications all open the bar's own menus. The gear (Control Center, also **Super + A**) has Brightness (Twinkle Tray, for desktop monitors), Wi-Fi, Bluetooth and Airplane buttons that switch the radios directly, plus Do Not Disturb, mute and mic, screenshot, dark mode, volume and mic sliders with device pickers, media controls and the power plan. Accessibility, Night light, Cast and power settings still open their Settings pages, because Windows has no other way in.
- **Notifications belong to the bar, not Windows:** a small hidden helper (Notify-Bar) reads every app's notifications and shows its own pop-ups in the theme colours at the top right of the main screen, under the bar. Windows' own pop-ups and notification panel never appear. Click a pop-up to open the list, and right-click it to clear it. The bell in the bar shows the state at a glance: a plain bell when nothing is waiting, a bell with a badge when something is, and a crossed-out bell when Do Not Disturb is on. Click it (or press Super + N) for the bar's own list, with ✕ per notification, *Clear all* and a Do Not Disturb switch. Middle-click the bell to switch Do Not Disturb on or off, and right-click it to clear everything. Do Not Disturb (the bar's own, or Windows' in the Control Center), Focus and full-screen games mute the pop-ups, but notifications still land in the list. If Windows ever refuses it access, Windows' pop-ups come back, moved under the bar, and the bell opens Windows' list. Its log is `%LOCALAPPDATA%\BarNotify\notify.log`.
- **Telemetry off, as far as Windows Pro allows:** the telemetry services (Connected User Experiences, WAP push, diagnostics hub, error reporting) are disabled, and their scheduled tasks are too (compatibility appraiser, CEIP, feedback, disk diagnostics, Device Information). Policies switch off error reports, app inventory, activity history, typing and inking data, feedback prompts, tailored experiences, the advertising ID and online speech. Chrome, PowerShell 7 and .NET don't send usage data either. Xbox services, Game Bar and Steam are left as they are.
- **Lighter and snappier:** SysMain and other unused services are off, and the print spooler only starts when you print. Spotify no longer starts with Windows, and Chrome doesn't stay running after you close it. Windows Search stays on, because Flow's file search uses it. Windows' own minimise, fade and slide animations are off, so only komorebi's quick 120 ms slide plays, and new windows appear straight in their tile without Windows' zoom-in. There's no menu delay, the key-repeat delay is the shortest, and focus switches instantly. The bar's audio visualiser is gone, because it redrew 30 times a second.
- **Game mode for the desktop:** when a full-screen game (or any full-screen app) has run for about 3 seconds, tiling pauses and the bar hides. Both come back when you leave it. Notification pop-ups wait in the list meanwhile. Fullscreen optimisations are off for every game, and games get the CPU and GPU first.
- **Gaming tweaks:** hardware GPU scheduling, Game Mode, mouse acceleration off and the **Ultimate Performance** power plan. You can switch Ultimate Performance off and on whenever you like (see below). Windows Update never restarts the PC while you're signed in.
- **Themes:** Nord (the default), Tokyo Night, Catppuccin, Gruvbox, Everforest, Kanagawa, Rose Pine, Matte Black, Osaka Jade, Ristretto, Flexoki, Ethereal and Hackerman. One pick recolours the bar, window borders, Windows Terminal, the wallpaper, light/dark mode and Spotify.
- **Linux-style updating:**
  - **UniGetUI** runs in the tray and updates all your apps automatically in the background, like a Linux software centre. It asks for admin rights at most once per session (not once per app), and only starts updating after setup has finished.
  - **Updates install themselves, restarts are yours:** Windows downloads and installs updates by itself, but never restarts the PC on its own (restart deadlines are switched off too). When an update needs a restart you get one notification in the bar, and you restart whenever it suits you. The app updaters only update apps, and the Intel graphics driver is left to Intel's own installer so Windows Update never swaps in an older one.
  - Type **`update`** in any terminal to upgrade everything at once (apps, Spicetify, Windows Update), like `pacman -Syu`. It uses topgrade and the PSWindowsUpdate module, and asks before restarting.
- **Everything at once:** apps install 6 at a time, while Windows updates and drivers, the Intel graphics driver and the wallpapers all download in the background at the same time. If two installers clash, the app just goes back in the queue, and anything still failing gets one last go on its own.
- **Fast updates:** every pending Windows update downloads and installs in the background during setup, so the one restart at the end applies them all. Later update restarts only have the small monthly changes, shut down quicker (hung apps are closed after 2 seconds), skip the boot menu wait, and sign you in by themselves to finish in the background, so you don't sit on "Working on updates". Optional/preview updates are skipped.
- **Nord wallpapers:** up to 16 wallpapers are downloaded from the popular [nordic-wallpapers](https://github.com/linuxdotexe/nordic-wallpapers) collection (MIT) into `Pictures\Wallpapers`, and one is set automatically on the desktop, the lock screen and the sign-in screen (shown sharp, not blurred). Pick another from the bar's wallpaper button (or Ctrl+Alt+W). Picking the Nord theme again shuffles to a random one.
- A **restore point** called "Custom setup finished" is made at the end, so you can roll back.
- A **Hyprland-style desktop**: komorebi tiling with gaps, a Hyprland-style 2 px border that follows Windows 11's rounded window corners exactly (accent colour on the focused window, dim grey on the others, yellow on stacks), almost no shadows, animations, dimmed see-through unfocused windows (browsers always stay solid) and the Nord colours by default. The bar is **Shibumi**, a Hyprland-inspired YASB theme from the community gallery: floating pill widgets with the home menu, layout and workspaces on the left, the clock in the middle, and media, tray, wallpaper picker, volume, notifications, Wi-Fi, Bluetooth, the keybindings ? and a Control Center (brightness, quick settings, power plan) on the right. It's recoloured to match whichever theme you pick.

## What you need

- A PC that runs Windows 11 (64-bit, UEFI). The kit skips Microsoft's TPM and CPU checks, but the PC still needs UEFI boot.
- A USB stick of at least 8 GB. It gets wiped.
- About 20 GB free on the drive the app is on, for the build.
- A Windows 11 ISO, or let the app download one. The download's language follows the region on *Your PC* (English outside the US gets English (UK)). Your region, keyboard and time zone are set separately, so any Windows language works with any region.
- **A backup of the drive you install onto.** If you picked it on *Your PC*, the installer erases it by itself after a 10-second countdown. If you didn't, Windows Setup asks you which drive to use.
- Build the stick **on the PC you'll install on** if you can: the app copies that PC's own drivers (Wi-Fi, Bluetooth, network, storage) onto the stick, so the internet works straight after install.

## More desktop features

- **Workspaces are yours:** no app is ever sent to a workspace automatically. Move the focused window with **Super+Shift+1-0** (and switch with Super+1-0); it stays where you put it.
- **Small windows float** instead of squashing your tiles: dialogs, file pickers, picture-in-picture, Calculator, Settings, Task Manager, installers, Steam sign-in and friends, the ShareX editor.
- **System menu on Super+Alt+Space**: apps, find a file, clipboard history, screenshot, theme, weather, keybindings, update apps, Windows updates, performance mode, Wi-Fi/Bluetooth/airplane, the Win11 Custom app, Windhawk mods, lock, sleep, sign out, restart, shut down. Type to filter, Enter to run. Edit `C:\Windows\Setup\Scripts\menu.txt` to change it.
- **Clipboard history on Super+Ctrl+V**, inside the launcher (Clipboard+ plugin).
- **Instant file search**: Everything runs in the background and the launcher's file search uses it, so any file name is found as you type.
- **Screenshots**: Print Screen or Super+Shift+S picks an area, opens the ShareX editor (arrows, text, blur, crop), then copies it and saves it to Pictures\Screenshots. Nothing is uploaded.
- **Windhawk mods** (if you install Windhawk from your Apps folder): the system menu has one-click links to *Start Menu Styler* (a clean, apps-only Start menu) and *Better file sizes* (folder sizes in file lists, via Everything). Windhawk only installs mods from its own window, so these need one click each.

## Everything runs from one app: `Win11 Custom.cmd`

**Easiest: `Win11 Custom.exe`.** It's the whole kit in one file, and a proper Windows app: a Nord window with buttons, one progress bar and no console. Double-click it, say Yes to the admin prompt, and it opens. Its working files live out of sight in `%LOCALAPPDATA%\Win11 Custom`, so next to the exe there's only the exe (the status card's *Open folder* takes you there, for dropping in an ISO). Versions before 1.0 kept a **Win11 Custom** folder next to the exe; the new version moves your apps, settings and ISOs over and removes that folder by itself. The window shows the ISO, the USB stick, your apps, the folder watcher and whether a quick rebuild is possible, and it updates live as you plug things in. **Build the USB stick** asks you to type `ERASE`, then shows each step with the % bar (you can cancel until the stick is formatted). The PowerShell that does the work runs hidden behind it. You can also drag a Windows ISO onto the exe, or drop one in the folder while the watcher is on, and the app opens with it. A newer exe updates the app part of its folder by itself, and your `Apps` folder, ISOs and settings are kept. Windows may show *Windows protected your PC* the first time, because the exe isn't code-signed: click *More info* > *Run anyway*. **Format USB stick** wipes a stick back to one clean, empty exFAT drive called USB (after you type `ERASE`), for when you want it back as a normal stick. `Win11 Custom.cmd` in the folder still opens the same tools as a terminal app, and the zip below is the same kit, if you'd rather unzip it yourself.

The folder has just three things in it: **`Win11 Custom.cmd`** (the app), **`Apps`** (your own installers) and this read-me. Everything else is in `app\`, and you never need to open it. The app does all of this from one menu, with the arrow keys and Enter:

- **Build the USB stick** from the ISO in the folder (choose the ISO or stick when there's more than one)
- **Restart this PC into the installer**, once a built stick is plugged in. It boots the stick once, or opens the firmware boot menu if the stick's entry can't be told apart.
- **Your apps**: search for apps by name and add them with one click, see everything you've added, remove things, and add installer files you've downloaded. No text files to edit. **Add installer files** and **Apps folder** are there too
- turn the **folder watcher** on or off
- **Repair this PC**, which runs the first sign-in setup again. This only shows on a PC that was installed from the stick.
- open this **read-me** and the **log**

## Make the USB from Windows (double-click)

**No ISO yet?** Click **Download Windows 11** in the app. It downloads the newest Windows 11 (64-bit, Pro included, about 6 GB, in your region's language) from Microsoft's update servers, the same files the Media Creation Tool uses, and checks it against Microsoft's checksum. If that fails, it asks Microsoft's download page through [Fido](https://github.com/pbatard/Fido), the tool Rufus uses, after checking Fido's signature. When the download finishes, it goes straight on to customising it and writing the USB stick. You only plug in the stick and type `ERASE`. Microsoft sometimes blocks automated downloads for a while. If it says so, try again later or download the ISO from microsoft.com/software-download/windows11 and drop it in the folder.

1. Extract this zip somewhere, for example `Downloads\win11-custom`.
2. Plug in the USB stick (8 GB or bigger; it gets wiped). Keep any USB Wi-Fi or Bluetooth adapters plugged in, so their drivers are copied too.
3. Double-click **`Win11 Custom.cmd`** and say Yes to the admin prompt. A small Nord-coloured app opens. It shows the ISO, the USB stick, the folder watcher and whether a quick rebuild is possible, and it updates live as you plug things in. Use the arrow keys and Enter. Q quits.
4. Drag your Windows 11 ISO into the folder if it isn't there yet. Pick **Build the USB stick**. If several ISOs or sticks are there, it asks which one.
5. Check the stick it shows you, type `ERASE` and press Enter (Esc backs out and touches nothing). One progress bar then runs to 100%, showing the current step, plus live GB and MB/s while it copies to the stick. If anything stops it, it tells you why and whether the stick was touched. Press L there to open the log.

**Drag-and-drop from then on:** the first run turns on a hidden folder watcher that starts with Windows. After that, dropping a new ISO into the folder is all it takes. You get a notification, the admin prompt, and then the `ERASE` question. An ISO that was already in the folder when the watcher started is left alone, but taking it out and dragging it back in counts as new. Every run of `Win11 Custom.cmd` points the watcher at that folder, so a freshly unzipped copy takes over. What the watcher sees is logged to `.work\watch.log`. You can turn the watcher on or off from the app's menu, or run `make-usb.ps1 -Unwatch`.

What it does, using Windows' own tools:
- mounts the ISO and keeps only **Windows 11 Pro**, split into pieces under 4 GB so the stick can be FAT32 (boots on any UEFI PC, with Secure Boot on)
- adds `autounattend.xml`, `autowipe.cmd` and `autoinstall.exe`: when the PC boots the stick, a full-screen Nord installer window appears (no cmd window). It names the drive it found, counts down 10 seconds (Enter starts now, N or the button stops it and hands over to normal Setup), then erases and partitions it, installs Windows 11 Pro with one progress bar and a step list, and restarts by itself. If any safety check fails it says why, erases nothing, and Setup opens as normal
- copies **the drivers this PC is using right now** (Wi-Fi, Bluetooth, network, storage, chipset): storage drivers go in `$WinPEDriver$` for Setup, everything else in `Drivers\` for after install
- only offers USB disks of 8 GB or more (your internal SATA and NVMe drives never), never the disk Windows, this folder or the ISO is on, and asks you to type `ERASE`
- formats the stick FAT32 (a 32 GB partition, which is Windows' FAT32 limit and plenty) labelled `WIN11CUSTOM`, copies everything, then checks every file. The big install pieces are checked by SHA-256.
- reuses the Pro image next time if the ISO hasn't changed, so rebuilding the stick is quick
- logs everything to `make-usb.log`

It doesn't make a custom `.iso` file on Windows. That needs Microsoft's ADK, and the stick is what you boot from anyway.

## Make the USB (from Linux instead)

Linux gets the same app as Windows: a **Win11 Custom** window that opens with the same **guided setup** (Welcome, Which PC, You, Drive, Apps, Make the stick), then the same status panel, the same Build button and the same Your PC, Your apps, Download, Format, Restart into the installer and Folder watcher tiles, in the same Nord look. It's made for Arch-based Hyprland setups like Omarchy (it installs what it needs with pacman) and works on other distros if you install the tools yourself. Underneath it runs `app/linux/make-usb.sh`, which still works on its own in a terminal.

**Building on a laptop for another PC (your desktop)?** Do step 1 first, on the desktop while it still has Windows. It makes the stick fit that PC first time instead of the laptop.

1. **On the PC Windows is going on:** unzip the kit there and double-click `Check This PC.cmd` (it asks for admin once and changes nothing). It saves `pc-check.json` with that PC's drives (named exactly as the installer on the stick sees them), the hardware IDs of its network, Wi-Fi, Bluetooth and RAID/VMD storage controllers, its monitors, and its Secure Boot state (does it trust Microsoft's 2023 boot certificate, has it revoked the 2011 one). It also warns about things that would stop a clean install: legacy BIOS mode, BitLocker on drives you're keeping, a Home licence, no network adapter. The file is saved next to the kit and on every USB stick that's plugged in. If that PC runs Linux instead, run `sudo ./app/linux/w11c.py pc-check` there.
2. **On the Linux PC:** unzip `win11-custom.zip`, open a terminal in the `win11-custom` folder and run `./win11-custom` once. It installs `python-gobject` and `gtk4` if they're missing, adds **Win11 Custom** to your app launcher (Omarchy: Super+Space, type Win11) and opens the guided setup. From then on, start it from the launcher; **Guided setup** on the dashboard runs it again.
3. **Which PC:** pick **Another PC**, press **Read the check…** and pick the `pc-check.json` from step 1. **You:** account name, computer name (it suggests that PC's own name), region and time zone. **Drive:** pick the drive Windows goes on from that PC's own list, or leave "Let me choose in Windows Setup". Every step saves as you go, and Back takes you to any earlier one.
4. **Apps:** tick Discord or Spotify if you want them, and search for anything else (the search reads winget's own package list, the same place Windows gets them), or add installer files.
5. **Make the stick:** check the summary (every line has an Edit link back to its step), plug in the stick (8 GB or bigger; it appears by itself) and press **Erase and build**. With no Windows image in the folder yet it first downloads Windows 11 from Microsoft and checks it against Microsoft's checksum. Type `ERASE`, then your Linux password once (it's only kept while the window is open). When it's done it tells you exactly what to do on the other PC.
6. Put the stick in a USB port on the back of the desktop (on the motherboard, not a hub), start it, open the boot menu (F12, F11, F8 or Esc) and pick the **UEFI:** entry for the stick. Secure Boot can stay on.

Building for the PC you're on? Pick **This PC** in the guided setup (or leave "The stick is for another PC" off in Your PC): its own drives, screens and drivers are used, and **Restart into the installer** restarts straight into the stick.

**Which boot manager the stick starts with.** Microsoft is moving Secure Boot from its 2011 certificates to the 2023 ones ([KB5025885](https://support.microsoft.com/help/5025885), [KB5053484](https://support.microsoft.com/help/5053484)). A PC that has revoked the 2011 certificate only starts a boot manager signed with "Windows UEFI CA 2023"; a PC whose firmware never got the 2023 certificate only starts the 2011 one. When the other PC's check says it trusts the 2023 certificate, the stick is built with the 2023-signed boot manager from Windows' own boot image (the same files Microsoft's `Make2023BootableMedia.ps1` uses), and the automatic install sets up the new Windows with it too (`bcdboot /bootex`). Otherwise it keeps the ISO's own 2011-signed one, which every PC that hasn't revoked it starts.

The terminal way still works: `./app/linux/make-usb.sh` asks the Your PC questions in the terminal, then `ERASE` and your sudo password. `W11C_PC_CHECK=pc-check.json` builds for the PC that file came from.

If you pick a drive to install onto, the stick erases only that drive, after a countdown you can stop, just like a stick made with the app. If you pick the drive Linux is on now, you have to type `ERASE LINUX` first. Your Wi-Fi (from iwd or NetworkManager) is copied onto the stick so the new Windows is online by itself, and the new Windows deletes it from the stick afterwards. Your own installers go in the `Apps` folder, and winget IDs go in `Apps/winget.txt`, one per line.

**Drag-and-drop from then on:** turn on **Folder watcher** in the app (a systemd user unit). After that, just drag a Windows ISO into the folder: once it has finished copying you get a notification and the app opens at the `ERASE` question by itself. The same ISO file never triggers twice.

The script then does the rest by itself:
- It installs anything it's missing with pacman (Arch-based distros; on others install these yourself) (`wimlib`, `dosfstools`, `parted`, `rsync`, `7zip`, `libisoburn`, `curl`, `efibootmgr`).
- It reads the Windows download (Microsoft's .esd, or your ISO, which it mounts or unpacks with 7-Zip) and keeps only Windows 11 Pro. It also makes the stick start straight in the Nord installer window, and checks the start-up files are there and marked bootable.
- It reads which Realtek Wi-Fi and Bluetooth adapters, network cards and Intel RST/VMD storage controllers are in **this PC**, then downloads their Windows 11 x64 drivers from the Microsoft Update Catalog. A driver is only kept if its `.inf` names your exact hardware ID.
- It writes a plain UEFI stick: FAT32, Microsoft's own boot files, and `install.wim` split into pieces under 4 GB. It uses no Ventoy and no ISO emulation, which are the usual causes of "a media driver your computer needs is missing". Secure Boot can stay on.
- It adds `autounattend.xml`. Storage drivers go in `$WinPEDriver$`, which Windows Setup loads itself. Wi-Fi, Bluetooth and network drivers go in `Drivers\`, and the setup scripts install those. (Setup aborts with error 0xE0000219 if Bluetooth or Wi-Fi drivers are in `$WinPEDriver$`.)
- It saves a **custom ISO** next to the original (`<name>-custom.iso`), with all of the above baked in. You can use it in a VM, or with Rufus or Ventoy.
- It writes the same files to the stick, labelled `WIN11CUSTOM`.
- It compares every file on the stick with the build and checks the Windows image, so a bad stick or a bad write fails here and not halfway through the install. At the end it lists what's on the stick.
- Everything it prints is saved to `make-usb.log`. If it stops, it says why and whether the stick was touched.

The build needs about 20 GB of free space in the folder, and it takes 10 to 20 minutes depending on the stick.

### About "media driver missing" and drivers

That error has three real causes, and the stick deals with each of them:
1. **A bad or emulated boot medium.** The stick is native UEFI and checked after writing.
2. **A storage controller Setup can't see,** usually Intel RST/VMD. That driver is added automatically when this PC has one, or when the other PC's check (`Check This PC.cmd`) found one. You can also switch VMD off in the BIOS.
3. **The USB port.** Use a port on the motherboard itself, not a hub or front-panel port.

That removes every cause I know of, but no tool can promise it for every motherboard. If it still happens, try another rear port first.

These drivers are installed in three places:
- by Windows Setup from `$WinPEDriver$`
- from a copy the installer keeps in `C:\Windows\Setup\Drivers`
- by `pnputil` at first sign-in, before anything needs the internet

So Wi-Fi works before Windows Update ever runs. If the catalog has no Windows driver for a device, the script prints its name. Windows usually has one built in.

## Install

1. Boot from the USB: open the boot menu and pick the **UEFI:** entry for the stick.
2. Windows 11 Pro and your language and region are selected for you.
3. **The disk is done for you, if you picked one.** Before the disk screen, `autowipe.cmd` on the stick looks for the drive you chose on *Your PC* and, if it finds it, erases it, partitions it (GPT: EFI, MSR, Windows) and installs Windows 11 Pro straight onto it, then reboots. It only acts if *every* check passes:
   - you picked a drive (otherwise you always get Windows' normal disk screen)
   - the PC booted in UEFI mode
   - exactly one disk has the same model name, is on the same kind of connection (NVMe, SATA...), is within 3% of the same size, and isn't the stick Setup booted from

   Your other drives and the USB stick can never match. If anything doesn't match, it touches nothing and you get the normal disk screen to pick the drive yourself. There's a 10-second "press N to cancel" before it wipes. After a successful run it leaves `autowipe.done` on the stick, so booting the stick again won't wipe again. Delete that file, or rebuild the stick, to use it for a fresh install later. Its log is saved to `C:\Windows\Panther\autowipe.log`.
4. Walk away. It reboots a few times and signs in to your account with no setup screens.
5. A small **Set a password** box appears (leave it blank and click Skip if you don't want one). It doesn't hold anything up. The **Win11 Custom** setup window opens: a small Nord app window (no PowerShell or command windows; all the setup work runs hidden) with one % bar that also moves while apps install, the time taken, what it is doing now (for example "Installing apps · 12 of 33 done") and the steps already done. Windows builds it on the spot from `SetupUI.cs` with its own C# compiler. Closing it doesn't stop setup. Everything carries on in the background while the password box is open, and setup only waits for it right before the final restart. During setup, admin prompts are answered automatically, so nothing stops to ask. Normal Windows admin prompts come back when setup finishes. Setup:
   - removes Edge and installs the newest WebView2
   - installs every app
   - sets up the bar, komorebi, whkd, notifications and Flow to start the moment you sign in (a sign-in task, `\Custom\DesktopStart`, opens them bar first, instead of the slow Startup folder; the bar has no fade-in, so it's simply there), and switches the Windows taskbar off for good

   The tiling desktop, bar and theme switch on as soon as their step runs, with no restart needed. When everything is finished, a notification tells you, and the PC restarts 30 seconds later (run `shutdown /a` to cancel). The only windows you'll see are app installers that need a click (Sunbird) and Spotify's sign-in. After that restart, Default apps opens once so you can pick Chrome. Progress is logged live in `C:\Windows\Setup\Scripts\firstlogon.log`. Anything that failed is listed in `SETUP-PROBLEMS.txt` on the desktop and in `C:\Windows\Setup\Scripts\firstlogon.log`.

**Activation:** a digital licence that this PC has used before activates on its own. If it was attached to a different PC, go to Settings > System > Activation > Troubleshoot and sign in with your Microsoft account there. That only links the licence and doesn't change your local account.

## After the restart

- **Default browser:** Default apps opens for you after the final restart. Pick Google Chrome and click *Set default* (Chrome may also ask the first time it opens). Windows doesn't let a script do this.
- **Password:** set in the box at the start. To change it later, use Ctrl+Alt+Del > *Change a password*, or add a PIN in Settings > Accounts > Sign-in options.
- **Spotify** (if you added it): near the end, Spotify opens for a minute (with a notification) so you can sign in. Spicetify and the theme are applied after that. If you missed it, sign in later and run `spicetify backup apply` in a terminal.
- **YubiKey** (if you added it): set a FIDO2 PIN in Yubico Authenticator (Passkeys), then right-click `Setup-YubiKey.ps1` on the desktop > *Run with PowerShell*. It makes an SSH key that lives on the YubiKey (touch and PIN for every use), turns on git commit signing with it and copies the public key so you can add it to GitHub. For website 2FA, add the key as a passkey or security key in each site's settings.
- **Steam, Hytale, Prism** (if you added them): sign in as usual.

## Fixing an install that's already done

**Quick update (about 20 seconds, keeps your apps):** extract the newer zip, open `Win11 Custom.cmd` and pick **Update this PC**. Or, on the installed PC, open the **Win11 Custom** app and pick **Update from the newest zip**. It finds the newest `win11-custom` zip or folder in Downloads or on the Desktop by itself, so there's no need to extract it. Either way, the new scripts, keybinds, bar, borders and privacy/speed settings are copied in, your theme is re-applied, and the tiling, hotkeys, bar and helpers restart. Nothing is reinstalled and the PC doesn't restart. Use **Repair** (below) only when apps are missing.


If setup got stuck or skipped things, you don't need to reinstall. On the Windows PC, download and **extract** `win11-custom.zip`, then open `Win11 Custom.cmd` and pick **Repair this PC**. It runs the latest first-sign-in setup again, hidden in the background with notifications. Anything already installed is skipped.

The setup is also self-healing now. If the PC restarts before it finishes, it runs again at the next sign-in until it completes.

## Keys (Super = Windows key)

Press **Super + ?** (or click the **?** in the bar, or Start > *Desktop* > *Keybindings*) to see all of these on screen. That list is read from your `whkdrc`, so it always matches.

| Keys | Does |
|---|---|
| Super (tap on its own) | Flow Launcher: search apps, files, settings, maths and the web. It replaces the Start menu |
| Super + Space | The Windows Start menu, as a backup |
| Super + N | Notifications list (same as clicking the bell) |
| Super + A | Control Center (quick settings) |
| Super + Enter | Terminal |
| Super + B | Browser |
| Super + E | Files (file manager) |
| Super + Shift + E | Yazi (terminal file manager) |
| Super + Q | Quit the app completely: closes it like Alt+F4, and if it would carry on in the tray (Discord, Steam, Spotify) ends it. If it asks "Save changes?", nothing is killed |
| Super + W | Close window |
| Super + F / Super + Ctrl + F | Expand the window to fill the workspace, keeping the gaps and border (press again to shrink back) |
| Super + Alt + F | True fullscreen (sends F11 to the app) |
| Super + T / Super + V | Float or unfloat the window |
| Super + J | Flip the split (like Hyprland's togglesplit) |
| Super + left-drag | Move a window with the mouse; drop it on another tile to swap them |
| Super + scroll | Next / previous workspace |
| Super + arrows | Focus left, right, up or down |
| Super + Shift + arrows | Swap window |
| Super + Ctrl + arrows | Stack onto a neighbour (like Hyprland groups) |
| Super + Alt + Tab / Super + G | Next window in stack / unstack |
| Super + = / Super + - | Resize (add Shift for vertical) |
| Super + 1-9, 0 | Go to workspace 1-10 |
| Super + Shift + 1-9, 0 | Move window to that workspace (you go with it) |
| Super + Shift + Alt + 1-9, 0 | Send window to that workspace (you stay) |
| Super + Tab / Super + Shift + Tab | Next / previous workspace |
| Super + Ctrl + Tab | Back to the last workspace |
| Super + Shift + Alt + Left/Right | Move the workspace to the other monitor |
| Super + Alt + Left/Right | Move the window to the other monitor |
| Super + Ctrl + Alt + Left/Right | Focus the other monitor |
| Super + S / Super + Alt + S | Show or hide the scratchpad (workspace 10, like Hyprland's special workspace) / send a window there |
| Print / Super + Shift + S | Screenshot of an area |
| Super + Escape | Lock |
| Super + Shift + Space | Next layout (BSP, columns, rows, grid...) |
| Super + P | Pause tiling |
| Super + Shift + C | Reload komorebi config |
| Super + Ctrl + Shift + Space | Pick a theme |
| Super + Alt + P | Ultimate Performance on/off |
| Super + L | Lock (Windows, can't be changed) |

The workspace keys work like Hyprland's. The Windows key's own shortcuts are switched off so these take priority. A small hidden helper (Desktop-Shell) handles the Super tap, Super + Space and keeping the taskbar off. It runs elevated, so it also works over admin windows.

## WinUtil

Chris Titus Tech's **WinUtil** is in Start, so Flow Launcher finds it: tap Super and type `winutil`. It downloads and runs the latest official release from GitHub as administrator each time, so it's always current.

## Adding your own apps

Drop installers into the **`Apps`** folder (or use **Your apps** in the app) before building the stick, and setup installs them for you at first sign-in:
- `.msi` installs silently, and `.msix`/`.appx` install for you.
- `.exe` installs silently when it's an Inno Setup, NSIS, InstallShield or WiX installer, which covers most of them. For any other installer, add a `.args` file with the same name containing its silent switches. Without one, the installer just opens for you to click through.
- `winget.txt` takes one winget ID per line, for example `Mozilla.Firefox`.

Every file's digital signature is checked. Unsigned ones still install, because you added them, but they're listed in `SETUP-PROBLEMS.txt`. On a PC that's already installed, put them in `Apps` and pick **Repair this PC** in the app.

## The Win11 Custom app on the installed PC

The same app you built the stick with is installed too: open **Win11 Custom** from Start (or type it in Flow). It shows whether setup finished, how many problems it hit, the current theme and the power mode. From its menu you can:

- show setup progress while setup runs, show the setup problems, or **run setup again** (repair)
- **change theme** from a list with colour swatches, turn **performance mode** on or off, **fix displays**, restart the tiling desktop and bar, or show the keybindings
- **update all apps** (topgrade in its own window) or **install Windows updates now**, with a progress bar
- open WinUtil or the setup log

Running setup again and Windows Update ask for admin once. Everything else runs as you.

## Themes and performance mode

**Changing the theme is one click:** use the palette icon in the bar (next to the ?), the *Theme* button in the Control Center, or Super + Ctrl + Shift + Space. Pick a theme with the arrow keys, and the bar, borders, terminal, wallpaper and Spotify all change together, live.

- **Theme:** press Super + Ctrl + Shift + Space, or pick *Change theme* in the Win11 Custom app (or Start > *Desktop* > *Change theme*). Each theme is shown with its colours, and Enter applies it.
- **Taskbar:** the Windows taskbar is permanently off on every screen, and it stays off even if Explorer restarts. Use the bar, Flow (tap Super) or Start (Super + Space) instead.
- **Ultimate Performance:** press Super + Alt + P to toggle it, or use Start > *Desktop* > *Performance mode ON* / *OFF*. OFF goes back to Balanced. A notification says which is active.

## Changing things

| What | Where |
|---|---|
| Tiling, gaps, borders, animations, colours | `%USERPROFILE%\.config\komorebi\komorebi.json` |
| Keys | `%USERPROFILE%\.config\whkdrc` |
| Bar widgets | `%USERPROFILE%\.config\yasb\config.yaml` |
| Weather in the bar | Free key from weatherapi.com: Win11 Custom app > **Weather: turn it on**, or put `weather.txt` (line 1 the key, optional line 2 your town) in the kit's **Apps** folder before building the stick. Without a key the weather is simply left off the bar. |
| Bar look | `%USERPROFILE%\.config\yasb\styles.css` (keep the `theme-colors` block so themes still recolour it). More bar designs: <https://yasb.dev/themes> |

Community setups to borrow from: the komorebi example configs (<https://lgug2z.github.io/komorebi/example-configurations.html>), the app rules (`komorebic fetch-app-specific-configuration`) and the YASB wiki (<https://github.com/amnweb/yasb/wiki>).

The account name, computer name, region, time zone, install drive and main screen are all on the app's **Your PC** page, saved in `profile.json` next to the app. The readable copies of every script and config are in `app\source\`; they're embedded in `app\autounattend.xml`, and the app fills in your choices when it writes the stick.

## Known limits

- Win11 Custom has been tested on a small number of PCs. Anything that fails during setup is listed in `SETUP-PROBLEMS.txt` on the desktop and in `C:\Windows\Setup\Scripts\firstlogon.log`; please include those when you report a problem.
- Sunbird and Spicetify are third-party client mods and are off unless you switch them on. Client mods break Discord's and Spotify's terms, so your account could in theory be actioned.
- Microsoft keeps closing local-account workarounds. This uses the answer-file method, which still works on 25H2 but could change in a later release.
- Edge removal on a fully patched build relies on EdgeRemover (public domain, <https://github.com/he3als/EdgeRemover>). If Microsoft breaks that, Edge stays installed but can't run, and EdgeGuard keeps retrying at every sign-in.
- The taskbar is hidden, not deleted, because Explorer still runs the tray and notifications underneath. To get it back, disable the *DesktopShell* task in Task Scheduler (under *Custom*) and sign out.
- Explorer still has to run, because tray icons and notifications depend on it. It no longer shows Home, Gallery, recent files or OneDrive ads, and Files opens instead of it.
- Hover the maximise button for Windows' Snap Layouts. They're most useful for floating windows (Super + T or V), because komorebi puts tiled windows back in their tile. Clicking maximise expands the window inside the gaps. Dragging a window to a screen edge doesn't snap, and there's no snap bar at the top, so komorebi's tiling isn't fought.
- Animations run at the fastest refresh rate of your screens, which setup checks on the PC.

## Credits

Win11 Custom installs and configures other people's excellent work. It downloads each of them from its official source at install time; none are bundled, except the YASB bar style noted below.

- [komorebi](https://github.com/LGUG2Z/komorebi) and [whkd](https://github.com/LGUG2Z/whkd) by LGUG2Z (tiling and hotkeys; komorebi has its own licence, free for personal use)
- [YASB](https://github.com/amnweb/yasb) and the **Shibumi** bar theme by MrDLingters from the [YASB theme gallery](https://github.com/amnweb/yasb-themes) (MIT; the bar style ships recoloured in `app\source\config\yasb`)
- [Flow Launcher](https://github.com/Flow-Launcher/Flow.Launcher), [Files](https://github.com/files-community/Files), [ShareX](https://github.com/ShareX/ShareX), [Twinkle Tray](https://github.com/xanderfrangos/twinkle-tray), [UniGetUI](https://github.com/marticliment/UniGetUI), [topgrade](https://github.com/topgrade-rs/topgrade), [Yazi](https://github.com/sxyazi/yazi), [Starship](https://github.com/starship/starship), [Everything](https://www.voidtools.com/)
- [EdgeRemover](https://github.com/he3als/EdgeRemover) (public domain) and [Fido](https://github.com/pbatard/Fido) (GPL-3.0, downloaded and signature checked, never bundled)
- Colour palettes from [Nord](https://www.nordtheme.com/), [Tokyo Night](https://github.com/folke/tokyonight.nvim), [Catppuccin](https://github.com/catppuccin/catppuccin), [Gruvbox](https://github.com/morhetz/gruvbox), [Everforest](https://github.com/sainnhe/everforest), [Kanagawa](https://github.com/rebelot/kanagawa.nvim), [Rosé Pine](https://github.com/rose-pine) and others
- Wallpapers are downloaded on your PC from [nordic-wallpapers](https://github.com/linuxdotexe/nordic-wallpapers), [tokyonight-wallpapers](https://github.com/atraxsrc/tokyonight-wallpapers), [catppuccin-wallpapers](https://github.com/zhichaoh/catppuccin-wallpapers), [gruvbox-wallpapers](https://github.com/AngelJumbo/gruvbox-wallpapers), [everforest-walls](https://github.com/Apeiros-46B/everforest-walls), [Rosé Pine wallpapers](https://github.com/rose-pine/wallpapers) and [dharmx/walls](https://github.com/dharmx/walls); they belong to their artists

Windows is a trademark of Microsoft. Win11 Custom isn't affiliated with or endorsed by Microsoft or any of the projects above.

## Licence

See [LICENSE](LICENSE).
