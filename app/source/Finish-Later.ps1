# Finish-Later.ps1 - the rest of setup, after the restart, hidden, while you use the PC.
# firstlogon.ps1 only waits for what the desktop needs, so the first restart comes after a few minutes.
# This picks up everything else (written to later.json): the remaining apps, the Intel graphics driver,
# MSI Center + AMD chipset driver, Discord/Spotify if they weren't done, all theme wallpapers, Windows
# updates (never restarts the PC) and a restore point. Runs at each sign-in until it has finished once.
# Log: C:\Windows\Setup\Scripts\finish-later.log
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
Start-Transcript -Path 'C:\Windows\Setup\Scripts\finish-later.log' -Append | Out-Null
$S = 'C:\Windows\Setup\Scripts'
# Only once first-sign-in setup has finished (or been finished off by its watchdog); never alongside it
if (-not (Test-Path "$S\firstlogon.done")) { Stop-Transcript | Out-Null; exit }
$failed = [System.Collections.Generic.List[string]]::new()
# Normal admin prompts (UAC) are back, even if first-sign-in setup was cut short before it put them back
$sys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
Set-ItemProperty $sys -Name ConsentPromptBehaviorAdmin -Value 5 -Type DWord -ErrorAction SilentlyContinue
Set-ItemProperty $sys -Name PromptOnSecureDesktop -Value 1 -Type DWord -ErrorAction SilentlyContinue
$later = Get-Content "$S\later.json" -Raw -ErrorAction SilentlyContinue | ConvertFrom-Json
if (-not $later) { Unregister-ScheduledTask -TaskName 'CustomFinishLater' -Confirm:$false -ErrorAction SilentlyContinue; Stop-Transcript | Out-Null; exit }
Start-Sleep -Seconds 3      # let the desktop settle first
# Provisioned Store bloat + optional legacy Windows features removed asynchronously in background
$bloatJob = Start-Job -ScriptBlock {
    $bloat = @(
        'Clipchamp.Clipchamp', 'Microsoft.549981C3F5F10', 'Microsoft.BingNews', 'Microsoft.BingSearch',
        'Microsoft.BingWeather', 'Microsoft.Copilot', 'Microsoft.Edge.GameAssist', 'Microsoft.GamingApp',
        'Microsoft.GetHelp', 'Microsoft.Getstarted', 'Microsoft.MicrosoftOfficeHub',
        'Microsoft.MicrosoftSolitaireCollection', 'Microsoft.MicrosoftStickyNotes',
        'Microsoft.OutlookForWindows', 'Microsoft.People', 'Microsoft.PowerAutomateDesktop',
        'Microsoft.Todos', 'Microsoft.Windows.DevHome', 'Microsoft.WindowsAlarms', 'Microsoft.WindowsCamera',
        'microsoft.windowscommunicationsapps', 'Microsoft.WindowsFeedbackHub', 'Microsoft.WindowsMaps',
        'Microsoft.WindowsSoundRecorder', 'Microsoft.YourPhone', 'Microsoft.ZuneMusic', 'Microsoft.ZuneVideo',
        'MicrosoftCorporationII.MicrosoftFamily', 'MicrosoftCorporationII.QuickAssist', 'MicrosoftTeams',
        'MSTeams', 'MicrosoftWindows.CrossDevice', 'Microsoft.MicrosoftJournal', 'Microsoft.StartExperiencesApp'
    )
    try {
        $prov = Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue
        foreach ($b in $bloat) {
            $prov | Where-Object DisplayName -eq $b | ForEach-Object {
                Remove-AppxProvisionedPackage -Online -PackageName $_.PackageName -AllUsers -ErrorAction SilentlyContinue | Out-Null
            }
        }
    } catch { }
    foreach ($cap in @('Browser.InternetExplorer~~~~0.0.11.0', 'MathRecognizer~~~~0.0.1.0', 'App.StepsRecorder~~~~0.0.1.0')) {
        Remove-WindowsCapability -Online -Name $cap -ErrorAction SilentlyContinue | Out-Null
    }
    Disable-WindowsOptionalFeature -Online -FeatureName 'Recall' -NoRestart -ErrorAction SilentlyContinue | Out-Null
}
function Test-Online {
    [bool](Get-NetConnectionProfile -ErrorAction SilentlyContinue | Where-Object { $_.IPv4Connectivity -eq 'Internet' -or $_.IPv6Connectivity -eq 'Internet' })
}
# Waits for the internet as long as the PC is on (up to 20 hours), so apps start installing the moment you join a network
$online = $false
for ($i = 0; $i -lt 14400 -and -not $online; $i++) {
    $online = Test-Online
    if (-not $online) { Start-Sleep -Seconds 5 }
}
# winget comes with Windows, but on a new account it can take a while to be ready, and it can be missing
function Find-Winget {
    $w = (Get-Command winget.exe -ErrorAction SilentlyContinue).Source
    if (-not $w) { $w = "$env:LOCALAPPDATA\Microsoft\WindowsApps\winget.exe" }
    if (Test-Path $w) { $w }
}
$winget = Find-Winget
for ($i = 0; $i -lt 3 -and $online -and -not $winget; $i++) {
    Add-AppxPackage -RegisterByFamilyName -MainPackage 'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe' -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 10
    if (-not ($winget = Find-Winget)) {
        try {
            $bundle = Join-Path $env:TEMP 'winget.msixbundle'
            Invoke-WebRequest -Uri 'https://aka.ms/getwinget' -OutFile $bundle -UseBasicParsing -TimeoutSec 600
            Add-AppxPackage -Path $bundle -ErrorAction SilentlyContinue
        } catch { Write-Host "winget download failed: $_" }
        Start-Sleep -Seconds 10
        $winget = Find-Winget
    }
}
$intelGpu = [bool]$later.Intel

