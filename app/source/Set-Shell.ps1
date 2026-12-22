# Set-Shell.ps1 - switch desktop shell mode cleanly:
#   Set-Shell.ps1 -Mode minimal    Stripped Explorer (recommended: ~20 MB stub, zero Widgets/Search/Start/Desktop icons, 100% gaming/anti-cheat safe)
#   Set-Shell.ps1 -Mode custom     Zero-Explorer Shell (Win11 Magic Install Shell.exe replaces explorer.exe completely)
#   Set-Shell.ps1 -Mode explorer   Classic Windows Explorer (taskbar hidden, standard desktop)
#   Set-Shell.ps1 -Mode toggle     Cycles minimal -> custom -> explorer
#   Set-Shell.ps1 -Mode status     Prints active shell mode
param(
    [ValidateSet('minimal', 'minimal-explorer', 'custom', 'explorer', 'toggle', 'status')]
    [string]$Mode = 'status'
)

$ErrorActionPreference = 'Continue'
$S = 'C:\Windows\Setup\Scripts'
$shellExe = Join-Path $S 'Win11 Magic Install Shell.exe'
$hkcuWinlogon = 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Winlogon'
$hklmWinlogon = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
$stateDir = Join-Path $env:USERPROFILE '.config\desktop-theme'
$stateFile = Join-Path $stateDir 'shell-mode'
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

if ($Mode -eq 'minimal-explorer') { $Mode = 'minimal' }

function Get-ShellMode {
    try {
        $v = (Get-ItemProperty -Path $hkcuWinlogon -Name 'Shell' -ErrorAction SilentlyContinue).Shell
        if ($v -and $v -like '*Win11 Magic Install Shell.exe*') { return 'custom' }
        if (Test-Path -LiteralPath $stateFile) {
            $m = ([IO.File]::ReadAllText($stateFile)).Trim().ToLowerInvariant()
            if ($m -in 'minimal', 'minimal-explorer') { return 'minimal' }
            if ($m -eq 'explorer') { return 'explorer' }
        }
    } catch { }
    return 'minimal'
}

function Signal-Event([string]$name) {
    try {
        $ev = [System.Threading.EventWaitHandle]::OpenExisting($name)
        [void]$ev.Set()
        $ev.Dispose()
        return $true
    } catch { return $false }
}

function Trim-ExplorerStub {
    # Kill XAML shell bloat hosts (never touches GameBar / anti-cheats / audio / display)
    foreach ($proc in @('Widgets', 'WidgetService', 'SearchHost', 'StartMenuExperienceHost', 'CrossDeviceResume', 'PhoneExperienceHost')) {
        Get-Process -Name $proc -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    }
    if (-not ('ShellTrim.Native' -as [type])) {
        Add-Type -Namespace ShellTrim -Name Native -MemberDefinition '[DllImport("kernel32.dll")] public static extern bool SetProcessWorkingSetSize(IntPtr h, IntPtr min, IntPtr max);'
    }
    foreach ($ex in @(Get-Process -Name 'explorer' -ErrorAction SilentlyContinue)) {
        try { $ex.PriorityClass = [System.Diagnostics.ProcessPriorityClass]::BelowNormal } catch { }
        try { [void][ShellTrim.Native]::SetProcessWorkingSetSize($ex.Handle, [IntPtr](-1), [IntPtr](-1)) } catch { }
    }
}

function Start-ProcessLimited {
    param([Parameter(Mandatory)][string]$FilePath, [string]$Arguments = '')
    $isAdmin = $false
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        $isAdmin = (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch { }
    if (-not $isAdmin) {
        if ($Arguments) { Start-Process -FilePath $FilePath -ArgumentList $Arguments }
        else { Start-Process -FilePath $FilePath }
        return
    }
    try {
        $me = [Security.Principal.WindowsIdentity]::GetCurrent().Name
        $taskName = 'Win11MagicShellRun_' + [Guid]::NewGuid().ToString('N').Substring(0, 10)
        $act = if ($Arguments) { New-ScheduledTaskAction -Execute $FilePath -Argument $Arguments } else { New-ScheduledTaskAction -Execute $FilePath }
        $pr = New-ScheduledTaskPrincipal -UserId $me -LogonType Interactive -RunLevel Limited
        $set = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero)
        Register-ScheduledTask -TaskName $taskName -TaskPath '\Custom\' -Action $act -Principal $pr -Settings $set -Force | Out-Null
        Start-ScheduledTask -TaskPath '\Custom\' -TaskName $taskName
        Start-Sleep -Milliseconds 350
        Unregister-ScheduledTask -TaskPath '\Custom\' -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
        return
    } catch { }
    if ($Arguments) { Start-Process -FilePath $FilePath -ArgumentList $Arguments }
    else { Start-Process -FilePath $FilePath }
}

