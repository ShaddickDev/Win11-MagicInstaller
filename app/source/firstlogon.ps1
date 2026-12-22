# firstlogon.ps1 - runs once, elevated, the first time you sign in.
# Removes Edge, installs your apps, sets up the Hyprland-style desktop.
# Log: C:\Windows\Setup\Scripts\firstlogon.log

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
try { $Host.UI.RawUI.WindowTitle = 'Setting up your PC' } catch { }
# Runs hidden (conhost --headless). Progress: notifications + C:\Windows\Setup\Scripts\firstlogon.log
Start-Transcript -Path 'C:\Windows\Setup\Scripts\firstlogon.log' -Append | Out-Null

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    Start-Process conhost.exe -Verb RunAs -ArgumentList "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    exit
}

$files = 'C:\Windows\Setup\Files'
# Your choices from the app's "Your PC" page (written onto the stick with the answer file)
$Prof = $null; try { $Prof = Get-Content 'C:\Windows\Setup\Scripts\profile.json' -Raw -ErrorAction Stop | ConvertFrom-Json } catch { }
function Prof([string]$k, $def) { if ($Prof -and $null -ne $Prof.$k -and "$($Prof.$k)" -ne '') { $Prof.$k } else { $def } }
# Apps you added in the app's Your apps page; Spotify (themed, installed as you) and Yubico Authenticator
# (with the YubiKey helper) get their special handling when they're on that list.
$UserList = @(); try { $UserList = @(Get-Content 'C:\Windows\Setup\Apps\winget.txt' -ErrorAction Stop | ForEach-Object { ($_ -replace '#.*$', '').Trim() } | Where-Object { $_ }) } catch { }
function Extra([string]$n) {
    # the same IDs the Windows app maps to these extras (Linux-made sticks may only have them in winget.txt)
    $via = @{ obs = @('OBSProject.OBSStudio'); spotify = @('Spotify.Spotify'); yubikey = @('Yubico.Authenticator'); steam = @('Valve.Steam'); hytale = @('HypixelStudios.Hytale')
        protonvpn = @('Proton.ProtonVPN'); minecraft = @('PrismLauncher.PrismLauncher', 'EclipseAdoptium.Temurin.25.JRE', 'EclipseAdoptium.Temurin.21.JRE') }[$n]
    foreach ($v in @($via)) { if ($v -and ($UserList -contains $v)) { return $true } }
    if (-not $Prof -or $null -eq $Prof.extras) { return ($n -ne 'obs') }      # installs from before the app had a Your PC page
    return @($Prof.extras) -contains $n
}
$doneMarker = 'C:\Windows\Setup\Scripts\firstlogon.done'
if (Test-Path $doneMarker) {
    # Already finished (repair-setup.cmd deletes this marker to run it again)
    Remove-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce' -Name 'CustomSetup' -ErrorAction SilentlyContinue
    Stop-Transcript | Out-Null; exit
}
# One run at a time (sign-in, Run setup again and repair-setup.cmd can overlap). The Win11 Magic Install app
# also checks this to know setup is running.
$runMutex = New-Object System.Threading.Mutex($false, 'Local\CustomFirstLogonRunning')
try { $haveMutex = $runMutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $haveMutex = $true }
if (-not $haveMutex) { Write-Host 'Setup is already running.'; Stop-Transcript | Out-Null; exit }
# The watchdog: if anything ever hangs, it steps in so setup still reaches the end (Setup-Watchdog.ps1)
try { Start-Process conhost.exe -ArgumentList "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\Windows\Setup\Scripts\Setup-Watchdog.ps1 -SetupPid $PID" } catch { }
# How often setup has started without reaching the end. A driver that crashes the PC, or a power cut, starts it again at
# the next sign-in; from the third start on, the part that can crash a PC (the drivers from the stick) is left out.
$runsFile = 'C:\Windows\Setup\Scripts\setup-runs.txt'
$runs = 1; try { $runs = [int](Get-Content $runsFile -ErrorAction Stop | Select-Object -First 1) + 1 } catch { }
Set-Content $runsFile $runs
# Problems from an earlier run are listed again only if they happen again
Remove-Item (Join-Path ([Environment]::GetFolderPath('Desktop')) 'SETUP-PROBLEMS.txt') -ErrorAction SilentlyContinue
# You've said yes once (or setup is running it): every other admin prompt during setup is answered
# automatically. The normal prompts come back at the end.
$sys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
Set-ItemProperty $sys -Name ConsentPromptBehaviorAdmin -Value 0 -Type DWord
Set-ItemProperty $sys -Name PromptOnSecureDesktop -Value 0 -Type DWord
# Self-healing: if this window is closed, crashes, or the PC restarts before the end,
# the whole setup runs again at the next sign-in (everything in it is safe to repeat).
$runOnce = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce'
if (-not (Test-Path $runOnce)) { New-Item $runOnce -Force | Out-Null }     # a brand new account doesn't have it yet
New-ItemProperty -Path $runOnce -Name 'CustomSetup' -Force `
    -Value "conhost.exe --headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`"" | Out-Null
$failed = [System.Collections.Generic.List[string]]::new()
# Progress screen: every Step is written to progress.json, which SetupUI.cs draws. The plan holds each step on the
# screen and about how many seconds it takes, so the bar moves at an even pace instead of a fixed jump per step.
# Work that takes a moment or carries on unseen is a Note: it's in the log but doesn't flick past on the screen.
$plan = [ordered]@{ ready = 5; drivers = 15; screens = 6; online = 5; clean = 3; winget = 12; apps = 80; configure = 15; own = 20
    desktop = 35; tweaks = 20; theme = 12; account = 20; finish = 10; password = 5; open = 8 }
$useDrivers = (Test-Path 'C:\Windows\Setup\Drivers') -and $runs -lt 3
if (-not $useDrivers) { $plan.Remove('drivers') }
if (-not (Test-Path 'C:\Windows\Setup\Apps')) { $plan.Remove('own') }
$progFile = 'C:\Windows\Setup\Scripts\progress.json'
$setupStart = Get-Date -Format s
$stepsDone = [System.Collections.Generic.List[string]]::new()
$script:detail = ''; $script:sub = 0.0; $script:from = 0.0; $script:to = 0.0; $script:secs = 5
function Save-Progress([string]$state = 'running') {
    try {
        $json = [pscustomobject]@{ started = $setupStart; steps = @($stepsDone); detail = $script:detail; sub = [Math]::Round($script:sub, 3); from = [Math]::Round($script:from, 4); to = [Math]::Round($script:to, 4); secs = $script:secs; total = $plan.Count; problems = $failed.Count; state = $state } | ConvertTo-Json -Depth 3
        $tmp = "$progFile.tmp"; Set-Content $tmp $json -Encoding UTF8; Move-Item $tmp $progFile -Force
    } catch { }
}
function Note([string]$text) { Write-Host "`n==> [$(Get-Date -Format HH:mm:ss)] $text" -ForegroundColor Cyan }
# $id places the step in the plan; without one it stays within the step before it
function Step([string]$text, [string]$id = '') {
    Note $text
    if ($id -and $plan.Contains($id)) {
        $all = 0.0; $before = 0.0; $found = $false
        foreach ($k in $plan.Keys) { if ($k -eq $id) { $found = $true }; if (-not $found) { $before += $plan[$k] }; $all += $plan[$k] }
        $script:from = $before / $all; $script:to = ($before + $plan[$id]) / $all; $script:secs = $plan[$id]
    }
    $stepsDone.Add($text); $script:detail = ''; $script:sub = 0.0; Save-Progress
}
function Detail([string]$text) { $script:detail = $text; Save-Progress }
Save-Progress
# The setup window: a small Nord app (no console), built here from SetupUI.cs with the C# compiler that comes with Windows.
# Setup itself stays hidden; the window draws progress.json, with one % bar.
$script:uiUp = $false
function Start-SetupWindow {
    $ui = 'C:\Windows\Setup\Scripts\Win11 Magic Install Setup.exe'
    try {
        & 'C:\Windows\Setup\Scripts\Build-Tools.ps1' | Out-Host     # also builds the Super+Alt+Space menu
        if (Test-Path $ui) { Start-Process -FilePath $ui -ErrorAction Stop; $script:uiUp = $true; return }
    } catch { Write-Host "Setup window: $_" }
    # Fallback: the text progress screen
    Start-Process conhost.exe -ArgumentList 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\Windows\Setup\Scripts\Win11Custom.ps1 -Setup' -ErrorAction SilentlyContinue
}
Start-SetupWindow      # usually already up: the answer file opens it first, and a second one closes itself
function Notify([string]$title, [string]$text) {
    # Small Windows notification, shown by a hidden helper so setup never waits for it
    try {
        $t = $title -replace "'", "''"; $x = $text -replace "'", "''"
        $code = "Add-Type -AssemblyName System.Windows.Forms, System.Drawing; `$n = New-Object System.Windows.Forms.NotifyIcon; `$n.Icon = [System.Drawing.SystemIcons]::Information; `$n.Visible = `$true; `$n.ShowBalloonTip(8000, '$t', '$x', 'Info'); Start-Sleep -Seconds 6; `$n.Dispose()"
        Start-Process powershell.exe -WindowStyle Hidden -ArgumentList '-NoProfile', '-EncodedCommand', ([Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($code)))
    } catch { }
}
# The work that carries on after the restart (Finish-Later.ps1, at sign-in, hidden). Saved early with every app
# as a safety net, in case setup is ever cut short; saved again at the end with just what's left.
function Save-Later([switch]$Everything) {
    try {
        $list = [ordered]@{}
        if ($Everything) { foreach ($k in $apps.Keys) { $list[$k] = $apps[$k] } }
        foreach ($k in $later.Apps.Keys) { $list[$k] = $later.Apps[$k] }
        $out = @{ Apps = @($list.Keys | ForEach-Object { @{ Id = $_; Name = $list[$_] } }); Intel = $later.Intel; Msi = $later.Msi; User = $true; Updates = $true; Desktop = $true }
        if (-not $Everything) { $out.User = $later.User; $out.Desktop = [bool]$later.Desktop }
        [IO.File]::WriteAllText('C:\Windows\Setup\Scripts\later.json', (ConvertTo-Json -InputObject $out -Depth 5), (New-Object System.Text.UTF8Encoding($false)))
        $flAct = New-ScheduledTaskAction -Execute 'conhost.exe' -Argument '--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\Windows\Setup\Scripts\Finish-Later.ps1'
        $flTrig = New-ScheduledTaskTrigger -AtLogOn -User "$env:USERDOMAIN\$env:USERNAME"
        $flPr = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Highest
        $flSet = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Hours 24) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
        Register-ScheduledTask -TaskName 'CustomFinishLater' -Action $flAct -Trigger $flTrig -Principal $flPr -Settings $flSet -Force | Out-Null
    } catch { $failed.Add("Background finishing after the restart: $_ (run C:\Windows\Setup\Scripts\Finish-Later.ps1 as administrator)") }
}
# Every program setup starts gets a time limit, so one stuck installer can never stop setup reaching the end
function Wait-Bounded($p, [int]$minutes, [string]$what) {
    if (-not $p) { return -998 }
    if (-not $p.WaitForExit($minutes * 60000)) {
        try { & taskkill.exe /PID $p.Id /T /F | Out-Null } catch { }
        $failed.Add("$what took over $minutes minutes, so setup stopped it and carried on")
        return -999
    }
    $p.ExitCode
}
function Refresh-Path {
    $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
}

# (no balloon: the full-screen setup cover already says what's happening)

