#!/usr/bin/env bash
# Builds:
#   dist/Win11-Magic-Install.run   (single-file self-extracting Linux app + installer)
#   dist/Win11-Magic-Install.zip   (portable cross-platform kit archive)
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
mkdir -p dist

VERSION="${1:-$(git describe --tags --always 2>/dev/null || echo v2.0.0)}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# 1. Always rebuild autounattend.xml so the release payload is 100% in sync
python3 app/source/build.py app/autounattend.xml >/dev/null

# 2. Stage clean release payload
STAGE="$TMP/payload"
mkdir -p "$STAGE"
tar \
    --exclude='./.git' \
    --exclude='./dist' \
    --exclude='./.work' \
    --exclude='./make-usb.log' \
    --exclude='./profile.json' \
    --exclude='./pc-check.json' \
    --exclude='./Wifi' \
    --exclude='./scripts' \
    --exclude='./.github' \
    --exclude='*.iso' \
    --exclude='*.esd' \
    --exclude='*/__pycache__' \
    --exclude='*.pyc' \
    -cf - . | tar -xf - -C "$STAGE"

printf '%s\n' "$VERSION" > "$STAGE/.version"
chmod +x "$STAGE/win11-magic-install" "$STAGE/win11-custom" "$STAGE/app/linux/"*.sh "$STAGE/app/linux/"*.py 2>/dev/null || true

# 3. Create portable zip (also embedded as the payload inside Win11-Magic-Install.exe)
ZIP_OUT="$ROOT/dist/Win11-Magic-Install.zip"
rm -f "$ZIP_OUT"
(cd "$STAGE" && zip -qr "$ZIP_OUT" .)

# 4. Create tar.gz payload for Linux .run
TAR_OUT="$TMP/payload.tar.gz"
tar -C "$STAGE" -czf "$TAR_OUT" .
PAYLOAD_HASH="$(sha256sum "$TAR_OUT" | awk '{print $1}')"

# 5. Assemble single-file self-extracting Win11-Magic-Install.run
RUN_OUT="$ROOT/dist/Win11-Magic-Install.run"
cat > "$RUN_OUT" <<RUNEOF
#!/usr/bin/env bash
# Win11 Magic Install ($VERSION) — single-file self-extracting Linux launcher.
# Usage:
#   ./Win11-Magic-Install.run                 Install/update to ~/.local/share/win11-magic-install & open GTK 4 app
#   ./Win11-Magic-Install.run --cli           Install/update & run terminal USB builder (make-usb.sh)
#   ./Win11-Magic-Install.run --extract DIR   Extract kit files to DIR without launching
#   ./Win11-Magic-Install.run --version       Print embedded release version
set -euo pipefail

VERSION="$VERSION"
PAYLOAD_HASH="$PAYLOAD_HASH"
SELF_PATH="\$(readlink -f "\${BASH_SOURCE[0]}")"
SELF_DIR="\$(dirname "\$SELF_PATH")"
INSTALL_DIR="\${W11M_DIR:-\${XDG_DATA_HOME:-\$HOME/.local/share}/win11-magic-install}"

extract_payload() {
    local dest="\$1"
    local marker_line
    marker_line=\$(awk '/^__WIN11_MAGIC_PAYLOAD__\$/{print NR + 1; exit 0;}' "\$SELF_PATH")
    mkdir -p "\$dest"
    local saved_winget=""
    if [[ -s "\$dest/Apps/winget.txt" ]]; then
        saved_winget="\$(cat "\$dest/Apps/winget.txt")"
    fi
    tail -n +\$marker_line "\$SELF_PATH" | tar -xzf - -C "\$dest"
    if [[ -n "\$saved_winget" ]]; then
        mkdir -p "\$dest/Apps"
        printf '%s\n' "\$saved_winget" > "\$dest/Apps/winget.txt"
    fi
}

case "\${1:-}" in
    --version|-v)
        echo "Win11 Magic Install \$VERSION (\$PAYLOAD_HASH)"
        exit 0
        ;;
    --extract)
        dest="\${2:-./win11-magic-install}"
        extract_payload "\$dest"
        echo "Extracted Win11 Magic Install (\$VERSION) to: \$dest"
        exit 0
        ;;
esac

if [[ ! -f "\$INSTALL_DIR/.payload-hash" ]] || [[ "\$(cat "\$INSTALL_DIR/.payload-hash" 2>/dev/null || true)" != "\$PAYLOAD_HASH" ]]; then
    echo "Installing Win11 Magic Install (\$VERSION) to \$INSTALL_DIR..."
    extract_payload "\$INSTALL_DIR"
    printf '%s\n' "\$PAYLOAD_HASH" > "\$INSTALL_DIR/.payload-hash"
    mkdir -p "\$HOME/.local/bin"
    ln -sf "\$INSTALL_DIR/win11-magic-install" "\$HOME/.local/bin/win11-magic-install"
    ln -sf "\$INSTALL_DIR/win11-magic-install" "\$HOME/.local/bin/win11-custom"
fi

# Backwards compatibility: migrate legacy ~/.local/share/win11-custom user settings if present
LEGACY_DIR="\${XDG_DATA_HOME:-\$HOME/.local/share}/win11-custom"
if [[ -d "\$LEGACY_DIR" ]]; then
    for fn in profile.json pc-check.json; do
        [[ -f "\$LEGACY_DIR/\$fn" && ! -f "\$INSTALL_DIR/\$fn" ]] && cp -a "\$LEGACY_DIR/\$fn" "\$INSTALL_DIR/\$fn" 2>/dev/null || true
    done
    if [[ -d "\$LEGACY_DIR/Apps" ]]; then
        mkdir -p "\$INSTALL_DIR/Apps"
        cp -an "\$LEGACY_DIR/Apps/." "\$INSTALL_DIR/Apps/" 2>/dev/null || true
    fi
fi

# If a Windows ISO/ESD sits right next to this .run file, symlink it into INSTALL_DIR so the app finds it immediately
for f in "\$SELF_DIR"/*.iso "\$SELF_DIR"/*.ISO "\$SELF_DIR"/*.esd "\$SELF_DIR"/*.ESD; do
    [[ -f \$f ]] || continue
    [[ "\${f,,}" == *-custom.iso ]] && continue
    base="\$(basename "\$f")"
    [[ -e "\$INSTALL_DIR/\$base" ]] || ln -sf "\$f" "\$INSTALL_DIR/\$base" 2>/dev/null || true
done

if [[ "\${1:-}" == "--cli" ]]; then
    shift
    exec bash "\$INSTALL_DIR/app/linux/make-usb.sh" "\$@"
fi
if [[ "\${1:-}" == "--pc-check" || "\${1:-}" == "--check-pc" ]]; then
    shift
    exec python3 -I "\$INSTALL_DIR/app/linux/w11c.py" pc-check "\$@"
fi

exec "\$INSTALL_DIR/win11-magic-install" "\$@"
exit 0
__WIN11_MAGIC_PAYLOAD__
RUNEOF

cat "$TAR_OUT" >> "$RUN_OUT"
chmod +x "$RUN_OUT"

echo "Built:"
ls -lh "$RUN_OUT" "$ZIP_OUT"