function Reload-Desktop {
    if (-not (Signal-Event 'Local\Win11MagicBarReload')) {
        if (Test-Path "$S\Set-Bar.ps1") { & "$S\Set-Bar.ps1" -Reload | Out-Null }
    }
    if ((Get-Process -Name 'Win11 Magic Install WM' -ErrorAction SilentlyContinue) -and (Test-Path "$S\Set-WM.ps1")) {
        & "$S\Set-WM.ps1" -Cmd 'retile' | Out-Null
        return
    }
    $kc = (Get-Command komorebic.exe -ErrorAction SilentlyContinue).Source
    if (-not $kc -and (Test-Path "$env:ProgramFiles\komorebi\bin\komorebic.exe")) { $kc = "$env:ProgramFiles\komorebi\bin\komorebic.exe" }
    if ($kc -and (Get-Process -Name 'komorebi' -ErrorAction SilentlyContinue)) { & $kc retile 2>$null | Out-Null }
}

if ($Mode -eq 'status') {
    Write-Output ("Shell mode: " + (Get-ShellMode))
    exit 0
}

if ($Mode -eq 'toggle') {
    $cur = Get-ShellMode
    $Mode = if ($cur -eq 'minimal') { 'custom' } elseif ($cur -eq 'custom') { 'explorer' } else { 'minimal' }
}

New-Item -ItemType Directory -Force -Path $stateDir | Out-Null
# Only when missing: New-Item -Force on a key that exists deletes everything in it first
function Confirm-Key([string]$path) { if (-not (Test-Path $path)) { New-Item -Path $path -Force | Out-Null } }
Confirm-Key $hkcuWinlogon
$adv = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
Confirm-Key $adv

if ($Mode -eq 'minimal') {
    # Keep bare explorer.exe ONLY as a ~20 MB invisible compatibility stub (100% anti-cheat / Game Bar / emoji / tray safe)
    Remove-ItemProperty -Path $hkcuWinlogon -Name 'Shell' -ErrorAction SilentlyContinue
    [IO.File]::WriteAllText($stateFile, 'minimal', $utf8NoBom)
    try { Set-ItemProperty -Path $hklmWinlogon -Name 'AutoRestartShell' -Value 1 -Type DWord -ErrorAction SilentlyContinue } catch { }

    # Strip desktop icons, taskbar animations/thumbnails/previews, Jump Lists, recent docs & feeds
    New-ItemProperty -Path $adv -Name 'HideIcons' -Value 1 -PropertyType DWord -Force | Out-Null
    New-ItemProperty -Path $adv -Name 'TaskbarAnimations' -Value 0 -PropertyType DWord -Force | Out-Null
    New-ItemProperty -Path $adv -Name 'ExtendedUIHoverTime' -Value 100000 -PropertyType DWord -Force | Out-Null
    New-ItemProperty -Path $adv -Name 'TaskbarDa' -Value 0 -PropertyType DWord -Force -ErrorAction SilentlyContinue | Out-Null   # Windows may protect this one; the Widgets policy covers it
    New-ItemProperty -Path $adv -Name 'TaskbarMn' -Value 0 -PropertyType DWord -Force | Out-Null
    New-ItemProperty -Path $adv -Name 'ShowTaskViewButton' -Value 0 -PropertyType DWord -Force | Out-Null
    New-ItemProperty -Path $adv -Name 'ShowCopilotButton' -Value 0 -PropertyType DWord -Force | Out-Null
    New-ItemProperty -Path $adv -Name 'Start_TrackDocs' -Value 0 -PropertyType DWord -Force | Out-Null
    New-ItemProperty -Path $adv -Name 'Start_TrackProgs' -Value 0 -PropertyType DWord -Force | Out-Null
    $expPol = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer'
    Confirm-Key $expPol
    New-ItemProperty -Path $expPol -Name 'NoRecentDocsHistory' -Value 1 -PropertyType DWord -Force | Out-Null
    New-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer' -Name 'ShowFrequent' -Value 0 -PropertyType DWord -Force | Out-Null
    New-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer' -Name 'ShowRecent' -Value 0 -PropertyType DWord -Force | Out-Null

    # Stop custom shell canvas if switching from zero-explorer mode
    Signal-Event 'Local\Win11MagicShellQuit' | Out-Null
    Start-Sleep -Milliseconds 200
    Get-Process -Name 'Win11 Magic Install Shell' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue

    if (-not (Get-Process -Name 'explorer' -ErrorAction SilentlyContinue)) {
        Start-ProcessLimited -FilePath 'explorer.exe'
        Start-Sleep -Milliseconds 900
    }
    Trim-ExplorerStub
    Reload-Desktop
    Write-Output 'Switched to Stripped Explorer (gaming-safe ~20 MB stub; XAML shell bloat suppressed).'
    exit 0
}

