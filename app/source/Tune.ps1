# Tune.ps1 - privacy and speed settings. Runs elevated during first sign-in and again from "Repair this PC".
# Safe to run any number of times. Xbox services, Game Bar and Steam are deliberately left alone.
#   1. Telemetry off: Windows, error reporting, app compatibility data, typing/inking data, feedback
#      prompts, activity history, Chrome, PowerShell and .NET.
#   2. Lighter background: unused services and Chrome/Spotify background running off.
#   3. Snappier desktop: no minimise/fade/slide animations under komorebi's, no menu delay, fastest
#      key repeat, instant focus switching.
#   4. Gaming: fullscreen optimisations off (Game Mode and GPU scheduling are set in firstlogon).
#   5. Windows out of sight: no boot logo, Welcome text, lock-screen curtain, tips, highlights or nags.
#      Windows Update installs by itself but never restarts the PC on its own.
$ErrorActionPreference = 'Continue'
$done = New-Object System.Collections.Generic.List[string]
$skipped = New-Object System.Collections.Generic.List[string]

function Set-Reg([string]$path, [string]$name, $value, [string]$type = 'DWord') {
    try {
        if (-not (Test-Path $path)) { New-Item -Path $path -Force -ErrorAction Stop | Out-Null }
        New-ItemProperty -Path $path -Name $name -Value $value -PropertyType $type -Force -ErrorAction Stop | Out-Null
    } catch { $skipped.Add("$path\$name") }
}
function Set-Service-Start([string]$name, [string]$mode) {
    $s = Get-Service -Name $name -ErrorAction SilentlyContinue
    if (-not $s) { return }
    try {
        if ($mode -eq 'Disabled') { Stop-Service -Name $name -Force -ErrorAction SilentlyContinue }
        Set-Service -Name $name -StartupType $mode -ErrorAction Stop
        $done.Add("service $name -> $mode")
    } catch {
        # Some protected services refuse Set-Service; the registry still works
        Set-Reg "HKLM:\SYSTEM\CurrentControlSet\Services\$name" 'Start' $(if ($mode -eq 'Disabled') { 4 } else { 3 })
    }
}

