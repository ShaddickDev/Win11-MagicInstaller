# specialize.ps1 - runs once as SYSTEM during Windows Setup (specialize pass).
# Machine-wide debloat, policies, Edge blocking and default-user settings.
# Log: C:\Windows\Setup\Scripts\specialize.log

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
Start-Transcript -Path 'C:\Windows\Setup\Scripts\specialize.log' -Append | Out-Null

function Set-Reg {
    param([string]$Path, [string]$Name, $Value, [string]$Type = 'DWord')
    try {
        if (-not (Test-Path $Path)) { New-Item -Path $Path -Force | Out-Null }
        New-ItemProperty -Path $Path -Name $Name -Value $Value -PropertyType $Type -Force | Out-Null
    } catch { Write-Warning "Set-Reg $Path\$Name failed: $_" }
}

# The motherboard's own "Recommended Installer" (MSI, ASUS Armoury Crate and others put one in the firmware,
# and Windows starts it on boot: WPBT). Off, so it never pops up; setup installs the useful parts itself.
Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' 'DisableWpbtExecution' 1

# ---------------------------------------------------------------------------
# 1. Remove preinstalled Store apps (provisioned packages) so no user gets them
# ---------------------------------------------------------------------------
$removeApps = @(
    'Clipchamp.Clipchamp'
    'Microsoft.549981C3F5F10'            # Cortana
    'Microsoft.BingNews'
    'Microsoft.BingSearch'
    'Microsoft.BingWeather'
    'Microsoft.Copilot'
    'Microsoft.Edge.GameAssist'
    'Microsoft.GamingApp'                # Xbox app (Game Bar is kept)
    'Microsoft.GetHelp'
    'Microsoft.Getstarted'
    'Microsoft.MicrosoftOfficeHub'
    'Microsoft.MicrosoftSolitaireCollection'
    'Microsoft.MicrosoftStickyNotes'
    'Microsoft.OutlookForWindows'
    'Microsoft.People'
    'Microsoft.PowerAutomateDesktop'
    'Microsoft.Todos'
    'Microsoft.Windows.DevHome'
    'Microsoft.WindowsAlarms'
    'Microsoft.WindowsCamera'
    'microsoft.windowscommunicationsapps'
    'Microsoft.WindowsFeedbackHub'
    'Microsoft.WindowsMaps'
    'Microsoft.WindowsSoundRecorder'
    'Microsoft.YourPhone'
    'Microsoft.ZuneMusic'
    'Microsoft.ZuneVideo'
    'MicrosoftCorporationII.MicrosoftFamily'
    'MicrosoftCorporationII.QuickAssist'
    'MicrosoftTeams'
    'MSTeams'
    'MicrosoftWindows.CrossDevice'
    'Microsoft.MicrosoftJournal'
    'Microsoft.StartExperiencesApp'
)
$provisioned = Get-AppxProvisionedPackage -Online
foreach ($app in $removeApps) {
    $provisioned | Where-Object DisplayName -eq $app | ForEach-Object {
        Write-Output "Removing provisioned app $($_.DisplayName)"
        Remove-AppxProvisionedPackage -Online -PackageName $_.PackageName -AllUsers -ErrorAction SilentlyContinue | Out-Null
    }
}

# Optional Windows features nobody here needs (ignored if not present on this build)
foreach ($cap in @('Browser.InternetExplorer~~~~0.0.11.0', 'MathRecognizer~~~~0.0.1.0', 'App.StepsRecorder~~~~0.0.1.0')) {
    Remove-WindowsCapability -Online -Name $cap -ErrorAction SilentlyContinue | Out-Null
}
Disable-WindowsOptionalFeature -Online -FeatureName 'Recall' -NoRestart -ErrorAction SilentlyContinue | Out-Null

# ---------------------------------------------------------------------------
# 2. No first-logon animation ("Hi", "We're getting things ready")
#    and no "Let's finish setting up your device" nag
# ---------------------------------------------------------------------------
Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' 'EnableFirstLogonAnimation' 0
# Sign-in screen shows the lock screen picture (the Nord wallpaper), sharp rather than blurred
Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' 'DisableLogonBackgroundImage' 0
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' 'DisableAcrylicBackgroundOnLogon' 1
# During setup only: admin prompts are answered automatically, so nothing stops to ask.
# firstlogon.ps1 puts the normal prompts back when it finishes.
Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' 'ConsentPromptBehaviorAdmin' 0
Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' 'PromptOnSecureDesktop' 0
Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon' 'EnableFirstLogonAnimation' 0
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\OOBE' 'DisablePrivacyExperience' 1
Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\OOBE' 'BypassNRO' 1