# Windows updates (as SYSTEM, in the background; they install but never restart the PC)
if ($later.Updates -and $online) {
    try {
        $wuExisting = Get-ScheduledTask -TaskName 'CustomWindowsUpdate' -ErrorAction SilentlyContinue
        if (-not $wuExisting -or $wuExisting.State -ne 'Running') {
            $wuAct = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -ExecutionPolicy Bypass -File $S\Update-Now.ps1"
            $wuPr = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
            $wuSet = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Hours 2) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
            Register-ScheduledTask -TaskName 'CustomWindowsUpdate' -Action $wuAct -Principal $wuPr -Settings $wuSet -Force | Out-Null
            Start-ScheduledTask -TaskName 'CustomWindowsUpdate'
        }
    } catch { $failed.Add("Windows Update: $_") }
}

# Discord (Sunbird) and Spotify + Spicetify, if they didn't finish before the restart
$userDone = Test-Path (Join-Path $env:LOCALAPPDATA 'userphase.done')
$userTask = Get-ScheduledTask -TaskName 'CustomUserSetup' -ErrorAction SilentlyContinue
if ($later.User -and -not $userDone -and -not $userTask -and $online -and $winget) {
    # setup had no internet, so it never made this task
    try {
        $act = New-ScheduledTaskAction -Execute 'conhost.exe' -Argument "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File $S\userphase.ps1"
        $pr = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Limited
        $userTask = Register-ScheduledTask -TaskName 'CustomUserSetup' -Action $act -Principal $pr -Force
    } catch { $failed.Add("Account apps (Discord/Spotify): $_") }
}
if ($later.User -and -not $userDone -and $userTask -and $userTask.State -ne 'Running') {
    Start-ScheduledTask -TaskName 'CustomUserSetup' -ErrorAction SilentlyContinue
}