# ---------------------------------------------------------------------------
# 1. Telemetry
# ---------------------------------------------------------------------------
$dc = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection'
Set-Reg $dc 'AllowTelemetry' 0                 # Pro treats 0 as "required only"; the services below stop the rest
Set-Reg $dc 'MaxTelemetryAllowed' 0
Set-Reg $dc 'AllowDeviceNameInTelemetry' 0
Set-Reg $dc 'DoNotShowFeedbackNotifications' 1
Set-Reg $dc 'LimitDiagnosticLogCollection' 1
Set-Reg $dc 'LimitDumpCollection' 1
Set-Reg $dc 'DisableOneSettingsDownloads' 1
Set-Reg $dc 'DisableTelemetryOptInChangeNotification' 1
Set-Reg $dc 'DisableTelemetryOptInSettingsUx' 1
Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\DataCollection' 'AllowTelemetry' 0
Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\DataCollection' 'MaxTelemetryAllowed' 0
# Customer Experience Improvement Program, app compatibility data, Steps Recorder, inventory
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\SQMClient\Windows' 'CEIPEnable' 0
Set-Reg 'HKLM:\SOFTWARE\Microsoft\SQMClient\Windows' 'CEIPEnable' 0
$ac = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppCompat'
Set-Reg $ac 'AITEnable' 0
Set-Reg $ac 'DisableInventory' 1
Set-Reg $ac 'DisableUAR' 1
Set-Reg $ac 'DisablePCA' 0                     # keep the compatibility assistant itself (it fixes old installers)
# Windows Error Reporting: nothing sent to Microsoft
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Error Reporting' 'Disabled' 1
Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\Windows Error Reporting' 'Disabled' 1
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\PCHealth\ErrorReporting' 'DoReport' 0
# Activity history / timeline
$sys = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'
Set-Reg $sys 'EnableActivityFeed' 0
Set-Reg $sys 'PublishUserActivities' 0
Set-Reg $sys 'UploadUserActivities' 0
# Typing and inking data, handwriting sharing
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\InputPersonalization' 'AllowInputPersonalization' 0
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\InputPersonalization' 'RestrictImplicitInkCollection' 1
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\InputPersonalization' 'RestrictImplicitTextCollection' 1
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\TabletPC' 'PreventHandwritingDataSharing' 1
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\HandwritingErrorReports' 'PreventHandwritingErrorReports' 1
# Tailored experiences, advertising ID, online speech, "find my device" style location pings stay as they are
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent' 'DisableTailoredExperiencesWithDiagnosticData' 1
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AdvertisingInfo' 'DisabledByGroupPolicy' 1
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\InputPersonalization' 'AllowInputPersonalization' 0
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Speech' 'AllowSpeechModelUpdate' 0
Set-Reg 'HKLM:\SOFTWARE\Microsoft\Speech_OneCore\Settings\OnlineSpeechPrivacy' 'HasAccepted' 0
# Diagnostic log and KMS client telemetry
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\CurrentVersion\Software Protection Platform' 'NoGenTicket' 1
Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\WMI\Autologger\AutoLogger-Diagtrack-Listener' 'Start' 0
Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\WMI\Autologger\SQMLogger' 'Start' 0
# Command-line tools: PowerShell 7 and .NET don't phone home
[Environment]::SetEnvironmentVariable('POWERSHELL_TELEMETRY_OPTOUT', '1', 'Machine')
[Environment]::SetEnvironmentVariable('DOTNET_CLI_TELEMETRY_OPTOUT', '1', 'Machine')
# Chrome: no usage stats, no background running after you close it
$gc = 'HKLM:\SOFTWARE\Policies\Google\Chrome'
Set-Reg $gc 'MetricsReportingEnabled' 0
Set-Reg $gc 'UrlKeyedAnonymizedDataCollectionEnabled' 0
Set-Reg $gc 'BackgroundModeEnabled' 0
Set-Reg $gc 'UserFeedbackAllowed' 0
Set-Reg $gc 'DeviceMetricsReportingEnabled' 0
# Downloads go straight into Downloads without asking where. Only a recommended default: Chrome's settings
# ("Ask where to save each file", "Location") still let you change it, and your choice is kept.
Set-Reg "$gc\Recommended" 'PromptForDownloadLocation' 0
Remove-ItemProperty $gc -Name 'PromptForDownloadLocation', 'DownloadDirectory' -ErrorAction SilentlyContinue   # never locked

# Every user profile on this PC (and new ones): no feedback prompts, no typing data, no tailored experiences
$userKeys = @('HKCU:')
foreach ($u in $userKeys) {
    Set-Reg "$u\Software\Microsoft\Siuf\Rules" 'NumberOfSIUFInPeriod' 0
    Remove-ItemProperty "$u\Software\Microsoft\Siuf\Rules" -Name 'PeriodInNanoSeconds' -ErrorAction SilentlyContinue
    Set-Reg "$u\Software\Microsoft\InputPersonalization" 'RestrictImplicitInkCollection' 1
    Set-Reg "$u\Software\Microsoft\InputPersonalization" 'RestrictImplicitTextCollection' 1
    Set-Reg "$u\Software\Microsoft\InputPersonalization\TrainedDataStore" 'HarvestContacts' 0
    Set-Reg "$u\Software\Microsoft\Personalization\Settings" 'AcceptedPrivacyPolicy' 0
    Set-Reg "$u\Software\Microsoft\Input\TIPC" 'Enabled' 0
    Set-Reg "$u\Software\Microsoft\Windows\CurrentVersion\Privacy" 'TailoredExperiencesWithDiagnosticDataEnabled' 0
    Set-Reg "$u\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo" 'Enabled' 0
    Set-Reg "$u\Software\Microsoft\Windows\CurrentVersion\Diagnostics\DiagTrack" 'ShowedToastAtLevel' 1
    Set-Reg "$u\Software\Policies\Microsoft\Windows\CloudContent" 'DisableTailoredExperiencesWithDiagnosticData' 1
    Set-Reg "$u\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced" 'Start_TrackProgs' 0
}

