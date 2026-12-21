# Set-WM.ps1 - switch window manager engine or send a WM command cleanly:
#   Set-WM.ps1 -Engine rust       Anti-Cheat-Safe Rust WM (~4 MB RAM, zero WH_KEYBOARD_LL/WH_MOUSE_LL hooks, Vanguard/Ricochet safe)
#   Set-WM.ps1 -Engine komorebi   Classic Komorebi + whkd + Desktop-Shell
#   Set-WM.ps1 -Engine toggle     Switches between rust and komorebi
#   Set-WM.ps1 -Engine status     Prints active engine
#   Set-WM.ps1 -Cmd "cycle-layout next"   Dispatches command to whichever WM engine is running
param(
    [ValidateSet('rust', 'komorebi', 'toggle', 'status')]
    [string]$Engine = 'status',
    [string]$Cmd = ''
)

$ErrorActionPreference = 'Continue'
$S = 'C:\Windows\Setup\Scripts'
$wmExe = Join-Path $S 'Win11 Magic Install WM.exe'
$stateDir = Join-Path $env:USERPROFILE '.config\desktop-theme'
$engineFile = Join-Path $stateDir 'wm-engine'
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Get-WmEngine {
    if (Test-Path -LiteralPath $engineFile) {
        try {
            $v = ([IO.File]::ReadAllText($engineFile)).Trim().ToLowerInvariant()
            if ($v -in 'rust', 'komorebi') { return $v }
        } catch { }
    }
    if (Test-Path -LiteralPath $wmExe) { return 'rust' }
    return 'komorebi'
}

function Send-RustWmCmd([string]$command) {
    if (-not $command) { return $false }
    try {
        $pipe = New-Object System.IO.Pipes.NamedPipeClientStream('.', 'Win11MagicWM', [System.IO.Pipes.PipeDirection]::InOut)
        $pipe.Connect(300)
        $bytes = [Text.Encoding]::UTF8.GetBytes($command)
        $pipe.Write($bytes, 0, $bytes.Length)
        $pipe.Flush()
        $buf = New-Object byte[] 1024
        $n = $pipe.Read($buf, 0, $buf.Length)
        $pipe.Dispose()
        if ($n -gt 0) { Write-Output ([Text.Encoding]::UTF8.GetString($buf, 0, $n)) }
        return $true
    } catch { return $false }
}

function Stop-LegacyHooks {
    # Stop komorebi, whkd, and Desktop-Shell.ps1 so ZERO WH_KEYBOARD_LL / WH_MOUSE_LL hooks remain
    $kc = (Get-Command komorebic.exe -ErrorAction SilentlyContinue).Source
    if (-not $kc -and (Test-Path "$env:ProgramFiles\komorebi\bin\komorebic.exe")) { $kc = "$env:ProgramFiles\komorebi\bin\komorebic.exe" }
    if ($kc -and (Get-Process -Name 'komorebi' -ErrorAction SilentlyContinue)) { try { & $kc stop 2>$null | Out-Null } catch { } }
    Get-Process -Name 'komorebi', 'whkd' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -like '*Desktop-Shell.ps1*' } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    try { Disable-ScheduledTask -TaskPath '\Custom\' -TaskName 'DesktopShell' -ErrorAction SilentlyContinue | Out-Null } catch { }
}

if ($Cmd) {
    if (Get-Process -Name 'Win11 Magic Install WM' -ErrorAction SilentlyContinue) {
        if (Send-RustWmCmd $Cmd) { exit 0 }
        if (Test-Path -LiteralPath $wmExe) { & $wmExe cmd $Cmd; exit 0 }
    }
    $kc = (Get-Command komorebic.exe -ErrorAction SilentlyContinue).Source
    if (-not $kc -and (Test-Path "$env:ProgramFiles\komorebi\bin\komorebic.exe")) { $kc = "$env:ProgramFiles\komorebi\bin\komorebic.exe" }
    if ($kc) {
        $argList = $Cmd -split '\s+'
        & $kc @argList 2>$null | Out-Null
    }
    exit 0
}

if ($Engine -eq 'status') {
    $cur = Get-WmEngine
    $running = if ($cur -eq 'rust') { [bool](Get-Process -Name 'Win11 Magic Install WM' -ErrorAction SilentlyContinue) } else { [bool](Get-Process -Name 'komorebi' -ErrorAction SilentlyContinue) }
    Write-Output "WM engine: $cur (running: $running)"
    exit 0
}

