# Apply-Update.ps1 -Source <folder>  - quick update of an installed PC from a newer build, in about 20 seconds.
# Runs elevated (as you). Copies the newer scripts and desktop settings into place, re-applies your theme and
# the privacy/speed settings, and restarts the desktop helpers. Apps are not reinstalled and nothing restarts
# the PC. (For a full re-run of setup, use "Run setup again".)
#   <folder> is the build's app\source folder, or the extracted win11-magic-install folder, or a win11-magic-install zip.
# A build older than the one on this PC, or with programs from another version, is refused, and nothing changes.
# -AllowOlder puts it on anyway.
param([Parameter(Mandatory)][string]$Source, [switch]$AllowOlder)
$ErrorActionPreference = 'Continue'
$S = 'C:\Windows\Setup\Scripts'; $F = 'C:\Windows\Setup\Files'
$log = Join-Path $S 'update-desktop.log'
$result = Join-Path $S 'update-desktop.done'

# One update at a time: two at once leave a mix of both. The lock is an open file, which Windows closes by itself when
# the update that holds it ends in any way, so a crashed one never blocks the next.
function Lock-Update([string]$file) {
    try { [IO.File]::Open($file, 'OpenOrCreate', 'ReadWrite', 'None') }
    catch [IO.IOException] { $null }
}
# Copies up to 2.9.18 don't take the lock, so look for one that is running too. After 15 minutes it counts as stuck.
function Find-OtherUpdate($processes, [int]$me, [datetime]$now) {
    $mine = @(); $id = $me     # this process, and the ones that started it
    while ($id -and $mine -notcontains $id) { $mine += $id; $id = [int]($processes | Where-Object { $_.ProcessId -eq $id } | Select-Object -First 1).ParentProcessId }
    $processes | Where-Object { $_.Name -in 'powershell.exe', 'pwsh.exe' -and $_.CommandLine -match 'Apply-Update\.ps1' -and $mine -notcontains $_.ProcessId -and
        $_.CreationDate -and ($now - $_.CreationDate).TotalMinutes -lt 15 } | Select-Object -First 1
}
$lock = Lock-Update (Join-Path $S 'update.lock')
$other = if ($lock) { try { Find-OtherUpdate @(Get-CimInstance Win32_Process -ErrorAction Stop) $PID (Get-Date) } catch { } }
if (-not $lock -or $other) {
    if ($lock) { $lock.Dispose() }
    $text = 'not updated: another update is running on this PC. Nothing was changed. Wait a minute until it has finished, then try again.'
    Write-Host $text; Set-Content $result $text
    exit 1
}

