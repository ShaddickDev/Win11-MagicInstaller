# Setup-Extras.ps1 - extras that run at first sign-in and again from "Update this PC":
#   - Clipboard history: the launcher's Clipboard+ plugin, opened with Super+Ctrl+V
#   - Instant file search: Everything (as a service) powering the launcher's file search
#   - Screenshots: ShareX picks an area, copies + saves it, click the preview to edit (never uploads)
# Installs Everything and ShareX if they're missing. Problems are returned as "PROBLEM: ..." lines.
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
$failed = [System.Collections.Generic.List[string]]::new()
$flowDir = Join-Path $env:APPDATA 'FlowLauncher\Settings'
$flowFile = Join-Path $flowDir 'Settings.json'
$winget = (Get-Command winget.exe -ErrorAction SilentlyContinue).Source
if (-not $winget) { $winget = "$env:LOCALAPPDATA\Microsoft\WindowsApps\winget.exe" }
foreach ($id in @(@('voidtools.Everything', "$env:ProgramFiles\Everything\Everything.exe"), @('ShareX.ShareX', "$env:ProgramFiles\ShareX\ShareX.exe"))) {
    if (-not (Test-Path $id[1]) -and (Test-Path $winget)) {
        & $winget install --id $id[0] --exact --source winget --silent --accept-package-agreements --accept-source-agreements --disable-interactivity | Out-Null
    }
}
# The launcher rewrites its settings when it closes, so close it while they change (started again below)
$flowWasOn = [bool](Get-Process Flow.Launcher -ErrorAction SilentlyContinue)
Get-Process Flow.Launcher -ErrorAction SilentlyContinue | Stop-Process -Force
if (Test-Path $flowFile) {
try {
    $fs = Get-Content $flowFile -Raw | ConvertFrom-Json
    $fs | Add-Member -NotePropertyName CustomPluginHotkeys -NotePropertyValue @([pscustomobject]@{ Hotkey = 'Ctrl + Alt + Shift + V'; ActionKeyword = 'cbp ' }) -Force
    [IO.File]::WriteAllText($flowFile, ($fs | ConvertTo-Json -Depth 20), (New-Object System.Text.UTF8Encoding($false)))
    $exDir = Join-Path $flowDir 'Plugins\Flow.Launcher.Plugin.Explorer'
    New-Item -ItemType Directory -Force -Path $exDir | Out-Null
    $exFile = Join-Path $exDir 'Settings.json'
    $ex = if (Test-Path $exFile) { Get-Content $exFile -Raw | ConvertFrom-Json } else { [pscustomobject]@{} }
    foreach ($k in 'IndexSearchEngine', 'PathEnumerationEngine') { $ex | Add-Member -NotePropertyName $k -NotePropertyValue 1 -Force }   # 1 = Everything
    $ex | Add-Member -NotePropertyName EverythingInstalledPath -NotePropertyValue "$env:ProgramFiles\Everything\Everything.exe" -Force
    [IO.File]::WriteAllText($exFile, ($ex | ConvertTo-Json -Depth 10), (New-Object System.Text.UTF8Encoding($false)))
    # Clipboard+ from the launcher's own plugin list (same file its plugin store uses)
    $plugDir = Join-Path $env:APPDATA 'FlowLauncher\Plugins'
    if (-not (Get-ChildItem $plugDir -Directory -Filter 'Clipboard*' -ErrorAction SilentlyContinue)) {
        $list = Invoke-RestMethod -UseBasicParsing 'https://raw.githubusercontent.com/Flow-Launcher/Flow.Launcher.PluginsManifest/plugin_api_v2/plugins.json'
        $cb = $list | Where-Object ID -eq 'ff9385ec-0e95-452f-bef2-62456f66fe0f' | Select-Object -First 1
        if ($cb -and $cb.UrlDownload -like 'https://github.com/*') {
            $zip = Join-Path $env:TEMP 'clipboardplus.zip'
            Invoke-WebRequest -UseBasicParsing $cb.UrlDownload -OutFile $zip
            $dest = Join-Path $plugDir "Clipboard+-$($cb.Version)"
            New-Item -ItemType Directory -Force -Path $dest | Out-Null
            Expand-Archive $zip $dest -Force; Remove-Item $zip -Force
            # some releases wrap everything in one folder
            $inner = Get-ChildItem $dest -Directory | Where-Object { Test-Path (Join-Path $_.FullName 'plugin.json') } | Select-Object -First 1
            if (-not (Test-Path (Join-Path $dest 'plugin.json')) -and $inner) { Get-ChildItem $inner.FullName | Move-Item -Destination $dest -Force; Remove-Item $inner.FullName -Recurse -Force }
        } else { $failed.Add('Clipboard history plugin: not found in the launcher plugin list') }
    }
} catch { $failed.Add("Launcher extras (clipboard history / file search): $_") }

}

