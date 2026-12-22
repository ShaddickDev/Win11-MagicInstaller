#!/usr/bin/env bash
# Builds two tiny .run files and checks that the older one never replaces the newer one's files.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
gcc -O2 -Wall -Wno-format-truncation -o "$T/stub" "$ROOT/scripts/linux_launcher.c"
make_run() {   # version
    mkdir -p "$T/p$1"; echo "$1" > "$T/p$1/.version"; printf '#!/bin/sh\ncat "$(dirname "$0")/.version"\n' > "$T/p$1/win11-magic-install"
    chmod +x "$T/p$1/win11-magic-install"; tar -C "$T/p$1" -czf "$T/$1.tgz" .
    python3 - "$T/stub" "$T/$1.tgz" "$T/$1.run" "$1" <<'PY'
import hashlib, struct, sys
stub, tar = open(sys.argv[1], "rb").read(), open(sys.argv[2], "rb").read()
foot = struct.pack("<QQ", len(stub), len(tar)) + sys.argv[4].encode().ljust(32, b"\0") + hashlib.sha256(tar).hexdigest().encode().ljust(65, b"\0") + b"W11M_PAYLOAD_V1!"
open(sys.argv[3], "wb").write(stub + tar + foot)
PY
    chmod +x "$T/$1.run"
}
make_run v2.9.10; make_run v2.9.7; make_run v2.10.0
export HOME="$T/home"; mkdir -p "$HOME"; unset XDG_DATA_HOME W11M_DIR
check() { local got; got="$("$T/$1.run" 2>/dev/null)"; [[ $got == "$2" ]] || { echo "FAIL: $1 opened $got, not $2"; exit 1; }; echo "ok    $1 opens $2"; }
check v2.9.7 v2.9.7
check v2.9.10 v2.9.10
check v2.9.7 v2.9.10
check v2.10.0 v2.10.0
W11M_ALLOW_OLDER=1 check v2.9.7 v2.9.7
