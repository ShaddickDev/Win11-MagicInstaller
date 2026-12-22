#!/usr/bin/env bash
# Prints jobs= with the jobs of .github/workflows/verify.yml that the changes since a commit need.
#   scripts/ci-jobs.sh <commit>   compares HEAD with it; every job when the commit isn't known
#   scripts/ci-jobs.sh --test     checks the rules below
# A new Windows job needs a line in jobs_for and an "if:" like the others. Without the "if:" it always runs.
set -euo pipefail
all='csharp setup bar panel theme dock open rust disk'

# reads changed paths, one per line
jobs_for() {
    local f out=' '
    while IFS= read -r f; do
        case "$f" in
            .github/workflows/verify.yml | scripts/ci-jobs.sh) echo " $all "; return ;;
        esac
        case "$f" in
            app/source/*.cs) out+='csharp ' ;;
        esac
        case "$f" in
            app/source/*.ps1 | app/source/SetupUI.cs | scripts/test-setup-steps.ps1) out+='setup ' ;;
        esac
        case "$f" in
            app/source/Bar.cs | app/source/Capture.cs | app/source/Sync-SignalRGB.ps1 | app/source/themes.json | scripts/test-bar-and-lights.ps1 | scripts/test-capture.ps1) out+='bar ' ;;
        esac
        case "$f" in
            app/source/QuickSettings.cs | scripts/test-quick-settings.ps1) out+='panel ' ;;
        esac
        case "$f" in
            app/source/ThemeSwitch.cs | app/source/Set-Theme.ps1 | app/source/Next-Wallpaper.ps1 | app/source/Sync-SignalRGB.ps1 | app/source/themes.json | app/source/Bar.cs | scripts/test-theme-switch.ps1) out+='theme ' ;;
        esac
        case "$f" in
            app/source/Dock.cs | scripts/test-dock.ps1) out+='dock ' ;;
        esac
        case "$f" in
            app/source/Ready.cs | app/source/Launcher.cs | app/source/Menu.cs | app/source/ThemeMenu.cs | app/source/Keybinds.cs | app/source/QuickSettings.cs | \
                app/source/Launch-AsUser.ps1 | rust/win11-magic-wm/* | scripts/test-open-speed.ps1) out+='open ' ;;
        esac
        case "$f" in
            rust/win11-magic-wm/* | scripts/test-tiling.ps1) out+='rust ' ;;
        esac
        case "$f" in
            app/autowipe.cmd | app/source/Format-EFI.c | app/source/ntfs-template.py | scripts/test-autowipe*) out+='disk ' ;;
        esac
    done
    echo "$out"
}

if [ "${1:-}" = --test ]; then
    check() { # <paths, space separated> <jobs>
        local got; got=$(printf '%s\n' $1 | jobs_for | tr ' ' '\n' | sort -u | xargs)
        [ "$got" = "$2" ] || { echo "FAIL  $1: got '$got', expected '$2'"; exit 1; }
        echo "ok    $1: ${2:-nothing}"
    }
    check 'README.md CHANGELOG.md app/autounattend.xml' ''
    check 'app/source/Bar.cs' 'bar csharp theme'
    check 'app/source/QuickSettings.cs' 'csharp open panel'
    check 'app/source/Sync-SignalRGB.ps1' 'bar setup theme'
    check 'app/source/ThemeSwitch.cs' 'csharp theme'
    check 'app/source/Finish-Later.ps1 rust/win11-magic-wm/src/main.rs' 'open rust setup'
    check 'app/autowipe.cmd' 'disk'
    check 'README.md .github/workflows/verify.yml' 'bar csharp disk dock open panel rust setup theme'
    exit 0
fi

base=${1:-}
if [ -z "$base" ] || ! git cat-file -e "$base^{commit}" 2>/dev/null; then
    echo "jobs= $all "; exit 0
fi
# Every release changes the version line in autowipe.cmd: that alone doesn't need the slow disk tests
files=$(git diff --name-only --no-renames "$base" HEAD)
if [ -z "$(git diff -I '^set "AWVER=' "$base" HEAD -- app/autowipe.cmd)" ]; then
    files=$(printf '%s\n' "$files" | grep -vx 'app/autowipe.cmd' || true)
fi
echo "jobs=$(printf '%s\n' "$files" | jobs_for)"