# ---------------------------------------------------------------------------
# Password for your local account: the one box setup shows (the install leaves it blank)
# ---------------------------------------------------------------------------
Step 'Getting ready' 'ready'
# The box runs on its own, so everything below installs while it's open; setup only waits for it at the very end.
$pwProc = $null
# The setup screen asks for it on its own card; this separate box is only the fallback without that screen.
if (-not $script:uiUp -and -not (Test-Path 'C:\Windows\Setup\Scripts\password.set')) {
    $pwScript = 'C:\Windows\Setup\Scripts\password-box.ps1'
    Set-Content -Path $pwScript -Encoding UTF8 -Value @'
$ErrorActionPreference = 'Continue'
try {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    [System.Windows.Forms.Application]::EnableVisualStyles()
    $f = New-Object System.Windows.Forms.Form
    $f.Text = 'Set a password'; $f.StartPosition = 'CenterScreen'; $f.TopMost = $true
    $f.FormBorderStyle = 'FixedDialog'; $f.MaximizeBox = $false; $f.MinimizeBox = $false
    $f.ClientSize = New-Object System.Drawing.Size(340, 190); $f.Font = New-Object System.Drawing.Font('Segoe UI', 10)
    $f.BackColor = [System.Drawing.Color]::FromArgb(46, 52, 64); $f.ForeColor = [System.Drawing.Color]::FromArgb(216, 222, 233)
    $lbl = New-Object System.Windows.Forms.Label
    $lbl.Text = "Password for $env:USERNAME (leave blank to skip).`nEverything else installs in the background."
    $lbl.SetBounds(16, 12, 310, 44)
    $p1 = New-Object System.Windows.Forms.TextBox; $p1.UseSystemPasswordChar = $true; $p1.SetBounds(16, 62, 308, 26)
    $p2 = New-Object System.Windows.Forms.TextBox; $p2.UseSystemPasswordChar = $true; $p2.SetBounds(16, 96, 308, 26)
    $err = New-Object System.Windows.Forms.Label; $err.ForeColor = [System.Drawing.Color]::FromArgb(191, 97, 106); $err.SetBounds(16, 126, 308, 20)
    $ok = New-Object System.Windows.Forms.Button; $ok.Text = 'Set password'; $ok.SetBounds(124, 150, 110, 30); $ok.FlatStyle = 'Flat'
    $skip = New-Object System.Windows.Forms.Button; $skip.Text = 'Skip'; $skip.SetBounds(240, 150, 84, 30); $skip.FlatStyle = 'Flat'
    $skip.DialogResult = 'Cancel'; $f.CancelButton = $skip; $f.AcceptButton = $ok
    $ok.Add_Click({
        if ($p1.Text -cne $p2.Text) { $err.Text = "The two passwords don't match."; return }
        $f.DialogResult = 'OK'; $f.Close()
    })
    $f.Controls.AddRange(@($lbl, $p1, $p2, $err, $ok, $skip))
    $f.Add_Shown({ $f.Activate(); $p1.Focus() })
    if ($f.ShowDialog() -eq 'OK' -and $p1.Text.Length -gt 0) {
        Set-LocalUser -Name $env:USERNAME -Password (ConvertTo-SecureString $p1.Text -AsPlainText -Force)
        Set-Content 'C:\Windows\Setup\Scripts\password.set' 'yes'
    } else { Set-Content 'C:\Windows\Setup\Scripts\password.set' 'skipped' }   # don't ask again on a resumed run
    $p1.Text = ''; $p2.Text = ''; $f.Dispose()
} catch { Add-Content 'C:\Windows\Setup\Scripts\password-box.err' "Password dialog: $_ (set one with Ctrl+Alt+Del > Change a password)" }
'@
    try { $pwProc = Start-Process conhost.exe -ArgumentList "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$pwScript`"" -PassThru }
    catch { $failed.Add("Password dialog: $_ (set one with Ctrl+Alt+Del > Change a password)") }
}

# Apps that greet you on first start are told up front that you've seen it, so nothing pops up
# while setup runs (Twinkle Tray's "Hello" window).
try {
    $ttDir = Join-Path $env:APPDATA 'twinkle-tray'; New-Item -ItemType Directory -Force -Path $ttDir | Out-Null
    $ttSet = Join-Path $ttDir 'settings.json'
    $tj = if (Test-Path $ttSet) { Get-Content $ttSet -Raw | ConvertFrom-Json } else { [pscustomobject]@{} }
    $tj | Add-Member -NotePropertyName userClosedIntro -NotePropertyValue $true -Force
    [IO.File]::WriteAllText($ttSet, ($tj | ConvertTo-Json -Depth 10), (New-Object System.Text.UTF8Encoding($false)))
} catch { }

# Drivers from the USB stick (Realtek Wi-Fi/Bluetooth etc.). Setup normally installs
# them already; this makes sure, before we need Wi-Fi.
if ($useDrivers) {
    Step 'Installing Wi-Fi, Bluetooth and other drivers from the USB stick' 'drivers'
    [void](Wait-Bounded (Start-Process pnputil.exe -PassThru -NoNewWindow -ArgumentList '/add-driver C:\Windows\Setup\Drivers\*.inf /subdirs /install') 10 'The drivers from the USB stick')
} elseif ($runs -ge 3) { $failed.Add("The drivers from the USB stick were left out, because setup had already stopped $($runs - 1) times") }

# Your region: language list, keyboard and formats for this account
Set-WinHomeLocation -GeoId ([int](Prof 'geo' 242))
Set-Culture (Prof 'locale' 'en-GB')
$langs = New-WinUserLanguageList (Prof 'locale' 'en-GB')
Set-WinUserLanguageList $langs -Force
Copy-UserInternationalSettingsToSystem -WelcomeScreen $true -NewUser $true -ErrorAction SilentlyContinue

# Monitors: arranged like the PC the stick was built on, native resolution and highest refresh rate. Right now
# Windows often still runs its basic display driver (60 Hz only), so this runs again at each sign-in until the
# real graphics driver (from Windows Update) is in and every screen is at its highest refresh rate.
Step 'Setting up the monitors' 'screens'
& 'C:\Windows\Setup\Scripts\Set-Displays.ps1'
try {
    $dAct = New-ScheduledTaskAction -Execute 'conhost.exe' -Argument '--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\Windows\Setup\Scripts\Set-Displays.ps1 -AtLogon'
    $dTrig = New-ScheduledTaskTrigger -AtLogOn -User "$env:USERDOMAIN\$env:USERNAME"; $dTrig.Delay = 'PT15S'
    $dPr = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Highest
    $dSet = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 5) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    Register-ScheduledTask -TaskName 'CustomDisplays' -Action $dAct -Trigger $dTrig -Principal $dPr -Settings $dSet -Force | Out-Null
} catch { $failed.Add("Screens after the graphics driver: $_ (use Start > Desktop > Fix displays)") }

# ---------------------------------------------------------------------------
# Wait for the internet
# ---------------------------------------------------------------------------
Step 'Checking the internet connection' 'online'
# Wi-Fi saved by the USB builder: imported (again, now the Wi-Fi driver is surely in), connected, then the
# file with the password is deleted.
if (Test-Path 'C:\Windows\Setup\Wifi') {
    foreach ($x in Get-ChildItem 'C:\Windows\Setup\Wifi' -Filter *.xml) {
        netsh.exe wlan add profile filename="$($x.FullName)" user=all | Out-Null
        try { $n = ([xml](Get-Content $x.FullName -Raw)).WLANProfile.name; if ($n) { netsh.exe wlan connect name="$n" | Out-Null } } catch { }
    }
    Remove-Item 'C:\Windows\Setup\Wifi' -Recurse -Force -ErrorAction SilentlyContinue
    for ($i = 0; $i -lt 20; $i++) { if (Get-NetConnectionProfile -ErrorAction SilentlyContinue | Where-Object { $_.IPv4Connectivity -eq 'Internet' }) { break }; Start-Sleep -Milliseconds 500 }
}
function Test-Online {
    # Instant: Windows' own connectivity status for any connected network
    try {
        if (Get-NetConnectionProfile -ErrorAction Stop | Where-Object { $_.IPv4Connectivity -eq 'Internet' -or $_.IPv6Connectivity -eq 'Internet' }) { return $true }
    } catch { }
    # Fallback: a quick request (msftconnecttest only answers over plain http)
    foreach ($u in 'http://www.msftconnecttest.com/connecttest.txt', 'https://www.microsoft.com') {
        try { Invoke-WebRequest -Uri $u -Method Head -UseBasicParsing -TimeoutSec 3 | Out-Null; return $true } catch { }
    }
    return $false
}
function Repair-Clock {
    try {
        $r = Invoke-WebRequest -Uri 'http://www.msftconnecttest.com/connecttest.txt' -UseBasicParsing -TimeoutSec 5
        $real = [datetime]::Parse([string]$r.Headers['Date'], [Globalization.CultureInfo]::InvariantCulture)      # as local time
        $off = [Math]::Abs(((Get-Date) - $real).TotalHours)
        if ($off -gt 1 -and $real.Year -ge 2026) { Set-Date $real | Out-Null; Write-Host "  The clock was $([int]$off) hours off, so it was set to $real." }
    } catch { Write-Host "  Clock not checked: $_" }
}
$online = Test-Online
if ($online) { Write-Host '  Online.' }
else {
    # Checks every second and carries on the instant you're connected. Without a connection for 15 minutes (no driver for
    # the Wi-Fi, nobody at the PC), or with "Set up without internet" on the setup screen, the desktop is set up anyway
    # and Finish-Later.ps1 installs the apps as soon as there is internet.
    $noNet = 'C:\Windows\Setup\Scripts\offline.go'; Remove-Item $noNet -Force -ErrorAction SilentlyContinue
    Write-Host '  Not online yet. Waiting for Wi-Fi or ethernet (checking every second, for 15 minutes).' -ForegroundColor Yellow
    Notify 'Connect to the internet' 'Choose your Wi-Fi on the setup screen, or plug in ethernet. Setup carries on the moment you are online.'
    $waitStart = Get-Date; $lastNudge = Get-Date
    while (-not $online -and -not (Test-Path $noNet) -and ((Get-Date) - $waitStart).TotalMinutes -lt 15) {
        # state "offline": the setup window shows its Wi-Fi list (SetupUI.cs) until Windows says it's online
        $script:detail = "Waiting for Wi-Fi or ethernet ($([int]((Get-Date) - $waitStart).TotalSeconds) s). Join a network to carry on."; Save-Progress 'offline'
        Start-Sleep -Seconds 1
        $online = Test-Online
        if (-not $online -and ((Get-Date) - $lastNudge).TotalMinutes -ge 5) {
            Notify 'Still waiting for the internet' 'Setup is paused until you are online. Choose your Wi-Fi on the setup screen, or plug in ethernet.'
            $lastNudge = Get-Date
        }
    }
    if ($online) { Write-Host "  Online after $([int]((Get-Date) - $waitStart).TotalSeconds) s." }
    else {
        Write-Host '  Setting up without internet. The apps install once there is.' -ForegroundColor Yellow
        $failed.Add('No internet during setup: join a network and your apps install by themselves in the background')
    }
    Detail ''; Save-Progress
}

# A PC whose clock is years off (an empty battery on the mainboard) can't make a single secure connection, so nothing
# would download. Microsoft's connection test answers over plain http, with the time.
if ($online) { Repair-Clock }