if ($Mode -eq 'custom') {
    if (-not (Test-Path -LiteralPath $shellExe)) {
        if (Test-Path "$S\Build-Tools.ps1") { & "$S\Build-Tools.ps1" | Out-Null }
    }
    if (-not (Test-Path -LiteralPath $shellExe)) {
        Write-Host 'Win11 Magic Install Shell.exe could not be built; staying on Stripped Explorer.' -ForegroundColor Yellow
        exit 1
    }

    New-ItemProperty -Path $hkcuWinlogon -Name 'Shell' -Value "`"$shellExe`"" -PropertyType String -Force | Out-Null
    [IO.File]::WriteAllText($stateFile, 'custom', $utf8NoBom)
    try { Set-ItemProperty -Path $hklmWinlogon -Name 'AutoRestartShell' -Value 0 -Type DWord -ErrorAction SilentlyContinue } catch { }

    if (-not (Get-Process -Name 'Win11 Magic Install Shell' -ErrorAction SilentlyContinue)) {
        $wmRunning = (Get-Process -Name 'Win11 Magic Install WM', 'komorebi' -ErrorAction SilentlyContinue)
        $shellArgs = if ($wmRunning) { '--canvas-only' } else { '' }
        Start-ProcessLimited -FilePath $shellExe -Arguments $shellArgs
        Start-Sleep -Milliseconds 600
    } else {
        Signal-Event 'Local\Win11MagicShellReload' | Out-Null
    }

    foreach ($proc in @('StartMenuExperienceHost', 'SearchHost', 'Widgets', 'WidgetService', 'ShellExperienceHost', 'CrossDeviceResume', 'PhoneExperienceHost', 'explorer')) {
        Get-Process -Name $proc -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    }
    Start-Sleep -Milliseconds 350
    Reload-Desktop
    Write-Output 'Switched to Zero-Explorer Custom Shell (explorer.exe unloaded).'
    exit 0
}

# Classic Windows Explorer mode
Remove-ItemProperty -Path $hkcuWinlogon -Name 'Shell' -ErrorAction SilentlyContinue
[IO.File]::WriteAllText($stateFile, 'explorer', $utf8NoBom)
try { Set-ItemProperty -Path $hklmWinlogon -Name 'AutoRestartShell' -Value 1 -Type DWord -ErrorAction SilentlyContinue } catch { }
New-ItemProperty -Path $adv -Name 'HideIcons' -Value 0 -PropertyType DWord -Force | Out-Null

Signal-Event 'Local\Win11MagicShellQuit' | Out-Null
Start-Sleep -Milliseconds 250
Get-Process -Name 'Win11 Magic Install Shell' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue

if (-not (Get-Process -Name 'explorer' -ErrorAction SilentlyContinue)) {
    Start-ProcessLimited -FilePath 'explorer.exe'
    Start-Sleep -Milliseconds 800
}
foreach ($ex in @(Get-Process -Name 'explorer' -ErrorAction SilentlyContinue)) {
    try { $ex.PriorityClass = [System.Diagnostics.ProcessPriorityClass]::Normal } catch { }
}
Reload-Desktop
Write-Output 'Restored Classic Windows Explorer shell.'
