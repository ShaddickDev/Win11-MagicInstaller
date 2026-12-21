#!/usr/bin/env bash
# w11c-root.sh - the few things the Win11 Custom window app needs root for, besides the build itself.
#
#   w11c-root.sh format  /dev/sdX   erase a USB stick into one clean exFAT partition called USB
#   w11c-root.sh restart /dev/sdX   restart this PC into the Windows installer on the stick (this once only)
#
# Both only accept a USB stick: never a disk that holds the running Linux (/, /boot, /home, swap).
set -Eeuo pipefail
die() { printf 'Stopped: %s\n' "$*" >&2; exit 1; }
[[ $EUID -eq 0 ]] || die "needs root (run it with sudo)."

cmd="${1:-}"; USB="${2:-}"
[[ $USB =~ ^/dev/[A-Za-z0-9]+$ && -b $USB ]] || die "no stick given."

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
read -r type tran rm hp < <(lsblk -dno TYPE,TRAN,RM,HOTPLUG "$USB" | awk '{ if (NF==3) print $1, "-", $2, $3; else print }')
[[ $type == disk ]] || die "$USB isn't a whole disk."
[[ $tran == usb || $rm == 1 || $hp == 1 ]] || die "$USB isn't a USB stick."
system_disks | sort -u | grep -qx -- "$USB" && die "$USB holds the Linux you're using now."

release_stick() {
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
    die "couldn't unmount $USB. Close any file manager window showing the stick and try again."
}

case "$cmd" in
format)
    # One exFAT partition (MBR, labelled USB): works on Windows, Mac, Linux, TVs and cars, and holds files over 4 GB.
    command -v mkfs.exfat >/dev/null || { command -v pacman >/dev/null && pacman -S --needed --noconfirm exfatprogs >/dev/null; } \
        || die "please install exfatprogs."
    command -v parted >/dev/null || { command -v pacman >/dev/null && pacman -S --needed --noconfirm parted >/dev/null; } \
        || die "please install parted."
    echo "@@P 0.10 0.10 Unmounting the stick"
    release_stick
    echo "@@P 0.30 0.30 Erasing it"
    for p in $(lsblk -lnpo NAME "$USB" | tail -n +2); do wipefs -a "$p" >/dev/null 2>&1 || true; done
    wipefs -a "$USB" >/dev/null
    dd if=/dev/zero of="$USB" bs=1M count=34 conv=fsync status=none
    echo "@@P 0.50 0.50 Making one partition, exFAT"
    parted -s "$USB" mklabel msdos mkpart primary ntfs 1MiB 100%     # "ntfs" makes it MBR type 07, what Windows expects for exFAT
    partprobe "$USB" 2>/dev/null || true; udevadm settle 2>/dev/null || true; sleep 2
    PART=""
    for _ in 1 2 3 4 5; do
        for c in "${USB}1" "${USB}p1" "$(lsblk -lnpo NAME "$USB" | sed -n 2p)"; do [[ -b $c ]] && { PART="$c"; break 2; }; done
        sleep 2
    done
    [[ -b $PART ]] || die "the new partition on $USB didn't appear."
    release_stick
    mkfs.exfat -L USB "$PART" >/dev/null
    sync
    echo "@@P 1.00 1.00 Done"
    echo "The stick is clean and empty: $(lsblk -dno VENDOR,MODEL "$USB" | xargs), exFAT, $(lsblk -dno SIZE "$USB" | xargs). It works on Windows, Mac, Linux and TVs."
    ;;
restart)
    # Find (or add) the stick in the UEFI boot list and boot it once; if that fails, open the firmware menu.
    [[ -d /sys/firmware/efi ]] || die "this PC doesn't start in UEFI mode, so restart and pick the stick in its boot menu."
    command -v efibootmgr >/dev/null || { command -v pacman >/dev/null && pacman -S --needed --noconfirm efibootmgr >/dev/null; } \
        || die "please install efibootmgr."
    PART="$(lsblk -lnpo NAME,LABEL "$USB" | awk '$2=="WIN11CUSTOM"{print $1; exit}')"
    [[ -n $PART ]] || PART="$(lsblk -lnpo NAME "$USB" | sed -n 2p)"
    [[ -b $PART ]] || die "the stick has no Windows installer on it. Build it first."
    PNUM="$(cat "/sys/class/block/${PART##*/}/partition" 2>/dev/null || echo 1)"
    PU="$(lsblk -no PARTUUID "$PART" | tr 'A-Z' 'a-z')"
    NUM="$(efibootmgr -v | awk -v u="$PU" 'u != "" && index(tolower($0), u) {sub(/^Boot/,"",$1); sub(/\*$/,"",$1); print $1; exit}')"
    if [[ -z $NUM ]]; then
        ORDER="$(efibootmgr | awk '/^BootOrder/{print $2}')"   # --create puts the new entry first; the order is put back
        efibootmgr -q --create --disk "$USB" --part "$PNUM" --label "Win11 Custom USB" --loader '\EFI\BOOT\BOOTX64.EFI' >/dev/null || true
        [[ -n $ORDER ]] && efibootmgr -q -o "$ORDER" || true
        NUM="$(efibootmgr -v | awk -v u="$PU" 'u != "" && index(tolower($0), u) {sub(/^Boot/,"",$1); sub(/\*$/,"",$1); print $1; exit}')"
        [[ -n $NUM ]] || NUM="$(efibootmgr | awk '/Win11 Custom USB/{sub(/^Boot/,"",$1); sub(/\*$/,"",$1); n=$1} END{print n}')"
    fi
    if [[ -n $NUM ]] && efibootmgr -q --bootnext "$NUM"; then
        echo "Restarting into the stick in 5 seconds."
        sleep 5; systemctl reboot
    else
        echo "Couldn't set that up, so restarting into the firmware menu instead: pick the USB stick there."
        sleep 5; systemctl reboot --firmware-setup
    fi
    ;;
*) die "unknown command: $cmd" ;;
esac
