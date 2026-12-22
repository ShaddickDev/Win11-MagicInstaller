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
        $id = [Guid]::NewGuid().ToString('N')
        $tmp = Join-Path $qDir "$id.tmp"
        $req = Join-Path $qDir "$id.req"
        $content = if ($Arguments) { "$Target`r`n$Arguments`r`n" } else { "$Target`r`n" }
        [IO.File]::WriteAllText($tmp, $content, $utf8NoBom)
        Move-Item -LiteralPath $tmp -Destination $req -Force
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

# Elevated: run unelevated via a one-shot Limited scheduled task (works for exes, .lnk, URIs, and args without elevation!)
$isExe = $Target -match '\.(exe|com|bat|cmd)$' -and (Test-Path -LiteralPath $Target)
try {
    $me = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $taskName = 'Win11MagicLaunch_' + [Guid]::NewGuid().ToString('N').Substring(0, 12)
    if ($isExe) {
        $act = if ($Arguments) { New-ScheduledTaskAction -Execute $Target -Argument $Arguments } else { New-ScheduledTaskAction -Execute $Target }
    } else {
        # For .lnk, folders, or URIs (ms-settings:, https:, etc.), invoke via unelevated powershell Start-Process
        $psCmd = if ($Arguments) {
            "Start-Process -FilePath '$($Target.Replace("'", "''"))' -ArgumentList '$($Arguments.Replace("'", "''"))'"
        } else {
            "Start-Process -FilePath '$($Target.Replace("'", "''"))'"
        }
        $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($psCmd))
        $act = New-ScheduledTaskAction -Execute 'conhost.exe' -Argument "--headless powershell.exe -NoProfile -WindowStyle Hidden -EncodedCommand $enc"
    }
    $pr = New-ScheduledTaskPrincipal -UserId $me -LogonType Interactive -RunLevel Limited
    $set = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 5) -Priority 4    # normal; without it, tasks and all they open run below normal
    Register-ScheduledTask -TaskName $taskName -TaskPath '\Custom\' -Action $act -Principal $pr -Settings $set -Force | Out-Null
    Start-ScheduledTask -TaskPath '\Custom\' -TaskName $taskName
    Start-Sleep -Milliseconds 300
    Unregister-ScheduledTask -TaskPath '\Custom\' -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
    exit 0
} catch { }

# Fallback if Task Scheduler is unavailable
if (-not $Arguments -and (Get-Process -Name 'explorer' -ErrorAction SilentlyContinue)) {
    Start-Process 'explorer.exe' -ArgumentList "`"$Target`""
    exit 0
}

if ($Arguments) { Start-Process -FilePath $Target -ArgumentList $Arguments }
else { Start-Process -FilePath $Target }