# ---------------------------------------------------------------------------
# 3. No suggested/sponsored apps, no "install this" entries, no web junk
# ---------------------------------------------------------------------------
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent' 'DisableWindowsConsumerFeatures' 1
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent' 'DisableConsumerAccountStateContent' 1
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent' 'DisableCloudOptimizedContent' 1
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent' 'DisableSoftLanding' 1
# Empty Start menu pins (removes the "install Spotify/Netflix/etc." placeholder tiles)
Set-Reg 'HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\Start' 'ConfigureStartPins' '{"pinnedList":[]}' 'String'
Set-Reg 'HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\Start' 'ConfigureStartPins_ProviderSet' 1
Set-Reg 'HKLM:\SOFTWARE\Microsoft\PolicyManager\current\device\Start' 'ConfigureStartPins_WinningProvider' 'B5292708-1619-419B-9923-E5D9F3925E71' 'String'
# Widgets, Chat/Teams, Copilot, web search in Start
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh' 'AllowNewsAndInterests' 0
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Chat' 'ChatIcon' 3
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot' 'TurnOffWindowsCopilot' 1
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search' 'DisableWebSearch' 1
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search' 'ConnectedSearchUseWeb' 0
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search' 'AllowCortana' 0
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI' 'DisableAIDataAnalysis' 1
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI' 'AllowRecallEnablement' 0
# OneDrive: never set up
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\OneDrive' 'DisableFileSyncNGSC' 1
# Telemetry to the minimum Pro allows, no advertising ID, no tailored experiences
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'AllowTelemetry' 1
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AdvertisingInfo' 'DisabledByGroupPolicy' 1
# Your choices from the app's "Your PC" page (written onto the stick with the answer file)
$Prof = $null; try { $Prof = Get-Content 'C:\Windows\Setup\Scripts\profile.json' -Raw -ErrorAction Stop | ConvertFrom-Json } catch { }
function Prof([string]$k, $def) { if ($Prof -and $null -ne $Prof.$k -and "$($Prof.$k)" -ne '') { $Prof.$k } else { $def } }
# Your region as the system/home region and for the welcome screen, and your time zone
Set-WinHomeLocation -GeoId ([int](Prof 'geo' 242)) -ErrorAction SilentlyContinue
Set-WinSystemLocale -SystemLocale (Prof 'locale' 'en-GB') -ErrorAction SilentlyContinue
Set-TimeZone -Id (Prof 'tz' 'GMT Standard Time') -ErrorAction SilentlyContinue
# Long paths (needed by komorebi and lots of game/mod tooling)
Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' 'LongPathsEnabled' 1

# ---------------------------------------------------------------------------
# 4. Edge: block it from ever being (re)installed, keep WebView2 updating
#    The actual uninstall happens at first logon (RemoveEdge.ps1).
# ---------------------------------------------------------------------------
$edgeUpdatePol = 'HKLM:\SOFTWARE\Policies\Microsoft\EdgeUpdate'
$edgeChannels = @{
    'Stable' = '{56EB18F8-B008-4CBD-B6D2-8C97FE7E9062}'
    'Beta'   = '{2CD8A007-E189-409D-A2C8-9AF4EF3C72AA}'
    'Dev'    = '{0D50BFEC-CD6A-4F9A-964C-C7416E3ACB10}'
    'Canary' = '{65C35B14-6C1D-4122-AC46-7148CC9D6497}'
}
foreach ($guid in $edgeChannels.Values) {
    Set-Reg $edgeUpdatePol "Install$guid" 0
    Set-Reg $edgeUpdatePol "Update$guid" 0
}
# WebView2 runtime: allowed and kept on the newest version
$webView2 = '{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'
Set-Reg $edgeUpdatePol "Install$webView2" 1
Set-Reg $edgeUpdatePol "Update$webView2" 1
Set-Reg $edgeUpdatePol 'CreateDesktopShortcutDefault' 0
Set-Reg 'HKLM:\SOFTWARE\Microsoft\EdgeUpdate' 'DoNotUpdateToEdgeWithChromium' 1
# Even if Windows Update drops msedge.exe back on disk, it can't start.
# (WebView2 uses msedgewebview2.exe, so apps that embed web UI still work.)
Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\msedge.exe' 'Debugger' 'C:\Windows\System32\cmd.exe /c exit' 'String'

