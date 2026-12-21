#!/usr/bin/env bash
# iso-watch.sh - started by systemd when something changes in this folder (see make-usb.sh --watch).
# If a new Windows ISO has appeared and finished copying, it opens a terminal running make-usb.sh.
set -uo pipefail
SELF="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
HERE="$(cd "$SELF/../.." && pwd)"   # the main folder, where the ISO is dropped
cd "$HERE" || exit 0
STATE="$HERE/.work"; mkdir -p "$STATE"
SEEN="$STATE/isos-seen"; touch "$SEEN"
LOCK="$STATE/watch.lock"

# Only one at a time; a running make-usb.sh also counts.
exec 9>"$LOCK"; flock -n 9 || exit 0
pgrep -f "^(sudo .*)?bash [^ ]*make-usb\.sh" >/dev/null && exit 0

iso="$(find "$HERE" -maxdepth 1 -type f -iname '*.iso' ! -iname '*-custom.iso' -printf '%T@ %p\n' 2>/dev/null | sort -rn | head -1 | cut -d' ' -f2-)"
[[ -n $iso ]] || exit 0

# Wait until the copy has finished: size unchanged for 3 checks in a row (2 s apart) and nothing has it open.
last=-1; same=0
for _ in $(seq 1 1800); do
    [[ -f $iso ]] || exit 0
    size="$(stat -c %s "$iso")"
    if [[ $size == "$last" && $size -gt 1000000000 ]] && ! fuser -s "$iso" 2>/dev/null; then
        ((same++)); ((same >= 3)) && break
    else same=0; fi
    last="$size"; sleep 2
done
((same >= 3)) || exit 0

key="$(basename "$iso") $(stat -c '%s %Y' "$iso")"
grep -qxF "$key" "$SEEN" && exit 0          # already built from this exact file
echo "$key" >> "$SEEN"

notify-send -a 'Windows USB' -i drive-removable-media 'Windows ISO found' \
    "Building the custom USB from $(basename "$iso"). Plug in the stick and follow the window." 2>/dev/null || true

# Find the desktop session if systemd didn't pass it on
if [[ -z ${WAYLAND_DISPLAY:-} ]]; then
    w="$(find "${XDG_RUNTIME_DIR:-/run/user/$UID}" -maxdepth 1 -name 'wayland-*' ! -name '*.lock' 2>/dev/null | head -1)"
    [[ -n $w ]] && export WAYLAND_DISPLAY="$(basename "$w")"
fi
# The window app, if it can run here (it asks for ERASE and your password itself)
if [[ -x $HERE/win11-custom ]] && { python3 -c "import gi; gi.require_version('Gtk', '4.0')" 2>/dev/null || /usr/bin/python3 -c "import gi; gi.require_version('Gtk', '4.0')" 2>/dev/null; }; then
    exec "$HERE/win11-custom" --from-watcher
fi
cmd=(bash -c "'$SELF/make-usb.sh'; echo; read -rp 'Press Enter to close this window. '")
for t in xdg-terminal-exec alacritty ghostty kitty foot wezterm; do
    command -v "$t" >/dev/null || continue
    case $t in
        xdg-terminal-exec) exec "$t" "${cmd[@]}" ;;
        alacritty|ghostty|foot) exec "$t" -e "${cmd[@]}" ;;
        kitty) exec "$t" "${cmd[@]}" ;;
        wezterm) exec "$t" start -- "${cmd[@]}" ;;
    esac
done
notify-send -u critical 'Windows USB' "No terminal found. Run $SELF/make-usb.sh yourself." 2>/dev/null || true
