# Set-Weather.ps1 - the bar's weather (YASB's weather widget, data from weatherapi.com).
#   Set-Weather.ps1                      show/hide the weather in the bar depending on whether a key is set
#   Set-Weather.ps1 -Key <key> [-Location "Manchester"] [-Restart]
# weatherapi.com needs a free key (sign up at https://www.weatherapi.com/signup.aspx, it's on the dashboard).
# Without a key the weather is left out of the bar, so it never shows an error. Location defaults to
# "auto:ip" (your town, worked out by weatherapi.com from your internet connection).
# Setup also reads C:\Windows\Setup\Apps\weather.txt (line 1: key, optional line 2: town), so a key put in
# the kit's Apps folder as weather.txt is set up on a fresh install with no typing.
param([string]$Key = '', [string]$Location = '', [switch]$Restart)
$ErrorActionPreference = 'Continue'
$kit = 'C:\Windows\Setup\Apps\weather.txt'
if (-not $Key -and -not [Environment]::GetEnvironmentVariable('YASB_WEATHER_API_KEY', 'User') -and (Test-Path $kit)) {
    $l = @(Get-Content $kit | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if ($l.Count -ge 1) { $Key = $l[0] }
    if ($l.Count -ge 2 -and -not $Location) { $Location = $l[1] }
}
if ($Key) { [Environment]::SetEnvironmentVariable('YASB_WEATHER_API_KEY', $Key.Trim(), 'User'); $env:YASB_WEATHER_API_KEY = $Key.Trim() }
if ($Location) { [Environment]::SetEnvironmentVariable('YASB_WEATHER_LOCATION', $Location.Trim(), 'User') }
elseif (-not [Environment]::GetEnvironmentVariable('YASB_WEATHER_LOCATION', 'User')) { [Environment]::SetEnvironmentVariable('YASB_WEATHER_LOCATION', 'auto:ip', 'User') }
$haveKey = [bool][Environment]::GetEnvironmentVariable('YASB_WEATHER_API_KEY', 'User')

$yc = Join-Path $env:USERPROFILE '.config\yasb\config.yaml'
if (Test-Path $yc) {
    $t = [IO.File]::ReadAllText($yc)
    $nl = if ($t -match "`r`n") { "`r`n" } else { "`n" }
    $has = $t -match '(?m)^[ \t]*- weather[ \t]*# weather-slot'
    if ($haveKey -and -not $has) {
        $centerRx = '(?m)^(?<ci>[ \t]*)center:[ \t]*\r?\n(?<body>(?:(?:\k<ci>[ \t]*- .*\r?\n)|(?:\k<ci>[ \t]*#.*\r?\n)|(?:[ \t]*\r?\n))*?(?<wi>\k<ci>[ \t]*)- clock[ \t]*(?:\r?\n|$))'
        $m = [regex]::Match($t, $centerRx)
        if ($m.Success) {
            $itemIndent = $m.Groups['wi'].Value
            $prefix = $m.Value
            if (-not $prefix.EndsWith("`n")) { $prefix += $nl }
            $slot = $itemIndent + '- weather   # weather-slot' + $nl
            $t = $t.Substring(0, $m.Index) + $prefix + $slot + $t.Substring($m.Index + $m.Length)
        }
    }
    if (-not $haveKey -and $has) { $t = [regex]::Replace($t, '(?m)^[ \t]*- weather[ \t]*# weather-slot[ \t]*(?:\r?\n)?', '') }
    [IO.File]::WriteAllText($yc, $t, (New-Object System.Text.UTF8Encoding($false)))
}
if ($Restart) {
    $barLayout = (Get-Content (Join-Path $env:USERPROFILE '.config\desktop-theme\bar-layout') -ErrorAction SilentlyContinue | Select-Object -First 1)
    if ($barLayout) { $barLayout = $barLayout.Trim().ToLowerInvariant() }
    if (-not $barLayout) { $barLayout = 'shibumi-top' }
    $nativeRunning = [bool](Get-Process -Name 'Win11 Magic Install Bar' -ErrorAction SilentlyContinue)
    if ($barLayout -like 'native-*' -or $nativeRunning) {
        try {
            $ev = [System.Threading.EventWaitHandle]::OpenExisting('Local\Win11MagicBarReload')
            [void]$ev.Set()
            $ev.Dispose()
        } catch { }
    }
    if ($barLayout -notlike 'native-*') {
        # YASB reads the key when it starts, so start it again (through its own shortcut: never elevated)
        Get-Process yasb -ErrorAction SilentlyContinue | Stop-Process -Force
        Start-Sleep -Milliseconds 500
        $l = Join-Path $env:LOCALAPPDATA 'CustomDesktop\Autostart\yasb.lnk'
        if (-not (Test-Path $l)) { $l = Join-Path ([Environment]::GetFolderPath('Startup')) 'yasb.lnk' }
        if (Test-Path $l) { & "$PSScriptRoot\Launch-AsUser.ps1" -Target $l }
    }
}
if ($haveKey) { 'Weather is on.' } else { 'No weather key yet, so the weather is hidden.' }