# Guard task: at every sign-in, if Edge has come back, remove it again.
# (Runs elevated as the signed-in admin; the remover refuses to run as SYSTEM.)
$guardAction = New-ScheduledTaskAction -Execute 'conhost.exe' -Argument '--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\Windows\Setup\Scripts\EdgeGuard.ps1'
$guardTrigger = New-ScheduledTaskTrigger -AtLogOn
$guardPrincipal = New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-544' -RunLevel Highest
Register-ScheduledTask -TaskName 'EdgeGuard' -TaskPath '\Custom\' -Action $guardAction -Trigger $guardTrigger -Principal $guardPrincipal -Force | Out-Null

# ---------------------------------------------------------------------------
# 5. Default user profile (applies to every new account, including yours)
# ---------------------------------------------------------------------------
reg.exe load 'HKU\DefaultUser' 'C:\Users\Default\NTUSER.DAT' | Out-Null
$du = 'Registry::HKEY_USERS\DefaultUser'

# Content Delivery Manager: kills silent app installs, suggestions, tips, spotlight ads
$cdm = "$du\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager"
foreach ($n in @('ContentDeliveryAllowed', 'FeatureManagementEnabled', 'OemPreInstalledAppsEnabled', 'PreInstalledAppsEnabled',
        'PreInstalledAppsEverEnabled', 'SilentInstalledAppsEnabled', 'SoftLandingEnabled', 'SystemPaneSuggestionsEnabled',
        'RotatingLockScreenEnabled', 'RotatingLockScreenOverlayEnabled', 'SubscribedContentEnabled',
        'SubscribedContent-310093Enabled', 'SubscribedContent-338387Enabled', 'SubscribedContent-338388Enabled',
        'SubscribedContent-338389Enabled', 'SubscribedContent-338393Enabled', 'SubscribedContent-353694Enabled',
        'SubscribedContent-353696Enabled', 'SubscribedContent-353698Enabled')) {
    Set-Reg $cdm $n 0
}
Set-Reg "$du\Software\Microsoft\Windows\CurrentVersion\UserProfileEngagement" 'ScoobeSystemSettingEnabled' 0

# Explorer / taskbar / Start
$adv = "$du\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced"
Set-Reg $adv 'TaskbarAl' 0                    # left-align
Set-Reg $adv 'ShowTaskViewButton' 0
Set-Reg $adv 'TaskbarMn' 0
Set-Reg $adv 'ShowCopilotButton' 0
Set-Reg $adv 'HideFileExt' 0
Set-Reg $adv 'Hidden' 1
Set-Reg $adv 'LaunchTo' 1
Set-Reg $adv 'Start_IrisRecommendations' 0    # no app recommendations in Start
Set-Reg $adv 'Start_AccountNotifications' 0
Set-Reg $adv 'Start_TrackDocs' 0
Set-Reg $adv 'Start_TrackProgs' 0
Set-Reg "$du\Software\Microsoft\Windows\CurrentVersion\Search" 'SearchboxTaskbarMode' 0
Set-Reg "$du\Software\Policies\Microsoft\Windows\Explorer" 'DisableSearchBoxSuggestions' 1
Set-Reg "$du\Software\Policies\Microsoft\Windows\WindowsCopilot" 'TurnOffWindowsCopilot' 1
# Free the Win key combos (Win+1..9, Win+arrows etc.) for the tiling WM. Win+L and the Start menu still work.
Set-Reg "$du\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer" 'NoWinKeys' 1
# Stop Windows Snipping Tool from hijacking Print Screen (Desktop-Shell routes Print Screen straight to ShareX)
Set-Reg "$du\Control Panel\Keyboard" 'PrintScreenKeyForSnippingEnabled' 0
# Dark mode
Set-Reg "$du\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize" 'AppsUseLightTheme' 0
Set-Reg "$du\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize" 'SystemUsesLightTheme' 0
Set-Reg "$du\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize" 'EnableTransparency' 1
# Region formats and keyboard for new users come from the answer file (your region on the "Your PC" page)
# No advertising ID, no tailored experiences
Set-Reg "$du\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo" 'Enabled' 0
Set-Reg "$du\Software\Microsoft\Windows\CurrentVersion\Privacy" 'TailoredExperiencesWithDiagnosticDataEnabled' 0
# Don't start OneDrive setup for new users
Remove-ItemProperty -Path "$du\Software\Microsoft\Windows\CurrentVersion\Run" -Name 'OneDriveSetup' -ErrorAction SilentlyContinue

[GC]::Collect(); Start-Sleep -Seconds 1
reg.exe unload 'HKU\DefaultUser' | Out-Null

