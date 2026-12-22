#!/usr/bin/env bash
# The checks that work without Windows, to run before pushing: scripts/check-local.sh
# GitHub runs the rest on Windows. Skips a check, and says so, when its tool isn't installed (PWSH=path for PowerShell 7).
set -uo pipefail
cd "$(dirname "$0")/.."
bad=0; tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
run() { local what=$1; shift; if "$@" > "$tmp/out" 2>&1; then echo "ok    $what"; else echo "FAIL  $what"; tail -25 "$tmp/out"; bad=1; fi; }
skip() { echo "skip  $1 (no $2 here)"; }
answer_file() { cp app/autounattend.xml "$tmp/a.xml"; python3 app/source/build.py "$tmp/a.xml" && cmp app/autounattend.xml "$tmp/a.xml"; }
conflicts() { ! git grep -nE '^(<<<<<<<|>>>>>>>) ' -- ':!scripts/check-local.sh'; }
# (SetupUI.cs needs a library that Mono doesn't have; GitHub compiles it)
tools() { local f; for f in app/source/*.cs; do [ "$(basename "$f")" = SetupUI.cs ] || mcs -langversion:5 -target:winexe -out:"$tmp/t.exe" -r:System.Windows.Forms.dll -r:System.Drawing.dll "$f" || { echo "$f"; return 1; }; done; }

run 'no conflict markers' conflicts
run 'app/autounattend.xml is rebuilt (python3 app/source/build.py app/autounattend.xml)' answer_file
run 'job picker' bash scripts/ci-jobs.sh --test
run 'bar buttons' python3 scripts/test-bar-commands.py
run 'Python scripts' python3 -m py_compile app/source/build.py app/linux/w11c.py app/linux/gui.py app/linux/fetch-drivers.py
run 'Bash scripts' bash -c 'for f in win11-magic-install win11-custom app/linux/*.sh scripts/*.sh; do bash -n "$f" || exit 1; done'
pwsh=${PWSH:-$(command -v pwsh || true)}
if [ -n "$pwsh" ]; then
    cat > "$tmp/parse.ps1" <<'P'
$bad = 0
foreach ($f in Get-ChildItem app, scripts -Recurse -Filter *.ps1) {
    $e = $null; [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$e)
    if ($e) { $bad = 1; "$($f.Name): $($e[0])" }
}
exit $bad
P
    run 'PowerShell scripts parse' "$pwsh" -NoProfile -File "$tmp/parse.ps1"
else skip 'PowerShell scripts parse' PowerShell; fi
if command -v mcs > /dev/null; then run 'C# tools compile' tools; else skip 'C# tools compile' 'Mono (mcs)'; fi
if command -v cargo > /dev/null; then run 'Linux app tests' bash -c 'cd rust/win11-magic-cli && cargo test --quiet'; else skip 'Linux app tests' cargo; fi
fat32() { python3 app/source/ntfs-template.py "$tmp/ntfs-template.h" && x86_64-w64-mingw32-gcc -O2 -static -Wall -Wextra -Werror -I "$tmp" -o "$tmp/f.exe" app/source/Format-EFI.c; }
if ! command -v x86_64-w64-mingw32-gcc > /dev/null; then skip 'w11m-fat32.exe compiles' mingw
elif ! PATH="$PATH:/usr/sbin:/sbin" command -v mkntfs > /dev/null; then skip 'w11m-fat32.exe compiles' ntfs-3g
else run 'w11m-fat32.exe compiles' fat32; fi
if command -v gcc > /dev/null; then run 'older .run files' bash scripts/test-launcher.sh; else skip 'older .run files' gcc; fi
[ $bad = 0 ] && echo 'Everything that can be checked here passes.'
exit $bad
