# Launch-AsUser.ps1 - launches any exe, .lnk, or URI unelevated WITHOUT spawning explorer.exe.
# Uses Win11 Magic Install Shell.exe's IPC queue when running in Lean Custom Shell mode,
# or falls back to explorer.exe / direct Start-Process in Classic Explorer mode.
param(
    [Parameter(Mandatory)][string]$Target,
    [string]$Arguments = ''
)
$ErrorActionPreference = 'Continue'
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

$isAdmin = $false
try {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $isAdmin = (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
} catch { }

# Prefer Shell.exe IPC queue whenever Shell.exe is running (always unelevated, zero explorer.exe)
if (Get-Process -Name 'Win11 Magic Install Shell' -ErrorAction SilentlyContinue) {
    try {
        $qDir = Join-Path $env:LOCALAPPDATA 'Win11MagicShell\launch'
        New-Item -ItemType Directory -Force -Path $qDir | Out-Null
        $req = Join-Path $qDir ("{0}.req" -f [Guid]::NewGuid().ToString('N'))
        $content = if ($Arguments) { "$Target`r`n$Arguments`r`n" } else { "$Target`r`n" }
        [IO.File]::WriteAllText($req, $content, $utf8NoBom)
        try {
            $ev = [System.Threading.EventWaitHandle]::OpenExisting('Local\Win11MagicShellLaunch')
            [void]$ev.Set()
            $ev.Dispose()
        } catch { }
        exit 0
    } catch { }
}

# Not elevated: start directly (never touches explorer.exe)
if (-not $isAdmin) {
    if ($Arguments) { Start-Process -FilePath $Target -ArgumentList $Arguments }
    else { Start-Process -FilePath $Target }
    exit 0
}

# Elevated & Explorer is running (Classic Explorer mode)
if (Get-Process -Name 'explorer' -ErrorAction SilentlyContinue) {
    if ($Arguments) { Start-Process -FilePath $Target -ArgumentList $Arguments }
    else { Start-Process 'explorer.exe' -ArgumentList "`"$Target`"" }
    exit 0
}

if ($Arguments) { Start-Process -FilePath $Target -ArgumentList $Arguments }
else { Start-Process -FilePath $Target }
