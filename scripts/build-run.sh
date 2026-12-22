#!/usr/bin/env bash
# Builds:
#   dist/Win11-Magic-Install.run   (native -no-pie ELF x86_64 self-extracting Linux app; runs on double-click)
#   dist/Win11-Magic-Install.zip   (internal payload zip used to compile Win11-Magic-Install.exe)
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
mkdir -p dist

VERSION="${1:-$(git describe --tags --always 2>/dev/null || echo v2.1.0)}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# 1. Always rebuild autounattend.xml so the release payload is 100% in sync (prefer compiled Rust CLI)
if [[ -x "$ROOT/app/linux/win11-magic-cli" ]]; then
    "$ROOT/app/linux/win11-magic-cli" build-xml app/source app/autounattend.xml >/dev/null
else
    python3 app/source/build.py app/autounattend.xml >/dev/null
fi

# The built programs aren't in git, so an old one can be left in app/bin. This list says which version they belong to,
# and Apply-Update.ps1 checks it before it changes anything.
if compgen -G 'app/bin/*.exe' > /dev/null; then
    { sed -n 's/^set "AWVER=\([0-9.]*\)".*/version \1/p' app/autowipe.cmd; (cd app/bin && sha256sum -- *.exe | tr -d '*'); } > app/bin/programs.txt
fi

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
    --exclude='./rust' \
    --exclude='./.github' \
    --exclude='*.iso' \
    --exclude='*.esd' \
    --exclude='*/__pycache__' \
    --exclude='*.pyc' \
    -cf - . | tar -xf - -C "$STAGE"

printf '%s\n' "$VERSION" > "$STAGE/.version"
chmod +x "$STAGE/win11-magic-install" "$STAGE/win11-custom" "$STAGE/app/linux/"*.sh "$STAGE/app/linux/"*.py 2>/dev/null || true

# 3. Create internal zip payload (embedded inside Win11-Magic-Install.exe)
ZIP_OUT="$ROOT/dist/Win11-Magic-Install.zip"
rm -f "$ZIP_OUT"
(cd "$STAGE" && zip -qr "$ZIP_OUT" .)

# 4. Create tar.gz payload for native ELF Linux .run
TAR_OUT="$TMP/payload.tar.gz"
tar -C "$STAGE" -czf "$TAR_OUT" .
PAYLOAD_HASH="$(sha256sum "$TAR_OUT" | awk '{print $1}')"

# 5. Compile tiny -no-pie ELF launcher (static via musl-gcc when available, else gcc -no-pie)
STUB="$TMP/launcher"
if command -v musl-gcc >/dev/null 2>&1; then
    musl-gcc -static -no-pie -O2 -s -o "$STUB" "$ROOT/scripts/linux_launcher.c"
else
    gcc -no-pie -O2 -s -o "$STUB" "$ROOT/scripts/linux_launcher.c"
fi

# 6. Assemble Win11-Magic-Install.run = [ELF stub][payload.tar.gz][packed Footer]
RUN_OUT="$ROOT/dist/Win11-Magic-Install.run"
python3 - "$STUB" "$TAR_OUT" "$RUN_OUT" "$VERSION" "$PAYLOAD_HASH" <<'PY'
import os, struct, sys

stub_path, tar_path, out_path, version, phash = sys.argv[1:6]
stub = open(stub_path, "rb").read()
tar_data = open(tar_path, "rb").read()

offset = len(stub)
size = len(tar_data)
ver_b = version.encode("ascii", "ignore")[:31].ljust(32, b"\x00")
hash_b = phash.encode("ascii")[:64].ljust(65, b"\x00")
magic = b"W11M_PAYLOAD_V1!"

footer = struct.pack("<QQ", offset, size) + ver_b + hash_b + magic
assert len(footer) == 16 + 32 + 65 + 16, len(footer)

with open(out_path, "wb") as f:
    f.write(stub)
    f.write(tar_data)
    f.write(footer)
os.chmod(out_path, 0o755)
PY

echo "Built:"
ls -lh "$RUN_OUT" "$ZIP_OUT"
file "$RUN_OUT"