# ---- started together: the Intel graphics driver download and MSI Center/AMD chipset
$intelGpu = [bool](Get-CimInstance Win32_VideoController | Where-Object Name -match 'Intel')
$intelJob = $null
if ($online -and $intelGpu) {
    $intelJob = Start-Job -ScriptBlock {
        $ProgressPreference = 'SilentlyContinue'
        $url = $null
        try {
            $page = Invoke-WebRequest -UseBasicParsing -TimeoutSec 30 -UserAgent 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)' `
                -Uri 'https://www.intel.com/content/www/us/en/download/785597/intel-arc-iris-xe-graphics-windows.html'
            $url = [regex]::Matches($page.Content, 'https://downloadmirror\.intel\.com/\d+/gfx_win_101\.\d+\.exe') |
                ForEach-Object Value | Sort-Object { [int]([regex]::Match($_, 'gfx_win_101\.(\d+)').Groups[1].Value) } -Descending | Select-Object -First 1
        } catch { }
        if (-not $url) { $url = 'https://downloadmirror.intel.com/932273/gfx_win_101.9175.exe' }   # known-good fallback (Nov 2026)
        $gfx = Join-Path $env:TEMP ([IO.Path]::GetFileName($url))
        try { Invoke-WebRequest -UseBasicParsing -TimeoutSec 1800 -UserAgent 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)' -Uri $url -OutFile $gfx }
        catch {
            Remove-Item $gfx -Force -ErrorAction SilentlyContinue
            return [pscustomobject]@{ Url = $url; Result = "download failed: $($_.Exception.Message)"; NoDownload = $true }
        }
        # Installs straight away, alongside the apps, instead of waiting for its turn
        $sig = Get-AuthenticodeSignature $gfx
        if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch 'Intel Corporation') {
            Remove-Item $gfx -Force -ErrorAction SilentlyContinue
            return [pscustomobject]@{ Url = $url; Result = "NOT installed: download signature was $($sig.Status) / $($sig.SignerCertificate.Subject)" }
        }
        $p = Start-Process $gfx -ArgumentList '--overwrite --silent' -Wait -PassThru -WindowStyle Hidden
        Remove-Item $gfx -Force -ErrorAction SilentlyContinue
        [pscustomobject]@{ Url = $url; Result = $(if ($p.ExitCode -in 0, 3010, 1641, 14) { 'ok' } else { "installer exit code $($p.ExitCode)" }) }
    }
}
# MSI boards: the parts of MSI's own "Recommended Installer" you want (MSI Center, AMD chipset driver),
# silently and in the background. The firmware's installer itself is switched off (WPBT, see specialize.ps1).
# Realtek network and audio drivers come from Windows Update (the 'Windows updates' step), like MSI's do.
$board = Get-CimInstance Win32_BaseBoard -ErrorAction SilentlyContinue
$msiJob = $null
if ($later.Msi -and $online -and $board -and $board.Manufacturer -match 'Micro-Star|MSI') {
    $amdCpu = [bool](Get-CimInstance Win32_Processor | Where-Object Manufacturer -match 'AMD')
    $msiJob = Start-Job -ArgumentList $winget, $amdCpu, "$($board.Product)" -ScriptBlock {
        param($winget, $amdCpu, $product)
        $ProgressPreference = 'SilentlyContinue'
        $ua = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)'
        $out = [System.Collections.Generic.List[string]]::new()
        function Signed($file, $who) { $sig = Get-AuthenticodeSignature $file; $sig.Status -eq 'Valid' -and $sig.SignerCertificate.Subject -match $who }
        # MSI Center: winget first (it checks the hash), MSI's own download if that fails
        $mc = $false
        if ($winget -and (Test-Path $winget)) {
            & $winget install --id MSI.MSICenter --exact --source winget --silent --accept-package-agreements --accept-source-agreements --disable-interactivity | Out-Null
            $mc = $LASTEXITCODE -in 0, -1978335189, -1978335135, 3010
        }
        if (-not $mc) {
            try {
                $dir = Join-Path $env:TEMP 'msicenter'; Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue
                New-Item -ItemType Directory -Force -Path $dir | Out-Null
                Invoke-WebRequest -UseBasicParsing -TimeoutSec 900 -UserAgent $ua -Uri 'https://download-2.msi.com/uti_exe/desktop/MSI-Center.zip' -OutFile "$dir\mc.zip"
                Expand-Archive "$dir\mc.zip" "$dir\x" -Force
                $exe = Get-ChildItem "$dir\x" -Recurse -Filter '*.exe' | Sort-Object Length -Descending | Select-Object -First 1
                if (-not $exe) { $out.Add('MSI Center: the download had no installer') }
                elseif (-not (Signed $exe.FullName 'Micro-Star')) { $out.Add('MSI Center: NOT installed, the installer was not signed by MSI') }
                else {
                    $p = Start-Process $exe.FullName -ArgumentList '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP-' -Wait -PassThru -WindowStyle Hidden
                    if ($p.ExitCode -ne 0) { $out.Add("MSI Center: installer exit code $($p.ExitCode)") }
                }
                Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue
            } catch { $out.Add("MSI Center: $($_.Exception.Message)") }
        }
        # AMD chipset driver, newest from amd.com for this board's chipset (Windows Update has an older one)
        if ($amdCpu) {
            try {
                $chip = [regex]::Match($product, '\b([ABX]\d{3}E?)\b').Groups[1].Value
                if (-not $chip) { throw "couldn't tell the chipset from '$product'" }
                $sock = if ([int]$chip.Substring(1, 3) -ge 600) { 'am5' } else { 'am4' }
                $page = Invoke-WebRequest -UseBasicParsing -TimeoutSec 30 -UserAgent $ua -Uri "https://www.amd.com/en/support/downloads/drivers.html/chipsets/$sock/$($chip.ToLower()).html"
                $url = [regex]::Matches($page.Content, 'https://drivers\.amd\.com/drivers/amd_chipset_software_[0-9.]+\.exe') | ForEach-Object Value |
                    Sort-Object { [version]([regex]::Match($_, '_(\d+\.\d+\.\d+(\.\d+)?)\.exe').Groups[1].Value) } -Descending | Select-Object -First 1
                if (-not $url) { throw 'no download link on the AMD page' }
                $f = Join-Path $env:TEMP ([IO.Path]::GetFileName($url))
                Invoke-WebRequest -UseBasicParsing -TimeoutSec 900 -UserAgent $ua -Headers @{ Referer = 'https://www.amd.com/' } -Uri $url -OutFile $f
                if (-not (Signed $f 'Advanced Micro Devices')) { $out.Add('AMD chipset driver: NOT installed, the download was not signed by AMD') }
                else {
                    $p = Start-Process $f -ArgumentList '/S' -Wait -PassThru -WindowStyle Hidden
                    # It can also end with 2 after installing fine: then it only counts as a problem if Windows doesn't list it
                    $in = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue |
                        Where-Object { $_.DisplayName -like 'AMD*Chipset*Software*' }
                    if ($p.ExitCode -notin 0, 3010, 1641 -and -not ($p.ExitCode -eq 2 -and $in)) { $out.Add("AMD chipset driver: installer exit code $($p.ExitCode)") }
                }
                Remove-Item $f -Force -ErrorAction SilentlyContinue
            } catch { $out.Add("AMD chipset driver from amd.com skipped ($($_.Exception.Message)); Windows Update's version is used") }
        }
        $out
    }
}