# Everything runs as a service, so file search is instant from the first sign-in (no window, no admin prompt)
$evExe = "$env:ProgramFiles\Everything\Everything.exe"
if (Test-Path $evExe) {
    try {
        & $evExe -install-service | Out-Null
        $evIni = Join-Path $env:APPDATA 'Everything\Everything.ini'
        if (-not (Test-Path $evIni)) {
            New-Item -ItemType Directory -Force -Path (Split-Path $evIni) | Out-Null
            Set-Content $evIni "[Everything]`r`nshow_tray_icon=0`r`nrun_in_background=1`r`ncheck_for_updates_on_startup=0`r`n" -Encoding ASCII
        }
    } catch { $failed.Add("Everything service: $_") }
}

# ShareX, set up the way most guides recommend: Print Screen (and Super+Shift+S) picks an area, the shot
# is copied and saved to Pictures\Screenshots as PNG, and a small preview pops up in the corner: click it
# to draw/blur/crop, right-click to close. No sounds, no update nags, and uploading is switched off
# completely, so nothing ever leaves the PC. Applied once; your own changes in ShareX are kept after that.
try {
    Set-ItemProperty 'HKCU:\Control Panel\Keyboard' -Name PrintScreenKeyForSnippingEnabled -Value 0 -Type DWord   # Print Screen is ours, not Snipping Tool's
    try {
        New-Item 'HKLM:\SOFTWARE\ShareX' -Force | Out-Null
        foreach ($n in 'DisableUpload', 'DisableUpdateCheck') { New-ItemProperty 'HKLM:\SOFTWARE\ShareX' -Name $n -Value 1 -PropertyType DWord -Force | Out-Null }
    } catch { }
    $sxDir = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'ShareX'
    New-Item -ItemType Directory -Force -Path $sxDir | Out-Null
    $shots = Join-Path ([Environment]::GetFolderPath('MyPictures')) 'Screenshots'
    New-Item -ItemType Directory -Force -Path $shots | Out-Null
    $marker = Join-Path $sxDir '.win11custom-defaults'
    if (-not (Test-Path $marker)) {
        # ShareX saves its settings when it closes, so it's closed while they're written (started again below)
        Get-Process ShareX -ErrorAction SilentlyContinue | Stop-Process -Force; Start-Sleep -Milliseconds 500
        $app = [ordered]@{
            ApplicationVersion = '99.0.0'     # tells ShareX this isn't its first run (no welcome window)
            DefaultTaskSettings = [ordered]@{
                AfterCaptureJob = 'CopyImageToClipboard, SaveImageToFile'
                AfterUploadJob = 'None'
                GeneralSettings = [ordered]@{
                    PlaySoundAfterCapture = $false; PlaySoundAfterUpload = $false; PlaySoundAfterAction = $false
                    ShowToastNotificationAfterTaskCompleted = $true; ToastWindowDuration = 4.0; ToastWindowPlacement = 'BottomRight'
                    ToastWindowLeftClickAction = 'AnnotateImage'; ToastWindowRightClickAction = 'CloseNotification'; ToastWindowMiddleClickAction = 'OpenFolder'
                    DisableNotificationsOnFullscreen = $true
                }
                ImageSettings = [ordered]@{ ImageFormat = 'PNG' }
                CaptureSettings = [ordered]@{ ShowCursor = $false; CaptureShadow = $false }
                UploadSettings = [ordered]@{ NameFormatPattern = 'Screenshot %y-%mo-%d %h.%mi.%s'; NameFormatPatternActiveWindow = '%pn %y-%mo-%d %h.%mi.%s' }
            }
            ShowTray = $true; SilentRun = $true; FirstTimeMinimizeToTray = $false; AutoCheckUpdate = $false
            TrayLeftClickAction = 'RectangleRegion'
            UseCustomScreenshotsPath = $true; CustomScreenshotsPath = $shots
            DisableUpload = $true
        }
        [IO.File]::WriteAllText((Join-Path $sxDir 'ApplicationConfig.json'), ($app | ConvertTo-Json -Depth 6), (New-Object System.Text.UTF8Encoding($false)))
        # No ShareX hotkeys of its own: the keyboard shortcuts (whkd) start its area capture
        [IO.File]::WriteAllText((Join-Path $sxDir 'HotkeysConfig.json'), '{ "Hotkeys": [] }', (New-Object System.Text.UTF8Encoding($false)))
        Set-Content $marker 'ShareX defaults applied by Win11 Magic Install setup'
    }
} catch { $failed.Add("ShareX settings: $_") }

# Start the background helpers that were just installed, and the launcher again
foreach ($n in 'everything', 'sharex', 'flow') {
    $l = Join-Path $env:LOCALAPPDATA "CustomDesktop\Autostart\$n.lnk"
    if ($n -eq 'flow' -and -not $flowWasOn) { continue }
    if ((Test-Path $l) -and -not (Get-Process ($(@{ everything = 'Everything'; sharex = 'ShareX'; flow = 'Flow.Launcher' })[$n]) -ErrorAction SilentlyContinue)) { & 'C:\Windows\Setup\Scripts\Launch-AsUser.ps1' -Target $l }
}
$failed | ForEach-Object { "PROBLEM: $_" }
