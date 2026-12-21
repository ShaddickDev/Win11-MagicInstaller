# Set-Shell.ps1 - switch between Lean Custom Shell (zero explorer.exe overhead) and Classic Windows Explorer.
#   Set-Shell.ps1 -Mode custom     replaces explorer.exe with Win11 Magic Install Shell.exe (per-user Winlogon\Shell)
#   Set-Shell.ps1 -Mode explorer   restores standard Windows Explorer shell cleanly
#   Set-Shell.ps1 -Mode toggle     toggles between custom and explorer
#   Set-Shell.ps1 -Mode status     prints active shell mode
param(
    [ValidateSet('custom', 'explorer', 'toggle', 'status')]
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

function Get-ShellMode {
    try {
        $v = (Get-ItemProperty -Path $hkcuWinlogon -Name 'Shell' -ErrorAction SilentlyContinue).Shell
        if ($v -and $v -like '*Win11 Magic Install Shell.exe*') { return 'custom' }
    } catch { }
    return 'explorer'
}

function Signal-Event([string]$name) {
    try {
        $ev = [System.Threading.EventWaitHandle]::OpenExisting($name)
        [void]$ev.Set()
        $ev.Dispose()
        return $true
    } catch { return $false }
}

if ($Mode -eq 'status') {
    $cur = Get-ShellMode
    Write-Output "Shell mode: $cur"
    exit 0
}

if ($Mode -eq 'toggle') {
    $Mode = if ((Get-ShellMode) -eq 'custom') { 'explorer' } else { 'custom' }
}

New-Item -ItemType Directory -Force -Path $stateDir | Out-Null
New-Item -Path $hkcuWinlogon -Force | Out-Null

if ($Mode -eq 'custom') {
    if (-not (Test-Path -LiteralPath $shellExe)) {
        if (Test-Path "$S\Build-Tools.ps1") { & "$S\Build-Tools.ps1" | Out-Null }
    }
    if (-not (Test-Path -LiteralPath $shellExe)) {
        Write-Host "Win11 Magic Install Shell.exe could not be built; staying on Explorer." -ForegroundColor Yellow
        exit 1
    }

    # 1. Register per-user Winlogon Shell (never affects Safe Mode or other accounts)
    New-ItemProperty -Path $hkcuWinlogon -Name 'Shell' -Value "`"$shellExe`"" -PropertyType String -Force | Out-Null
    [IO.File]::WriteAllText($stateFile, 'custom', $utf8NoBom)

    # 2. Prevent Windows from auto-respawning explorer.exe while lean shell is active (if elevated)
    try { Set-ItemProperty -Path $hklmWinlogon -Name 'AutoRestartShell' -Value 0 -Type DWord -ErrorAction SilentlyContinue } catch { }

    # 3. Start custom shell host FIRST so wallpaper + desktop stack are live before Explorer exits
    if (-not (Get-Process -Name 'Win11 Magic Install Shell' -ErrorAction SilentlyContinue)) {
        Start-Process -FilePath $shellExe
        Start-Sleep -Milliseconds 600
    } else {
        Signal-Event 'Local\Win11MagicShellReload' | Out-Null
    }

    # 4. Stop heavy Windows shell hosts (explorer.exe, StartMenuExperienceHost, SearchHost, Widgets, ShellExperienceHost)
    foreach ($proc in @('StartMenuExperienceHost', 'SearchHost', 'Widgets', 'WidgetService', 'ShellExperienceHost', 'CrossDeviceResume', 'explorer')) {
        Get-Process -Name $proc -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    }
    Start-Sleep -Milliseconds 350

    # 5. Reload bar work areas (SPI_SETWORKAREA without Shell_TrayWnd) & retile komorebi
    if (-not (Signal-Event 'Local\Win11MagicBarReload')) {
        if (Test-Path "$S\Set-Bar.ps1") { & "$S\Set-Bar.ps1" -Reload | Out-Null }
    }
    $kc = (Get-Command komorebic.exe -ErrorAction SilentlyContinue).Source
    if (-not $kc -and (Test-Path "$env:ProgramFiles\komorebi\bin\komorebic.exe")) { $kc = "$env:ProgramFiles\komorebi\bin\komorebic.exe" }
    if ($kc -and (Get-Process -Name 'komorebi' -ErrorAction SilentlyContinue)) { & $kc retile 2>$null | Out-Null }

    Write-Output 'Switched to Lean Custom Shell (explorer.exe unloaded).'
    exit 0
}

# Classic Windows Explorer mode (instant escape hatch)
Remove-ItemProperty -Path $hkcuWinlogon -Name 'Shell' -ErrorAction SilentlyContinue
[IO.File]::WriteAllText($stateFile, 'explorer', $utf8NoBom)
try { Set-ItemProperty -Path $hklmWinlogon -Name 'AutoRestartShell' -Value 1 -Type DWord -ErrorAction SilentlyContinue } catch { }

Signal-Event 'Local\Win11MagicShellQuit' | Out-Null
Start-Sleep -Milliseconds 300
Get-Process -Name 'Win11 Magic Install Shell' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue

if (-not (Get-Process -Name 'explorer' -ErrorAction SilentlyContinue)) {
    Start-Process 'explorer.exe'
    Start-Sleep -Milliseconds 800
}
Signal-Event 'Local\Win11MagicBarReload' | Out-Null
$kc = (Get-Command komorebic.exe -ErrorAction SilentlyContinue).Source
if (-not $kc -and (Test-Path "$env:ProgramFiles\komorebi\bin\komorebic.exe")) { $kc = "$env:ProgramFiles\komorebi\bin\komorebic.exe" }
if ($kc -and (Get-Process -Name 'komorebi' -ErrorAction SilentlyContinue)) { & $kc retile 2>$null | Out-Null }

Write-Output 'Restored Classic Windows Explorer shell.'
