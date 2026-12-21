# userphase.ps1 - the parts of setup that must run as you, not as administrator
# (Spotify and Spicetify refuse to install elevated; Sunbird installs per user).
# Started by firstlogon.ps1; safe to run again.
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
try { $Host.UI.RawUI.WindowTitle = 'Setting up your apps' } catch { }
Start-Transcript -Path "$env:LOCALAPPDATA\userphase.log" -Append | Out-Null
$scripts = 'C:\Windows\Setup\Scripts'
$problems = Join-Path $env:LOCALAPPDATA 'userphase-problems.txt'
Remove-Item $problems -ErrorAction SilentlyContinue
function Step([string]$t) { Write-Host "`n==> $t" -ForegroundColor Cyan }
function Notify([string]$title, [string]$text) {
    # Small Windows notification instead of a console window
    try {
        $t = $title -replace "'", "''"; $x = $text -replace "'", "''"
        $code = "Add-Type -AssemblyName System.Windows.Forms, System.Drawing; `$n = New-Object System.Windows.Forms.NotifyIcon; `$n.Icon = [System.Drawing.SystemIcons]::Information; `$n.Visible = `$true; `$n.ShowBalloonTip(8000, '$t', '$x', 'Info'); Start-Sleep -Seconds 6; `$n.Dispose()"
        Start-Process powershell.exe -WindowStyle Hidden -ArgumentList '-NoProfile', '-EncodedCommand', ([Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($code)))
    } catch { }
}
function Problem([string]$t) { Write-Host "  $t" -ForegroundColor Yellow; Add-Content $problems $t }
function Refresh-Path { $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User') }
$winget = (Get-Command winget.exe -ErrorAction SilentlyContinue).Source
if (-not $winget) { $winget = "$env:LOCALAPPDATA\Microsoft\WindowsApps\winget.exe" }
$okCodes = @(0, -1978335189, -1978335135, -1978335215, 3010, 1641)
$Prof = $null; try { $Prof = Get-Content 'C:\Windows\Setup\Scripts\profile.json' -Raw -ErrorAction Stop | ConvertFrom-Json } catch { }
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

# ---------------------------------------------------------------- Discord (Sunbird)
# The Sunbird launcher asks which Discord build to install. Setup answers for you: it presses the
# "(recommended)" build (the one Sunbird is tested with), and Yes/OK on its follow-up questions. Its
# window and the Discord it starts stay behind the setup screen; Discord is closed again once it's in.
function Install-Sunbird([string]$url, [string]$file) {
    Step 'Installing Discord with Sunbird (recommended build)'
    try {
        $path = Join-Path $env:TEMP $file
        Invoke-WebRequest -Uri $url -OutFile $path -UseBasicParsing
        Unblock-File $path
    } catch { Problem "Discord with Sunbird could not be downloaded: $_"; return }
    Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
    $A = [System.Windows.Automation.AutomationElement]
    $T = [System.Windows.Automation.TreeScope]
    $btnCond = New-Object System.Windows.Automation.PropertyCondition($A::ControlTypeProperty, [System.Windows.Automation.ControlType]::Button)
    $proc = Start-Process -FilePath $path -PassThru
    $deadline = (Get-Date).AddMinutes(15)
    $pressed = @{}
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 700
        $pids = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -like 'sunbird*' } | ForEach-Object Id)
        if ($pids.Count -eq 0) {
            if ($proc.HasExited) { break } else { continue }
        }
        foreach ($id in $pids) {
            try {
                $cond = New-Object System.Windows.Automation.PropertyCondition($A::ProcessIdProperty, [int]$id)
                foreach ($w in @($A::RootElement.FindAll($T::Children, $cond))) {
                    $buttons = @($w.FindAll($T::Descendants, $btnCond))
                    $pick = $buttons | Where-Object { $_.Current.Name -like '*(recommended)*' } | Select-Object -First 1
                    if (-not $pick) { $pick = $buttons | Where-Object { $_.Current.Name -match '^\s*&?(Yes|OK|Install|Download)\s*$' } | Select-Object -First 1 }
                    if (-not $pick) { continue }
                    $key = "$($w.Current.NativeWindowHandle)|$($pick.Current.Name)"
                    if ($pressed[$key] -and ((Get-Date) - $pressed[$key]).TotalSeconds -lt 5) { continue }
                    Write-Host "  Sunbird: '$($w.Current.Name)' -> $($pick.Current.Name -replace '\s+', ' ')"
                    $pick.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
                    $pressed[$key] = Get-Date
                }
            } catch { }
        }
        # Done once Sunbird is installed and has started Discord
        if ((Test-Path "$env:LOCALAPPDATA\Sunbird\sunbird.exe") -and (Get-Process Discord -ErrorAction SilentlyContinue)) { Start-Sleep -Seconds 8; break }
    }
    Get-Process Discord -ErrorAction SilentlyContinue | Stop-Process -Force
    if (-not (Test-Path "$env:LOCALAPPDATA\Sunbird")) { Problem 'Discord with Sunbird did not finish installing (open Sunbird from Start to finish it).' }
}
$arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'x64' }
if ((Extra 'discord') -and -not (Test-Path "$env:LOCALAPPDATA\Sunbird")) {
    $sb = if ($arch -eq 'arm64') { 'sunbird-windows-aarch64.exe' } else { 'sunbird-windows-x86_64.exe' }
    Install-Sunbird "https://github.com/sunbird-tools/sunbird/releases/latest/download/$sb" $sb
}