# Windows Update starts once the apps are in (below): running both at once made app installers wait on each
# other (only one installer can run at a time) and could swap the graphics driver mid-setup.
# (The Intel graphics driver, MSI Center and the AMD chipset driver install after the restart: Finish-Later.ps1)
$intelGpu = [bool](Get-CimInstance Win32_VideoController | Where-Object Name -match 'Intel')
$wallDir = Join-Path ([Environment]::GetFolderPath('MyPictures')) 'Wallpapers'
New-Item -ItemType Directory -Force -Path $wallDir | Out-Null
$wallJob = $null
if ($online -and -not (Get-ChildItem $wallDir -Filter 'nord-*' -ErrorAction SilentlyContinue)) {
    $wallJob = Start-Job -ArgumentList $wallDir -ScriptBlock {
        param($wallDir)
        $ProgressPreference = 'SilentlyContinue'
        [Net.ServicePointManager]::DefaultConnectionLimit = 32
        $repo = 'https://raw.githubusercontent.com/linuxdotexe/nordic-wallpapers/master/wallpapers'
        $names = @()
        try {
            $list = Invoke-RestMethod -UseBasicParsing -Headers @{ 'User-Agent' = 'win11-setup' } -TimeoutSec 15 `
                -Uri 'https://api.github.com/repos/linuxdotexe/nordic-wallpapers/contents/wallpapers'
            # up to 16 images, skipping very large files so this stays quick
            $names = $list | Where-Object { $_.type -eq 'file' -and $_.name -match '\.(png|jpe?g)$' -and $_.size -lt 12MB } |
                Sort-Object { Get-Random } | Select-Object -First 16 | ForEach-Object { $_.name }
        } catch { }
        if (-not $names) { $names = 'ign_unsplash4.png', 'ign_mountains.png', 'ign_nordhills.png', 'nord_mountains.png', 'ign_unsplash1.png' }
        # all at once (atomic .part rename so 3s timeout never leaves truncated 0-byte wallpapers)
        $jobs = foreach ($n in $names) {
            $wc = New-Object System.Net.WebClient
            $dest = Join-Path $wallDir "nord-$n"
            $part = "$dest.part"
            [pscustomobject]@{ Client = $wc; Dest = $dest; Part = $part; Task = $wc.DownloadFileTaskAsync("$repo/$n", $part) }
        }
        $got = 0
        foreach ($j in $jobs) {
            try {
                $j.Task.Wait(120000) | Out-Null
                if ($j.Task.Status -eq 'RanToCompletion' -and (Test-Path $j.Part) -and (Get-Item $j.Part).Length -gt 10KB) {
                    Move-Item -LiteralPath $j.Part -Destination $j.Dest -Force
                    $got++
                } else { Remove-Item -LiteralPath $j.Part -Force -ErrorAction SilentlyContinue }
            } catch { Remove-Item -LiteralPath $j.Part -Force -ErrorAction SilentlyContinue }
        }
        $got
    }
}

# ---------------------------------------------------------------------------
# Remove Microsoft Edge (keeps WebView2 and installs its newest version)
# ---------------------------------------------------------------------------
# Edge comes off alongside everything else (hidden); setup checks on it at the end
Step 'Removing Edge and preinstalled apps' 'clean'
$edgeProc = Start-Process conhost.exe -PassThru -ArgumentList '--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\Windows\Setup\Scripts\RemoveEdge.ps1" -UninstallEdge -RemoveEdgeData -InstallWebView -NonInteractive'

# Per-user leftovers & OneDrive uninstall run asynchronously so first sign-in never stalls
Note 'Removing leftover preinstalled apps (background)'
$leftoverJob = Start-Job -ScriptBlock {
    $ProgressPreference = 'SilentlyContinue'
    $leftovers = 'Clipchamp.Clipchamp', 'Microsoft.BingNews', 'Microsoft.BingSearch', 'Microsoft.BingWeather', 'Microsoft.Copilot',
    'Microsoft.GamingApp', 'Microsoft.GetHelp', 'Microsoft.Getstarted', 'Microsoft.MicrosoftOfficeHub', 'Microsoft.MicrosoftSolitaireCollection',
    'Microsoft.OutlookForWindows', 'Microsoft.People', 'Microsoft.PowerAutomateDesktop', 'Microsoft.Todos', 'Microsoft.WindowsFeedbackHub',
    'Microsoft.WindowsMaps', 'Microsoft.YourPhone', 'Microsoft.ZuneMusic', 'Microsoft.ZuneVideo', 'MSTeams', 'MicrosoftTeams',
    'Microsoft.Windows.DevHome', 'MicrosoftCorporationII.QuickAssist', 'MicrosoftCorporationII.MicrosoftFamily', 'Microsoft.StartExperiencesApp'
    Get-AppxPackage | Where-Object { $leftovers -contains $_.Name } | Remove-AppxPackage -ErrorAction SilentlyContinue
}
$od = "$env:SystemRoot\System32\OneDriveSetup.exe"
if (Test-Path $od) { Start-Process $od -ArgumentList '/uninstall' -WindowStyle Hidden -ErrorAction SilentlyContinue }

# ---------------------------------------------------------------------------
# winget
# ---------------------------------------------------------------------------
Step 'Getting the app installer ready' 'winget'
# Fast polling (1.5s) so winget starts the moment App Installer registers.
$winget = $null
for ($i = 0; $i -lt $(if ($online) { 60 } else { 4 }) -and -not $winget; $i++) {
    Refresh-Path
    $winget = (Get-Command winget.exe -ErrorAction SilentlyContinue).Source
    if (-not $winget -and (Test-Path "$env:LOCALAPPDATA\Microsoft\WindowsApps\winget.exe")) { $winget = "$env:LOCALAPPDATA\Microsoft\WindowsApps\winget.exe" }
    if ($winget) { break }
    if ($i -eq 0) {
        Add-AppxPackage -RegisterByFamilyName -MainPackage 'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe' -ErrorAction SilentlyContinue
    }
    if ($i -eq 12) {
        try {
            $bundle = Join-Path $env:TEMP 'winget.msixbundle'
            Invoke-WebRequest -Uri 'https://aka.ms/getwinget' -OutFile $bundle -UseBasicParsing -TimeoutSec 600
            Add-AppxPackage -Path $bundle -ErrorAction SilentlyContinue
        } catch { Write-Host "winget download failed: $_" -ForegroundColor Yellow }
    }
    Write-Host '  waiting for winget...'
    Start-Sleep -Milliseconds 1500
}
if (-not $online) { $userTask = $null }       # already on the list of problems; Finish-Later.ps1 does the apps
elseif (-not $winget) { $userTask = $null; $failed.Add('The app installer (winget) was not ready during setup. Your apps install in the background instead.') }
else {
    Write-Host "  using $winget"
    & $winget source update --disable-interactivity | Out-Null
    if ($LASTEXITCODE -ne 0) {   # only rebuild the sources if a normal refresh fails (a reset re-downloads everything)
        & $winget source reset --force --disable-interactivity 2>$null | Out-Null
        & $winget source update --disable-interactivity | Out-Null
    }
    # Your-account apps (Discord/Sunbird, Spotify + Spicetify) install as you, in parallel with everything below
    if ((Extra 'discord') -or (Extra 'spotify')) {
        $userTask = 'CustomUserSetup'
        try {
            $act = New-ScheduledTaskAction -Execute 'conhost.exe' -Argument '--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\Windows\Setup\Scripts\userphase.ps1'
            $pr = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Limited
            Register-ScheduledTask -TaskName $userTask -Action $act -Principal $pr -Force | Out-Null
            Start-ScheduledTask -TaskName $userTask
            Write-Host '  Discord (Sunbird), Spotify and Spicetify are installing alongside.'
        } catch { $userTask = $null; $failed.Add("Account apps (Discord/Spotify): $_ (run C:\Windows\Setup\Scripts\userphase.ps1 yourself)") }
    } else { $userTask = $null }
}

$apps = [ordered]@{
    # The tiling desktop first, so it's ready as early as possible
    'LGUG2Z.komorebi'                 = 'komorebi (tiling window manager)'
    'LGUG2Z.whkd'                     = 'whkd (hotkeys)'
    'AmN.yasb'                        = 'YASB (status bar)'
    'Flow-Launcher.Flow-Launcher'     = 'Flow Launcher (app launcher)'
    'DEVCOM.JetBrainsMonoNerdFont'    = 'JetBrainsMono Nerd Font'
    'OBSProject.OBSStudio'            = 'OBS Studio (Streamer Setup: GPU encoder, 60s Replay Buffer, 3 scenes)'
    'Valve.Steam'                     = 'Steam'
    'HypixelStudios.Hytale'           = 'Hytale launcher'
    'PrismLauncher.PrismLauncher'     = 'Prism Launcher'
    'EclipseAdoptium.Temurin.25.JRE'  = 'Java 25 (Minecraft 26.x)'
    'EclipseAdoptium.Temurin.21.JRE'  = 'Java 21 (Minecraft 1.20.5 - 1.21.x)'
    'Yubico.Authenticator'            = 'Yubico Authenticator'
    'Git.Git'                         = 'Git'
    'Intel.IntelDriverAndSupportAssistant' = 'Intel Driver & Support Assistant (keeps the Intel GPU driver current)'
    'Google.Chrome'                   = 'Google Chrome (default browser)'
    'Proton.ProtonVPN'                = 'Proton VPN (official Proton AG package, signature checked)'
    'FilesCommunity.Files'            = 'Files (modern file manager, replaces Explorer)'
    'sxyazi.yazi'                     = 'Yazi (terminal file manager)'
    'Giorgiotani.Peazip'              = 'PeaZip (archives; its 7z engine is also used by Yazi)'
    'jqlang.jq'                       = 'jq (Yazi JSON preview)'
    'sharkdp.fd'                      = 'fd (Yazi file search)'
    'BurntSushi.ripgrep.MSVC'         = 'ripgrep (Yazi content search)'
    'junegunn.fzf'                    = 'fzf (Yazi fuzzy jump)'
    'ajeetdsouza.zoxide'              = 'zoxide (Yazi smart cd)'
    'oschwartz10612.Poppler'          = 'Poppler (Yazi PDF preview)'
    'Gyan.FFmpeg'                     = 'FFmpeg (Yazi video thumbnails)'
    'xanderfrangos.twinkletray'       = 'Twinkle Tray (brightness for desktop monitors, over DDC/CI)'
    'Devolutions.UniGetUI'            = 'UniGetUI (updates every app automatically, like a Linux software centre)'
    'topgrade-rs.topgrade'            = 'topgrade (run "update" to upgrade everything at once, like pacman -Syu)'
    'Microsoft.PowerShell'            = 'PowerShell 7 (the terminal default)'
    'Starship.Starship'               = 'Starship (the minimal terminal prompt)'
    'voidtools.Everything'            = 'Everything (instant file search for the launcher)'
}
# Setup only waits for what the desktop needs. The rest (games, Java, VPN, extra tools, your own winget
# IDs) installs in the background after the restart, so first sign-in to desktop takes minutes, not half an hour.
# Optional extras you ticked on the app's "Your PC" page; the rest are skipped
$extraIds = [ordered]@{ obs = @('OBSProject.OBSStudio'); steam = @('Valve.Steam'); hytale = @('HypixelStudios.Hytale'); yubikey = @('Yubico.Authenticator'); protonvpn = @('Proton.ProtonVPN')
    minecraft = @('PrismLauncher.PrismLauncher', 'EclipseAdoptium.Temurin.25.JRE', 'EclipseAdoptium.Temurin.21.JRE') }
foreach ($k in $extraIds.Keys) { if (-not (Extra $k)) { foreach ($id in $extraIds[$k]) { $apps.Remove($id) } } }
if (-not $intelGpu) { $apps.Remove('Intel.IntelDriverAndSupportAssistant') }   # only for PCs with Intel graphics
# Ultra-fast boot: ONLY the core desktop shell waits at first sign-in (komorebi, whkd, JetBrainsMono Nerd Font,
# Chrome, plus YASB only if a YASB bar layout was chosen). Everything else streams silently in Finish-Later.ps1
# while you are already using the live tiled desktop!
$profBarFast = ([string](Prof 'barLayout' 'native-top')).Trim().ToLowerInvariant()
if (-not $profBarFast) { $profBarFast = 'native-top' }
$useRustWm = Test-Path 'C:\Windows\Setup\Scripts\Win11 Magic Install WM.exe'
if ($useRustWm) {
    # Anti-Cheat-Safe Rust WM is already staged: skip third-party komorebi/whkd hook daemons entirely!
    $apps.Remove('LGUG2Z.komorebi')
    $apps.Remove('LGUG2Z.whkd')
}
$later = @{ Apps = [ordered]@{}; Intel = $intelGpu; Msi = $true; User = $false; Updates = $false; PostApps = $true }
$deferIds = @(
    'OBSProject.OBSStudio', 'Valve.Steam', 'HypixelStudios.Hytale', 'PrismLauncher.PrismLauncher',
    'EclipseAdoptium.Temurin.25.JRE', 'EclipseAdoptium.Temurin.21.JRE',
    'Yubico.Authenticator', 'Intel.IntelDriverAndSupportAssistant', 'Proton.ProtonVPN',
    'Devolutions.UniGetUI', 'topgrade-rs.topgrade', 'oschwartz10612.Poppler', 'Gyan.FFmpeg',
    'Flow-Launcher.Flow-Launcher', 'FilesCommunity.Files', 'Microsoft.PowerShell',
    'Git.Git', 'Giorgiotani.Peazip', 'xanderfrangos.twinkletray',
    'sxyazi.yazi', 'jqlang.jq', 'sharkdp.fd', 'BurntSushi.ripgrep.MSVC',
    'junegunn.fzf', 'ajeetdsouza.zoxide', 'Starship.Starship', 'voidtools.Everything'
)
if ($profBarFast -like 'native-*') { $deferIds += 'AmN.yasb' }
foreach ($id in $deferIds) {
    if ($apps.Contains($id)) { $later.Apps[$id] = $apps[$id]; $apps.Remove($id) }
}
# 0 = installed; these mean "already installed / nothing newer" or "installed, restart needed"
$okCodes = @(0, -1978335189, -1978335135, -1978335215, 3010, 1641)
# Your own winget IDs from the Apps folder join the same queue
$userIds = @()
$wingetList = 'C:\Windows\Setup\Apps\winget.txt'
if (Test-Path $wingetList) {
    $userIds = @(Get-Content $wingetList | ForEach-Object { ($_ -replace '#.*$', '').Trim() } | Where-Object { $_ -and -not $apps.Contains($_) })
    $userIds = @($userIds | Where-Object { $_ -ne 'Spotify.Spotify' })     # Spotify won't install as admin: userphase does it, as you
    if (Extra 'discord') { $userIds = @($userIds | Where-Object { $_ -ne 'Discord.Discord' }) }   # Discord comes through Sunbird instead
    foreach ($id in $userIds) { $later.Apps[$id] = "Your app $id" }
}
# SignalRGB theme sync (from profile.json): queue SignalRGB and write the sync marker so Set-Theme.ps1 syncs it
if ([bool](Prof 'signalRgbSync' $false)) {
    if (-not $apps.Contains('WhirlwindFX.SignalRgb') -and -not $later.Apps.Contains('WhirlwindFX.SignalRgb')) {
        $later.Apps['WhirlwindFX.SignalRgb'] = 'SignalRGB (RGB lighting sync)'
    }
    try {
        $srgbDir = Join-Path $env:USERPROFILE '.config\desktop-theme'
        New-Item -ItemType Directory -Force -Path $srgbDir | Out-Null
        [IO.File]::WriteAllText((Join-Path $srgbDir 'signalrgb-sync'), 'on', (New-Object System.Text.UTF8Encoding($false)))
    } catch { }
}
# Offline dictation toggle via AltGr (Handy: free open-source offline Whisper/Parakeet)
if ([bool](Prof 'dictation' $false)) {
    if (-not $apps.Contains('cjpais.Handy') -and -not $later.Apps.Contains('cjpais.Handy')) {
        $later.Apps['cjpais.Handy'] = 'Handy (offline voice dictation)'
    }
    try {
        $dictDir = Join-Path $env:USERPROFILE '.config\desktop-theme'
        New-Item -ItemType Directory -Force -Path $dictDir | Out-Null
        [IO.File]::WriteAllText((Join-Path $dictDir 'dictation-enabled'), 'handy', (New-Object System.Text.UTF8Encoding($false)))
    } catch { }
}
# Peripheral companion apps picked from the hardware scan (profile.json peripheralApps)
if ($Prof -and $null -ne $Prof.peripheralApps) {
    foreach ($periphId in @($Prof.peripheralApps)) {
        $periphStr = ([string]$periphId).Trim()
        if ($periphStr -and -not $apps.Contains($periphStr) -and -not $later.Apps.Contains($periphStr)) {
            $later.Apps[$periphStr] = "Peripheral app $periphStr"
        }
    }
}
Save-Later -Everything
if (-not $online -or -not $winget) { $plan.Remove('apps') }
else {
    # Several apps download and install at once (8 at a time). Installers that can't run side by side
    # (two MSIs at once) just fail and go back in the queue; anything still failing gets one last
    # go on its own at the end, so this is never less reliable than one-at-a-time.
    $coreNames = @($apps.Values | ForEach-Object { ($_ -split ' \(')[0] }) -join ', '
    Step "Installing $coreNames" 'apps'
    $wlog = Join-Path $env:TEMP 'winget-logs'; New-Item -ItemType Directory -Force -Path $wlog | Out-Null
    $queue = [System.Collections.Generic.Queue[object]]::new()
    foreach ($id in $apps.Keys) { $queue.Enqueue([pscustomobject]@{ Id = $id; Try = 1 }) }
    $running = @{}
    $appsDone = 0
    $leftover = [System.Collections.Generic.List[string]]::new()
    while ($queue.Count -gt 0 -or $running.Count -gt 0) {
        while ($queue.Count -gt 0 -and $running.Count -lt 10) {
            $job = $queue.Dequeue()
            $wargs = "install --id $($job.Id) --exact --source winget --silent --accept-package-agreements --accept-source-agreements --disable-interactivity"
            $p = Start-Process $winget -ArgumentList $wargs -PassThru -NoNewWindow -RedirectStandardOutput (Join-Path $wlog "$($job.Id).$($job.Try).log")
            [void]$p.Handle   # keeps the exit code readable
            $job | Add-Member -NotePropertyName Started -NotePropertyValue (Get-Date) -Force
            $running[$p] = $job
            Write-Host "  start  $($apps[$job.Id])"
        }
        $now = @($running.Values | ForEach-Object { ($apps[$_.Id] -split ' \(')[0] }) -join ', '
        $script:sub = $appsDone / [Math]::Max(1, $apps.Count)
        Detail "$appsDone of $($apps.Count) done. Now: $now"
        Start-Sleep -Milliseconds 500
        foreach ($p in @($running.Keys)) {
            if (-not $p.HasExited) {
                if (((Get-Date) - $running[$p].Started).TotalMinutes -lt 10) { continue }
                # stuck (an installer waiting for a click nobody can see): stopped, and tried again after the restart
                try { & taskkill.exe /PID $p.Id /T /F | Out-Null } catch { }
                $job = $running[$p]; $running.Remove($p)
                $later.Apps[$job.Id] = $apps[$job.Id]; Write-Host "  stuck  $($apps[$job.Id]) (finishes after the restart)" -ForegroundColor Yellow
                continue
            }
            $job = $running[$p]; $running.Remove($p); $code = $p.ExitCode
            if ($okCodes -contains $code) { Write-Host "  done   $($apps[$job.Id])" -ForegroundColor Green; $appsDone++ }
            elseif ($code -in 1618, -1978334974 -and $job.Try -lt 12) {
                # another installer was running (only one can at a time): back in the queue, not counted as a failure
                $job | Add-Member -NotePropertyName Busy -NotePropertyValue ([int]$job.Busy + 1) -Force
                if ($job.Busy -gt 8) { $job.Try++ }
                $queue.Enqueue($job)
            }
            elseif ($job.Try -lt 3) { Write-Host "  again  $($apps[$job.Id]) (code $code)" -ForegroundColor Yellow; $job.Try++; $queue.Enqueue($job) }
            else { $leftover.Add($job.Id) }
        }
    }
    foreach ($id in $leftover) {
        Step "Installing $($apps[$id]) on its own"
        $p = Start-Process $winget -PassThru -NoNewWindow -ArgumentList "install --id $id --exact --source winget --silent --accept-package-agreements --accept-source-agreements --disable-interactivity"
        $code = Wait-Bounded $p 10 $apps[$id]
        if ($okCodes -notcontains $code) { $later.Apps[$id] = $apps[$id] }   # one more go after the restart
    }
}
Refresh-Path

# All Windows updates and drivers (the graphics driver too) now download and install in the background as SYSTEM,
# while the desktop is set up; what isn't finished by the restart carries on after it (Finish-Later.ps1).
if ($online) {
    try {
        $wuAct = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument '-NoProfile -ExecutionPolicy Bypass -File C:\Windows\Setup\Scripts\Update-Now.ps1'
        $wuPr = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
        $wuSet = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Hours 2) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
        Register-ScheduledTask -TaskName 'CustomWindowsUpdate' -Action $wuAct -Principal $wuPr -Settings $wuSet -Force | Out-Null
        Start-ScheduledTask -TaskName 'CustomWindowsUpdate'
        Write-Host '  Windows updates are downloading in the background.'
    } catch { $failed.Add("Background Windows Update: $_") }
}

# ---------------------------------------------------------------------------
# Every app preconfigured, so nothing needs setting up by hand or shows a first-run wizard
# ---------------------------------------------------------------------------
Step 'Setting up your apps' 'configure'
# Flow Launcher: Nord theme, no welcome wizard, no sounds, opens empty on the screen you're on
try {
    Get-Process Flow.Launcher -ErrorAction SilentlyContinue | Stop-Process -Force
    $flowDir = Join-Path $env:APPDATA 'FlowLauncher\Settings'
    New-Item -ItemType Directory -Force -Path $flowDir | Out-Null
    $flowFile = Join-Path $flowDir 'Settings.json'
    $fs = if (Test-Path $flowFile) { Get-Content $flowFile -Raw | ConvertFrom-Json } else { [pscustomobject]@{} }
    $want = [ordered]@{
        Hotkey = 'Alt + Space'                  # what tapping Super sends
        # Theme 'Minimal' is set later by Set-Theme.ps1, right after it writes Minimal.xaml. Setting it here
        # first made Flow (started by its installer) say the theme doesn't exist and fall back to the default.
        ColorScheme = 'Dark'; UseDropShadowEffect = $false; UseAnimation = $true
        UseSound = $false; FirstLaunch = $false; HideOnStartup = $true; HideWhenDeactivated = $true
        LastQueryMode = 'Empty'; MaxResultsToShow = 6; SearchWindowScreen = 'Cursor'; SearchWindowAlign = 'Center'
        StartFlowLauncherOnSystemStartup = $false   # the sign-in task starts it instead
        UseClock = $false; UseDate = $false; WindowSize = 644
        QueryBoxFont = 'JetBrainsMono Nerd Font'; ResultFont = 'JetBrainsMono Nerd Font'; ResultSubFont = 'JetBrainsMono Nerd Font'
        QueryBoxFontSize = 20; ResultItemFontSize = 17; ResultSubItemFontSize = 12
    }
    foreach ($k in $want.Keys) { $fs | Add-Member -NotePropertyName $k -NotePropertyValue $want[$k] -Force }
    [IO.File]::WriteAllText($flowFile, ($fs | ConvertTo-Json -Depth 20), (New-Object System.Text.UTF8Encoding($false)))
} catch { $failed.Add("Flow Launcher settings: $_") }

if ((Extra 'obs') -and (Test-Path 'C:\Windows\Setup\Scripts\Setup-OBS.ps1')) {
    try { & 'C:\Windows\Setup\Scripts\Setup-OBS.ps1' | Out-Host } catch { $failed.Add("OBS Streamer setup: $_") }
}
# Launcher extras (Everything/ShareX): skip during fast firstlogon when deferred (Finish-Later.ps1 runs Setup-Extras.ps1 after installing them)
if (-not $later.Apps.Contains('ShareX.ShareX') -and -not $later.Apps.Contains('voidtools.Everything')) {
    try { foreach ($p in @(& 'C:\Windows\Setup\Scripts\Setup-Extras.ps1')) { if ($p -like 'PROBLEM: *') { $failed.Add($p.Substring(9)) } } } catch { $failed.Add("Extras: $_") }
}

# Google Chrome: uBlock Origin Lite installed for you, Chrome doesn't keep running after you close it,
# no promo tabs, no usage reports, no ad-tracking (Privacy Sandbox) prompts
try {
    $cp = 'HKLM:\SOFTWARE\Policies\Google\Chrome'
    New-Item $cp -Force | Out-Null
    $ext = '{"ddkjiahejlhfcafbddmgiahcphecmpfh":{"installation_mode":"normal_installed","update_url":"https://clients2.google.com/service/update2/crx"}}'
    New-ItemProperty $cp -Name ExtensionSettings -Value $ext -PropertyType String -Force | Out-Null
    foreach ($n in 'BackgroundModeEnabled', 'MetricsReportingEnabled', 'PromotionsEnabled', 'PrivacySandboxPromptEnabled',
        'PrivacySandboxAdTopicsEnabled', 'PrivacySandboxSiteEnabledAdsEnabled', 'PrivacySandboxAdMeasurementEnabled', 'ShoppingListEnabled') {
        New-ItemProperty $cp -Name $n -Value 0 -PropertyType DWord -Force | Out-Null
    }
    New-ItemProperty $cp -Name HardwareAccelerationModeEnabled -Value 1 -PropertyType DWord -Force | Out-Null
} catch { $failed.Add("Chrome settings: $_") }

# Terminal: PowerShell 7 by default, the Starship prompt, zoxide ("z folder" jumps), history suggestions
try {
    # Lets your profile load. Setup itself runs with -ExecutionPolicy Bypass, so this saves the setting and then throws
    # "overridden by a policy defined at a more specific scope" (even with SilentlyContinue): that is expected here.
    try { Set-ExecutionPolicy RemoteSigned -Scope LocalMachine -Force -ErrorAction Stop } catch { Write-Host "  Execution policy: $($_.Exception.Message)" }
    $profileText = @'
# Custom shell (set up by the custom install)
if (Get-Command starship -ErrorAction SilentlyContinue) { Invoke-Expression (& starship init powershell --print-full-init | Out-String) }
if (Get-Command zoxide -ErrorAction SilentlyContinue) { Invoke-Expression (& { (zoxide init powershell | Out-String) }) }
if ((Get-Module PSReadLine).Version -ge [version]'2.1') {
    Set-PSReadLineOption -PredictionSource History -PredictionViewStyle ListView -HistorySearchCursorMovesToEnd
}
Set-PSReadLineKeyHandler -Key UpArrow -Function HistorySearchBackward
Set-PSReadLineKeyHandler -Key DownArrow -Function HistorySearchForward
Set-Alias update topgrade
'@
    $docs = [Environment]::GetFolderPath('MyDocuments')
    foreach ($d in 'PowerShell', 'WindowsPowerShell') {
        New-Item -ItemType Directory -Force -Path (Join-Path $docs $d) | Out-Null
        Set-Content (Join-Path $docs "$d\Microsoft.PowerShell_profile.ps1") $profileText -Encoding UTF8
    }
    $starCfg = Join-Path $env:USERPROFILE '.config\starship.toml'
    if (-not (Test-Path $starCfg)) {
        New-Item -ItemType Directory -Force -Path (Split-Path $starCfg) | Out-Null
        $arrow = [string][char]0x276F
        [IO.File]::WriteAllText($starCfg, "add_newline = false`n`n[character]`nsuccess_symbol = '[$arrow](bold blue)'`nerror_symbol = '[$arrow](bold red)'`n", (New-Object System.Text.UTF8Encoding($false)))   # no BOM: TOML
    }
    # Windows Terminal opens PowerShell 7 (its built-in profile id), dark Nord colours come from the theme
    $wtFile = Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json'
    if (Test-Path "$env:ProgramFiles\PowerShell\7\pwsh.exe") {
        New-Item -ItemType Directory -Force -Path (Split-Path $wtFile) | Out-Null
        $wt = if (Test-Path $wtFile) { ((Get-Content $wtFile -Raw) -replace '(?m)^\s*//.*$', '') | ConvertFrom-Json } else { [pscustomobject]@{} }
        $wt | Add-Member -NotePropertyName defaultProfile -NotePropertyValue '{574e775e-4f2a-5b96-ac1e-a2962a402336}' -Force
        [IO.File]::WriteAllText($wtFile, ($wt | ConvertTo-Json -Depth 20), (New-Object System.Text.UTF8Encoding($false)))
    }
} catch { $failed.Add("Terminal setup: $_") }

# Git: sensible defaults (Setup-YubiKey.ps1 asks for your name and email)
$gitExe = @((Get-Command git.exe -ErrorAction SilentlyContinue).Source, "$env:ProgramFiles\Git\cmd\git.exe") | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
if ($gitExe) {
    & $gitExe config --global init.defaultBranch main
    & $gitExe config --global fetch.prune true
    & $gitExe config --global push.autoSetupRemote true
    & $gitExe config --global rerere.enabled true
}

# ---------------------------------------------------------------------------
# Files as the default file manager (folders, Win+E), done the same way Files' own setting does it.
# Only switched on if Files' launcher is really in place, so folders can never stop opening.
# ---------------------------------------------------------------------------
Note 'Making Files the default file manager'
try {
    $launcherDir = Join-Path $env:LOCALAPPDATA 'Files'
    $launcher = Join-Path $launcherDir 'Files.App.Launcher.exe'
    if (-not (Test-Path $launcher)) {
        $src = Get-AppxPackage | Where-Object { $_.Name -match 'Files' -and $_.InstallLocation } | ForEach-Object {
            Get-ChildItem $_.InstallLocation -Recurse -Filter 'Files.App.Launcher.exe' -File -ErrorAction SilentlyContinue } | Select-Object -First 1
        if ($src) {
            New-Item -ItemType Directory -Force -Path $launcherDir | Out-Null
            Copy-Item (Join-Path $src.DirectoryName '*') $launcherDir -Recurse -Force
        }
    }
    if (Test-Path $launcher) {
        $cmd = '"%LOCALAPPDATA%\Files\Files.App.Launcher.exe" "%1"'
        foreach ($verb in 'open', 'explore') {
            $k = "HKCU:\SOFTWARE\Classes\Folder\shell\$verb\command"
            New-Item $k -Force | Out-Null
            New-ItemProperty $k -Name '(default)' -Value $cmd -PropertyType ExpandString -Force | Out-Null
            New-ItemProperty $k -Name 'DelegateExecute' -Value '' -PropertyType String -Force | Out-Null
        }
        $k = 'HKCU:\SOFTWARE\Classes\CLSID\{52205fd8-5dfb-447d-801a-d0b52f2e83e1}\shell\opennewwindow\command'
        New-Item $k -Force | Out-Null
        New-ItemProperty $k -Name '(default)' -Value '"%LOCALAPPDATA%\Files\Files.App.Launcher.exe"' -PropertyType ExpandString -Force | Out-Null
        New-ItemProperty $k -Name 'DelegateExecute' -Value '' -PropertyType String -Force | Out-Null
        Write-Host '  Files now opens folders and Win+E.'
    } elseif ($later.Apps.Contains('FilesCommunity.Files')) {
        Write-Host '  Files is queued for background setup; Finish-Later will set it as default.'
    } else { $failed.Add('Files as default file manager (open Files > Settings > Advanced > "Set Files as default")') }
} catch { $failed.Add("Files as default: $_") }

# ---------------------------------------------------------------------------
# Yazi (terminal file manager): file.exe from Git for type detection, Nord flavor
# ---------------------------------------------------------------------------
Note 'Setting up Yazi'
Refresh-Path
$fileExe = "$env:ProgramFiles\Git\usr\bin\file.exe"
# Yazi needs 7z for archives: use the 7z engine that ships inside PeaZip
$pz7 = "$env:ProgramFiles\PeaZip\res\bin\7z"
if (Test-Path "$pz7\7z.exe") {
    $up = [string][Environment]::GetEnvironmentVariable('Path', 'User')
    if ($up -notlike "*$pz7*") { [Environment]::SetEnvironmentVariable('Path', ($up.TrimEnd(';') + ";$pz7"), 'User') }
}
if (Test-Path $fileExe) { [Environment]::SetEnvironmentVariable('YAZI_FILE_ONE', $fileExe, 'User'); $env:YAZI_FILE_ONE = $fileExe }
elseif (-not $later.Apps.Contains('Git.Git')) { $failed.Add('Yazi: Git''s file.exe not found (set YAZI_FILE_ONE yourself)') }
$yaziCfg = Join-Path $env:APPDATA 'yazi\config'
New-Item -ItemType Directory -Force -Path $yaziCfg | Out-Null
$ya = (Get-Command ya.exe -ErrorAction SilentlyContinue).Source
if ($ya) {
    & $ya pkg add AdithyanA2005/nord 2>&1 | Out-Null    # community Nord flavor (github.com/AdithyanA2005/nord.yazi)
    if (Test-Path (Join-Path $yaziCfg 'flavors\nord.yazi')) {
        Set-Content (Join-Path $yaziCfg 'theme.toml') "[flavor]`ndark = `"nord`"`nlight = `"nord`"`n" -Encoding ASCII
    } else { $failed.Add('Yazi Nord flavor (run: ya pkg add AdithyanA2005/nord)') }
} elseif (-not $later.Apps.Contains('sxyazi.yazi')) { $failed.Add('Yazi: ya.exe not found after install') }

# ---------------------------------------------------------------------------
# Your own installers: anything you put in the Apps folder (next to make-usb) before building the stick.
#   .msi            installed silently
#   .msix/.appx     installed for you
#   .exe            installed silently: uses "<name>.args" next to it if you made one (the exact switches),
#                   otherwise recognises Inno Setup / NSIS / InstallShield / WiX installers; anything else
#                   opens normally for you to click through
#   winget.txt      one winget ID per line (e.g. Mozilla.Firefox), installed like the built-in apps
# ---------------------------------------------------------------------------
$appsDir = 'C:\Windows\Setup\Apps'
if (Test-Path $appsDir) {
    Step 'Installing your own apps from the Apps folder' 'own'
    # winget.txt IDs were installed with the other apps above
    foreach ($f in Get-ChildItem $appsDir -File | Where-Object Extension -in '.exe', '.msi', '.msix', '.msixbundle', '.appx', '.appxbundle' | Sort-Object Name) {
        $sig = Get-AuthenticodeSignature $f.FullName
        $who = if ($sig.Status -eq 'Valid') { $sig.SignerCertificate.GetNameInfo('SimpleName', $false) } else { "NOT SIGNED ($($sig.Status))" }
        Write-Host "  $($f.Name)  [$who]"
        if ($sig.Status -ne 'Valid') { $failed.Add("Note: $($f.Name) has no valid digital signature; it was installed because you added it") }
        try {
            $code = 0
            switch -Regex ($f.Extension) {
                '^\.msi$' {
                    $code = Wait-Bounded (Start-Process msiexec.exe -ArgumentList "/i `"$($f.FullName)`" /qn /norestart" -PassThru) 10 $f.Name
                }
                '^\.(msix|msixbundle|appx|appxbundle)$' { Add-AppxPackage -Path $f.FullName }
                '^\.exe$' {
                    $argFile = [IO.Path]::ChangeExtension($f.FullName, '.args')
                    $silent = $null
                    if (Test-Path $argFile) { $silent = (Get-Content $argFile -Raw).Trim() }
                    else {
                        # Peek at the installer to find out what made it
                        $fs = [IO.File]::OpenRead($f.FullName)
                        $buf = New-Object byte[] ([Math]::Min($fs.Length, 8MB)); [void]$fs.Read($buf, 0, $buf.Length)
                        $tail = New-Object byte[] ([Math]::Min($fs.Length, 2MB)); [void]$fs.Seek(-$tail.Length, 'End'); [void]$fs.Read($tail, 0, $tail.Length); $fs.Close()
                        # the start and the end of the file (version info and installer markers live in either)
                        $txt = [Text.Encoding]::ASCII.GetString($buf) + [Text.Encoding]::ASCII.GetString($tail) + [Text.Encoding]::Unicode.GetString($tail)
                        if ($txt -match 'Inno Setup') { $silent = '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP-' }
                        elseif ($txt -match 'Nullsoft|NSIS') { $silent = '/S' }
                        elseif ($txt -match 'InstallShield') { $silent = '/s /v"/qn /norestart"' }
                        elseif ($txt -match 'WixBundle|WiX Toolset|\.wixburn') { $silent = '/quiet /norestart' }
                        elseif ($txt -match 'Squirrel|SquirrelSetup|Update\.exe --install') { $silent = '--silent' }   # Electron apps (Squirrel)
                        elseif ($txt -match 'Advanced Installer|AdvancedInstaller') { $silent = '/exenoui /qn /norestart' }
                        elseif ($txt -match 'Setup Factory') { $silent = '/S' }
                        elseif ($txt -match 'InstallAware') { $silent = '/s' }
                        elseif ($txt -match 'Smart Install Maker') { $silent = '/s' }
                    }
                    if ($silent) {
                        $code = Wait-Bounded (Start-Process $f.FullName -ArgumentList $silent -PassThru) 10 $f.Name
                    } else {
                        # It would wait for clicks behind the setup screen: left for you on the desktop instead
                        Copy-Item $f.FullName ([Environment]::GetFolderPath('Desktop')) -Force -ErrorAction SilentlyContinue
                        $failed.Add("Your app $($f.Name) can't install silently: its installer is on the desktop, double-click it")
                        $code = 0
                    }
                }
            }
            if ($code -notin 0, 3010, 1641) { $failed.Add("Your app $($f.Name) (exit code $code)") }
        } catch { $failed.Add("Your app $($f.Name): $_") }
    }
}

# ---------------------------------------------------------------------------
# Linux-style updating: UniGetUI auto-updates apps, PSWindowsUpdate + topgrade give one "update" command
# ---------------------------------------------------------------------------
Note 'Setting up one-command updates'
try {
    $ugCfg = Join-Path $env:LOCALAPPDATA 'UniGetUI\Configuration'
    New-Item -ItemType Directory -Force -Path $ugCfg | Out-Null
    # UniGetUI stores on/off settings as empty files.
    # Ask for admin rights once per session (and once per batch), not once per app: that was the Elevator loop
    foreach ($n in 'DoCacheAdminRights', 'DoCacheAdminRightsForBatches') { New-Item -ItemType File -Force -Path (Join-Path $ugCfg $n) | Out-Null }
    # Automatic app updates are switched on at the very end of setup, so UniGetUI never updates
    # apps while setup is still installing them
    Remove-Item (Join-Path $ugCfg 'AutomaticallyUpdatePackages') -Force -ErrorAction SilentlyContinue
    Get-Process UniGetUI, 'UniGetUI Elevator' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
} catch { $failed.Add("UniGetUI auto-update setting: $_") }
# PSWindowsUpdate is installed in the background by Finish-Later.ps1 alongside topgrade (saves ~35s during first sign-in)
# "update" in any terminal: topgrade upgrades winget apps, Spicetify, Windows Update (via PSWindowsUpdate) and more
Set-Content 'C:\Windows\update.cmd' "@echo off`r`ntopgrade %*" -Encoding ASCII
$tgDir = Join-Path $env:APPDATA 'topgrade'
New-Item -ItemType Directory -Force -Path $tgDir | Out-Null
if (-not (Test-Path (Join-Path $tgDir 'topgrade.toml'))) {
    Set-Content (Join-Path $tgDir 'topgrade.toml') @'
# topgrade settings (https://github.com/topgrade-rs/topgrade). Run "update" in a terminal.
[misc]
assume_yes = true
cleanup = true
# Windows Update is installed but never restarts the PC by itself
[windows]
accept_all_updates = true
updates_auto_reboot = "ask"
self_rename = true
'@ -Encoding ASCII
}

# ---------------------------------------------------------------------------
# Hyprland-style desktop: komorebi + whkd + YASB
# ---------------------------------------------------------------------------
Step 'Setting up your desktop' 'desktop'
$cfg = Join-Path $env:USERPROFILE '.config'
$komoHome = Join-Path $cfg 'komorebi'
$yasbHome = Join-Path $cfg 'yasb'
New-Item -ItemType Directory -Force -Path $komoHome, $yasbHome | Out-Null
[Environment]::SetEnvironmentVariable('KOMOREBI_CONFIG_HOME', $komoHome, 'User')
$env:KOMOREBI_CONFIG_HOME = $komoHome
Copy-Item "$files\komorebi\komorebi.json" $komoHome -Force
# Smooth animations: run them at the fastest refresh rate of your screens (not a fixed 144)
$hz = (Get-CimInstance Win32_VideoController | Measure-Object CurrentRefreshRate -Maximum).Maximum
if (-not $hz -or $hz -lt 60) { $hz = 60 }
$kj = Join-Path $komoHome 'komorebi.json'
[IO.File]::WriteAllText($kj, ([IO.File]::ReadAllText($kj) -replace '"fps":\s*\d+', "`"fps`": $hz"), (New-Object System.Text.UTF8Encoding($false)))
Write-Host "  animations at $hz fps"
# Windows' own minimise/fade animations are switched off by Tune.ps1 (below), so only komorebi's play
Copy-Item "$files\whkd\whkdrc" (Join-Path $cfg 'whkdrc') -Force
Copy-Item "$files\yasb\config.yaml", "$files\yasb\styles.css" $yasbHome -Force
if (Test-Path "$files\yasb\layouts") {
    New-Item -ItemType Directory -Force -Path "$yasbHome\layouts" | Out-Null
    Copy-Item "$files\yasb\layouts\*" "$yasbHome\layouts" -Recurse -Force
}
$wallDir = Join-Path ([Environment]::GetFolderPath('MyPictures')) 'Wallpapers'
New-Item -ItemType Directory -Force -Path $wallDir | Out-Null
$yc = Join-Path $yasbHome 'config.yaml'
[IO.File]::WriteAllText($yc, ([IO.File]::ReadAllText($yc) -replace '__WALLPAPERS__', ($wallDir -replace '\\', '\\')), (New-Object System.Text.UTF8Encoding($false)))
$themeState = Join-Path $cfg 'desktop-theme'
New-Item -ItemType Directory -Force -Path $themeState | Out-Null
$barLayoutFile = Join-Path $themeState 'bar-layout'
$profBar = ([string](Prof 'barLayout' '')).Trim()
$curBar = ([string](Get-Content $barLayoutFile -ErrorAction SilentlyContinue | Select-Object -First 1)).Trim()
if ($curBar) {
    Write-Host "  Keeping the current bar layout ($curBar)"      # Run setup again: a bar you picked since the install stays
} elseif ($profBar) {
    [IO.File]::WriteAllText($barLayoutFile, $profBar, (New-Object System.Text.UTF8Encoding($false)))
} else {
    [IO.File]::WriteAllText($barLayoutFile, 'native-top', (New-Object System.Text.UTF8Encoding($false)))
}
$activeBar = (Get-Content $barLayoutFile -ErrorAction SilentlyContinue | Select-Object -First 1)
if ($activeBar) { $activeBar = $activeBar.Trim().ToLowerInvariant() }
if (-not $activeBar) { $activeBar = 'native-top' }
# Weather in the bar: on once a weatherapi.com key is set (Apps\weather.txt in the kit, or later from the Win11 Magic Install app)
try { & 'C:\Windows\Setup\Scripts\Set-Weather.ps1' | Out-Host } catch { }
try { & 'C:\Windows\Setup\Scripts\Build-Tools.ps1' | Out-Host } catch { }
if (Test-Path 'C:\Windows\Setup\Scripts\Set-Bar.ps1') {
    try { & 'C:\Windows\Setup\Scripts\Set-Bar.ps1' $activeBar | Out-Host } catch { Write-Host "  Bar layout ($activeBar) apply deferred: $_" -ForegroundColor Yellow }
}
try {
    Invoke-WebRequest -UseBasicParsing -TimeoutSec 6 -OutFile (Join-Path $komoHome 'applications.json') `
        -Uri 'https://raw.githubusercontent.com/LGUG2Z/komorebi-application-specific-configuration/master/applications.json'
} catch { }

$startup = (Join-Path $env:LOCALAPPDATA 'CustomDesktop\Autostart')   # not the Startup folder: Set-Autostart.ps1 opens these the moment you sign in
New-Item -ItemType Directory -Force -Path $startup | Out-Null
$wsh = New-Object -ComObject WScript.Shell
function New-StartupLink([string]$name, [string]$target, [string]$arguments) {
    $lnk = $wsh.CreateShortcut((Join-Path $startup "$name.lnk"))
    $lnk.TargetPath = $target; $lnk.Arguments = $arguments; $lnk.WindowStyle = 7
    $lnk.Save()
}
Refresh-Path
$komorebic = (Get-Command komorebic.exe -ErrorAction SilentlyContinue).Source
if (-not $komorebic) {
    $komorebic = @("$env:ProgramFiles\komorebi\bin\komorebic.exe", "$env:LOCALAPPDATA\Microsoft\WinGet\Links\komorebic.exe") |
        Where-Object { Test-Path $_ } | Select-Object -First 1
}
if ($useRustWm) {
    Write-Host '  Using the built-in window manager, so komorebi and whkd are not needed.'
} elseif ($komorebic) {
    New-StartupLink 'komorebi' 'conhost.exe' "--headless `"$komorebic`" start"   # no console box
} else { $failed.Add('komorebi autostart (komorebic not found)') }
# whkd starts on its own, so the keys (apps, screenshots...) still work even if komorebi can't start
$whkdExe = (Get-Command whkd.exe -ErrorAction SilentlyContinue).Source
if (-not $whkdExe) { $whkdExe = @("$env:ProgramFiles\whkd\bin\whkd.exe", "$env:LOCALAPPDATA\Microsoft\WinGet\Links\whkd.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1 }
if ($useRustWm) { } elseif ($whkdExe) { New-StartupLink 'whkd' 'conhost.exe' "--headless `"$whkdExe`"" } else { $failed.Add('whkd (hotkeys) not found: Super shortcuts will not work') }
$yasbExe = @("$env:ProgramFiles\YASB\yasb.exe", "${env:ProgramFiles(x86)}\YASB\yasb.exe", "$env:LOCALAPPDATA\Programs\YASB\yasb.exe", "$env:LOCALAPPDATA\Microsoft\WinGet\Links\yasb.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $yasbExe) { $yasbExe = (Get-Command yasb.exe -ErrorAction SilentlyContinue).Source }
if ($activeBar -like 'native-*') {
    $barExe = 'C:\Windows\Setup\Scripts\Win11 Magic Install Bar.exe'
    if (Test-Path $barExe) {
        New-StartupLink 'yasb' $barExe "--edge $($activeBar.Substring(7))"
    } else {
        $failed.Add('Native status bar autostart (Win11 Magic Install Bar.exe not built)')
    }
} elseif ($yasbExe) {
    New-StartupLink 'yasb' $yasbExe ''
} else { $failed.Add('YASB autostart (yasb.exe not found; use its tray menu > Enable Autostart)') }
# Flow Launcher (optional fallback when installed; built-in Launcher.exe handles Super tap immediately)
$flowExe = @("$env:LOCALAPPDATA\FlowLauncher\Flow.Launcher.exe", "$env:ProgramFiles\FlowLauncher\Flow.Launcher.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
if ($flowExe) { New-StartupLink 'flow' $flowExe '' }
elseif (-not $later.Apps.Contains('Flow-Launcher.Flow-Launcher')) { $failed.Add('Flow Launcher autostart (Flow.Launcher.exe not found)') }
# The bar's own notifications (pop-ups under the bar, list from the bell) instead of Windows' ones
New-StartupLink 'notify' 'conhost.exe' '--headless powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File C:\Windows\Setup\Scripts\Notify-Bar.ps1'

# Older builds had a taskbar on/off toggle: remove it
& "C:\Windows\Setup\Scripts\Set-Autostart.ps1"
Remove-Item (Join-Path ([Environment]::GetFolderPath('Startup')) 'taskbar.lnk'), (Join-Path ([Environment]::GetFolderPath('Programs')) 'Desktop\Taskbar on-off.lnk'), 'C:\Windows\Setup\Scripts\Taskbar.ps1' -Force -ErrorAction SilentlyContinue
# Windows taskbar: permanently off. Desktop-Shell (a small hidden helper started at every sign-in)
# keeps it hidden on every screen, opens Flow Launcher when you tap Super, and the Start menu on Super+Space.
$sr = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StuckRects3'
$v = (Get-ItemProperty -Path $sr -ErrorAction SilentlyContinue).Settings
# byte 8 = 3: auto-hide; byte 12 = 1: at the top, by the bar (Windows 11 lets the taskbar sit at the top again
# since the August 2026 update), so a minimised window flies up into the bar. Same for the other monitors.
if ($v) { $v[8] = 3; $v[12] = 1; Set-ItemProperty -Path $sr -Name Settings -Value $v }
$mm = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\MMStuckRects3'
foreach ($n in @((Get-Item $mm -ErrorAction SilentlyContinue).Property | Where-Object { $_ })) {
    try { $b = (Get-ItemProperty $mm -Name $n).$n; if ($b -is [byte[]] -and $b.Length -gt 12) { $b[12] = 1; Set-ItemProperty $mm -Name $n -Value $b } } catch { }
}
try {
    $me = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $shAct = New-ScheduledTaskAction -Execute 'conhost.exe' -Argument '--headless powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File C:\Windows\Setup\Scripts\Desktop-Shell.ps1'
    $shTrig = New-ScheduledTaskTrigger -AtLogOn -User $me
    $shPr = New-ScheduledTaskPrincipal -UserId $me -LogonType Interactive -RunLevel Highest   # elevated, so Super also works over admin windows
    $shSet = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew
    $shSet.RestartCount = 3; $shSet.RestartInterval = 'PT1M'
    Register-ScheduledTask -TaskName 'DesktopShell' -TaskPath '\Custom\' -Action $shAct -Trigger $shTrig -Principal $shPr -Settings $shSet -Force | Out-Null
} catch { $failed.Add("Super key / taskbar helper: $_") }

# Tiling arrangement: no Snap Layouts flyout on the maximise button, no snap bar at the top of the
# screen, no snap suggestions and no Windows drag-snapping (komorebi does the tiling)
$adv = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
foreach ($n in 'EnableSnapBar', 'SnapAssist', 'EnableTaskGroups', 'JointResize', 'SnapFill') {
    New-ItemProperty $adv -Name $n -Value 0 -PropertyType DWord -Force | Out-Null
}
# Snap layouts stay on the maximise button (hover it); dragging a window to an edge doesn't snap (Tune.ps1)

# Explorer kept out of the way: no Home/Gallery/recent files/OneDrive ads, This PC on open
New-ItemProperty $adv -Name 'ShowSyncProviderNotifications' -Value 0 -PropertyType DWord -Force | Out-Null
New-ItemProperty $adv -Name 'Start_TrackDocs' -Value 0 -PropertyType DWord -Force | Out-Null
$exp = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer'
foreach ($n in 'ShowRecent', 'ShowFrequent', 'ShowCloudFilesInQuickAccess') { New-ItemProperty $exp -Name $n -Value 0 -PropertyType DWord -Force | Out-Null }
foreach ($clsid in '{e88865ea-0e1c-4e20-9aa6-edcd0212c87c}', '{f874310e-b6b7-47dc-bc84-b9e6b38f5903}') {   # Gallery, Home
    $k = "HKCU:\Software\Classes\CLSID\$clsid"
    New-Item $k -Force | Out-Null
    New-ItemProperty $k -Name 'System.IsPinnedToNameSpaceTree' -Value 0 -PropertyType DWord -Force | Out-Null
}
# Background apps (Store apps) can't run when closed, except the ones you use here
$bgOff = 'Microsoft.Windows.Photos', 'Microsoft.WindowsCalculator', 'Microsoft.WindowsAlarms', 'Microsoft.WindowsCamera',
'Microsoft.WindowsSoundRecorder', 'Microsoft.MicrosoftStickyNotes', 'Microsoft.Paint', 'Microsoft.ScreenSketch', 'Microsoft.WindowsNotepad',
'Microsoft.Windows.DevHome', 'Microsoft.XboxGamingOverlay', 'Microsoft.Xbox.TCUI', 'Microsoft.XboxIdentityProvider', 'Microsoft.WidgetsPlatformRuntime'
foreach ($pkg in Get-AppxPackage | Where-Object { $bgOff -contains $_.Name }) {
    $k = "HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications\$($pkg.PackageFamilyName)"
    New-Item $k -Force | Out-Null
    New-ItemProperty $k -Name Disabled -Value 1 -PropertyType DWord -Force | Out-Null
    New-ItemProperty $k -Name DisabledByUser -Value 1 -PropertyType DWord -Force | Out-Null
}

# The stripped desktop has no icons (Set-Shell.ps1). Explorer only reads this when it starts, so it's set before the
# restart below; otherwise the icons stay until the next sign-in and then vanish.
$shellMode = ([string](Prof 'shellMode' 'minimal')).Trim().ToLowerInvariant()
if (-not $shellMode) { $shellMode = 'minimal' }
if ($shellMode -notin 'explorer', 'custom') { New-ItemProperty $adv -Name 'HideIcons' -Value 1 -PropertyType DWord -Force | Out-Null }

# Explorer leaves Alt+Tab to our switcher (Dock.cs explains). Also only read when Explorer starts.
New-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer' -Name 'AltTabSettings' -Value 1 -PropertyType DWord -Force | Out-Null

# Apply it all now instead of waiting for a restart:
# restart Explorer (taskbar hides), then start komorebi + whkd and YASB as you (not elevated, via Explorer)
Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
# Windows restarts the shell by itself, as you (not elevated). Wait for that instead of starting it
# from this elevated script, which would make the whole desktop run as administrator.
for ($i = 0; $i -lt 30 -and -not (Get-Process explorer -ErrorAction SilentlyContinue); $i++) { Start-Sleep -Milliseconds 500 }
if (-not (Get-Process explorer -ErrorAction SilentlyContinue)) {
    # Last resort: start it un-elevated through Task Scheduler
    $exAct = New-ScheduledTaskAction -Execute 'explorer.exe'
    $exPr = New-ScheduledTaskPrincipal -UserId ([Security.Principal.WindowsIdentity]::GetCurrent().Name) -LogonType Interactive -RunLevel Limited
    Register-ScheduledTask -TaskName 'CustomShellRestart' -Action $exAct -Principal $exPr -Force | Out-Null
    Start-ScheduledTask -TaskName 'CustomShellRestart'; Start-Sleep -Seconds 5
    Unregister-ScheduledTask -TaskName 'CustomShellRestart' -Confirm:$false -ErrorAction SilentlyContinue
}
Start-Sleep -Seconds 1
if ($useRustWm) {
    $wmStateDir = Join-Path $env:USERPROFILE '.config\desktop-theme'
    New-Item -ItemType Directory -Force -Path $wmStateDir | Out-Null
    [IO.File]::WriteAllText((Join-Path $wmStateDir 'wm-engine'), 'rust', (New-Object System.Text.UTF8Encoding($false)))
    try { Disable-ScheduledTask -TaskPath '\Custom\' -TaskName 'DesktopShell' -ErrorAction SilentlyContinue | Out-Null } catch { }
    foreach ($n in 'yasb', 'wm', 'dock', 'flow', 'notify', 'everything', 'sharex') {
        if ($n -eq 'yasb' -and $activeBar -like 'native-*') { continue }
        if ($n -eq 'yasb' -and (Get-Process yasb -ErrorAction SilentlyContinue)) { continue }
        $l = Join-Path $startup "$n.lnk"
        if (Test-Path $l) { Start-Process explorer.exe -ArgumentList "`"$l`"" }
    }
    if (-not (Get-Process 'Win11 Magic Install WM' -ErrorAction SilentlyContinue)) {
        & 'C:\Windows\Setup\Scripts\Launch-AsUser.ps1' -Target 'C:\Windows\Setup\Scripts\Win11 Magic Install WM.exe'
    }
} else {
    foreach ($n in 'yasb', 'komorebi', 'whkd', 'dock', 'flow', 'notify', 'everything', 'sharex') {
        if ($n -eq 'yasb' -and $activeBar -like 'native-*') { continue }
        if ($n -eq 'yasb' -and (Get-Process yasb -ErrorAction SilentlyContinue)) { continue }
        $l = Join-Path $startup "$n.lnk"
        if (Test-Path $l) { Start-Process explorer.exe -ArgumentList "`"$l`"" }
    }
}
if ($activeBar -like 'native-*') {
    Get-Process yasb -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    if (-not (Get-Process 'Win11 Magic Install Bar' -ErrorAction SilentlyContinue)) {
        $barLnk = Join-Path $startup 'yasb.lnk'
        if (Test-Path $barLnk) { Start-Process explorer.exe -ArgumentList "`"$barLnk`"" }
    }
}
if (-not $useRustWm) {
    Start-ScheduledTask -TaskPath '\Custom\' -TaskName 'DesktopShell' -ErrorAction SilentlyContinue
}
# Wait only as long as it takes them to appear (at most 10 s)
$wantBarProc = if ($activeBar -like 'native-*') { 'Win11 Magic Install Bar' } else { 'yasb' }
$wantWmProc = if ($useRustWm) { 'Win11 Magic Install WM' } else { 'komorebi' }
for ($i = 0; $i -lt 20 -and -not ((Get-Process $wantWmProc, $wantBarProc -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name -Unique).Count -ge 2); $i++) { Start-Sleep -Milliseconds 500 }
if ($useRustWm) {
    if (-not (Get-Process 'Win11 Magic Install WM' -ErrorAction SilentlyContinue)) { $failed.Add('Rust Safe WM did not start (it will at next sign-in)') }
} elseif ($komorebic -and -not (Get-Process komorebi -ErrorAction SilentlyContinue)) { $failed.Add('komorebi did not start (it will at next sign-in)') }
if ($activeBar -like 'native-*') {
    if ((Test-Path 'C:\Windows\Setup\Scripts\Win11 Magic Install Bar.exe') -and -not (Get-Process 'Win11 Magic Install Bar' -ErrorAction SilentlyContinue)) { $failed.Add('Native status bar did not start (it will at next sign-in)') }
} elseif ($yasbExe -and -not (Get-Process yasb -ErrorAction SilentlyContinue)) { $failed.Add('YASB did not start (it will at next sign-in)') }

# ---------------------------------------------------------------------------
# YubiKey: SSH + git signing helper, ssh-agent
# ---------------------------------------------------------------------------
Note 'Preparing YubiKey support'
Set-Service ssh-agent -StartupType Automatic -ErrorAction SilentlyContinue
Start-Service ssh-agent -ErrorAction SilentlyContinue
if (Extra 'yubikey') { Copy-Item "$files\Setup-YubiKey.ps1" (Join-Path ([Environment]::GetFolderPath('Desktop')) 'Setup-YubiKey.ps1') -Force }
$git = (Get-Command git.exe -ErrorAction SilentlyContinue).Source
if (-not $git -and (Test-Path "$env:ProgramFiles\Git\cmd\git.exe")) { $git = "$env:ProgramFiles\Git\cmd\git.exe" }
if ($git) {
    # Use Windows' own OpenSSH, which talks to the YubiKey through Windows Hello/WebAuthn
    & $git config --global core.sshCommand 'C:/Windows/System32/OpenSSH/ssh.exe'
}

# ---------------------------------------------------------------------------
# Gaming tweaks (all reversible)
# ---------------------------------------------------------------------------
Step 'Tuning Windows for speed and games' 'tweaks'
# Hardware-accelerated GPU scheduling, Game Mode, no mouse acceleration
New-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' -Name HwSchMode -Value 2 -PropertyType DWord -Force | Out-Null
New-Item 'HKCU:\Software\Microsoft\GameBar' -Force | Out-Null
New-ItemProperty 'HKCU:\Software\Microsoft\GameBar' -Name AutoGameModeEnabled -Value 1 -PropertyType DWord -Force | Out-Null
New-ItemProperty 'HKCU:\Software\Microsoft\GameBar' -Name AllowAutoGameMode -Value 1 -PropertyType DWord -Force | Out-Null
Set-ItemProperty 'HKCU:\Control Panel\Mouse' -Name MouseSpeed -Value '0'
Set-ItemProperty 'HKCU:\Control Panel\Mouse' -Name MouseThreshold1 -Value '0'
Set-ItemProperty 'HKCU:\Control Panel\Mouse' -Name MouseThreshold2 -Value '0'
# Telemetry off, lighter background, snappier desktop, fullscreen optimisations off (Tune.ps1)
try { Write-Host "  $(& 'C:\Windows\Setup\Scripts\Tune.ps1' | Select-Object -Last 1)" } catch { $failed.Add("Privacy and speed settings: $_") }
# Ultimate Performance on now; switch it off/on any time with "Performance mode" in Start or Super+Alt+P
& "C:\Windows\Setup\Scripts\Performance-Mode.ps1" on
# Windows Update: never restart on its own while you're signed in
$au = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'
New-Item $au -Force | Out-Null
New-ItemProperty $au -Name NoAutoRebootWithLoggedOnUsers -Value 1 -PropertyType DWord -Force | Out-Null
New-Item 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings' -Force | Out-Null
New-ItemProperty 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings' -Name ActiveHoursStart -Value 10 -PropertyType DWord -Force | Out-Null
New-ItemProperty 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings' -Name ActiveHoursEnd -Value 4 -PropertyType DWord -Force | Out-Null

# ---------------------------------------------------------------------------
# Faster restarts (Windows Update and normal)
# ---------------------------------------------------------------------------
Note 'Speeding up restarts'
# Shut down faster: don't wait long for services/apps that hang, close them automatically
Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control' -Name WaitToKillServiceTimeout -Value '2000'
Set-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management' -Name ClearPageFileAtShutdown -Value 0 -Type DWord
$desk = 'HKCU:\Control Panel\Desktop'
Set-ItemProperty $desk -Name AutoEndTasks -Value '1'
Set-ItemProperty $desk -Name WaitToKillAppTimeout -Value '2000'
Set-ItemProperty $desk -Name HungAppTimeout -Value '2000'
# No boot menu wait, and no delay before startup apps (komorebi, YASB) launch
& bcdedit.exe /timeout 0 | Out-Null
$ser = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Serialize'
New-Item $ser -Force | Out-Null
New-ItemProperty $ser -Name StartupDelayInMSec -Value 0 -PropertyType DWord -Force | Out-Null
New-ItemProperty $ser -Name WaitForIdleState -Value 0 -PropertyType DWord -Force | Out-Null
# After an update restart, sign in by itself and finish update setup in the background
# (so you don't sit through "Working on updates" / "Getting ready" after signing in)
$pol = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
New-ItemProperty $pol -Name DisableAutomaticRestartSignOn -Value 0 -PropertyType DWord -Force | Out-Null
New-ItemProperty $pol -Name AutomaticRestartSignOnConfig -Value 1 -PropertyType DWord -Force | Out-Null
try {
    $sid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $arso = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\UserARSO\$sid"
    New-Item $arso -Force | Out-Null
    New-ItemProperty $arso -Name OptOut -Value 0 -PropertyType DWord -Force | Out-Null
} catch {}
# Download and stage updates ahead of time, so the restart only has to swap files in
$wu = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
# Windows Update installs by itself but never restarts the PC on its own (also set in Tune.ps1)
New-ItemProperty "$wu\AU" -Name NoAutoUpdate -Value 0 -PropertyType DWord -Force | Out-Null
New-ItemProperty "$wu\AU" -Name AUOptions -Value 4 -PropertyType DWord -Force | Out-Null
New-ItemProperty "$wu\AU" -Name ScheduledInstallDay -Value 0 -PropertyType DWord -Force | Out-Null
New-ItemProperty "$wu\AU" -Name ScheduledInstallTime -Value 3 -PropertyType DWord -Force | Out-Null
Remove-ItemProperty "$wu\AU" -Name NoAUShutdownOption -ErrorAction SilentlyContinue
New-Item 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' -Force | Out-Null
New-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' -Name DODownloadMode -Value 0 -PropertyType DWord -Force | Out-Null  # straight from Microsoft, no peer upload

# ---------------------------------------------------------------------------
# Theme + Start menu shortcuts
# ---------------------------------------------------------------------------
if ($wallJob) {
    Note 'Saving the Nord wallpapers'
    $got = 0
    try {
        if (Wait-Job $wallJob -Timeout 3) { $got = [int](Receive-Job $wallJob -Wait -AutoRemoveJob | Select-Object -Last 1) }
        else { Stop-Job $wallJob -ErrorAction SilentlyContinue; Remove-Job $wallJob -Force -ErrorAction SilentlyContinue; Get-ChildItem $wallDir -Filter 'nord-*.part' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue }
    } catch { }
    if ($got -eq 0) { Write-Host '  Wallpapers finish downloading in the background.' }
    else { Write-Host "  $got wallpapers saved to $wallDir" }
}

$profTheme = ([string](Prof 'theme' '')).Trim().ToLowerInvariant()
Step "Applying your theme ($(if ($profTheme) { $profTheme } else { 'nord' }))" 'theme'
$cur = if ($profTheme) { $profTheme } else { (Get-Content "$env:USERPROFILE\.config\desktop-theme\current-theme" -ErrorAction SilentlyContinue | Select-Object -First 1) }
if ($cur) { $cur = "$cur".Trim() }
if (-not $cur) { $cur = 'nord' }
& "C:\Windows\Setup\Scripts\Set-Theme.ps1" $cur -NoSpotify
$programs = Join-Path ([Environment]::GetFolderPath('Programs')) 'Desktop'
New-Item -ItemType Directory -Force -Path $programs | Out-Null
function New-Link([string]$path, [string]$script, [string]$arguments = '') {
    $l = $wsh.CreateShortcut($path)
    $l.TargetPath = 'conhost.exe'
    $l.Arguments = "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$script`" $arguments"
    $l.WindowStyle = 7; $l.Save()
}
try { & 'C:\Windows\Setup\Scripts\Build-Tools.ps1' | Out-Host } catch { }
New-Link (Join-Path $programs 'Change theme.lnk') 'C:\Windows\Setup\Scripts\Theme-Menu.ps1'
New-Link (Join-Path $programs 'Performance mode (toggle).lnk') 'C:\Windows\Setup\Scripts\Performance-Mode.ps1'
New-Link (Join-Path $programs 'Performance mode ON.lnk') 'C:\Windows\Setup\Scripts\Performance-Mode.ps1' 'on'
New-Link (Join-Path $programs 'Performance mode OFF.lnk') 'C:\Windows\Setup\Scripts\Performance-Mode.ps1' 'off'
$kbLnk = $wsh.CreateShortcut((Join-Path $programs 'Keybindings.lnk'))
if (Test-Path 'C:\Windows\Setup\Scripts\Win11 Magic Install Keybinds.exe') {
    $kbLnk.TargetPath = 'C:\Windows\Setup\Scripts\Win11 Magic Install Keybinds.exe'; $kbLnk.Arguments = ''; $kbLnk.WindowStyle = 1
} else {
    $kbLnk.TargetPath = 'conhost.exe'; $kbLnk.Arguments = '--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\Windows\Setup\Scripts\Keybinds.ps1"'; $kbLnk.WindowStyle = 7
}
$kbLnk.Save()
$barLnk = $wsh.CreateShortcut((Join-Path $programs 'Bar layout.lnk'))
if (Test-Path 'C:\Windows\Setup\Scripts\Win11 Magic Install Menu.exe') {
    $barLnk.TargetPath = 'C:\Windows\Setup\Scripts\Win11 Magic Install Menu.exe'; $barLnk.Arguments = 'bar'; $barLnk.WindowStyle = 1
} else {
    $barLnk.TargetPath = 'conhost.exe'; $barLnk.Arguments = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\Windows\Setup\Scripts\Win11Custom.ps1 -Page bar'; $barLnk.WindowStyle = 1
}
$barLnk.Save()
if (Test-Path 'C:\Windows\Setup\Scripts\Win11 Magic Install Menu.exe') {
    $omLnk = $wsh.CreateShortcut((Join-Path $programs 'System menu.lnk'))
    $omLnk.TargetPath = 'C:\Windows\Setup\Scripts\Win11 Magic Install Menu.exe'; $omLnk.Arguments = ''; $omLnk.WindowStyle = 1; $omLnk.Save()
}
if (Test-Path 'C:\Windows\Setup\Scripts\Win11 Magic Install Apps.exe') {
    $appLnk = $wsh.CreateShortcut((Join-Path $programs 'App Store.lnk'))
    $appLnk.TargetPath = 'C:\Windows\Setup\Scripts\Win11 Magic Install Apps.exe'; $appLnk.Arguments = ''; $appLnk.WindowStyle = 1; $appLnk.Description = 'Winstall-style bulk winget app installer'; $appLnk.Save()
}
if (Test-Path 'C:\Windows\Setup\Scripts\Win11 Magic Install Capture.exe') {
    $capLnk = $wsh.CreateShortcut((Join-Path $programs 'Screenshot & Capture.lnk'))
    $capLnk.TargetPath = 'C:\Windows\Setup\Scripts\Win11 Magic Install Capture.exe'; $capLnk.Arguments = '--region'; $capLnk.WindowStyle = 1; $capLnk.Description = 'Screenshot, annotate, pin to screen, OCR & color picker'; $capLnk.Save()
}
New-Link (Join-Path $programs 'Fix displays.lnk') 'C:\Windows\Setup\Scripts\Set-Displays.ps1'
# The Win11 Magic Install app itself (setup status, run setup again, themes, performance, displays, updates...)
$l = $wsh.CreateShortcut((Join-Path ([Environment]::GetFolderPath('Programs')) 'Win11 Magic Install.lnk'))
$l.TargetPath = 'conhost.exe'
$l.Arguments = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\Windows\Setup\Scripts\Win11Custom.ps1'
$l.Description = 'Setup status, themes, performance mode, displays, updates'; $l.Save()
# Brightness: Windows' own brightness control only reaches laptop screens, so desktop monitors use
# Twinkle Tray (DDC/CI). The bar's Control Center "Brightness" button opens its sliders via this shortcut.
$tt = @("$env:LOCALAPPDATA\Programs\twinkle-tray\Twinkle Tray.exe", "$env:ProgramFiles\Twinkle Tray\Twinkle Tray.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1
if ($tt) {
    New-Item -ItemType Directory -Force -Path 'C:\ProgramData\CustomDesktop' | Out-Null
    $l = $wsh.CreateShortcut('C:\ProgramData\CustomDesktop\Brightness.lnk')
    $l.TargetPath = $tt; $l.Arguments = '--All --Offset=0 --Panel'; $l.WindowStyle = 7; $l.Save()
    if (-not (Get-Process 'Twinkle Tray' -ErrorAction SilentlyContinue)) { & 'C:\Windows\Setup\Scripts\Launch-AsUser.ps1' -Target $tt }   # runs in background from now on
} elseif (-not $later.Apps.Contains('xanderfrangos.twinkletray')) { $failed.Add('Twinkle Tray (monitor brightness) not found') }
# Theme picker for the bar's palette button and the Control Center "Theme" button: a dropdown right under the icon
New-Item -ItemType Directory -Force -Path 'C:\ProgramData\CustomDesktop' | Out-Null
$l = $wsh.CreateShortcut('C:\ProgramData\CustomDesktop\Theme.lnk')
if (Test-Path 'C:\Windows\Setup\Scripts\Win11 Magic Install Themes.exe') {
    $l.TargetPath = 'C:\Windows\Setup\Scripts\Win11 Magic Install Themes.exe'; $l.Arguments = ''     # dropdown under the bar icon
} else { $l.TargetPath = 'conhost.exe'; $l.Arguments = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\Windows\Setup\Scripts\Win11Custom.ps1 -Page theme' }
$l.WindowStyle = 1; $l.Save()
# Wi-Fi, Bluetooth and Airplane buttons in the bar switch the radios directly (Radios.ps1), no Windows flyout
New-Item -ItemType Directory -Force -Path 'C:\ProgramData\CustomDesktop' | Out-Null
foreach ($r in @(@('WiFi', 'wifi'), @('Bluetooth', 'bluetooth'), @('Airplane', 'airplane'))) {
    $l = $wsh.CreateShortcut("C:\ProgramData\CustomDesktop\$($r[0]).lnk")
    $l.TargetPath = 'conhost.exe'; $l.Arguments = "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\Windows\Setup\Scripts\Radios.ps1 $($r[1])"
    $l.WindowStyle = 7; $l.Save()
}
# WinUtil (Chris Titus Tech) in Start, so Flow Launcher finds it: type "winutil".
# Runs the latest official release from GitHub, as administrator.
$wu = Join-Path ([Environment]::GetFolderPath('Programs')) 'WinUtil (Chris Titus Tech).lnk'
$l = $wsh.CreateShortcut($wu)
$l.TargetPath = 'powershell.exe'
$l.Arguments = '-NoProfile -ExecutionPolicy Bypass -Command "irm https://github.com/ChrisTitusTech/winutil/releases/latest/download/winutil.ps1 | iex"'
$l.Description = 'Chris Titus Tech Windows Utility'; $l.WindowStyle = 7
$l.IconLocation = "$env:SystemRoot\System32\imageres.dll,109"; $l.Save()
$b = [IO.File]::ReadAllBytes($wu); $b[0x15] = $b[0x15] -bor 0x20; [IO.File]::WriteAllBytes($wu, $b)   # "Run as administrator"

# ---------------------------------------------------------------------------
# Your-account apps: Discord (Sunbird), Spotify + Spicetify
# These refuse to install as administrator, so they run in a second window as you.
# ---------------------------------------------------------------------------
Note 'Finishing Discord (Sunbird) and Spotify + Spicetify'
if ($userTask) { try {
    $taskName = $userTask
    # Their installers open windows of their own. Up to a minute more here keeps those behind the setup screen
    # instead of popping up over the new desktop; anything slower carries on in the background.
    $until = (Get-Date).AddSeconds(60)
    if ((Get-ScheduledTask -TaskName $taskName).State -eq 'Running') {
        Step "Finishing $(@(@('discord', 'spotify') | Where-Object { Extra $_ } | ForEach-Object { (Get-Culture).TextInfo.ToTitleCase($_) }) -join ' and ')" 'account'
        while ((Get-ScheduledTask -TaskName $taskName).State -eq 'Running' -and (Get-Date) -lt $until) { Start-Sleep -Seconds 1 }
    }
    if ((Get-ScheduledTask -TaskName $taskName).State -eq 'Running') { $later.User = $true }
    else { Unregister-ScheduledTask -TaskName $taskName -Confirm:$false }
    $up = Join-Path $env:LOCALAPPDATA 'userphase-problems.txt'
    if (Test-Path $up) { Get-Content $up | ForEach-Object { $failed.Add($_) } }
} catch { $failed.Add("Account apps window: $_ (run C:\Windows\Setup\Scripts\userphase.ps1 yourself)") } }

# Once more, now that Spotify is installed: keeps it out of startup
try { & 'C:\Windows\Setup\Scripts\Tune.ps1' | Out-Null } catch { }

# ---------------------------------------------------------------------------
# Done
# ---------------------------------------------------------------------------
# Flow Launcher: make sure the Minimal theme is the one in use (an app can restart Flow mid-setup and
# Flow saves its settings when it closes). Flow is closed here; it starts with the theme after the restart.
try {
    $flowSet = Join-Path $env:APPDATA 'FlowLauncher\Settings\Settings.json'
    if ((Test-Path (Join-Path $env:APPDATA 'FlowLauncher\Themes\Minimal.xaml')) -and (Test-Path $flowSet)) {
        Get-Process Flow.Launcher -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep -Milliseconds 500
        $fsj = Get-Content $flowSet -Raw | ConvertFrom-Json
        if ($fsj.Theme -ne 'Minimal') {
            $fsj | Add-Member -NotePropertyName Theme -NotePropertyValue 'Minimal' -Force
            [IO.File]::WriteAllText($flowSet, ($fsj | ConvertTo-Json -Depth 20), (New-Object System.Text.UTF8Encoding($false)))
        }
    }
} catch { $failed.Add("Flow Launcher theme: $_") }

# Windows updates keep going after the restart (Finish-Later.ps1 picks them up); they never restart the PC.
if ((Get-ScheduledTask -TaskName 'CustomWindowsUpdate' -ErrorAction SilentlyContinue).State -eq 'Running') { $later.Updates = $true }
else { Unregister-ScheduledTask -TaskName 'CustomWindowsUpdate' -Confirm:$false -ErrorAction SilentlyContinue; $later.Updates = $true }

# What was started earlier gets its last moments now, so the password is the only thing left to wait for
Step 'Finishing up' 'finish'
if ($edgeProc) { [void]$edgeProc.WaitForExit(60000) }
if ($leftoverJob) { Wait-Job $leftoverJob -Timeout 30 | Out-Null; Remove-Job $leftoverJob -Force -ErrorAction SilentlyContinue }

$pwSet = 'C:\Windows\Setup\Scripts\password.set'; $pwTyping = 'C:\Windows\Setup\Scripts\password.typing'
# Seconds left to answer the password question: 20 from now, or 20 from your last key press (the setup screen touches
# password.typing as you type), so setup never moves on halfway through a password. Three minutes at most.
function Get-PasswordSecondsLeft([datetime]$since) {
    $last = $since
    try { $t = (Get-Item $pwTyping -ErrorAction Stop).LastWriteTime; if ($t -gt $last) { $last = $t } } catch { }
    $end = $last.AddSeconds(20); if ($end -gt $since.AddMinutes(3)) { $end = $since.AddMinutes(3) }
    [int][Math]::Max(0, [Math]::Ceiling(($end - (Get-Date)).TotalSeconds))
}
if ($script:uiUp -and -not (Test-Path $pwSet)) {
    Step 'Waiting for your password' 'password'
    $since = Get-Date; $said = -1
    while (-not (Test-Path $pwSet) -and ($left = Get-PasswordSecondsLeft $since) -gt 0) {
        if ($left -ne $said) { Detail "Set one or press Skip. Your desktop opens in $left s."; $said = $left }
        Start-Sleep -Milliseconds 250
    }
}
Remove-Item $pwTyping -Force -ErrorAction SilentlyContinue
if ($pwProc -and -not $pwProc.HasExited) {
    Step 'Waiting for the password box' 'password'
    Notify 'One thing left' 'Set a password (or click Skip) in the box that is open. Your desktop opens after that.'
    Detail 'Set a password (or click Skip) in the box that is open.'
    $pwProc.WaitForExit(3 * 60 * 1000) | Out-Null
}
# Not answered: setup carries on, and asks once more at the next sign-in
if (-not (Test-Path 'C:\Windows\Setup\Scripts\password.set')) {
    if ($pwProc -and -not $pwProc.HasExited) { try { & taskkill.exe /PID $pwProc.Id /T /F | Out-Null } catch { } }
    $pwLater = 'C:\Windows\Setup\Scripts\password-later.ps1'
    Set-Content -Path $pwLater -Encoding UTF8 -Value @'
Add-Type -AssemblyName System.Windows.Forms
if (Test-Path 'C:\Windows\Setup\Scripts\password.set') { exit }
$r = [System.Windows.Forms.MessageBox]::Show("Your account has no password yet. Set one now?`n(Ctrl+Alt+Del > Change a password works any time too.)", 'Win11 Magic Install', 'YesNo', 'Question')
if ($r -eq 'Yes') { Start-Process 'ms-settings:signinoptions' }
Set-Content 'C:\Windows\Setup\Scripts\password.set' 'later'
'@
    New-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce' -Name 'PickPassword' -Force `
        -Value "powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$pwLater`"" | Out-Null
}
if (Test-Path 'C:\Windows\Setup\Scripts\password-box.err') { Get-Content 'C:\Windows\Setup\Scripts\password-box.err' | ForEach-Object { $failed.Add($_) } }
Remove-Item 'C:\Windows\Setup\Scripts\password-box.ps1', 'C:\Windows\Setup\Scripts\password-box.err' -Force -ErrorAction SilentlyContinue

# Admin prompts were answered automatically during setup only; normal Windows prompts are back from now on
$sys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
Set-ItemProperty $sys -Name ConsentPromptBehaviorAdmin -Value 5 -Type DWord
Set-ItemProperty $sys -Name PromptOnSecureDesktop -Value 1 -Type DWord

# UniGetUI can start keeping apps up to date now that setup is done
try { New-Item -ItemType File -Force -Path (Join-Path $env:LOCALAPPDATA 'UniGetUI\Configuration\AutomaticallyUpdatePackages') | Out-Null } catch { }

if (Test-Path (Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Edge\Application\msedge.exe')) {
    $failed.Add('Edge removal (it is still blocked from running; EdgeGuard retries at every sign-in)')
}
Get-ChildItem "$env:USERPROFILE\Desktop\Microsoft Edge.lnk", "$env:PUBLIC\Desktop\Microsoft Edge.lnk" -ErrorAction SilentlyContinue | Remove-Item -Force

# Everything that carries on after the restart, hidden, while you use the PC. The tiling desktop's own apps go
# on that list too if they aren't in yet (no internet or no winget during setup), and Finish-Later.ps1 then
# switches the desktop on as soon as they are.
$desk = [ordered]@{}
if (-not $useRustWm) {
    $desk['LGUG2Z.komorebi'] = 'komorebic.exe'
    $desk['LGUG2Z.whkd'] = 'whkd.exe'
}
if ($activeBar -notlike 'native-*') { $desk['AmN.yasb'] = 'yasb.exe' }
Refresh-Path
foreach ($id in $desk.Keys) {
    $have = (Get-Command $desk[$id] -ErrorAction SilentlyContinue) -or (Get-ChildItem "$env:ProgramFiles", "$env:LOCALAPPDATA\Programs", "$env:LOCALAPPDATA\FlowLauncher", "$env:LOCALAPPDATA\Microsoft\WinGet\Links" -Filter $desk[$id] -Recurse -Depth 3 -ErrorAction SilentlyContinue | Select-Object -First 1)
    if (-not $have) { $later.Apps[$id] = $apps[$id]; $later.Desktop = $true }
}
if (-not $winget -or -not $online) { $later.User = $true; Save-Later -Everything } else { Save-Later }

Step 'Opening your desktop' 'open'
if ($failed.Count -gt 0) {
    Write-Host "`nThese steps need a second look (details in C:\Windows\Setup\Scripts\firstlogon.log):" -ForegroundColor Yellow
    $failed | ForEach-Object { Write-Host "  - $_" -ForegroundColor Yellow }
    $failed | Set-Content (Join-Path ([Environment]::GetFolderPath('Desktop')) 'SETUP-PROBLEMS.txt')
} else {
    Write-Host 'Everything installed.' -ForegroundColor Green
}
Remove-Item $runsFile -Force -ErrorAction SilentlyContinue
Set-Content $doneMarker (Get-Date -Format s)      # from here the watchdog leaves setup alone
Remove-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce' -Name 'CustomSetup' -ErrorAction SilentlyContinue
# Launch chosen shell mode live immediately (default: minimal Stripped Explorer — gaming/anti-cheat safe, ~20 MB stub)
if ($shellMode -eq 'custom' -and (Test-Path 'C:\Windows\Setup\Scripts\Set-Shell.ps1')) {
    try { & 'C:\Windows\Setup\Scripts\Set-Shell.ps1' -Mode custom | Out-Host } catch { }
} else {
    if ($useRustWm) {
        if (-not (Get-Process -Name 'Win11 Magic Install WM' -ErrorAction SilentlyContinue)) {
            try { & 'C:\Windows\Setup\Scripts\Launch-AsUser.ps1' -Target 'C:\Windows\Setup\Scripts\Win11 Magic Install WM.exe' } catch { }
        }
        $barProc = if ($activeBar -like 'native-*') { 'Win11 Magic Install Bar' } else { 'yasb' }
        $barLnk = Join-Path $startup 'yasb.lnk'
        if ((Test-Path $barLnk) -and -not (Get-Process -Name $barProc -ErrorAction SilentlyContinue)) {
            try { & 'C:\Windows\Setup\Scripts\Launch-AsUser.ps1' -Target $barLnk } catch { }
        }
    } else {
        try { Start-ScheduledTask -TaskPath '\Custom\' -TaskName 'DesktopShell' -ErrorAction SilentlyContinue } catch { }
        $procMap = @{ komorebi = 'komorebi'; whkd = 'whkd'; yasb = $(if ($activeBar -like 'native-*') { 'Win11 Magic Install Bar' } else { 'yasb' }) }
        foreach ($n in 'komorebi', 'whkd', 'yasb') {
            $lnk = Join-Path $startup "$n.lnk"
            if ((Test-Path $lnk) -and -not (Get-Process -Name $procMap[$n] -ErrorAction SilentlyContinue)) {
                try { & 'C:\Windows\Setup\Scripts\Launch-AsUser.ps1' -Target $lnk } catch { }
            }
        }
    }
    $nLnk = Join-Path $startup 'notify.lnk'
    $nUp = [bool](Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue | Where-Object { $_.CommandLine -like '*Notify-Bar.ps1*' })
    if ((Test-Path $nLnk) -and -not $nUp) { try { & 'C:\Windows\Setup\Scripts\Launch-AsUser.ps1' -Target $nLnk } catch { } }
    if ($shellMode -ne 'explorer' -and (Test-Path 'C:\Windows\Setup\Scripts\Set-Shell.ps1')) {
        try { & 'C:\Windows\Setup\Scripts\Set-Shell.ps1' -Mode minimal | Out-Host } catch { }
    }
}
# The setup screen goes last, once the bar and the window manager are really there behind it. "done" makes it fade
# out by itself; it's only closed from here if it doesn't.
$wantProcs = if ($shellMode -eq 'custom') { @('Win11 Magic Install Shell') } else { @($wantWmProc, $wantBarProc) }
for ($i = 0; $i -lt 20 -and @($wantProcs | Where-Object { -not (Get-Process $_ -ErrorAction SilentlyContinue) }).Count; $i++) { Start-Sleep -Milliseconds 250 }
Start-Sleep -Milliseconds 700      # they draw themselves
$stepsDone.Add('Finished'); Save-Progress 'done'
Wait-Process -Name 'Win11 Magic Install Setup' -Timeout 8 -ErrorAction SilentlyContinue
Get-Process 'Win11 Magic Install Setup' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
# The rest of the apps start once the desktop has appeared, not while it does
try { Start-ScheduledTask -TaskName 'CustomFinishLater' -ErrorAction SilentlyContinue } catch { }
$msg = if ($failed.Count -gt 0) { "Desktop ready ($($failed.Count) note(s) in SETUP-PROBLEMS.txt). Extra apps finishing in background." } else { 'Desktop ready. Extra apps and updates are finishing silently in the background.' }
Notify 'Win11 Magic Install ready' $msg
Stop-Transcript | Out-Null