# The remaining apps, 10 at a time (a few slow installers never hold up the rest)
$okCodes = @(0, -1978335189, -1978335135, -1978335215, 3010, 1641)
function Start-Winget([string]$id) {
    $src = if ($id -match '^[0-9A-Z]{12}$') { 'msstore' } else { 'winget' }
    Start-Process $winget -PassThru -WindowStyle Hidden -ArgumentList "install --id $id --exact --source $src --silent --accept-package-agreements --accept-source-agreements --disable-interactivity"
}
# winget's exit code when the internet went away: 0x80072Exx / 0x80072Fxx (no DNS, no connection, timeout) or 0x8A150008 (download failed)
function Test-NetworkCode([int]$code) { ('{0:X8}' -f $code) -match '^(80072[EF]..|8A150008)$' }
# Installs a list of apps and returns the ones that failed, each with a Why. A dropped connection (Windows Update
# swapping the Wi-Fi driver takes it down for a minute or so) isn't the app's fault: those wait, then go again.
function Install-Apps($list) {
    $queue = [System.Collections.Generic.Queue[object]]::new()
    $busyRetry = [System.Collections.Generic.List[object]]::new()
    $bad = [System.Collections.Generic.List[object]]::new()
    foreach ($a in @($list)) { $queue.Enqueue([pscustomobject]@{ Id = $a.Id; Name = $a.Name; Try = 1; NetTry = 0; NotBefore = [datetime]::MinValue; Started = $null; Why = '' }) }
    $running = @{}
    while ($queue.Count -gt 0 -or $running.Count -gt 0) {
        for ($n = $queue.Count; $n -gt 0 -and $running.Count -lt 10; $n--) {
            $job = $queue.Dequeue()
            if ((Get-Date) -lt $job.NotBefore) { $queue.Enqueue($job); continue }
            $p = Start-Winget $job.Id
            [void]$p.Handle; $job.Started = Get-Date; $running[$p] = $job
        }
        Start-Sleep -Milliseconds 500
        foreach ($p in @($running.Keys)) {
            $job = $running[$p]
            if (-not $p.HasExited) {
                if (((Get-Date) - $job.Started).TotalMinutes -lt 15) { continue }
                try { & taskkill.exe /PID $p.Id /T /F | Out-Null } catch { }
                $running.Remove($p); $job.Why = 'its installer got stuck, so it was stopped'; $bad.Add($job); continue
            }
            $running.Remove($p); $code = $p.ExitCode
            if ($okCodes -contains $code) { Write-Host "done   $($job.Name)" }
            elseif ($code -in 1618, -1978334974) { $busyRetry.Add($job) }
            elseif ((Test-NetworkCode $code) -and $job.NetTry -lt 6) {
                # 15 s, 30 s, 1, 2, 4 and 4 minutes: about 12 minutes in all
                $wait = [Math]::Min(240, 15 * [Math]::Pow(2, $job.NetTry))
                $job.NetTry++; $job.NotBefore = (Get-Date).AddSeconds($wait); $queue.Enqueue($job)
                Write-Host "wait   $($job.Name): no connection (code $code), again in $wait s"
            }
            elseif ($job.Try -lt 3) { $job.Try++; $queue.Enqueue($job) }
            else { $job.Why = "code $code"; $bad.Add($job) }
        }
    }
    # Sequential fallback for MSI-busy (1618 / -1978334974) packages so Windows Installer mutex never collides
    foreach ($job in $busyRetry) {
        $doneOk = $false; $lastCode = 1618
        for ($t = 1; $t -le 5; $t++) {
            Start-Sleep -Seconds 3
            $p = Start-Winget $job.Id
            [void]$p.Handle
            if (-not $p.WaitForExit(900000)) {
                try { & taskkill.exe /PID $p.Id /T /F | Out-Null } catch { }
                $lastCode = -1; break
            }
            $lastCode = $p.ExitCode
            if ($okCodes -contains $lastCode) { Write-Host "done   $($job.Name) (sequential retry $t)"; $doneOk = $true; break }
            if ($lastCode -notin 1618, -1978334974 -and $t -ge 2) { break }
        }
        if (-not $doneOk) { $job.Why = "code $lastCode"; $bad.Add($job) }
    }
    $bad
}
$appsLeft = @()      # tried once more further down, after Windows Update has finished
if ($winget -and $online -and $later.Apps) { $appsLeft = @(Install-Apps $later.Apps) }