# ---------------------------------------------------------------- Spotify + Spicetify
if (Extra 'spotify') {
    Step 'Installing Spotify'
    & $winget install --id Spotify.Spotify --exact --source winget --silent --accept-package-agreements --accept-source-agreements --disable-interactivity
    if ($okCodes -notcontains $LASTEXITCODE) { Problem "Spotify (winget code $LASTEXITCODE)" }
    # Spicetify (theme + Marketplace) only when it's switched on in the app's Your PC page
    $spiceOn = (-not $Prof) -or ($null -eq $Prof.extras) -or (@($Prof.extras) -contains 'spotify')
    if ($spiceOn) {
        Step 'Installing Spicetify'
        & $winget install --id Spicetify.Spicetify --exact --source winget --silent --accept-package-agreements --accept-source-agreements --disable-interactivity
        if ($okCodes -notcontains $LASTEXITCODE) { Problem "Spicetify (winget code $LASTEXITCODE)" }
        Refresh-Path
        $spice = (Get-Command spicetify.exe -ErrorAction SilentlyContinue).Source
        if (-not $spice -and (Test-Path "$env:LOCALAPPDATA\spicetify\spicetify.exe")) { $spice = "$env:LOCALAPPDATA\spicetify\spicetify.exe" }
        $spotify = "$env:APPDATA\Spotify\Spotify.exe"
        if ($spice -and (Test-Path $spotify)) {
            # Spotify has to run once before Spicetify can patch it. It runs minimised behind the setup screen
            # just until it has written its settings (no sign-in needed now: you sign in after the restart).
            if (-not (Test-Path "$env:APPDATA\Spotify\prefs")) {
                Start-Process $spotify -ArgumentList '--minimized' -WindowStyle Minimized
                $until = (Get-Date).AddSeconds(45)
                while (-not (Test-Path "$env:APPDATA\Spotify\prefs") -and (Get-Date) -lt $until) { Start-Sleep -Milliseconds 500 }
                Start-Sleep -Seconds 3
            }
            Get-Process Spotify -ErrorAction SilentlyContinue | Stop-Process -Force
            & $spice config --bypass-admin 2>&1 | Out-Null    # creates config-xpui.ini
            Step 'Installing Spicetify Marketplace'
            # Same steps as the official installer, done directly (its script stops when it isn't run by hand)
            try {
                $userData = (& $spice path userdata 2>$null | Select-Object -Last 1)
                if (-not $userData -or -not (Test-Path $userData)) { $userData = "$env:APPDATA\spicetify" }
                $mpDir = Join-Path $userData 'CustomApps\marketplace'
                $zip = Join-Path $env:TEMP 'marketplace.zip'; $unz = Join-Path $env:TEMP 'marketplace-unzip'
                Invoke-WebRequest -UseBasicParsing 'https://github.com/spicetify/marketplace/releases/latest/download/marketplace.zip' -OutFile $zip
                Remove-Item $unz, $mpDir -Recurse -Force -ErrorAction SilentlyContinue
                Expand-Archive $zip $unz -Force
                $src = Get-ChildItem $unz -Recurse -Filter 'index.js' | Select-Object -First 1
                if (-not $src) { throw 'the download had no index.js' }
                New-Item -ItemType Directory -Force -Path $mpDir | Out-Null
                Get-ChildItem $src.DirectoryName | Copy-Item -Destination $mpDir -Recurse -Force
                Remove-Item $zip, $unz -Recurse -Force -ErrorAction SilentlyContinue
                & $spice config custom_apps marketplace --bypass-admin 2>&1 | Out-Null
                & $spice config inject_css 1 replace_colors 1 --bypass-admin 2>&1 | Out-Null
            } catch { Problem "Spicetify Marketplace: $_" }
            Step 'Theming Spotify'
            $theme = (Get-Content "$env:USERPROFILE\.config\desktop-theme\current-theme" -ErrorAction SilentlyContinue | Select-Object -First 1)
            if ($theme) { $theme = "$theme".Trim() }
            if (-not $theme -and $Prof -and $Prof.theme) { $theme = "$($Prof.theme)".Trim() }
            if (-not $theme) { $theme = 'nord' }
            & powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$scripts\Set-Theme.ps1" $theme -KeepWallpaper
            & $spice backup apply 2>&1 | Out-Host
            if ($LASTEXITCODE -ne 0) { & $spice apply 2>&1 | Out-Host }
            Get-Process Spotify -ErrorAction SilentlyContinue | Stop-Process -Force    # apply restarts it; it opens after the restart instead
            $ini = Get-ChildItem "$env:APPDATA\spicetify\config-xpui.ini", "$env:LOCALAPPDATA\spicetify\config-xpui.ini" -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($ini -and -not (Select-String -Path $ini.FullName -Pattern 'custom_apps\s*=.*marketplace' -Quiet)) { Problem 'Spicetify Marketplace is not in the Spicetify settings (run: spicetify config custom_apps marketplace; spicetify apply)' }
        } else {
            Problem 'Spotify/Spicetify not found, so Spotify was not themed.'
        }
    }
}

try { Set-Content (Join-Path $env:LOCALAPPDATA 'userphase.done') (Get-Date -Format s) -ErrorAction SilentlyContinue } catch { }
Write-Host "`nApp setup finished." -ForegroundColor Green
Stop-Transcript | Out-Null