Remove-Item $result -Force -ErrorAction SilentlyContinue
Start-Transcript -Path $log -Force | Out-Null
$problems = New-Object System.Collections.Generic.List[string]
$utf8 = New-Object System.Text.UTF8Encoding($false)
$versionFile = Join-Path $S 'version.txt'     # written by autowipe.cmd on a new install, and below
$refused = ''
# The version of a build, from the autowipe.cmd next to its source folder; $null when there is none
function Get-BuildVersion([string]$sourceDir) {
    $f = Join-Path (Split-Path -Parent $sourceDir) 'autowipe.cmd'
    if ((Test-Path -LiteralPath $f) -and [IO.File]::ReadAllText($f) -match '(?m)^set "AWVER=(\d+(\.\d+){1,3})"') { [version]$Matches[1] }
}
# Why this build may not go on this PC, or nothing when it may
function Get-OlderReason($new, [string]$installedFile) {
    if (-not $new -or -not (Test-Path -LiteralPath $installedFile)) { return }
    $have = $null
    if (-not [version]::TryParse(([IO.File]::ReadAllText($installedFile)).Trim(), [ref]$have)) { return }
    if ($new -lt $have) { "not updated: this copy is version $new, and this PC already has the newer $have. Nothing was changed. To go back to $new on purpose, run Apply-Update.ps1 with -AllowOlder." }
}
# app\bin isn't in git, so a folder can still hold programs from an older build. programs.txt (written when a release is
# made) has the version and the SHA-256 of each. Says why they can't be used, or nothing when they're right.
function Get-ProgramsReason([string]$binDir, $version) {
    $exe = Join-Path $binDir 'win11-magic-wm.exe'; $list = Join-Path $binDir 'programs.txt'
    if (-not (Test-Path -LiteralPath $exe)) { return }
    $end = 'Nothing was changed. Use the newest Win11-Magic-Install.exe from the releases page. To use this folder anyway, run Apply-Update.ps1 with -AllowOlder.'
    if (-not (Test-Path -LiteralPath $list)) { return "not updated: nothing says which version the programs in this folder (app\bin) belong to, so they may be old. $end" }
    $text = [IO.File]::ReadAllText($list)
    if ($text -notmatch "(?m)^version $([regex]::Escape("$version"))\s*$") { return "not updated: the programs in this folder (app\bin) are not from version $version. $end" }
    $want = [regex]::Match($text, '(?mi)^([0-9a-f]{64})\s+win11-magic-wm\.exe\s*$').Groups[1].Value
    if ($want -ne (Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash) { return "not updated: the window manager in this folder is not the one that belongs to version $version. $end" }
}

try {
    # ---------------------------------------------------------------- find the build
    if ($Source -like '*.zip') {
        $tmp = Join-Path $env:TEMP 'w11-update'
        Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        Expand-Archive -LiteralPath $Source -DestinationPath $tmp -Force
        $Source = $tmp
    }
    $src = Get-ChildItem -LiteralPath $Source -Recurse -Filter 'firstlogon.ps1' -ErrorAction SilentlyContinue |
        Where-Object { $_.Directory.Name -eq 'source' } | Select-Object -First 1 | ForEach-Object { $_.DirectoryName }
    if (-not $src) { throw "No build found in $Source (expected app\source\firstlogon.ps1)" }
    $newVersion = Get-BuildVersion $src
    Write-Host "Updating from $src (version $newVersion)"
    $refused = if (-not $AllowOlder) {
        $why = Get-OlderReason $newVersion $versionFile
        if ($why) { $why } else { Get-ProgramsReason (Join-Path (Split-Path -Parent $src) 'bin') $newVersion }
    }
    if ($refused) { throw $refused }

    # ---------------------------------------------------------------- scripts and stored settings
    New-Item -ItemType Directory -Force -Path $S, "$F\komorebi", "$F\whkd", "$F\yasb" | Out-Null
    Get-ChildItem -LiteralPath $src -File | Where-Object { ($_.Extension -in '.ps1', '.json', '.cs' -or $_.Name -eq 'menu.txt') -and $_.Name -notin 'Setup-YubiKey.ps1', 'profile.json' } |
        ForEach-Object { Copy-Item $_.FullName (Join-Path $S $_.Name) -Force }
    $wmSrc = Join-Path (Split-Path -Parent $src) 'bin\win11-magic-wm.exe'
    if (Test-Path -LiteralPath $wmSrc) {
        if (Get-Process -Name 'Win11 Magic Install WM' -ErrorAction SilentlyContinue) {
            try { & "$S\Set-WM.ps1" -Cmd 'quit' | Out-Null } catch { }
            # It shows the windows of other workspaces again before it closes, so give it a moment
            Wait-Process -Name 'Win11 Magic Install WM' -Timeout 3 -ErrorAction SilentlyContinue
        }
        # The desktop shell can start the old copy again in between, so stop it and copy until the new one is in
        $wmDst = Join-Path $S 'Win11 Magic Install WM.exe'
        for ($i = 0; $i -lt 10; $i++) {
            Get-Process -Name 'Win11 Magic Install WM' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
            try { Copy-Item -LiteralPath $wmSrc -Destination $wmDst -Force -ErrorAction Stop; break }
            catch { if ($i -eq 9) { $problems.Add("The window manager could not be replaced: $_") }; Start-Sleep -Milliseconds 300 }
        }
    }
    Copy-Item (Join-Path $src 'Setup-YubiKey.ps1') "$F\Setup-YubiKey.ps1" -Force -ErrorAction SilentlyContinue
    Copy-Item (Join-Path $src 'config\komorebi\komorebi.json') "$F\komorebi\" -Force
    Copy-Item (Join-Path $src 'config\whkd\whkdrc') "$F\whkd\" -Force
    Copy-Item (Join-Path $src 'config\yasb\config.yaml'), (Join-Path $src 'config\yasb\styles.css') "$F\yasb\" -Force
    $srcLayouts = Join-Path $src 'config\yasb\layouts'
    if (Test-Path $srcLayouts) {
        New-Item -ItemType Directory -Force -Path "$F\yasb\layouts" | Out-Null
        Copy-Item (Join-Path $srcLayouts '*') "$F\yasb\layouts\" -Recurse -Force
    }

    # ---------------------------------------------------------------- your desktop settings
    $cfg = Join-Path $env:USERPROFILE '.config'
    $komoHome = [Environment]::GetEnvironmentVariable('KOMOREBI_CONFIG_HOME', 'User'); if (-not $komoHome) { $komoHome = Join-Path $cfg 'komorebi' }
    $yasbHome = Join-Path $cfg 'yasb'
    $themeState = Join-Path $cfg 'desktop-theme'
    New-Item -ItemType Directory -Force -Path $komoHome, $yasbHome, $themeState | Out-Null
    $hz = (Get-CimInstance Win32_VideoController | Measure-Object CurrentRefreshRate -Maximum).Maximum
    if (-not $hz -or $hz -lt 60) { $hz = 60 }
    $kj = Join-Path $komoHome 'komorebi.json'
    [IO.File]::WriteAllText($kj, ([IO.File]::ReadAllText("$F\komorebi\komorebi.json") -replace '"fps":\s*\d+', "`"fps`": $hz"), $utf8)
    Copy-Item "$F\whkd\whkdrc" (Join-Path $cfg 'whkdrc') -Force
    if (Test-Path "$F\yasb\layouts") {
        New-Item -ItemType Directory -Force -Path "$yasbHome\layouts" | Out-Null
        Copy-Item "$F\yasb\layouts\*" "$yasbHome\layouts\" -Recurse -Force
    }
    $wallDir = Join-Path ([Environment]::GetFolderPath('MyPictures')) 'Wallpapers'
    $barLayoutFile = Join-Path $themeState 'bar-layout'
    $activeBar = (Get-Content $barLayoutFile -ErrorAction SilentlyContinue | Select-Object -First 1)
    if (-not $activeBar) { $activeBar = 'shibumi-top' }
    $activeBar = $activeBar.Trim()
    if (-not (Test-Path $barLayoutFile)) { [IO.File]::WriteAllText($barLayoutFile, $activeBar, $utf8) }
    $barWasRunning = [bool](Get-Process 'Win11 Magic Install Bar' -ErrorAction SilentlyContinue)
    $shellModePath = Join-Path $themeState 'shell-mode'
    $curShellMode = if (Test-Path $shellModePath) { (Get-Content $shellModePath -ErrorAction SilentlyContinue | Select-Object -First 1).Trim().ToLowerInvariant() } else { '' }
    $shellWasRunning = [bool](Get-Process 'Win11 Magic Install Shell' -ErrorAction SilentlyContinue) -or ($curShellMode -eq 'custom')
    # Build tools first so Set-Bar.ps1 and shortcut checks see the latest native executables
    try { & "$S\Build-Tools.ps1" | Out-Host } catch { }
    if ($shellWasRunning -and (Test-Path "$S\Win11 Magic Install Shell.exe") -and -not (Get-Process 'Win11 Magic Install Shell' -ErrorAction SilentlyContinue)) {
        & "$S\Launch-AsUser.ps1" -Target "$S\Win11 Magic Install Shell.exe" -Arguments '--canvas-only'
        Start-Sleep -Milliseconds 400
    }
    if (Test-Path "$S\Set-Bar.ps1") {
        try { & "$S\Set-Bar.ps1" $activeBar | Out-Host } catch {
            Write-Host "Set-Bar.ps1 fallback: $_" -ForegroundColor Yellow
            [IO.File]::WriteAllText((Join-Path $yasbHome 'config.yaml'), ([IO.File]::ReadAllText("$F\yasb\config.yaml") -replace '__WALLPAPERS__', ($wallDir -replace '\\', '\\')), $utf8)
            Copy-Item "$F\yasb\styles.css" $yasbHome -Force
        }
    } else {
        [IO.File]::WriteAllText((Join-Path $yasbHome 'config.yaml'), ([IO.File]::ReadAllText("$F\yasb\config.yaml") -replace '__WALLPAPERS__', ($wallDir -replace '\\', '\\')), $utf8)
        Copy-Item "$F\yasb\styles.css" $yasbHome -Force
    }
    try { & "$S\Set-Weather.ps1" | Out-Host } catch { }   # weather shown only when a key is set
    Write-Host 'Desktop settings copied.'
    if ($newVersion) { [IO.File]::WriteAllText($versionFile, "$newVersion", $utf8) }
    else { Remove-Item -LiteralPath $versionFile -Force -ErrorAction SilentlyContinue }     # unknown now
    # OBS: the start-up error older versions caused, and the graphics card for recording once its driver is in
    if (Test-Path "$S\Setup-OBS.ps1") { try { & "$S\Setup-OBS.ps1" -Upgrade | Out-Host } catch { $problems.Add("OBS: $_") } }

    # Your theme again (recolours the new komorebi/bar files). Your wallpaper and Spotify are left alone.
    $theme = (Get-Content "$cfg\desktop-theme\current-theme" -ErrorAction SilentlyContinue | Select-Object -First 1)
    if (-not $theme) { $theme = 'nord' }
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$S\Set-Theme.ps1" $theme.Trim() -KeepWallpaper -NoSpotify | Out-Host

    # Privacy and speed settings
    try { & "$S\Tune.ps1" | Out-Host } catch { $problems.Add("Tune: $_") }

    # ---------------------------------------------------------------- startup entries (older installs)
    & "$S\Set-Autostart.ps1" | Out-Host   # moves older Startup-folder entries and adds the sign-in task
    $startup = (Join-Path $env:LOCALAPPDATA 'CustomDesktop\Autostart')
    $wsh = New-Object -ComObject WScript.Shell
    function Link([string]$name, [string]$target, [string]$arguments) {
        $l = $wsh.CreateShortcut((Join-Path $startup "$name.lnk")); $l.TargetPath = $target; $l.Arguments = $arguments; $l.WindowStyle = 7; $l.Save()
    }
    # The built-in window manager replaces komorebi and whkd (same choice as Set-Autostart.ps1)
    $wmExe = Join-Path $S 'Win11 Magic Install WM.exe'
    $engFile = Join-Path $themeState 'wm-engine'
    $wmEngine = if (Test-Path -LiteralPath $engFile) { ([IO.File]::ReadAllText($engFile)).Trim().ToLowerInvariant() } else { '' }
    if (-not $wmEngine) { $wmEngine = if (Test-Path -LiteralPath $wmExe) { 'rust' } else { 'komorebi' } }
    $rustWm = $wmEngine -eq 'rust' -and (Test-Path -LiteralPath $wmExe)
    $komorebic = (Get-Command komorebic.exe -ErrorAction SilentlyContinue).Source
    if (-not $komorebic) { $komorebic = "$env:ProgramFiles\komorebi\bin\komorebic.exe" }
    $whkd = (Get-Command whkd.exe -ErrorAction SilentlyContinue).Source
    if (-not $whkd) { $whkd = "$env:ProgramFiles\whkd\bin\whkd.exe" }
    if ($rustWm) { }   # neither is needed, and their sign-in links would start a second window manager
    elseif (Test-Path $komorebic) { Link 'komorebi' 'conhost.exe' "--headless `"$komorebic`" start" } else { $problems.Add('komorebi is not installed: use Run setup again') }
    if ($rustWm) { }
    elseif (Test-Path $whkd) { Link 'whkd' 'conhost.exe' "--headless `"$whkd`"" } else { $problems.Add('whkd is not installed: use Run setup again') }
    # Theme picker for the bar's palette button and the Control Center "Theme" button: dropdown under the icon when built
    New-Item -ItemType Directory -Force -Path 'C:\ProgramData\CustomDesktop' | Out-Null
    $l = $wsh.CreateShortcut('C:\ProgramData\CustomDesktop\Theme.lnk')
    if (Test-Path "$S\Win11 Magic Install Themes.exe") {
        $l.TargetPath = "$S\Win11 Magic Install Themes.exe"; $l.Arguments = ''
    } else {
        $l.TargetPath = 'conhost.exe'; $l.Arguments = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\Windows\Setup\Scripts\Win11Custom.ps1 -Page theme'
    }
    $l.WindowStyle = 1; $l.Save()
    # Start Menu Desktop shortcuts
    $programs = Join-Path ([Environment]::GetFolderPath('Programs')) 'Desktop'
    New-Item -ItemType Directory -Force -Path $programs | Out-Null
    $barLnk = $wsh.CreateShortcut((Join-Path $programs 'Bar layout.lnk'))
    if (Test-Path "$S\Win11 Magic Install Menu.exe") {
        $barLnk.TargetPath = "$S\Win11 Magic Install Menu.exe"; $barLnk.Arguments = 'bar'; $barLnk.WindowStyle = 1
    } else {
        $barLnk.TargetPath = 'conhost.exe'; $barLnk.Arguments = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\Windows\Setup\Scripts\Win11Custom.ps1 -Page bar'; $barLnk.WindowStyle = 1
    }
    $barLnk.Save()
    if (Test-Path "$S\Win11 Magic Install Menu.exe") {
        $omLnk = $wsh.CreateShortcut((Join-Path $programs 'System menu.lnk'))
        $omLnk.TargetPath = "$S\Win11 Magic Install Menu.exe"; $omLnk.Arguments = ''; $omLnk.WindowStyle = 1; $omLnk.Save()
    }
    if (Test-Path "$S\Win11 Magic Install Keybinds.exe") {
        $kbLnk = $wsh.CreateShortcut((Join-Path $programs 'Keybindings.lnk'))
        $kbLnk.TargetPath = "$S\Win11 Magic Install Keybinds.exe"; $kbLnk.Arguments = ''; $kbLnk.WindowStyle = 1; $kbLnk.Save()
    }
    if (Test-Path "$S\Win11 Magic Install Apps.exe") {
        $appLnk = $wsh.CreateShortcut((Join-Path $programs 'App Store.lnk'))
        $appLnk.TargetPath = "$S\Win11 Magic Install Apps.exe"; $appLnk.Arguments = ''; $appLnk.WindowStyle = 1; $appLnk.Description = 'Winstall-style bulk winget app installer'; $appLnk.Save()
    }
    if (Test-Path "$S\Win11 Magic Install Capture.exe") {
        $capLnk = $wsh.CreateShortcut((Join-Path $programs 'Screenshot & Capture.lnk'))
        $capLnk.TargetPath = "$S\Win11 Magic Install Capture.exe"; $capLnk.Arguments = '--region'; $capLnk.WindowStyle = 1; $capLnk.Description = 'Screenshot, annotate, pin to screen, OCR & color picker'; $capLnk.Save()
    }
    # Wi-Fi, Bluetooth and Airplane buttons in the bar switch the radios directly (Radios.ps1), no Windows flyout
    New-Item -ItemType Directory -Force -Path 'C:\ProgramData\CustomDesktop' | Out-Null
    foreach ($r in @(@('WiFi', 'wifi'), @('Bluetooth', 'bluetooth'), @('Airplane', 'airplane'))) {
        $l = $wsh.CreateShortcut("C:\ProgramData\CustomDesktop\$($r[0]).lnk")
        $l.TargetPath = 'conhost.exe'; $l.Arguments = "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\Windows\Setup\Scripts\Radios.ps1 $($r[1])"
        $l.WindowStyle = 7; $l.Save()
    }
    Link 'notify' 'conhost.exe' "--headless powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File $S\Notify-Bar.ps1"

    # ---------------------------------------------------------------- restart the desktop helpers
    Write-Host 'Restarting the desktop helpers...'

    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -match 'Notify-Bar\.ps1|Desktop-Shell\.ps1' } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    if ($rustWm) {
        Get-Process komorebi, whkd -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        try { Disable-ScheduledTask -TaskPath '\Custom\' -TaskName 'DesktopShell' -ErrorAction SilentlyContinue | Out-Null } catch { }
        if (-not (Get-Process -Name 'Win11 Magic Install WM' -ErrorAction SilentlyContinue)) {
            & "$S\Launch-AsUser.ps1" -Target $wmExe
        }
        $nLnk = Join-Path $startup 'notify.lnk'
        if (Test-Path $nLnk) { & "$S\Launch-AsUser.ps1" -Target $nLnk }
    } else {
        Get-Process whkd -ErrorAction SilentlyContinue | Stop-Process -Force
        if (Get-Process komorebi -ErrorAction SilentlyContinue) { & $komorebic stop 2>$null | Out-Null; Start-Sleep -Milliseconds 800 }
        Get-Process komorebi -ErrorAction SilentlyContinue | Stop-Process -Force
        Start-Sleep -Milliseconds 500
        foreach ($n in 'komorebi', 'whkd', 'notify') {
            $l = Join-Path $startup "$n.lnk"
            if (Test-Path $l) { & "$S\Launch-AsUser.ps1" -Target $l }
        }
        try {
            $me = [Security.Principal.WindowsIdentity]::GetCurrent().Name
            $shAct = New-ScheduledTaskAction -Execute 'conhost.exe' -Argument "--headless powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File $S\Desktop-Shell.ps1"
            $shTrig = New-ScheduledTaskTrigger -AtLogOn -User $me
            $shPr = New-ScheduledTaskPrincipal -UserId $me -LogonType Interactive -RunLevel Highest
            $shSet = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -Priority 4
            $shSet.RestartCount = 3; $shSet.RestartInterval = 'PT1M'
            Register-ScheduledTask -TaskName 'DesktopShell' -TaskPath '\Custom\' -Action $shAct -Trigger $shTrig -Principal $shPr -Settings $shSet -Force | Out-Null
        } catch { }
        Start-ScheduledTask -TaskPath '\Custom\' -TaskName 'DesktopShell' -ErrorAction SilentlyContinue
    }
    $dockExe = "$S\Win11 Magic Install Dock.exe"
    if (Test-Path $dockExe) { & "$S\Launch-AsUser.ps1" -Target $dockExe }    # already running: it reloads
    $readyExe = "$S\Win11 Magic Install Ready.exe"
    if (Test-Path $readyExe) { & "$S\Launch-AsUser.ps1" -Target $readyExe }    # keeps the launcher and menus loaded
    # Clipboard history, Everything file search, ShareX screenshots (installs what's missing)
    try { foreach ($p in @(& "$S\Setup-Extras.ps1")) { if ($p -like 'PROBLEM: *') { $problems.Add($p.Substring(9)) } } } catch { $problems.Add("Extras: $_") }
    $nativeActive = ($activeBar -like 'native-*')
    if ($nativeActive) {
        Get-Process yasb -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        Get-Process 'Win11 Magic Install Bar' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 250
        $barExe = "$S\Win11 Magic Install Bar.exe"
        if (Test-Path $barExe) {
            $edge = $activeBar.Substring(7)
            $barLnk = Join-Path $startup 'yasb.lnk'
            Link 'yasb' $barExe "--edge $edge"
            if (Test-Path $barLnk) { & "$S\Launch-AsUser.ps1" -Target $barLnk }
            else { & "$S\Launch-AsUser.ps1" -Target $barExe -Arguments "--edge $edge" }
        }
    } else {
        if ($barWasRunning -or (Get-Process 'Win11 Magic Install Bar' -ErrorAction SilentlyContinue)) {
            Get-Process 'Win11 Magic Install Bar' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
            Start-Sleep -Milliseconds 200
        }
        $yasbc = (Get-Command yasbc.exe -ErrorAction SilentlyContinue).Source
        if ($yasbc -and (Get-Process yasb -ErrorAction SilentlyContinue)) { & $yasbc reload 2>$null | Out-Null }
        else { $l = Join-Path $startup 'yasb.lnk'; if (Test-Path $l) { & "$S\Launch-AsUser.ps1" -Target $l } }
    }
    if ($rustWm) {
        for ($i = 0; $i -lt 16 -and -not (Get-Process 'Win11 Magic Install WM' -ErrorAction SilentlyContinue); $i++) { Start-Sleep -Milliseconds 250 }
        if (-not (Get-Process 'Win11 Magic Install WM' -ErrorAction SilentlyContinue)) { $problems.Add('Win11 Magic Install WM did not start') }
    } else {
        for ($i = 0; $i -lt 20 -and -not ((Get-Process komorebi, whkd -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name -Unique).Count -ge 2); $i++) { Start-Sleep -Milliseconds 500 }
        if (-not (Get-Process komorebi -ErrorAction SilentlyContinue)) { $problems.Add('komorebi did not start (see %TEMP%\komorebi_plaintext.log.*)') }
        if (-not (Get-Process whkd -ErrorAction SilentlyContinue)) { $problems.Add('whkd did not start') }
    }
} catch { $problems.Add("$_") }

$text = if ($refused) { $refused } elseif ($problems.Count) { 'problems: ' + ($problems -join '; ') } else { 'ok' }
Write-Host $text
Stop-Transcript | Out-Null
Set-Content $result $text
$lock.Dispose()