# Telemetry services
Set-Service-Start 'DiagTrack' 'Disabled'                       # Connected User Experiences and Telemetry
Set-Service-Start 'dmwappushservice' 'Disabled'                # WAP push routing for telemetry
Set-Service-Start 'diagnosticshub.standardcollector.service' 'Disabled'
Set-Service-Start 'WerSvc' 'Disabled'                          # error reports
Set-Service-Start 'wercplsupport' 'Disabled'

# Telemetry scheduled tasks
$tasks = @(
    '\Microsoft\Windows\Application Experience\Microsoft Compatibility Appraiser',
    '\Microsoft\Windows\Application Experience\Microsoft Compatibility Appraiser Exp',
    '\Microsoft\Windows\Application Experience\ProgramDataUpdater',
    '\Microsoft\Windows\Application Experience\MareBackup',
    '\Microsoft\Windows\Application Experience\PcaPatchDbTask',
    '\Microsoft\Windows\Application Experience\SdbinstMergeDbTask',
    '\Microsoft\Windows\Autochk\Proxy',
    '\Microsoft\Windows\Customer Experience Improvement Program\Consolidator',
    '\Microsoft\Windows\Customer Experience Improvement Program\UsbCeip',
    '\Microsoft\Windows\Customer Experience Improvement Program\KernelCeipTask',
    '\Microsoft\Windows\DiskDiagnostic\Microsoft-Windows-DiskDiagnosticDataCollector',
    '\Microsoft\Windows\Feedback\Siuf\DmClient',
    '\Microsoft\Windows\Feedback\Siuf\DmClientOnScenarioDownload',
    '\Microsoft\Windows\Windows Error Reporting\QueueReporting',
    '\Microsoft\Windows\PI\Sqm-Tasks',
    '\Microsoft\Windows\NetTrace\GatherNetworkInfo',
    '\Microsoft\Windows\CloudExperienceHost\CreateObjectTask',
    '\Microsoft\Windows\Flighting\FeatureConfig\UsageDataReporting',
    '\Microsoft\Windows\Flighting\OneSettings\RefreshCache',
    '\Microsoft\Windows\Maintenance\WinSAT',
    '\Microsoft\Windows\Device Information\Device',
    '\Microsoft\Windows\Device Information\Device User'
)
foreach ($t in $tasks) {
    $path = $t.Substring(0, $t.LastIndexOf('\') + 1); $name = $t.Substring($t.LastIndexOf('\') + 1)
    $task = Get-ScheduledTask -TaskPath $path -TaskName $name -ErrorAction SilentlyContinue
    if ($task -and $task.State -ne 'Disabled') {
        try { $task | Disable-ScheduledTask -ErrorAction Stop | Out-Null; $done.Add("task $name off") }
        catch { & schtasks.exe /Change /TN $t /Disable 2>$null | Out-Null }
    }
}

# ---------------------------------------------------------------------------
# 2. Lighter background
# ---------------------------------------------------------------------------
# Windows Search stays on: Flow Launcher's file search uses its index.
# Xbox services stay on (Game Bar, Xbox app sign-in).
Set-Service-Start 'SysMain' 'Disabled'                         # Superfetch: no benefit on an NVMe drive
Set-Service-Start 'Spooler' 'Manual'                           # printing still works; starts when you print
Set-Service-Start 'MapsBroker' 'Disabled'                      # offline maps downloads
Set-Service-Start 'RetailDemo' 'Disabled'
Set-Service-Start 'WpcMonSvc' 'Disabled'                       # parental controls
Set-Service-Start 'Fax' 'Disabled'
Set-Service-Start 'WMPNetworkSvc' 'Disabled'                   # Windows Media Player sharing
Set-Service-Start 'RemoteRegistry' 'Disabled'
Set-Service-Start 'PcaSvc' 'Manual'
# Spotify doesn't start with Windows (open it when you want it). Steam is left as it is.
foreach ($k in 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run') {
    Remove-ItemProperty $k -Name 'Spotify' -ErrorAction SilentlyContinue
}
$sp = Join-Path $env:APPDATA 'Spotify\prefs'
if (Test-Path $sp) {
    $p = Get-Content $sp -Raw
    $p = $p -replace '(?m)^app\.autostart-mode=.*\r?\n?', '' -replace '(?m)^app\.autostart-configured=.*\r?\n?', ''
    $p = $p.TrimEnd() + "`napp.autostart-configured=true`napp.autostart-mode=`"off`"`n"
    [IO.File]::WriteAllText($sp, $p, (New-Object System.Text.UTF8Encoding($false)))
}

# ---------------------------------------------------------------------------
# 3. Snappier desktop
# ---------------------------------------------------------------------------
$desk = 'HKCU:\Control Panel\Desktop'
Set-Reg $desk 'MenuShowDelay' '0' 'String'
Set-Reg $desk 'ForegroundLockTimeout' 0                        # focus moves instantly (komorebi, Flow, Super+arrows)
Set-Reg 'HKCU:\Control Panel\Mouse' 'MouseHoverTime' '100' 'String'
Set-Reg 'HKCU:\Control Panel\Keyboard' 'KeyboardDelay' '0' 'String'      # shortest repeat delay
Set-Reg 'HKCU:\Control Panel\Keyboard' 'KeyboardSpeed' '31' 'String'     # fastest repeat
Set-Reg 'HKCU:\Control Panel\Keyboard' 'PrintScreenKeyForSnippingEnabled' 0   # Print Screen goes straight to ShareX via Desktop-Shell
# Windows' own window animations off, so they don't stack on top of komorebi's (which stay smooth).
# No shadows under windows, menus or the pointer. Font smoothing, thumbnails and window contents while dragging stay on.
Set-Reg "$desk\WindowMetrics" 'MinAnimate' '0' 'String'   # (set live below, by where the hidden taskbar is)
# ...and switched off live too (the registry value alone only counts from the next sign-in): minimising
# no longer flies the window down to a taskbar; it just goes, right where it is.
try {
    if (-not ('Tune.Anim' -as [type])) {
        Add-Type -Namespace Tune -Name Anim -MemberDefinition @'
[StructLayout(LayoutKind.Sequential)] public struct ANIMATIONINFO { public uint cbSize; public int iMinAnimate; }
[DllImport("user32.dll", SetLastError=true)] public static extern bool SystemParametersInfo(uint a, uint b, ref ANIMATIONINFO c, uint d);
'@
    }
    # (Desktop-Shell turns it back on when the hidden taskbar sits at the top: windows then fly up into the bar)
    $top = $false
    try { $top = (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\StuckRects3').Settings[12] -eq 1 } catch { }
    $ai = New-Object Tune.Anim+ANIMATIONINFO; $ai.cbSize = 8; $ai.iMinAnimate = [int]$top
    [void][Tune.Anim]::SystemParametersInfo(0x0049, 8, [ref]$ai, 3)    # SPI_SETANIMATION, save + tell every app
} catch { }
Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects' 'VisualFXSetting' 3
Set-Reg $desk 'UserPreferencesMask' ([byte[]](0x90, 0x12, 0x03, 0x80, 0x10, 0x00, 0x00, 0x00)) 'Binary'
Set-Reg $desk 'DragFullWindows' '1' 'String'
Set-Reg $desk 'FontSmoothing' '2' 'String'
Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'TaskbarAnimations' 0
Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'ListviewAlphaSelect' 1
Set-Reg 'HKCU:\Software\Microsoft\Windows\DWM' 'EnableAeroPeek' 0
# No Windows zoom/fade when a window opens or closes: new apps appear straight in their tile, and only
# komorebi's quick slide plays
Set-Reg 'HKCU:\Software\Policies\Microsoft\Windows\DWM' 'DisallowAnimations' 1
# Snap layouts on the maximise button (hover it), but no snapping when you drag a window to a screen
# edge, no snap bar at the top and no "snap next" suggestions: komorebi does the tiling.
$adv = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
Set-Reg $desk 'WindowArrangementActive' '1' 'String'
Set-Reg $desk 'DockMoving' '0' 'String'
Set-Reg $adv 'EnableSnapAssistFlyout' 1
foreach ($n in 'EnableSnapBar', 'SnapAssist', 'EnableTaskGroups', 'JointResize', 'SnapFill', 'DITest') { Set-Reg $adv $n 0 }
# Desktop icons hidden (right-click the desktop > View > Show desktop icons brings them back)
Set-Reg $adv 'HideIcons' 1
try {
    if (-not ('Tune.Desk' -as [type])) {
        Add-Type -Namespace Tune -Name Desk -MemberDefinition @'
[DllImport("user32.dll")] public static extern System.IntPtr FindWindow(string c, string t);
[DllImport("user32.dll")] public static extern System.IntPtr FindWindowEx(System.IntPtr p, System.IntPtr a, string c, string t);
[DllImport("user32.dll")] public static extern bool IsWindowVisible(System.IntPtr h);
[DllImport("user32.dll")] public static extern System.IntPtr SendMessage(System.IntPtr h, uint m, System.IntPtr w, System.IntPtr l);
'@
    }
    # The desktop's icon view lives under Progman, or under a WorkerW window once the wallpaper has changed
    $view = [Tune.Desk]::FindWindowEx([Tune.Desk]::FindWindow('Progman', $null), [IntPtr]::Zero, 'SHELLDLL_DefView', $null)
    $w = [IntPtr]::Zero
    while ($view -eq [IntPtr]::Zero -and ($w = [Tune.Desk]::FindWindowEx([IntPtr]::Zero, $w, 'WorkerW', $null)) -ne [IntPtr]::Zero) {
        $view = [Tune.Desk]::FindWindowEx($w, [IntPtr]::Zero, 'SHELLDLL_DefView', $null)
    }
    if ($view -ne [IntPtr]::Zero) {
        $icons = [Tune.Desk]::FindWindowEx($view, [IntPtr]::Zero, 'SysListView32', $null)
        if ($icons -ne [IntPtr]::Zero -and [Tune.Desk]::IsWindowVisible($icons)) { [void][Tune.Desk]::SendMessage($view, 0x0111, [IntPtr]0x7402, [IntPtr]::Zero) }   # hide them now
    }
} catch { }
# Apply the animation and keyboard settings now, without signing out
try {
    if (-not ('Tune.Native' -as [type])) {
        Add-Type -Namespace Tune -Name Native -MemberDefinition '[DllImport("user32.dll")] public static extern bool SystemParametersInfo(uint a, uint b, IntPtr c, uint d);'
    }
    [Tune.Native]::SystemParametersInfo(0x0017, 0, [IntPtr]::Zero, 3) | Out-Null        # SPI_SETKEYBOARDDELAY 0
    [Tune.Native]::SystemParametersInfo(0x000B, 31, [IntPtr]::Zero, 3) | Out-Null       # SPI_SETKEYBOARDSPEED 31
    [Tune.Native]::SystemParametersInfo(0x1007, 0, [IntPtr]::Zero, 3) | Out-Null        # SPI_SETMENUANIMATION off
    [Tune.Native]::SystemParametersInfo(0x1013, 0, [IntPtr]::Zero, 3) | Out-Null        # SPI_SETCOMBOBOXANIMATION off
    [Tune.Native]::SystemParametersInfo(0x1015, 0, [IntPtr]::Zero, 3) | Out-Null        # SPI_SETLISTBOXSMOOTHSCROLLING off
    [Tune.Native]::SystemParametersInfo(0x1019, 0, [IntPtr]::Zero, 3) | Out-Null        # SPI_SETTOOLTIPANIMATION off
    [Tune.Native]::SystemParametersInfo(0x2001, 0, [IntPtr]::Zero, 3) | Out-Null        # SPI_SETFOREGROUNDLOCKTIMEOUT 0
    [Tune.Native]::SystemParametersInfo(0x1025, 0, [IntPtr]::Zero, 3) | Out-Null        # SPI_SETDROPSHADOW off: no shadows under windows and menus
    [Tune.Native]::SystemParametersInfo(0x101B, 0, [IntPtr]::Zero, 3) | Out-Null        # SPI_SETCURSORSHADOW off
} catch { }

# Up to 2.9.23 setup made a restart close every app after 2 seconds, also one that was asking to save your work, and
# stop services just as fast. Back to Windows' own behaviour, but only where the value is still the one setup wrote.
function Restore-ShutdownDefaults([string]$desktop, [string]$control) {
    foreach ($v in @(@('AutoEndTasks', '1'), @('WaitToKillAppTimeout', '2000'), @('HungAppTimeout', '2000'))) {
        if ("$((Get-ItemProperty -LiteralPath $desktop -ErrorAction SilentlyContinue).($v[0]))" -eq $v[1]) {
            Remove-ItemProperty -LiteralPath $desktop -Name $v[0] -Force      # not there at all is Windows' default
            $done.Add("$($v[0]) back to Windows' default")
        }
    }
    if ("$((Get-ItemProperty -LiteralPath $control -ErrorAction SilentlyContinue).WaitToKillServiceTimeout)" -eq '2000') {
        Set-ItemProperty -LiteralPath $control -Name WaitToKillServiceTimeout -Value '5000'
        $done.Add("WaitToKillServiceTimeout back to Windows' default")
    }
}
Restore-ShutdownDefaults $desk 'HKLM:\SYSTEM\CurrentControlSet\Control'

# ---------------------------------------------------------------------------
# 4. Gaming
# ---------------------------------------------------------------------------
# Fullscreen optimisations off for every game (true exclusive fullscreen, lowest latency)
$gcs = 'HKCU:\System\GameConfigStore'
Set-Reg $gcs 'GameDVR_FSEBehaviorMode' 2
Set-Reg $gcs 'GameDVR_FSEBehavior' 2
Set-Reg $gcs 'GameDVR_HonorUserFSEBehaviorMode' 1
Set-Reg $gcs 'GameDVR_DXGIHonorFSEWindowsCompatible' 1
Set-Reg $gcs 'GameDVR_EFSEFeatureFlags' 0
# Game Mode and hardware GPU scheduling on (also set in firstlogon; repeated here for Repair this PC)
Set-Reg 'HKCU:\Software\Microsoft\GameBar' 'AutoGameModeEnabled' 1
Set-Reg 'HKCU:\Software\Microsoft\GameBar' 'AllowAutoGameMode' 1
Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' 'HwSchMode' 2
# Games and media get the CPU first
$mm = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
Set-Reg $mm 'SystemResponsiveness' 10
Set-Reg "$mm\Tasks\Games" 'GPU Priority' 8
Set-Reg "$mm\Tasks\Games" 'Priority' 6
Set-Reg "$mm\Tasks\Games" 'Scheduling Category' 'High' 'String'
Set-Reg "$mm\Tasks\Games" 'SFIO Priority' 'High' 'String'

# ---------------------------------------------------------------------------
# 5. Windows stays out of sight: no Windows logo at boot, no "Welcome" text, no lock-screen
#    curtain, no tips, suggestions, search highlights, widgets or update/security nags.
#    Everything is still there when you go looking (Super+Space Start menu, Settings).
# ---------------------------------------------------------------------------
$pol = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows'
Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' 'DisableStatusMessages' 1   # no "Welcome" / "Preparing Windows"
Set-Reg "$pol\Personalization" 'NoLockScreen' 1                     # straight to the (Nord) sign-in screen, no lock-screen clock and tips
Set-Reg "$pol\Explorer" 'HideRecommendedSection' 1                   # Start menu: apps only, no "Recommended"
Set-Reg "$pol\Windows Search" 'EnableDynamicContentInWSB' 0          # no search highlights / doodles
Set-Reg "$pol\Windows Search" 'ConnectedSearchUseWeb' 0
Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\SearchSettings' 'IsDynamicSearchBoxEnabled' 0
Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' 'BingSearchEnabled' 0
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh' 'AllowNewsAndInterests' 0   # Widgets
# Windows Update: updates download and install by themselves, but the PC never restarts on its own.
# When an update needs a restart you get one notification in the bar and restart whenever it suits you.
$au = "$pol\WindowsUpdate\AU"
Set-Reg $au 'NoAutoUpdate' 0
Set-Reg $au 'AUOptions' 4                                            # download and install automatically (every day)
Set-Reg $au 'ScheduledInstallDay' 0
Set-Reg $au 'ScheduledInstallTime' 3
Set-Reg $au 'NoAutoRebootWithLoggedOnUsers' 1
Set-Reg $au 'AlwaysAutoRebootAtScheduledTime' 0
foreach ($n in 'ScheduledInstallEveryWeek', 'AlwaysAutoRebootAtScheduledTimeMinutes') { Remove-ItemProperty $au -Name $n -ErrorAction SilentlyContinue }
foreach ($n in 'SetUpdateNotificationLevel', 'UpdateNotificationLevel', 'SetComplianceDeadline', 'ConfigureDeadlineForQualityUpdates', 'ConfigureDeadlineForFeatureUpdates',
    'ConfigureDeadlineGracePeriod', 'ConfigureDeadlineGracePeriodForFeatureUpdates', 'ConfigureDeadlineNoAutoReboot', 'SetAutoRestartDeadline', 'SetEngagedRestartTransitionSchedule') {
    Remove-ItemProperty "$pol\WindowsUpdate" -Name $n -ErrorAction SilentlyContinue
}
Set-Reg "$pol\WindowsUpdate" 'SetActiveHours' 1                       # active hours 06:00-00:00 (the longest Windows allows)
Set-Reg "$pol\WindowsUpdate" 'ActiveHoursStart' 6
Set-Reg "$pol\WindowsUpdate" 'ActiveHoursEnd' 0
Set-Reg 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings' 'IsContinuousInnovationOptedIn' 0   # no "get the latest updates as soon as they're available"
Set-Reg 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings' 'RestartNotificationsAllowed2' 1     # tell you when a restart is needed, never do it for you
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender Security Center\Notifications' 'DisableEnhancedNotifications' 1   # only real threats are shown
Set-Reg 'HKCU:\Software\Policies\Microsoft\Windows\CloudContent' 'DisableWindowsSpotlightFeatures' 1
Set-Reg 'HKCU:\Software\Policies\Microsoft\Windows\CloudContent' 'DisableSpotlightCollectionOnDesktop' 1
Set-Reg 'HKCU:\Software\Policies\Microsoft\Windows\CloudContent' 'DisableTailoredExperiencesWithDiagnosticData' 1
Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\SmartActionPlatform\SmartClipboard' 'Disabled' 1   # no "suggested actions" when copying
$ce = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'
foreach ($n in 'SubscribedContentEnabled', 'SystemPaneSuggestionsEnabled', 'SoftLandingEnabled', 'RotatingLockScreenOverlayEnabled',
    'SubscribedContent-338388Enabled', 'SubscribedContent-338389Enabled', 'SubscribedContent-338393Enabled', 'SubscribedContent-353694Enabled',
    'SubscribedContent-353696Enabled', 'SubscribedContent-310093Enabled') { Set-Reg $ce $n 0 }
Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\UserProfileEngagement' 'ScoobeSystemSettingEnabled' 0   # "Let's finish setting up"
# Windows' own tip/backup/startup-app notifications (they would otherwise show up in the bar's notifications)
$ns = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Notifications\Settings'
foreach ($n in 'Windows.SystemToast.Suggested', 'Windows.SystemToast.StartupApp', 'Windows.SystemToast.BackupReminder', 'Windows.SystemToast.HelloFace') { Set-Reg "$ns\$n" 'Enabled' 0 }
# No Windows logo or spinning dots while the PC starts: just black until the sign-in screen
try {
    & bcdedit.exe /set '{current}' bootuxdisabled on 2>&1 | Out-Null
    if ($LASTEXITCODE -eq 0) { $done.Add('boot logo off') } else { $skipped.Add('boot logo (bcdedit)') }
} catch { $skipped.Add('boot logo (bcdedit)') }

"Tune: $($done.Count) changes" + $(if ($skipped.Count) { ", $($skipped.Count) settings refused: $($skipped -join '; ')" } else { '' })
