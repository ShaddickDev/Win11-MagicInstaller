# Set-Autostart.ps1 - starts the desktop (bar, tiling, keys, notifications, Flow) the moment you sign in.
# Windows' Startup folder runs late (after Explorer has drawn everything), so the bar used to pop in a
# few seconds after the desktop. Instead the shortcuts live in %LOCALAPPDATA%\CustomDesktop\Autostart and
# a sign-in task (\Custom\DesktopStart) opens them straight away, bar first. Safe to run again.
$ErrorActionPreference = 'Continue'
$auto = Join-Path $env:LOCALAPPDATA 'CustomDesktop\Autostart'
New-Item -ItemType Directory -Force -Path $auto | Out-Null
$startup = [Environment]::GetFolderPath('Startup')
$names = 'wm', 'yasb', 'dock', 'ready', 'komorebi', 'whkd', 'notify', 'flow', 'everything', 'sharex', 'handy'
# Shortcuts this script owns (the others are made by setup itself)
$wsh = New-Object -ComObject WScript.Shell
function Link([string]$name, [string]$target, [string]$arguments) {
    $l = $wsh.CreateShortcut((Join-Path $auto "$name.lnk")); $l.TargetPath = $target; $l.Arguments = $arguments; $l.WindowStyle = 7; $l.Save()
}
$wmExe = 'C:\Windows\Setup\Scripts\Win11 Magic Install WM.exe'
$engineFile = Join-Path $env:USERPROFILE '.config\desktop-theme\wm-engine'
$wmEngine = if (Test-Path $engineFile) { (Get-Content $engineFile -ErrorAction SilentlyContinue | Select-Object -First 1).Trim().ToLowerInvariant() } else { '' }
if (-not $wmEngine) { $wmEngine = if (Test-Path $wmExe) { 'rust' } else { 'komorebi' } }
if ($wmEngine -eq 'rust' -and (Test-Path $wmExe)) {
    Link 'wm' $wmExe ''
    Remove-Item (Join-Path $auto 'komorebi.lnk'), (Join-Path $auto 'whkd.lnk') -Force -ErrorAction SilentlyContinue
} else {
    Remove-Item (Join-Path $auto 'wm.lnk') -Force -ErrorAction SilentlyContinue
}
# The dock, Alt+Tab switcher and desktop widgets (it closes itself when all three are switched off)
$dockExe = 'C:\Windows\Setup\Scripts\Win11 Magic Install Dock.exe'
if (Test-Path $dockExe) { Link 'dock' $dockExe '' }
# Keeps the launcher and menus loaded, so they open at once
$readyExe = 'C:\Windows\Setup\Scripts\Win11 Magic Install Ready.exe'
if (Test-Path $readyExe) { Link 'ready' $readyExe '' }
# No automatic workspaces for apps: you move them yourself (Super+Shift+1-0). Remove the rule from an earlier build.
Remove-Item (Join-Path $auto 'rules.lnk'), 'C:\Windows\Setup\Scripts\Set-WorkspaceRules.ps1' -Force -ErrorAction SilentlyContinue
# Everything (instant file search for the launcher), in the background
$ev = @("$env:ProgramFiles\Everything\Everything.exe", "${env:ProgramFiles(x86)}\Everything\Everything.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
if ($ev) { Link 'everything' $ev '-startup' }
# ShareX (screenshots with an editor), in the tray, no window
$sx = @("$env:ProgramFiles\ShareX\ShareX.exe", "${env:ProgramFiles(x86)}\ShareX\ShareX.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
if ($sx) { Link 'sharex' $sx '-silent' }
# Handy (offline voice dictation on AltGr), when opted in
$dictMarker = Join-Path $env:USERPROFILE '.config\desktop-theme\dictation-enabled'
if (Test-Path $dictMarker) {
    $hd = @("$env:LOCALAPPDATA\Programs\Handy\Handy.exe", "$env:LOCALAPPDATA\Handy\Handy.exe", "$env:ProgramFiles\Handy\Handy.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
    if ($hd) { Link 'handy' $hd '' }
}
# Older installs kept them in the Startup folder: move them over (so nothing starts twice)
foreach ($n in $names) {
    $old = Join-Path $startup "$n.lnk"
    if (Test-Path $old) {
        if (Test-Path (Join-Path $auto "$n.lnk")) { Remove-Item $old -Force } else { Move-Item $old $auto -Force }
    }
}
# The launcher: every part of the desktop starts first and with priority, tiling first: komorebi, then the keys
# (whkd), the bar (YASB), the bar's notifications and Flow. The background tools (Everything, ShareX) wait two
# seconds. A small hidden helper raises each desktop process to high priority the moment it appears (priority
# isn't passed on through conhost or komorebic), and puts them back to normal a minute later.
$cmd = 'C:\Windows\Setup\Scripts\Start-Desktop.cmd'
$desk = 'wm', 'komorebi', 'whkd', 'yasb', 'dock', 'ready', 'notify', 'flow'
$lines = @(
    '@echo off',
    'rem In Zero-Explorer custom shell mode, Shell.exe owns desktop startup (prevents duplicate whkd/bar)',
    'if exist "%USERPROFILE%\.config\desktop-theme\shell-mode" findstr /i /x "custom" "%USERPROFILE%\.config\desktop-theme\shell-mode" >nul 2>&1 && exit /b 0',
    'set "A=%LOCALAPPDATA%\CustomDesktop\Autostart"'
)
$lines += ($desk | ForEach-Object { "if exist `"%A%\$_.lnk`" start `"`" `"%A%\$_.lnk`"" })
$boost = 'C:\Windows\Setup\Scripts\Boost-Desktop.ps1'
$lines += "start `"`" /b conhost.exe --headless powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$boost`""
$lines += 'ping -n 3 127.0.0.1 >nul'
$lines += ($names | Where-Object { $desk -notcontains $_ } | ForEach-Object { "if exist `"%A%\$_.lnk`" start `"`" `"%A%\$_.lnk`"" })
[IO.File]::WriteAllText($cmd, ($lines -join "`r`n") + "`r`n", (New-Object System.Text.UTF8Encoding($false)))
$ps = @'
# Boost-Desktop.ps1 (written by Set-Autostart.ps1): the desktop's processes at high priority while you sign in
$names = 'Win11 Magic Install WM', 'komorebi', 'whkd', 'yasb', 'Win11 Magic Install Bar', 'Flow.Launcher'
$me = [Diagnostics.Process]::GetCurrentProcess().SessionId
$done = @{}
$end = (Get-Date).AddSeconds(20); $n = 0
while ((Get-Date) -lt $end -and $done.Count -lt 6) {
    foreach ($p in Get-Process -Name $names -ErrorAction SilentlyContinue | Where-Object { $_.SessionId -eq $me }) {
        if (-not $done.ContainsKey($p.Id)) { try { $p.PriorityClass = 'High'; $done[$p.Id] = $p.ProcessName } catch { } }
    }
    # the bar's notifications run in a hidden PowerShell (looked up about once a second: that lookup is slower)
    if (($n++ % 7) -eq 0) { foreach ($w in Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -like '*Notify-Bar.ps1*' }) {
        if (-not $done.ContainsKey([int]$w.ProcessId)) { try { (Get-Process -Id $w.ProcessId).PriorityClass = 'High'; $done[[int]$w.ProcessId] = 'notify' } catch { } }
    } }
    Start-Sleep -Milliseconds 150
}
Start-Sleep -Seconds 60
foreach ($id in @($done.Keys)) { try { (Get-Process -Id $id -ErrorAction Stop).PriorityClass = 'Normal' } catch { } }
'@
[IO.File]::WriteAllText($boost, $ps, (New-Object System.Text.UTF8Encoding($true)))
$me = [Security.Principal.WindowsIdentity]::GetCurrent().Name
$act = New-ScheduledTaskAction -Execute 'conhost.exe' -Argument "--headless cmd.exe /d /c `"$cmd`""
$trig = New-ScheduledTaskTrigger -AtLogOn -User $me
$pr = New-ScheduledTaskPrincipal -UserId $me -LogonType Interactive -RunLevel Limited     # as you, never elevated
$set = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 2) -MultipleInstances IgnoreNew -Priority 1
Register-ScheduledTask -TaskName 'DesktopStart' -TaskPath '\Custom\' -Action $act -Trigger $trig -Principal $pr -Settings $set -Force | Out-Null
Write-Host "Desktop starts at sign-in from $auto"