if ($Engine -eq 'toggle') {
    $Engine = if ((Get-WmEngine) -eq 'rust') { 'komorebi' } else { 'rust' }
}

New-Item -ItemType Directory -Force -Path $stateDir | Out-Null

if ($Engine -eq 'rust') {
    if (-not (Test-Path -LiteralPath $wmExe)) {
        Write-Host 'Win11 Magic Install WM.exe is not installed on this PC; staying on Komorebi.' -ForegroundColor Yellow
        exit 1
    }
    [IO.File]::WriteAllText($engineFile, 'rust', $utf8NoBom)
    Stop-LegacyHooks
    if (Test-Path "$S\Set-Autostart.ps1") { try { & "$S\Set-Autostart.ps1" | Out-Null } catch { } }
    if (-not (Get-Process -Name 'Win11 Magic Install WM' -ErrorAction SilentlyContinue)) {
        if (Test-Path "$S\Launch-AsUser.ps1") { & "$S\Launch-AsUser.ps1" -Target $wmExe }
        else { Start-Process -FilePath $wmExe }
    } else {
        Send-RustWmCmd 'retile' | Out-Null
    }
    Write-Output 'Switched to Rust Safe WM (zero hooks, ~4 MB RAM, Vanguard/Ricochet/Secure Boot safe).'
    exit 0
}

# Classic Komorebi + whkd + Desktop-Shell
[IO.File]::WriteAllText($engineFile, 'komorebi', $utf8NoBom)
if (Get-Process -Name 'Win11 Magic Install WM' -ErrorAction SilentlyContinue) {
    Send-RustWmCmd 'quit' | Out-Null
    Start-Sleep -Milliseconds 250
    Get-Process -Name 'Win11 Magic Install WM' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
}
try { Enable-ScheduledTask -TaskPath '\Custom\' -TaskName 'DesktopShell' -ErrorAction SilentlyContinue | Out-Null } catch { }
if (Test-Path "$S\Set-Autostart.ps1") { try { & "$S\Set-Autostart.ps1" | Out-Null } catch { } }
$kc = (Get-Command komorebic.exe -ErrorAction SilentlyContinue).Source
if (-not $kc -and (Test-Path "$env:ProgramFiles\komorebi\bin\komorebic.exe")) { $kc = "$env:ProgramFiles\komorebi\bin\komorebic.exe" }
$whkd = (Get-Command whkd.exe -ErrorAction SilentlyContinue).Source
if (-not $whkd -and (Test-Path "$env:ProgramFiles\whkd\bin\whkd.exe")) { $whkd = "$env:ProgramFiles\whkd\bin\whkd.exe" }
if (-not $kc -or -not $whkd) {
    Write-Host 'Installing komorebi & whkd via winget...' -ForegroundColor Cyan
    $winget = (Get-Command winget.exe -ErrorAction SilentlyContinue).Source
    if ($winget) {
        if (-not $kc) { & $winget install --id LGUG2Z.komorebi --exact --source winget --silent --accept-package-agreements --accept-source-agreements | Out-Null }
        if (-not $whkd) { & $winget install --id LGUG2Z.whkd --exact --source winget --silent --accept-package-agreements --accept-source-agreements | Out-Null }
    }
    $kc = @((Get-Command komorebic.exe -ErrorAction SilentlyContinue).Source, "$env:ProgramFiles\komorebi\bin\komorebic.exe") | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
    $whkd = @((Get-Command whkd.exe -ErrorAction SilentlyContinue).Source, "$env:ProgramFiles\whkd\bin\whkd.exe") | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
}
if ($kc -and -not (Get-Process -Name 'komorebi' -ErrorAction SilentlyContinue)) {
    & "$S\Launch-AsUser.ps1" -Target 'conhost.exe' -Arguments "--headless `"$kc`" start"
}
if ($whkd -and -not (Get-Process -Name 'whkd' -ErrorAction SilentlyContinue)) {
    & "$S\Launch-AsUser.ps1" -Target 'conhost.exe' -Arguments "--headless `"$whkd`""
}
try { & schtasks.exe /Run /TN "\Custom\DesktopShell" 2>$null | Out-Null } catch { }
Write-Output 'Switched to Classic Komorebi + whkd WM.'
