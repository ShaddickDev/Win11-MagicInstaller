#!/usr/bin/env bash
# make-usb.sh - builds the Win11 Custom USB stick from Linux: everything the Windows app does.
#
#   1. Plug in the USB stick (8 GB or bigger; it will be erased).
#   2. Run:  ./app/linux/make-usb.sh
#      It asks the "Your PC" questions (account, PC name, region, time zone, which drive to install onto,
#      main screen, custom installs), downloads Windows 11 from Microsoft if there's no ISO here yet,
#      builds the stick, carries over your Wi-Fi and can restart straight into the stick.
#   ./app/linux/make-usb.sh --profile   asks the "Your PC" questions again
#   The window app (./win11-custom, "Win11 Custom" in your app launcher) runs this same script for its
#   Build button, with W11C_GUI=1: no questions in the terminal, progress lines for the window instead.
#   Your own installers go in the Apps folder; winget IDs go in Apps/winget.txt, one per line.
#   After the first run, a folder watcher is on: just drag an ISO into this folder and this starts
#   by itself in a new terminal. (./app/linux/make-usb.sh --unwatch turns that off, --watch turns it back on.)
#
# Output:
#   - <your iso name>-custom.iso in this folder: the ISO with everything from this zip baked in
#     (autounattend.xml, scripts, desktop config, this PC's Realtek Wi-Fi/Bluetooth/storage drivers)
#   - the USB stick, written with exactly the same files and checked file by file.
# Everything is also logged to make-usb.log.

set -Eeuo pipefail
SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # <folder>/app/linux
APPDIR="$(cd "$SELF/.." && pwd)"                         # <folder>/app: answer file, autowipe
HERE="$(cd "$SELF/../.." && pwd)"                        # <folder>: the ISO, Apps, log, .work
cd "$HERE"

say()  { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
GUI="${W11C_GUI:-}"
# mark <from> <to> <text>: where the window app's progress bar is (0-1); a "NN%" in the lines after it moves the bar from <from> to <to>
mark() { [[ -n $GUI ]] && printf '@@P %s %s %s\n' "$1" "$2" "$3" || true; }
warn() { printf '\033[1;33m%s\033[0m\n' "$*"; }
die()  { printf '\n\033[1;31mStopped: %s\033[0m\n' "$*" >&2; printf '\033[1;31mThe USB stick %s.\033[0m\n' "${STICK_STATE:-was not touched}" >&2; exit 1; }
# Prefer compiled Rust CLI backend (zero Python dependency); fall back to Python scripts only in raw source checkouts
RUST_CLI="$SELF/win11-magic-cli"
run_cli() {
    if [[ -x $RUST_CLI ]]; then "$RUST_CLI" "$@"; else python3 -I "$SELF/w11c.py" "$@"; fi
}
run_drv() {
    if [[ -x $RUST_CLI ]]; then
        if [[ ${1:-} == --split ]]; then "$RUST_CLI" split-drivers "$2"; else "$RUST_CLI" fetch-drivers "$1"; fi
    else
        python3 -I "$SELF/fetch-drivers.py" "$@"
    fi
}

# ---------------------------------------------------------------- folder watcher
# Once installed (it is, automatically, the first time you run this), dropping a Windows ISO into
# this folder starts this script by itself in a new terminal. ./make-usb.sh --unwatch turns it off.
UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"
UNIT=win11-usb-watch
install_watch() {
    command -v systemctl >/dev/null || { echo "systemd not found, so the folder watcher can't be set up."; return 0; }
    [[ $HERE != *" "* ]] || { echo "The folder watcher needs a folder path without spaces; skipped."; return 0; }
    mkdir -p "$UNIT_DIR"
    cat > "$UNIT_DIR/$UNIT.path" <<UNITEOF
[Unit]
Description=Start the Windows USB build when an ISO is dropped into $HERE

[Path]
PathChanged=$HERE
Unit=$UNIT.service

[Install]
WantedBy=default.target
UNITEOF
    cat > "$UNIT_DIR/$UNIT.service" <<UNITEOF
[Unit]
Description=Windows USB build (started by the ISO watcher)

[Service]
Type=simple
ExecStart="$SELF/iso-watch.sh"
UNITEOF
    chmod +x "$SELF/iso-watch.sh" 2>/dev/null || true
    systemctl --user daemon-reload 2>/dev/null || true
    systemctl --user enable --now "$UNIT.path" >/dev/null 2>&1 \
        && echo "Folder watcher is on: drop a Windows ISO into $HERE and the build starts by itself." \
        || echo "Couldn't start the folder watcher (systemctl --user failed)."
    # Mark ISOs that are already here as seen, so turning the watcher on doesn't start a build by surprise
    mkdir -p "$HERE/.work"
    find -L "$HERE" -maxdepth 1 -type f -iname '*.iso' ! -iname '*-custom.iso' -print0 2>/dev/null \
        | while IFS= read -r -d '' f; do echo "$(basename "$f") $(stat -L -c '%s %Y' "$f")"; done >> "$HERE/.work/isos-seen"
}
case "${1:-}" in
    --watch) install_watch; exit 0 ;;
    --unwatch)
        systemctl --user disable --now "$UNIT.path" >/dev/null 2>&1 || true
        rm -f "$UNIT_DIR/$UNIT.path" "$UNIT_DIR/$UNIT.service"; systemctl --user daemon-reload 2>/dev/null || true
        echo "Folder watcher is off."; exit 0 ;;