# Empty taskbar pins for new users
$layoutDir = 'C:\Users\Default\AppData\Local\Microsoft\Windows\Shell'
New-Item -ItemType Directory -Path $layoutDir -Force | Out-Null
@'
<?xml version="1.0" encoding="utf-8"?>
<LayoutModificationTemplate
    xmlns="http://schemas.microsoft.com/Start/2014/LayoutModification"
    xmlns:defaultlayout="http://schemas.microsoft.com/Start/2014/FullDefaultLayout"
    xmlns:start="http://schemas.microsoft.com/Start/2014/StartLayout"
    xmlns:taskbar="http://schemas.microsoft.com/Start/2014/TaskbarLayout"
    Version="1">
  <CustomTaskbarLayoutCollection PinListPlacement="Replace">
    <defaultlayout:TaskbarLayout>
      <taskbar:TaskbarPinList>
        <taskbar:DesktopApp DesktopApplicationLinkPath="#leaveempty" />
      </taskbar:TaskbarPinList>
    </defaultlayout:TaskbarLayout>
  </CustomTaskbarLayoutCollection>
</LayoutModificationTemplate>
'@ | Set-Content -Path "$layoutDir\LayoutModification.xml" -Encoding UTF8

# Copy this PC's drivers from the USB stick (Drivers\ = Wi-Fi/Bluetooth/network,
# $WinPEDriver$ = storage) so they're installed at first sign-in, before Wi-Fi is needed.
foreach ($d in (Get-PSDrive -PSProvider FileSystem)) {
    if (-not (Test-Path -LiteralPath (Join-Path $d.Root 'autounattend.xml'))) { continue }
    foreach ($name in @('Drivers', '$WinPEDriver$')) {
        $src = Join-Path $d.Root $name
        if (Test-Path -LiteralPath $src) {
            New-Item -ItemType Directory -Force -Path 'C:\Windows\Setup\Drivers' | Out-Null
            Get-ChildItem -LiteralPath $src | Copy-Item -Destination 'C:\Windows\Setup\Drivers' -Recurse -Force
            Write-Output "Copied drivers from $src"
        }
    }
    # Your own installers (Apps\ on the stick): firstlogon.ps1 installs them
    $apps = Join-Path $d.Root 'Apps'
    if (Test-Path -LiteralPath $apps) {
        New-Item -ItemType Directory -Force -Path 'C:\Windows\Setup\Apps' | Out-Null
        Get-ChildItem -LiteralPath $apps | Copy-Item -Destination 'C:\Windows\Setup\Apps' -Recurse -Force
        Write-Output "Copied custom installers from $apps"
    }
    # The Wi-Fi the USB builder saved (Wifi\*.xml): moved off the stick, imported at first sign-in, then deleted
    $wifi = Join-Path $d.Root 'Wifi'
    if (Test-Path -LiteralPath $wifi) {
        New-Item -ItemType Directory -Force -Path 'C:\Windows\Setup\Wifi' | Out-Null
        Get-ChildItem -LiteralPath $wifi -Filter *.xml | Copy-Item -Destination 'C:\Windows\Setup\Wifi' -Force
        & icacls.exe 'C:\Windows\Setup\Wifi' /inheritance:r /grant:r 'SYSTEM:(OI)(CI)F' 'Administrators:(OI)(CI)F' | Out-Null
        Remove-Item -LiteralPath $wifi -Recurse -Force -ErrorAction SilentlyContinue
        foreach ($x in Get-ChildItem 'C:\Windows\Setup\Wifi' -Filter *.xml) { netsh.exe wlan add profile filename="$($x.FullName)" user=all | Out-Null }
        Write-Output 'Saved Wi-Fi copied from the stick'
    }
    # Install them into the new system right now as well
    if (Test-Path 'C:\Windows\Setup\Drivers') {
        pnputil.exe /add-driver 'C:\Windows\Setup\Drivers\*.inf' /subdirs /install | Out-Null
    }
    break
}

# Saved Wi-Fi (copied here from the stick): known to Windows before anyone signs in
foreach ($x in Get-ChildItem 'C:\Windows\Setup\Wifi' -Filter *.xml -ErrorAction SilentlyContinue) { netsh.exe wlan add profile filename="$($x.FullName)" user=all | Out-Null }

# Build the setup screen now, so it's up the instant you're signed in (no desktop flash first)
try { & 'C:\Windows\Setup\Scripts\Build-Tools.ps1' | Out-Null } catch { }

Write-Output 'specialize.ps1 finished'
Stop-Transcript | Out-Null