# Configure deferred desktop apps (Files default, Twinkle Tray brightness, ShareX/Everything, pwsh Terminal, Git, Yazi).
# A block, because it runs again if the last retry below brings in more apps.
$configureApps = {
$env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
$wshPost = $null
try { $wshPost = New-Object -ComObject WScript.Shell } catch { }
try {
    $tt = @("$env:LOCALAPPDATA\Programs\twinkle-tray\Twinkle Tray.exe", "$env:ProgramFiles\Twinkle Tray\Twinkle Tray.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
    if ($tt -and $wshPost) {
        New-Item -ItemType Directory -Force -Path 'C:\ProgramData\CustomDesktop' | Out-Null
        $l = $wshPost.CreateShortcut('C:\ProgramData\CustomDesktop\Brightness.lnk')
        $l.TargetPath = $tt; $l.Arguments = '--All --Offset=0 --Panel'; $l.WindowStyle = 7; $l.Save()
        if (-not (Get-Process 'Twinkle Tray' -ErrorAction SilentlyContinue)) { & "$S\Launch-AsUser.ps1" -Target $tt }
    }
} catch { }
try {
    $wtFile = Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json'
    if (Test-Path "$env:ProgramFiles\PowerShell\7\pwsh.exe") {
        New-Item -ItemType Directory -Force -Path (Split-Path $wtFile) | Out-Null
        $wt = if (Test-Path $wtFile) { ((Get-Content $wtFile -Raw) -replace '(?m)^\s*//.*$', '') | ConvertFrom-Json } else { [pscustomobject]@{} }
        $wt | Add-Member -NotePropertyName defaultProfile -NotePropertyValue '{574e775e-4f2a-5b96-ac1e-a2962a402336}' -Force
        [IO.File]::WriteAllText($wtFile, ($wt | ConvertTo-Json -Depth 20), (New-Object System.Text.UTF8Encoding($false)))
    }
} catch { }
try {
    $gitExe = @((Get-Command git.exe -ErrorAction SilentlyContinue).Source, "$env:ProgramFiles\Git\cmd\git.exe") | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
    if ($gitExe) {
        & $gitExe config --global init.defaultBranch main
        & $gitExe config --global fetch.prune true
        & $gitExe config --global push.autoSetupRemote true
        & $gitExe config --global rerere.enabled true
        & $gitExe config --global core.sshCommand 'C:/Windows/System32/OpenSSH/ssh.exe'
    }
} catch { }
try {
    $launcherDir = Join-Path $env:LOCALAPPDATA 'Files'
    $launcher = Join-Path $launcherDir 'Files.App.Launcher.exe'
    if (-not (Test-Path $launcher)) {
        $src = Get-AppxPackage | Where-Object { $_.Name -match 'Files' -and $_.InstallLocation } | ForEach-Object {
            Get-ChildItem $_.InstallLocation -Recurse -Filter 'Files.App.Launcher.exe' -File -ErrorAction SilentlyContinue } | Select-Object -First 1
        if ($src) { New-Item -ItemType Directory -Force -Path $launcherDir | Out-Null; Copy-Item (Join-Path $src.DirectoryName '*') $launcherDir -Recurse -Force }
    }
    if (Test-Path $launcher) {
        $fcmd = '"%LOCALAPPDATA%\Files\Files.App.Launcher.exe" "%1"'
        foreach ($verb in 'open', 'explore') {
            $k = "HKCU:\SOFTWARE\Classes\Folder\shell\$verb\command"
            New-Item $k -Force | Out-Null; New-ItemProperty $k -Name '(default)' -Value $fcmd -PropertyType ExpandString -Force | Out-Null; New-ItemProperty $k -Name 'DelegateExecute' -Value '' -PropertyType String -Force | Out-Null
        }
        $winE = 'HKCU:\SOFTWARE\Classes\CLSID\{52205fd8-5dfb-447d-801a-d0b52f2e83e1}\shell\opennewwindow\command'
        New-Item $winE -Force | Out-Null
        New-ItemProperty $winE -Name '(default)' -Value '"%LOCALAPPDATA%\Files\Files.App.Launcher.exe"' -PropertyType ExpandString -Force | Out-Null
        New-ItemProperty $winE -Name 'DelegateExecute' -Value '' -PropertyType String -Force | Out-Null
    }
} catch { }
try {
    $fileExe = "$env:ProgramFiles\Git\usr\bin\file.exe"
    if (Test-Path $fileExe) { [Environment]::SetEnvironmentVariable('YAZI_FILE_ONE', $fileExe, 'User') }
    $pz7 = "$env:ProgramFiles\PeaZip\res\bin\7z"
    if (Test-Path "$pz7\7z.exe") {
        $up = [string][Environment]::GetEnvironmentVariable('Path', 'User')
        if ($up -notlike "*$pz7*") { [Environment]::SetEnvironmentVariable('Path', ($up.TrimEnd(';') + ";$pz7").TrimStart(';'), 'User') }
    }
} catch { }
try {
    $ya = (Get-Command ya.exe -ErrorAction SilentlyContinue).Source
    $yaziCfg = Join-Path $env:APPDATA 'yazi\config'
    if ($ya -and -not (Test-Path (Join-Path $yaziCfg 'flavors\nord.yazi'))) {
        New-Item -ItemType Directory -Force -Path $yaziCfg | Out-Null
        & $ya pkg add AdithyanA2005/nord 2>&1 | Out-Null
        if (Test-Path (Join-Path $yaziCfg 'flavors\nord.yazi')) {
            Set-Content (Join-Path $yaziCfg 'theme.toml') "[flavor]`ndark = `"nord`"`nlight = `"nord`"`n" -Encoding ASCII
        }
    }
} catch { }
try {
    $flowExe = @("$env:LOCALAPPDATA\FlowLauncher\Flow.Launcher.exe", "$env:ProgramFiles\FlowLauncher\Flow.Launcher.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
    if ($flowExe -and $wshPost) {
        $flowAutostart = Join-Path $env:LOCALAPPDATA 'CustomDesktop\Autostart'
        New-Item -ItemType Directory -Force -Path $flowAutostart | Out-Null
        $fl = $wshPost.CreateShortcut((Join-Path $flowAutostart 'flow.lnk'))
        $fl.TargetPath = $flowExe; $fl.Arguments = ''; $fl.WindowStyle = 7; $fl.Save()
    }
} catch { }
try { if (Test-Path "$S\Setup-Extras.ps1") { & "$S\Setup-Extras.ps1" | Out-Null } } catch { }
try { if (Test-Path "$S\Set-Autostart.ps1") { & "$S\Set-Autostart.ps1" | Out-Null } } catch { }
}
. $configureApps

# SignalRGB theme sync: if enabled, push the active theme palette once SignalRGB is installed
$srgbMarker = Join-Path $env:USERPROFILE '.config\desktop-theme\signalrgb-sync'
if ((Test-Path $srgbMarker) -and (Test-Path "$S\Sync-SignalRGB.ps1")) {
    # On its own, because it waits for SignalRGB's welcome screens
    try { Start-Process 'conhost.exe' -ArgumentList "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$S\Sync-SignalRGB.ps1`" -Sync -Wait" -WindowStyle Hidden } catch { }
}

# The tiling desktop, if setup couldn't switch it on (its apps weren't in yet): komorebi, whkd, active bar (YASB or
# native Win32 AppBar) and Flow Launcher get their sign-in links now and start straight away, as you (not elevated).
if ($later.Desktop) {
    $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
    $startup = Join-Path $env:LOCALAPPDATA 'CustomDesktop\Autostart'
    New-Item -ItemType Directory -Force -Path $startup | Out-Null
    $wsh = New-Object -ComObject WScript.Shell
    function Find-Exe([string]$name, [string[]]$paths) {
        $c = (Get-Command $name -ErrorAction SilentlyContinue).Source
        if (-not $c) { $c = $paths | Where-Object { Test-Path $_ } | Select-Object -First 1 }
        $c
    }
    $cfg = Join-Path $env:USERPROFILE '.config'
    $barLayoutFile = Join-Path $cfg 'desktop-theme\bar-layout'
    $activeBar = (Get-Content $barLayoutFile -ErrorAction SilentlyContinue | Select-Object -First 1)
    if ($activeBar) { $activeBar = $activeBar.Trim().ToLowerInvariant() }
    if (-not $activeBar) { $activeBar = 'shibumi-top' }
    $nativeBar = ($activeBar -like 'native-*')
    $want = [ordered]@{
        komorebi = @((Find-Exe 'komorebic.exe' @("$env:ProgramFiles\komorebi\bin\komorebic.exe", "$env:LOCALAPPDATA\Microsoft\WinGet\Links\komorebic.exe")), 'conhost.exe', '--headless "{0}" start')
        whkd     = @((Find-Exe 'whkd.exe' @("$env:ProgramFiles\whkd\bin\whkd.exe", "$env:LOCALAPPDATA\Microsoft\WinGet\Links\whkd.exe")), 'conhost.exe', '--headless "{0}"')
        flow     = @((Find-Exe 'Flow.Launcher.exe' @("$env:LOCALAPPDATA\FlowLauncher\Flow.Launcher.exe", "$env:ProgramFiles\FlowLauncher\Flow.Launcher.exe")), '{0}', '')
    }
    # The built-in window manager replaces komorebi and whkd (same choice as Set-Autostart.ps1)
    $engine = ([string](Get-Content (Join-Path $cfg 'desktop-theme\wm-engine') -ErrorAction SilentlyContinue | Select-Object -First 1)).Trim()
    if ((Test-Path "$S\Win11 Magic Install WM.exe") -and $engine -ne 'komorebi') { $want.Remove('komorebi'); $want.Remove('whkd') }
    if (-not $nativeBar) {
        $want['yasb'] = @((Find-Exe 'yasb.exe' @("$env:ProgramFiles\YASB\yasb.exe", "${env:ProgramFiles(x86)}\YASB\yasb.exe", "$env:LOCALAPPDATA\Programs\YASB\yasb.exe", "$env:LOCALAPPDATA\Microsoft\WinGet\Links\yasb.exe")), '{0}', '')
    }
    if (-not (Test-Path "$cfg\komorebi\komorebi.json") -and (Test-Path 'C:\Windows\Setup\Files\komorebi\komorebi.json')) {
        New-Item -ItemType Directory -Force -Path "$cfg\komorebi" | Out-Null; Copy-Item 'C:\Windows\Setup\Files\komorebi\komorebi.json' "$cfg\komorebi" -Force
    }
    if (-not (Test-Path "$cfg\whkdrc") -and (Test-Path 'C:\Windows\Setup\Files\whkd\whkdrc')) { Copy-Item 'C:\Windows\Setup\Files\whkd\whkdrc' "$cfg\whkdrc" -Force }
    [Environment]::SetEnvironmentVariable('KOMOREBI_CONFIG_HOME', "$cfg\komorebi", 'User')
    foreach ($n in $want.Keys) {
        $exe, $target, $arg = $want[$n]
        $lnkPath = Join-Path $startup "$n.lnk"
        if (-not $exe) { $failed.Add("Desktop: $n is still not installed (Win11 Magic Install app > Run setup again)"); continue }
        $needLink = -not (Test-Path $lnkPath)
        if (-not $needLink -and $n -eq 'yasb') {
            try { $curTarget = $wsh.CreateShortcut($lnkPath).TargetPath; if ($curTarget -like '*Win11 Magic Install Bar*') { $needLink = $true } } catch { $needLink = $true }
        }
        if ($needLink) {
            $l = $wsh.CreateShortcut($lnkPath); $l.TargetPath = ($target -f $exe); $l.Arguments = ($arg -f $exe); $l.WindowStyle = 7; $l.Save()
            Write-Host "desktop: $n switched on"
        }
        $proc = @{ komorebi = 'komorebi'; whkd = 'whkd'; yasb = 'yasb'; flow = 'Flow.Launcher' }[$n]
        if (-not (Get-Process $proc -ErrorAction SilentlyContinue)) { & "$S\Launch-AsUser.ps1" -Target $lnkPath }
    }
    if ($nativeBar) {
        Get-Process -Name 'yasb' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        if (-not (Get-Process -Name 'Win11 Magic Install Bar' -ErrorAction SilentlyContinue)) {
            if (Test-Path "$S\Build-Tools.ps1") { try { & "$S\Build-Tools.ps1" | Out-Null } catch { } }
            if (Test-Path "$S\Set-Bar.ps1") {
                try { & "$S\Set-Bar.ps1" $activeBar | Out-Null } catch { $failed.Add("Desktop: native bar ($activeBar) could not start: $_") }
            } else {
                $barExe = "$S\Win11 Magic Install Bar.exe"
                $edge = $activeBar.Substring(7)
                $barLnk = Join-Path $startup 'yasb.lnk'
                if (Test-Path $barExe) {
                    $l = $wsh.CreateShortcut($barLnk); $l.TargetPath = $barExe; $l.Arguments = "--edge $edge"; $l.WindowStyle = 7; $l.Save()
                    & "$S\Launch-AsUser.ps1" -Target $barLnk
                } else {
                    $failed.Add('Desktop: Win11 Magic Install Bar.exe is missing (Win11 Magic Install app > Run setup again)')
                }
            }
        }
    } elseif ((Test-Path "$S\Set-Bar.ps1") -and -not (Get-Process -Name 'yasb' -ErrorAction SilentlyContinue)) {
        try { & "$S\Set-Bar.ps1" $activeBar | Out-Null } catch { }
    }
    # Pre-configure OBS Studio streamer profile & scenes whenever OBS is installed
    $obsExe = @("$env:ProgramFiles\obs-studio\bin\64bit\obs64.exe", "${env:ProgramFiles(x86)}\obs-studio\bin\64bit\obs64.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
    if ($obsExe -and (Test-Path "$S\Setup-OBS.ps1")) {
        try { & "$S\Setup-OBS.ps1" | Out-Host } catch { $failed.Add("OBS Streamer setup: $_") }
    }
    # Ensure ShareX, Everything, Flow plugins, and sign-in autostart links are wired even after an offline/partial firstlogon
    if (Test-Path "$S\Setup-Extras.ps1") {
        try { & "$S\Setup-Extras.ps1" | Out-Null } catch { }
    }
    if (Test-Path "$S\Set-Autostart.ps1") {
        try { & "$S\Set-Autostart.ps1" | Out-Null } catch { }
    }
}

# Proton VPN: winget already checks the installer's SHA-256 against the manifest; also make sure
# what got installed is really signed by Proton AG, and remove it if not.
$pvpn = Get-ChildItem "$env:ProgramFiles\Proton" -Recurse -Filter 'ProtonVPN*.exe' -File -ErrorAction SilentlyContinue | Select-Object -First 1
if ($pvpn) {
    $sig = Get-AuthenticodeSignature $pvpn.FullName
    if ($sig.Status -eq 'Valid' -and $sig.SignerCertificate.Subject -match 'Proton') {
        Write-Host "  Proton VPN signature OK ($($sig.SignerCertificate.Subject))"
    } else {
        $failed.Add("Proton VPN removed: its signature was not a valid Proton AG one ($($sig.Status))")
        if ($winget) { & $winget uninstall --id Proton.ProtonVPN --exact --silent --accept-source-agreements | Out-Null }
    }
}


if ($intelJob) {
    try {
        $dl = Receive-Job $intelJob -Wait -AutoRemoveJob -ErrorAction Stop | Select-Object -Last 1
        if (-not $dl) { throw 'download did not finish' }
        # Intel's site sometimes refuses the download (403). Not a problem when Windows Update has put Intel's driver in
        $wuDriver = $dl.NoDownload -and (Get-CimInstance Win32_VideoController | Where-Object { $_.Name -match 'Intel' -and $_.Name -notmatch 'Basic' -and $_.DriverVersion })
        if ($wuDriver) { Write-Host "Intel graphics driver: $($dl.Result); using the one from Windows Update" }
        elseif ($dl.Result -ne 'ok') { $failed.Add("Intel graphics driver: $($dl.Result)") }
        else { & "$S\Set-Displays.ps1" }   # a new driver can reset refresh rates: set them again
    } catch { $failed.Add("Intel graphics driver: $_ (get it from intel.com > Intel Arc & Iris Xe Graphics)") }
}
if ($msiJob) {
    try { foreach ($m in @(Receive-Job $msiJob -Wait -AutoRemoveJob)) { if ($m) { $failed.Add([string]$m) } } }
    catch { $failed.Add("MSI Center / AMD chipset: $_") }
}

# Screens once more: Windows Update has usually put the real graphics driver in by now, which brings the high
# refresh rates (the sign-in task keeps checking until it has)
$wu = Get-ScheduledTask -TaskName 'CustomWindowsUpdate' -ErrorAction SilentlyContinue
$until = (Get-Date).AddMinutes(45)
while ($wu -and $wu.State -eq 'Running' -and (Get-Date) -lt $until) { Start-Sleep -Seconds 15; $wu = Get-ScheduledTask -TaskName 'CustomWindowsUpdate' -ErrorAction SilentlyContinue }
try { & "$S\Set-Displays.ps1" -AtLogon | Out-Null } catch { }

# OBS was set up before the graphics driver was in, so it may be on CPU encoding: move it to the graphics card
try { if (Test-Path "$S\Setup-OBS.ps1") { & "$S\Setup-OBS.ps1" -Upgrade | Out-Host } } catch { }

# Windows Update can't take the network down any more: whatever didn't install gets one last go
if ($appsLeft.Count) {
    for ($i = 0; $i -lt 60 -and -not (Test-Online); $i++) { Start-Sleep -Seconds 5 }
    Write-Host "Trying $($appsLeft.Count) app(s) once more: $(($appsLeft | ForEach-Object Name) -join ', ')"
    $before = $appsLeft.Count
    $appsLeft = @(Install-Apps $appsLeft)
    foreach ($a in $appsLeft) { $failed.Add("$($a.Name) [winget id $($a.Id)]: $($a.Why)") }
    if ($appsLeft.Count -lt $before) { . $configureApps }
}

# Wallpapers for every theme, so switching themes changes the wallpaper straight away
# Setup without internet starts a theme on a plain picture; it gets one of its own now, unless you chose something since
function Get-PlainTheme {
    $st = Join-Path $env:USERPROFILE '.config\desktop-theme'
    $name = "$(Get-Content (Join-Path $st 'current-theme') -ErrorAction SilentlyContinue | Select-Object -First 1)".Trim()
    $pic = try { [IO.Path]::GetFileName("$(([IO.File]::ReadAllText((Join-Path $st 'palette.json')) | ConvertFrom-Json).wallpaper)") } catch { '' }
    if ($name -and $pic -eq "theme-$name.png") { $name }
}
$walls = Join-Path ([Environment]::GetFolderPath('MyPictures')) 'Wallpapers'
$plain = Get-PlainTheme
if ($plain -and (Test-Path (Join-Path $walls "$plain-*.*") -Exclude '*.part')) { $plain = $null }   # it had others, so the plain one was picked
try { & "$S\Get-Wallpapers.ps1" -All | Out-Null } catch { }
if ($plain -and $plain -eq (Get-PlainTheme) -and (Test-Path (Join-Path $walls "$plain-*.*") -Exclude '*.part')) {
    try { & "$S\Set-Theme.ps1" $plain -NoSpotify | Out-Host } catch { }
}

# PSWindowsUpdate module for topgrade ("update" command), deferred from firstlogon for faster desktop arrival
if ($online -and -not (Get-Module -ListAvailable -Name PSWindowsUpdate -ErrorAction SilentlyContinue)) {
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force -Scope AllUsers | Out-Null
        Set-PSRepository -Name PSGallery -InstallationPolicy Trusted
        Install-Module PSWindowsUpdate -Force -Scope AllUsers -AllowClobber
    } catch { $failed.Add("PSWindowsUpdate module: $_ (run: Install-Module PSWindowsUpdate)") }
}

# Discord/Spotify: wait for them if they were still going
if ($later.User) {
    $deadline = (Get-Date).AddMinutes(30)
    while ((Get-ScheduledTask -TaskName 'CustomUserSetup' -ErrorAction SilentlyContinue).State -eq 'Running' -and (Get-Date) -lt $deadline) { Start-Sleep -Seconds 5 }
    Unregister-ScheduledTask -TaskName 'CustomUserSetup' -Confirm:$false -ErrorAction SilentlyContinue
    $up = Join-Path $env:LOCALAPPDATA 'userphase-problems.txt'
    if (Test-Path $up) { Get-Content $up | ForEach-Object { $failed.Add($_) } }
}
try { & "$S\Tune.ps1" | Out-Null } catch { }   # keeps the newly installed apps out of startup

# Restore point, so later tweaks can be rolled back
# (Windows' restore point service can hang for a long time: it gets 5 minutes, then setup moves on)
$rp = Start-Job -ScriptBlock {
    Enable-ComputerRestore -Drive 'C:\'
    New-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore' -Name SystemRestorePointCreationFrequency -Value 0 -PropertyType DWord -Force | Out-Null
    Checkpoint-Computer -Description 'Win11 Magic Install finished' -RestorePointType MODIFY_SETTINGS -ErrorAction Stop
}
if (-not (Wait-Job $rp -Timeout 300)) { Stop-Job $rp; $failed.Add('Restore point: Windows took too long, skipped (make one later: Start > "Create a restore point")') }
elseif ($rp.State -eq 'Failed') { $failed.Add("Restore point: $($rp.ChildJobs[0].JobStateInfo.Reason.Message)") }
Remove-Job $rp -Force -ErrorAction SilentlyContinue

if ($bloatJob) {
    Wait-Job $bloatJob -Timeout 600 | Out-Null
    Remove-Job $bloatJob -Force -ErrorAction SilentlyContinue
}

# Apps that still aren't in get another go at the next two sign-ins, instead of being dropped after this one
$again = @(if (-not $winget) { $later.Apps } else { $appsLeft | ForEach-Object { [pscustomobject]@{ Id = $_.Id; Name = $_.Name } } }) | Where-Object { $_ }
$goes = 1 + [int]$later.Goes
if ($online -and $again -and $goes -lt 3) {
    if (-not $winget) { $failed.Add('The app installer (winget) is missing, so your apps are not in yet. They are tried again at the next sign-in.') }
    $next = @{ Apps = @($again); Intel = $false; Msi = $false; User = [bool]($later.User -and -not (Test-Path (Join-Path $env:LOCALAPPDATA 'userphase.done'))); Updates = $false; Desktop = [bool]$later.Desktop; Goes = $goes }
    [IO.File]::WriteAllText("$S\later.json", (ConvertTo-Json -InputObject $next -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
    Write-Host "$(@($again).Count) app(s) are tried again at the next sign-in"
} elseif ($online) {
    # Done for good: never runs again
    Unregister-ScheduledTask -TaskName 'CustomFinishLater' -Confirm:$false -ErrorAction SilentlyContinue
    Remove-Item "$S\later.json" -Force -ErrorAction SilentlyContinue
}
$prob = Join-Path ([Environment]::GetFolderPath('Desktop')) 'SETUP-PROBLEMS.txt'
# What setup noted about missing internet is out of date once the apps are in
if ($online -and $winget -and (Test-Path $prob)) {
    $old = @(Get-Content $prob | Where-Object { $_ -notlike 'No internet during setup*' -and $_ -notlike 'The app installer (winget) was not ready*' })
    if ($old) { Set-Content $prob $old } else { Remove-Item $prob -Force -ErrorAction SilentlyContinue }
}
if ($failed.Count -gt 0) { Add-Content $prob $failed; $failed | ForEach-Object { Write-Host "problem: $_" } }
# One quiet note when it's all in
try {
    $msg = if ($failed.Count) { "Everything else is installed. $($failed.Count) thing(s) need a look: SETUP-PROBLEMS.txt on the desktop." } else { 'All your apps are installed.' }
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    $n = New-Object System.Windows.Forms.NotifyIcon; $n.Icon = [System.Drawing.SystemIcons]::Information; $n.Visible = $true
    $n.ShowBalloonTip(8000, 'Setup finished in the background', $msg, 'Info'); Start-Sleep -Seconds 8; $n.Dispose()
} catch { }
Stop-Transcript | Out-Null