esac
if [[ $EUID -ne 0 && ! -f $UNIT_DIR/$UNIT.path ]]; then install_watch; fi

# ---------------------------------------------------------------- Your PC (asked as you, before sudo)
if [[ -z ${W11C_ASKED:-} ]]; then
    export W11C_ASKED=1
    [[ -x $RUST_CLI ]] || command -v python3 >/dev/null || { echo "Installing python (needed for the setup questions)"; sudo pacman -S --needed --noconfirm python; }
    if [[ ! -f $HERE/profile.json || ${1:-} == --profile ]]; then
        run_cli profile "$HERE" || exit 1
    else
        run_cli show "$HERE/profile.json"
        read -rp "  Enter to use these, or C to change them: " a
        [[ ${a,,} == c* ]] && { run_cli profile "$HERE" || exit 1; }
    fi
    # No Windows image here yet: download it straight from Microsoft (the Media Creation Tool's own files)
    if [[ -z $(find -L "$HERE" -maxdepth 1 -type f \( -iname '*.iso' -o -iname '*.esd' \) ! -iname '*-custom.iso' -print -quit) ]]; then
        echo; echo "  No Windows 11 ISO in $HERE yet, so it's downloaded from Microsoft now (about 6 GB)."
        run_cli download "$HERE" || exit 1
    fi
fi

if [[ $EUID -ne 0 ]]; then
    exec sudo --preserve-env=HOME,W11C_ASKED,USB_DEVICE,W11C_SAVE_ISO,W11C_PC_CHECK,W11C_NODRIVERS,W11C_BOOT2023,W11C_ISO,W11C_GUI,W11C_ERASE bash "$SELF/$(basename "${BASH_SOURCE[0]}")" "$@"
fi
exec > >(tee -a "$HERE/make-usb.log") 2>&1
echo; echo "===== make-usb.sh $(date) ====="
trap 'die "a command failed at line $LINENO: $BASH_COMMAND (full log: make-usb.log)"' ERR

WORK="$HERE/.work"
ISO_MNT="$WORK/isomnt"   # the ISO mounted read-only, if possible
STAGE="$WORK/stage"      # the custom build's files: ISO + autounattend + drivers, Pro only
USB_MNT="$WORK/usb"
cleanup() {
    mountpoint -q "$ISO_MNT" 2>/dev/null && umount "$ISO_MNT" || true
    mountpoint -q "$USB_MNT" 2>/dev/null && umount "$USB_MNT" || true
    if [[ -n ${UDEV_RULE:-} && -f $UDEV_RULE ]]; then rm -f "$UDEV_RULE"; udevadm control --reload 2>/dev/null || true; fi
    # Hand what this run made back to you (it ran as root), so the next download or build as you can write here
    local own; own="$(stat -c %u:%g "$HERE")"
    chown -R "$own" "$WORK" "$HERE/make-usb.log" ${OUT_ISO:+"$OUT_ISO"} $([[ -f $HERE/profile.json ]] && echo "$HERE/profile.json") 2>/dev/null || true
}
trap cleanup EXIT

