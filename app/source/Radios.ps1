# Radios.ps1 wifi|bluetooth|airplane [on|off] - switches Wi-Fi, Bluetooth or every radio (airplane mode)
# straight from the bar, with no Windows flyout or Settings page. Without on/off it toggles.
param([ValidateSet('wifi', 'bluetooth', 'airplane')][string]$What = 'wifi', [string]$To = '')
$ErrorActionPreference = 'Stop'
# Allow this to control the radios without a question (Settings > Privacy > Radios)
try {
    $cs = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\radios'
    foreach ($k in $cs, "$cs\NonPackaged") { New-Item $k -Force -ErrorAction SilentlyContinue | Out-Null; Set-ItemProperty $k -Name Value -Value 'Allow' -ErrorAction SilentlyContinue }
} catch { }

Add-Type -AssemblyName System.Runtime.WindowsRuntime
$asTask = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' } | Select-Object -First 1
function Await($op, [Type]$type) { $t = $asTask.MakeGenericMethod($type).Invoke($null, @($op)); [void]$t.Wait(10000); $t.Result }
$null = [Windows.Devices.Radios.Radio, Windows.System.Devices, ContentType = WindowsRuntime]
$null = [Windows.Devices.Radios.RadioState, Windows.System.Devices, ContentType = WindowsRuntime]
$status = [Windows.Devices.Radios.RadioAccessStatus]

[void](Await ([Windows.Devices.Radios.Radio]::RequestAccessAsync()) $status)
$radios = @(Await ([Windows.Devices.Radios.Radio]::GetRadiosAsync()) ([System.Collections.Generic.IReadOnlyList[Windows.Devices.Radios.Radio]]))
$targets = switch ($What) {
    'wifi' { @($radios | Where-Object { "$($_.Kind)" -eq 'WiFi' }) }
    'bluetooth' { @($radios | Where-Object { "$($_.Kind)" -eq 'Bluetooth' }) }
    'airplane' { @($radios | Where-Object { "$($_.Kind)" -in 'WiFi', 'Bluetooth', 'MobileBroadband' }) }
}
if (-not $targets) { exit 1 }

# airplane: if anything is on, everything goes off; otherwise everything comes back on
$anyOn = [bool]($targets | Where-Object { "$($_.State)" -eq 'On' })
$want = if ($To -eq 'on') { 'On' } elseif ($To -eq 'off') { 'Off' } elseif ($anyOn) { 'Off' } else { 'On' }
foreach ($r in $targets) { [void](Await ($r.SetStateAsync([Windows.Devices.Radios.RadioState]::$want)) $status) }
