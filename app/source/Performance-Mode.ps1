# Performance-Mode.ps1 - switch Ultimate Performance on or off at any time.
#   Performance-Mode.ps1          toggle
#   Performance-Mode.ps1 on|off   force
# "off" goes back to Windows' normal Balanced plan (Settings > System > Power works again).
param([ValidateSet('on', 'off', 'toggle')][string]$Mode = 'toggle')

$balanced = '381b4222-f694-41f0-9685-ff5bb260df2e'
$template = 'e9a42b02-d5df-448d-aa00-03f14749eb61'   # Microsoft's hidden Ultimate Performance template

function Get-UltimateGuid {
    $line = powercfg /list | Select-String -Pattern 'Ultimate Performance' | Select-Object -First 1
    if ($line -and ($line.Line -match '([0-9a-f]{8}-[0-9a-f-]{27})')) { return $Matches[1] }
    $out = powercfg /duplicatescheme $template
    if ($out -match '([0-9a-f]{8}-[0-9a-f-]{27})') { return $Matches[1] }
    return $null
}

$active = (powercfg /getactivescheme) -join ' '
$ultimate = Get-UltimateGuid
if (-not $ultimate) { Write-Host 'Ultimate Performance is not available on this PC.' -ForegroundColor Red; exit 1 }
$isOn = $active -match $ultimate
if ($Mode -eq 'toggle') { $Mode = if ($isOn) { 'off' } else { 'on' } }

if ($Mode -eq 'on') { powercfg /setactive $ultimate; $msg = 'Ultimate Performance: ON' }
else { powercfg /setactive $balanced; $msg = 'Ultimate Performance: OFF (Balanced)' }
Write-Host $msg
try {
    Add-Type -AssemblyName System.Windows.Forms
    $n = New-Object System.Windows.Forms.NotifyIcon
    $n.Icon = [System.Drawing.SystemIcons]::Information; $n.Visible = $true
    $n.ShowBalloonTip(2500, 'Power mode', $msg, 'Info'); Start-Sleep -Seconds 3; $n.Dispose()
} catch { }