# ---------------------------------------------------------------- tools
say "Checking tools"
mark 0.00 0.01 "Getting the tools it needs"
need=()
command -v wimlib-imagex >/dev/null || need+=(wimlib)
command -v mkfs.fat     >/dev/null || need+=(dosfstools)
command -v parted       >/dev/null || need+=(parted)
command -v rsync        >/dev/null || need+=(rsync)
command -v bsdtar       >/dev/null || need+=(libarchive)
command -v 7z           >/dev/null || need+=(7zip)
command -v xorriso      >/dev/null || need+=(libisoburn)
[[ -x $RUST_CLI ]] || command -v python3 >/dev/null || need+=(python)
command -v curl         >/dev/null || need+=(curl)
command -v efibootmgr   >/dev/null || need+=(efibootmgr)
if ((${#need[@]})); then
    command -v pacman >/dev/null || die "please install: ${need[*]}"
    echo "Installing: ${need[*]}"
    pacman -S --needed --noconfirm "${need[@]}"
fi
[[ -f $APPDIR/autounattend.xml ]] || die "autounattend.xml is missing from $APPDIR. Unzip the whole package again."

# ---------------------------------------------------------------- ISO
say "Finding the Windows ISO"
mark 0.01 0.01 "Reading the ISO"
if [[ -n ${W11C_ISO:-} && -f ${W11C_ISO:-} ]]; then
    ISO="$W11C_ISO"
else
    mapfile -t isos < <(find -L "$HERE" -maxdepth 1 -type f \( -iname '*.iso' -o -iname '*.esd' \) ! -iname '*-custom.iso' | sort)
    if ! ((${#isos[@]})); then
        die "no Windows 11 ISO or ESD found in $HERE. Download Windows 11 or drop an ISO into $HERE."
    fi
    if ((${#isos[@]} > 1)); then
        mapfile -t isos < <(ls -Lt -- "${isos[@]}")
        echo "More than one Windows image here; using the newest."
    fi
    ISO="${isos[0]}"
fi
OUT_ISO="${ISO%.*}-custom.iso"
echo "Using ${ISO##*/}"
# ---------------------------------------------------------------- USB
say "Finding the USB stick"
# Disks that hold the running system (/, /boot, /home, swap, the LUKS root...) are never offered.
system_disks() {
    local src
    for mp in / /boot /boot/efi /efi /home; do
        src="$(findmnt -no SOURCE "$mp" 2>/dev/null | sed 's/\[.*//')" || true
        [[ -n $src ]] || continue
        lsblk -lnspo NAME,TYPE "$src" 2>/dev/null | awk '$2=="disk"{print $1}' || true
    done
    { swapon --noheadings --show=NAME 2>/dev/null || true; } | while read -r sw; do
        lsblk -lnspo NAME,TYPE "$sw" 2>/dev/null | awk '$2=="disk"{print $1}' || true
    done
}
find_usb() {
    local sys; sys="$(system_disks | sort -u)"
    # USB transport, or flagged removable / hot-pluggable; must have media (size > 0)
    local line name type tran rm hp size
    lsblk -dbpnP -o NAME,TYPE,TRAN,RM,HOTPLUG,SIZE | while read -r line; do
        name="$(sed -n 's/.*NAME="\([^"]*\)".*/\1/p' <<<"$line")"
        type="$(sed -n 's/.*TYPE="\([^"]*\)".*/\1/p' <<<"$line")"
        tran="$(sed -n 's/.*TRAN="\([^"]*\)".*/\1/p' <<<"$line")"
        rm="$(sed -n 's/.* RM="\([^"]*\)".*/\1/p' <<<"$line")"
        hp="$(sed -n 's/.*HOTPLUG="\([^"]*\)".*/\1/p' <<<"$line")"
        size="$(sed -n 's/.*SIZE="\([^"]*\)".*/\1/p' <<<"$line")"
        [[ $type == disk && $size =~ ^[0-9]+$ && $size -gt 0 ]] || continue
        [[ $tran == usb || $rm == 1 || $hp == 1 ]] || continue
        [[ $name == /dev/zram* || $name == /dev/loop* || $name == /dev/sr* ]] && continue
        grep -qx "$name" <<<"$sys" && continue
        echo "$name"
    done
}
mapfile -t cands < <(find_usb)
if ((${#cands[@]} == 0)) && [[ -z ${USB_DEVICE:-} ]]; then
    echo "No USB stick found yet. Plug it in now (waiting up to 2 minutes)..."
    for _ in $(seq 1 60); do
        sleep 2
        mapfile -t cands < <(find_usb)
        ((${#cands[@]})) && break
    done
fi
if ((${#cands[@]} == 0)) && [[ -z ${USB_DEVICE:-} ]]; then
    echo; echo "Drives this PC can see:"
    lsblk -do NAME,SIZE,TRAN,RM,HOTPLUG,MODEL
    die "no USB stick found. Send me the list above and I'll sort it out."
fi
if [[ -n $GUI ]]; then                       # picked in the window app: must be a stick this script offers too
    [[ -n ${USB_DEVICE:-} ]] && printf '%s\n' "${cands[@]}" | grep -qx -- "$USB_DEVICE" \
        || die "the stick picked in the app (${USB_DEVICE:-none}) isn't a USB stick this PC can safely erase. Plug it in again."
    USB="$USB_DEVICE"
elif [[ -n ${USB_DEVICE:-} ]]; then          # advanced: USB_DEVICE=/dev/sdX ./make-usb.sh
    USB="$USB_DEVICE"
elif ((${#cands[@]} == 1)); then
    USB="${cands[0]}"
else
    echo "More than one USB drive is plugged in:"
    for i in "${!cands[@]}"; do
        printf '  %d) %s  %s  %s\n' $((i+1)) "${cands[$i]}" "$(lsblk -dno SIZE "${cands[$i]}")" "$(lsblk -dno MODEL "${cands[$i]}")"
    done
    read -rp "Which one? [1-${#cands[@]}] " n
    [[ $n =~ ^[0-9]+$ ]] && ((n >= 1 && n <= ${#cands[@]})) || die "no drive chosen"
    USB="${cands[$((n-1))]}"
fi
SIZE_B="$(lsblk -bdno SIZE "$USB")"
((SIZE_B >= 7000000000)) || die "$USB is too small (needs 8 GB)."
echo
warn "  $USB  $(lsblk -dno SIZE "$USB")  $(lsblk -dno VENDOR,MODEL "$USB" | xargs)"
warn "  Everything on this USB drive will be erased."
if [[ -n $GUI ]]; then
    # ERASE was typed in the window app, for this exact stick
    [[ ${W11C_ERASE:-} == "ERASE $USB" ]] || die "ERASE wasn't confirmed for $USB in the app."
else
    read -rp "  Type ERASE to continue: " answer
    [[ $answer == ERASE ]] || die "cancelled, nothing was changed."
fi


# ---------------------------------------------------------------- build (skipped if a finished build is already here)
mkdir -p "$WORK" "$ISO_MNT" "$USB_MNT"
# Whose drivers go on the stick. W11C_PC_CHECK=<pc-check.json>: the PC that file was made on (Check This PC.cmd);
# W11C_NODRIVERS=1: none (another PC, not checked); otherwise this PC's. The Windows image is reused either way.
if [[ -n ${W11C_PC_CHECK:-} ]]; then
    [[ -f $W11C_PC_CHECK ]] || die "the other PC's check ($W11C_PC_CHECK) is missing."
    DRVMODE="check:$(sha256sum "$W11C_PC_CHECK" | cut -c1-16)"
elif [[ -n ${W11C_NODRIVERS:-} ]]; then DRVMODE=none; else DRVMODE=this-pc; fi
ISO_KEY="$(basename "$ISO") $(stat -L -c '%s %Y' "$ISO")"
if [[ -f $WORK/stage.built && -d $STAGE/sources && -f $STAGE/sources/install.swm && -f $STAGE/sources/boot.wim && $(cat "$WORK/stage.built" 2>/dev/null) == "$ISO_KEY" ]]; then
    say "Reusing the custom build from the last run"
    mark 0.55 0.55 "Reusing the image from last time"
else
rm -f "$WORK/stage.built" "$WORK/boot.patched" "$WORK/drivers.mode" "$WORK"/bootmgr-2011*.efi; rm -rf "$WORK/fonts-2011"
# ---------------------------------------------------------------- read the ISO
say "Reading ${ISO##*/}"
mark 0.01 0.10 "Reading the ISO"
mkdir -p "$WORK" "$ISO_MNT" "$USB_MNT"
FREE_KB="$(df -Pk "$WORK" | awk 'NR==2{print $4}')"
((FREE_KB > 20000000)) || die "needs about 20 GB free space in $HERE for the build (only $((FREE_KB/1024/1024)) GB free)."
rm -rf "$STAGE"; mkdir -p "$STAGE"
SRC=""; SRC_IMG=""
if [[ ${ISO,,} == *.esd ]]; then
    # Microsoft's own download: one .esd with the installer files, Windows Setup's start-up system and every edition
    wimlib-imagex info "$ISO" > "$WORK/editions.txt" || die "wimlib couldn't read ${ISO##*/}. Is the download complete?"
    idx() { awk -F': *' -v n="$1" '/^Index/{i=$2} /^Name/{if($2==n && !f){print i; f=1}}' "$WORK/editions.txt"; }
    MEDIA="$(idx 'Windows Setup Media')"; PE="$(idx 'Microsoft Windows PE (amd64)')"; SETUP="$(idx 'Microsoft Windows Setup (amd64)')"
    [[ -n $MEDIA && -n $PE && -n $SETUP ]] || die "this .esd is not a full Windows 11 download (no installer files in it). Download it again."
    echo "Unpacking the installer files"
    wimlib-imagex apply "$ISO" "$MEDIA" "$STAGE" >/dev/null
    rm -f "$STAGE/sources/boot.wim"
    echo "Building the installer start-up image (fast XPRESS)"
    wimlib-imagex export "$ISO" "$PE" "$STAGE/sources/boot.wim" --compress=XPRESS >/dev/null
    wimlib-imagex export "$ISO" "$SETUP" "$STAGE/sources/boot.wim" --compress=XPRESS --boot >/dev/null
    SRC="$STAGE"; SRC_IMG="$ISO"
fi
# Windows ISOs keep their files in UDF; the ISO9660 part only holds a README.
if [[ -z $SRC ]]; then
    if mount -o loop,ro -t udf "$ISO" "$ISO_MNT" 2>/dev/null || mount -o loop,ro "$ISO" "$ISO_MNT" 2>/dev/null; then
        if [[ -d $ISO_MNT/sources ]]; then SRC="$ISO_MNT"; else umount "$ISO_MNT"; fi
    fi
    if [[ -n $SRC ]]; then
        echo "Mounted the ISO at $ISO_MNT, copying its setup files"
        rsync -rt --exclude=/sources/install.wim --exclude=/sources/install.esd "$SRC/" "$STAGE/"
    else
        echo "Unpacking the ISO with 7-Zip"
        7z x -y -bso0 -bsp0 -o"$STAGE" "$ISO" || die "7-Zip couldn't read the ISO. Is the download complete?"
        [[ -d $STAGE/sources ]] || [[ ! -d $STAGE/SOURCES ]] || mv "$STAGE/SOURCES" "$STAGE/sources"
        SRC="$STAGE"
    fi
fi
chmod -R u+rwX "$STAGE"
[[ -z $SRC_IMG ]] && for f in "$SRC/sources/install.wim" "$SRC/sources/install.esd"; do [[ -f $f ]] && SRC_IMG="$f"; done
[[ -n $SRC_IMG ]] || die "this ISO has no sources/install.wim or install.esd. Is it a Windows 11 ISO?"
echo "Looking for Windows 11 Pro in ${SRC_IMG##*/}"
wimlib-imagex info "$SRC_IMG" > "$WORK/editions.txt" || die "wimlib couldn't read ${SRC_IMG##*/}."
PRO_INDEX="$(awk -F': *' '/^Index/{i=$2} /^Name/{if($2=="Windows 11 Pro" && !found){print i; found=1}}' "$WORK/editions.txt")"
if [[ -z $PRO_INDEX ]]; then
    echo "Editions in this ISO:"; awk -F': *' '/^Name/{print "  - "$2}' "$WORK/editions.txt"
    die "this image doesn't contain 'Windows 11 Pro'. Send me the list above and I'll adjust the build."
fi
echo "Windows 11 Pro is image $PRO_INDEX"
[[ -f $STAGE/efi/microsoft/boot/efisys_noprompt.bin || -f $STAGE/efi/microsoft/boot/efisys.bin ]] \
    || die "this ISO has no UEFI boot image (efi/microsoft/boot/efisys.bin)."

# ---------------------------------------------------------------- build the custom file set
say "Building the custom Windows 11 Pro image (fast XPRESS)"
mark 0.12 0.45 "Keeping only Windows 11 Pro"
rm -f "$WORK/install.wim"
wimlib-imagex export "$SRC_IMG" "$PRO_INDEX" "$WORK/install.wim" --compress=XPRESS
mountpoint -q "$ISO_MNT" && umount "$ISO_MNT"
rm -f "$STAGE/sources/install.wim" "$STAGE/sources/install.esd" "$STAGE/sources/"install*.swm
# Split into <4 GB pieces so it fits FAT32 (USB) and needs no >4 GB files in the ISO either.
mark 0.45 0.55 "Splitting it into pieces under 4 GB"
wimlib-imagex split "$WORK/install.wim" "$STAGE/sources/install.swm" 3800
rm -f "$WORK/install.wim"
[[ -f $APPDIR/autowipe.cmd ]] && cp "$APPDIR/autowipe.cmd" "$STAGE/autowipe.cmd"; [[ -f $APPDIR/autoinstall.exe ]] && cp "$APPDIR/autoinstall.exe" "$STAGE/autoinstall.exe"; [[ -f $APPDIR/bin/w11m-fat32.exe ]] && cp "$APPDIR/bin/w11m-fat32.exe" "$STAGE/w11m-fat32.exe"; rm -f "$STAGE/autowipe.done"; rm -rf "$STAGE/Apps"; [[ -d $HERE/Apps ]] && cp -r "$HERE/Apps" "$STAGE/Apps"
if [[ -f $APPDIR/bin/win11-magic-wm.exe ]]; then
    mkdir -p "$STAGE/Setup" "$STAGE/sources/\$OEM\$/\$\$/Setup/Scripts"
    cp "$APPDIR/bin/win11-magic-wm.exe" "$STAGE/Setup/Win11 Magic Install WM.exe"
    cp "$APPDIR/bin/win11-magic-wm.exe" "$STAGE/sources/\$OEM\$/\$\$/Setup/Scripts/Win11 Magic Install WM.exe"
fi
wimlib-imagex verify "$STAGE/sources/install.swm" --ref="$STAGE/sources/install*.swm" >/dev/null 2>&1 \
    || die "the new Windows image failed its check."

printf '%s\n' "$ISO_KEY" > "$WORK/stage.built"
fi

# ---------------------------------------------------------------- final layout (also fixes builds from older versions)
say "Arranging drivers and answer file"
mark 0.55 0.58 "Adding the answer file, your apps and the drivers"
# Your account name, PC name, region and time zone go into the answer file. They come from profile.json
# (the Windows app's "Your PC" page writes it); without one, you're asked for the account name here.
# The drive picked there (if any) goes in target.txt: the installer erases only that one, after a countdown.
if [[ ! -f $HERE/profile.json ]]; then
    run_cli profile "$HERE" || die "an account name is needed."
fi
W11C_UILANG="$(wimlib-imagex info "$STAGE/sources/install.swm" 1 2>/dev/null | awk -F': *' '/^Default Language/{print $2; exit}' || true)" \
run_cli answer "$HERE/profile.json" "$APPDIR/autounattend.xml" "$STAGE/autounattend.xml"
run_cli target "$HERE/profile.json" "$STAGE"
[[ -f $APPDIR/autowipe.cmd ]] && cp "$APPDIR/autowipe.cmd" "$STAGE/autowipe.cmd"; [[ -f $APPDIR/autoinstall.exe ]] && cp "$APPDIR/autoinstall.exe" "$STAGE/autoinstall.exe"; [[ -f $APPDIR/bin/w11m-fat32.exe ]] && cp "$APPDIR/bin/w11m-fat32.exe" "$STAGE/w11m-fat32.exe"; rm -f "$STAGE/autowipe.done"; rm -rf "$STAGE/Apps"; [[ -d $HERE/Apps ]] && cp -r "$HERE/Apps" "$STAGE/Apps"
if [[ -f $APPDIR/bin/win11-magic-wm.exe ]]; then
    mkdir -p "$STAGE/Setup" "$STAGE/sources/\$OEM\$/\$\$/Setup/Scripts"
    cp "$APPDIR/bin/win11-magic-wm.exe" "$STAGE/Setup/Win11 Magic Install WM.exe"
    cp "$APPDIR/bin/win11-magic-wm.exe" "$STAGE/sources/\$OEM\$/\$\$/Setup/Scripts/Win11 Magic Install WM.exe"
fi
# The desktop's icon font, so the bar and dock have their icons without internet too
if [[ -d $APPDIR/fonts ]]; then
    mkdir -p "$STAGE/Setup/Fonts" "$STAGE/sources/\$OEM\$/\$\$/Fonts"
    cp "$APPDIR"/fonts/*.ttf "$STAGE/Setup/Fonts/"
    cp "$APPDIR"/fonts/*.ttf "$STAGE/sources/\$OEM\$/\$\$/Fonts/"
fi
# Only storage-controller drivers may sit in $WinPEDriver$ (Setup aborts with 0xE0000219 on
# anything else); Wi-Fi/Bluetooth/network drivers go to Drivers\ and are installed after setup.
if [[ $(cat "$WORK/drivers.mode" 2>/dev/null) != "$DRVMODE" || ! -d $WORK/drivers ]]; then
    rm -rf "$WORK/drivers"; mkdir -p "$WORK/drivers"
    case $DRVMODE in
        check:*) say "Getting Windows drivers for the other PC's network, Wi-Fi, Bluetooth and storage"
                 W11C_PC_CHECK="$W11C_PC_CHECK" run_drv "$WORK/drivers" || warn "Driver download had problems; carrying on without them." ;;
        none)    say "No extra drivers (the stick is for another PC that wasn't checked)" ;;
        *)       say "Getting Windows drivers for this PC's Wi-Fi, Bluetooth, network and storage"
                 run_drv "$WORK/drivers" || warn "Driver download had problems; carrying on without them." ;;
    esac
    echo "$DRVMODE" > "$WORK/drivers.mode"
fi
rm -rf "$STAGE/\$WinPEDriver\$" "$STAGE/Drivers"
if [[ -n $(find "$WORK/drivers" -iname '*.inf' -print -quit 2>/dev/null) ]]; then
    mkdir -p "$STAGE/\$WinPEDriver\$"
    cp -r "$WORK/drivers/." "$STAGE/\$WinPEDriver\$/"
fi
run_drv --split "$STAGE"
NDRV="$(find "$STAGE/\$WinPEDriver\$" "$STAGE/Drivers" -iname '*.inf' 2>/dev/null | wc -l || true)"

# ---------------------------------------------------------------- start straight into the Nord installer window
# Windows Setup's start-up image (boot.wim, edition 2) gets a winpeshl.ini that runs autoinstall.exe; the normal
# Windows Setup is the fallback. Edition 2 is then marked as the one the stick starts: without that mark the
# stick stops at a blue Recovery screen (winload.efi, 0xc000000f).
if [[ -f $STAGE/sources/boot.wim && -f $STAGE/autoinstall.exe && $(cat "$WORK/boot.patched" 2>/dev/null) != v3 ]]; then
    say "Making the stick start in the Win11 Magic Install window"
    PT="$WORK/bootpatch"; rm -rf "$PT"; mkdir -p "$PT"
    printf '[LaunchApps]\r\n%%SYSTEMROOT%%\\System32\\wpeinit.exe\r\n%%SYSTEMROOT%%\\System32\\cmd.exe, /c %%SYSTEMROOT%%\\System32\\aw-start.cmd\r\n' > "$PT/winpeshl.ini"
    printf '%s\r\n' '@echo off' \
        'rem Win11 Magic Install: start the Nord installer window from the stick; normal Windows Setup is the fallback.' \
        'rem Wait up to 3 minutes for slow USB controllers to appear, then launch autoinstall.exe (or autowipe.cmd).' \
        'set /a T=0' ':find' \
        'for %%i in (C D E F G H I J K L M N O P Q R S T U V W Y Z) do if exist %%i:\autoinstall.exe ( start "" /wait %%i:\autoinstall.exe & (if not errorlevel 1 echo.> X:\aw-ran) & goto setup )' \
        'for %%i in (C D E F G H I J K L M N O P Q R S T U V W Y Z) do if exist %%i:\autowipe.cmd ( call %%i:\autowipe.cmd & echo.> X:\aw-ran & goto setup )' \
        'set /a T+=1' 'if %T% LSS 120 ( ping -n 2 127.0.0.1 >nul & goto find )' \
        ':setup' 'if exist X:\aw-done exit /b 0' \
        'if exist X:\setup.exe ( X:\setup.exe ) else ( X:\sources\setup.exe )' > "$PT/aw-start.cmd"
    printf 'add "%s" /Windows/System32/winpeshl.ini\nadd "%s" /Windows/System32/aw-start.cmd\n' "$PT/winpeshl.ini" "$PT/aw-start.cmd" \
        | wimlib-imagex update "$STAGE/sources/boot.wim" 2 >/dev/null
    rm -rf "$PT"
    echo v3 > "$WORK/boot.patched"
fi
[[ -f $STAGE/sources/boot.wim ]] && wimlib-imagex info "$STAGE/sources/boot.wim" 2 --boot >/dev/null
# ---------------------------------------------------------------- which signed boot manager the stick starts with
# PCs that revoked Microsoft's 2011 boot certificate (KB5025885) only start a boot manager signed with
# "Windows UEFI CA 2023"; PCs whose firmware doesn't have that 2023 certificate only start the 2011 one.
# W11C_BOOT2023=1 (set from the other PC's check) swaps in the 2023-signed files from boot.wim, exactly as
# Microsoft's Make2023BootableMedia.ps1 does; otherwise the ISO's own 2011-signed boot manager stays.
if [[ ! -f $WORK/bootmgr-2011.efi ]]; then cp "$STAGE/efi/boot/bootx64.efi" "$WORK/bootmgr-2011.efi"; [[ -f $STAGE/bootmgr.efi ]] && cp "$STAGE/bootmgr.efi" "$WORK/bootmgr-2011-root.efi"; cp -r "$STAGE/efi/microsoft/boot/fonts" "$WORK/fonts-2011" 2>/dev/null || true; fi
if [[ -n ${W11C_BOOT2023:-} ]]; then
    say "Using the 2023-signed boot manager (the PC trusts Microsoft's 2023 certificate)"
    EX="$WORK/boot2023"; rm -rf "$EX"; mkdir -p "$EX"
    for f in /Windows/Boot/EFI_EX/bootmgfw_EX.efi /Windows/Boot/EFI_EX/bootmgr_EX.efi /Windows/Boot/Fonts_EX /Windows/Boot/EFI/boot.stl; do   # wimlib paths are case-sensitive
        wimlib-imagex extract "$STAGE/sources/boot.wim" 2 "$f" --dest-dir="$EX" --no-acls >/dev/null 2>&1 || true
    done
    [[ -f $EX/bootmgfw_EX.efi ]] || die "this Windows image has no 2023-signed boot manager (Windows/Boot/EFI_EX). Use a newer ISO."
    cp "$EX/bootmgfw_EX.efi" "$STAGE/efi/boot/bootx64.efi"
    [[ -f $EX/bootmgr_EX.efi ]] && cp "$EX/bootmgr_EX.efi" "$STAGE/bootmgr.efi"
    if [[ -d $EX/Fonts_EX ]]; then
        mkdir -p "$STAGE/efi/microsoft/boot/fonts"
        for f in "$EX"/Fonts_EX/*_EX.ttf; do [[ -f $f ]] || continue; b="$(basename "$f")"; cp "$f" "$STAGE/efi/microsoft/boot/fonts/${b/_EX/}"; done
    fi
    [[ -f $EX/boot.stl && ! -f $STAGE/efi/microsoft/boot/boot.stl ]] && cp "$EX/boot.stl" "$STAGE/efi/microsoft/boot/boot.stl"
    echo 2023 > "$STAGE/efi/boot/w11c-boot2023.txt"   # autowipe.cmd then installs the 2023 boot manager too (bcdboot /bootex)
    rm -rf "$EX"
else
    cp "$WORK/bootmgr-2011.efi" "$STAGE/efi/boot/bootx64.efi"
    [[ -f $WORK/bootmgr-2011-root.efi ]] && cp "$WORK/bootmgr-2011-root.efi" "$STAGE/bootmgr.efi"
    if [[ -d $WORK/fonts-2011 ]]; then mkdir -p "$STAGE/efi/microsoft/boot/fonts"; cp -r "$WORK/fonts-2011/." "$STAGE/efi/microsoft/boot/fonts/"; fi
    rm -f "$STAGE/efi/boot/w11c-boot2023.txt"
fi
# what a UEFI PC reads from the stick before Windows Setup starts
for f in efi/boot/bootx64.efi efi/microsoft/boot/bcd boot/boot.sdi sources/boot.wim; do
    [[ -f $STAGE/$f ]] || die "the installer's start-up file $f is missing. Use another ISO, or delete it and download again."
done
[[ $(wimlib-imagex info "$STAGE/sources/boot.wim" | awk -F': *' '/^Boot Index/{print $2}') == 2 ]] \
    || die "the installer's start-up image isn't marked as bootable, so the stick wouldn't start."

# ---------------------------------------------------------------- optional custom ISO (skipped by default for speed; set W11C_SAVE_ISO=1 to also save an 8 GB ISO)
if [[ -n ${W11C_SAVE_ISO:-} ]]; then
    say "Writing ${OUT_ISO##*/}"
    mark 0.58 0.64 "Saving a custom ISO next to yours"
    EFI_IMG=efi/microsoft/boot/efisys_noprompt.bin
    [[ -f $STAGE/$EFI_IMG ]] || EFI_IMG=efi/microsoft/boot/efisys.bin
    BIOS_ARGS=()
    [[ -f $STAGE/boot/etfsboot.com ]] && BIOS_ARGS=(-b boot/etfsboot.com -no-emul-boot -boot-load-size 8 -eltorito-alt-boot)
    rm -f "$OUT_ISO"
    xorriso -as mkisofs -quiet -iso-level 3 -J -joliet-long -R -V WIN11_CUSTOM \
        "${BIOS_ARGS[@]}" -e "$EFI_IMG" -no-emul-boot \
        -o "$OUT_ISO" "$STAGE"
    echo "Saved $(du -h "$OUT_ISO" | cut -f1) to $OUT_ISO"
else
    OUT_ISO=""
fi

# ---------------------------------------------------------------- write USB
say "Writing the USB stick $USB"
mark 0.64 0.66 "Formatting the stick"
STICK_STATE="was partly written; run this again to finish it"
# Stop the desktop (udisks/desktop automount) from grabbing the stick while we work on it.
DEVNAME="${USB##*/}"
UDEV_RULE="/run/udev/rules.d/99-make-usb-ignore.rules"
mkdir -p /run/udev/rules.d
printf 'KERNEL=="%s*", ENV{UDISKS_IGNORE}="1", ENV{UDISKS_AUTO}="0"\n' "$DEVNAME" > "$UDEV_RULE"
udevadm control --reload 2>/dev/null || true
release_stick() {   # unmount every partition of the stick, however it got mounted
    local p
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        local busy=0
        for p in $(lsblk -lnpo NAME "$USB" | tail -n +2); do
            if findmnt -rn -S "$p" >/dev/null 2>&1; then
                busy=1
                udisksctl unmount -b "$p" --no-user-interaction >/dev/null 2>&1 || umount "$p" 2>/dev/null || umount -l "$p" 2>/dev/null || true
            fi
        done
        ((busy == 0)) && return 0
        sleep 1
    done
    echo "  Still mounted:"; findmnt -rn -o SOURCE,TARGET | grep "^$USB" || true
    die "couldn't unmount $USB. Close any file manager window showing the stick and run this again."
}
release_stick
for p in $(lsblk -lnpo NAME "$USB" | tail -n +2); do wipefs -a "$p" >/dev/null 2>&1 || true; done
wipefs -a "$USB" >/dev/null
dd if=/dev/zero of="$USB" bs=1M count=34 conv=fsync status=none            # old tables + old FAT at 1 MiB
parted -s "$USB" mklabel gpt mkpart WIN11 fat32 1MiB 100% set 1 msftdata on
partprobe "$USB" 2>/dev/null || true; udevadm settle 2>/dev/null || true; sleep 2
PART=""
for _ in 1 2 3 4 5; do
    for c in "${USB}1" "${USB}p1" "$(lsblk -lnpo NAME "$USB" | sed -n 2p)"; do [[ -b $c ]] && { PART="$c"; break 2; }; done
    sleep 2
done
[[ -b $PART ]] || die "the new partition on $USB didn't appear"
wipefs -a "$PART" >/dev/null 2>&1 || true
release_stick
mkfs.fat -F 32 -n WIN11CUSTOM "$PART" >/dev/null
release_stick
mount "$PART" "$USB_MNT"
echo "Copying files to the stick (the progress line is the total)"
mark 0.66 0.92 "Formatting and copying to the stick"
rsync -rt --no-perms --no-owner --no-group --modify-window=2 --info=progress2 "$STAGE/" "$USB_MNT/"
echo "Flushing to the stick (can take a while on slow sticks)"
mark 0.92 0.94 "Flushing to the stick (slow sticks take a while)"
sync
# Evict page cache so verification reads real bytes off flash, not RAM
umount "$USB_MNT"
blockdev --flushbufs "$PART" 2>/dev/null || true
mount "$PART" "$USB_MNT"

# ---------------------------------------------------------------- fast integrity verify (single pass over USB)
say "Verifying boot files and Windows image on the stick"
mark 0.94 1.00 "Verifying boot files and Windows image"
# prints the files on the stick that differ from the build
check_stick() {
    local f
    # Byte-for-byte check on every critical boot & unattended file
    for f in efi/boot/bootx64.efi efi/microsoft/boot/bcd boot/boot.sdi bootmgr.efi sources/boot.wim autounattend.xml autowipe.cmd autoinstall.exe w11m-fat32.exe; do
        [[ ! -f $STAGE/$f ]] || cmp -s "$STAGE/$f" "$USB_MNT/$f" || echo "$f"
    done
    # Fast size check on all copied files
    ( cd "$STAGE" && find . -type f -printf '%P\0' ) | while IFS= read -r -d '' f; do
        [[ -f "$USB_MNT/$f" && $(stat -c '%s' "$STAGE/$f") == $(stat -c '%s' "$USB_MNT/$f") ]] || echo "$f"
    done
    # Single integrity pass over split Windows image
    wimlib-imagex verify "$USB_MNT/sources/install.swm" --ref="$USB_MNT/sources/install*.swm" >/dev/null 2>&1 \
        || ( cd "$STAGE" && ls sources/install*.swm )
}
mapfile -t bad < <(check_stick | sort -u)
if ((${#bad[@]})); then
    # one bad write on an otherwise fine stick: those files are written once more and everything is checked again
    echo "  These didn't match and are copied again: ${bad[*]}"
    for f in "${bad[@]}"; do rm -f "$USB_MNT/$f"; mkdir -p "$(dirname "$USB_MNT/$f")"; cp "$STAGE/$f" "$USB_MNT/$f" || true; done
    sync; umount "$USB_MNT"; blockdev --flushbufs "$PART" 2>/dev/null || true; mount "$PART" "$USB_MNT"
    mapfile -t bad < <(check_stick | sort -u)
fi
((${#bad[@]} == 0)) || die "the USB copy doesn't match (${bad[*]}). Try another stick or port and run this again."
echo "Install script on the stick: v$(sed -n 's/^set "AWVER=\([0-9.]*\)".*/\1/p' "$USB_MNT/autowipe.cmd")"
echo "On the stick now:"
ls -la "$USB_MNT" | sed 's/^/  /'
echo "  sources/: $(find "$USB_MNT/sources" -type f | wc -l) files, including $(find "$USB_MNT/sources" -name 'install*.swm' | wc -l) install.swm part(s)"
# The Wi-Fi this PC knows, so the new Windows is online by itself. Written to the stick only (never to this
# folder); the new Windows imports it and then deletes it from the stick.
run_cli wifi "$USB_MNT/Wifi" || true
rmdir "$USB_MNT/Wifi" 2>/dev/null || true
umount "$USB_MNT"; sync
STICK_STATE="is ready"
# what the window app shows under "Last build", and which stick "Restart into the installer" looks for
printf '%s\n' "$(date +%s)" "${ISO##*/}" "$(stat -L -c '%s %Y' "$ISO")" "$USB" "$(lsblk -dno VENDOR,MODEL "$USB" | xargs)" \
    "$(lsblk -bdno SIZE "$USB")" "$(lsblk -no PARTUUID "$PART" | tr 'A-Z' 'a-z')" > "$WORK/last-build"
mark 1.00 1.00 "Done"

say "Done."
cat <<EOF

  USB stick:  $USB, label WIN11CUSTOM, verified
  Custom ISO: ${OUT_ISO:-skipped for speed (set W11C_SAVE_ISO=1 to also save an ISO)}
  Drivers baked in: $NDRV .inf file(s) (Wi-Fi, Bluetooth, network, storage)

  Boot the PC from the stick in UEFI mode (F12/F11/F8/Esc for the boot menu,
  pick the "UEFI: ..." entry). Secure Boot can stay on.
  Use a USB port on the motherboard itself, not a front-panel or hub port.
EOF

# ---------------------------------------------------------------- restart straight into the stick (this once only)
if [[ -z $GUI && -d /sys/firmware/efi ]]; then
    echo
    read -rp "  Restart into the stick now? Save your work first. (y/N) " a
    [[ ${a,,} == y* ]] && bash "$SELF/w11c-root.sh" restart "$USB"
fi
exit 0
