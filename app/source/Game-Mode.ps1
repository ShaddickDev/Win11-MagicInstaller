# Game-Mode.ps1 on|off - started by Desktop-Shell when a full-screen game (or full-screen app) starts and stops.
#   on : pauses komorebi tiling and hides the bar, so nothing redraws or steals focus while you play
#   off: brings both back exactly as they were
# Only undoes what it did itself: if you had paused tiling yourself, it stays paused.
param([ValidateSet('on', 'off')][string]$Mode = 'on')
$ErrorActionPreference = 'SilentlyContinue'
$flag = Join-Path $env:TEMP 'desktop-game-mode'
$barHidden = Join-Path $env:LOCALAPPDATA 'CustomDesktop\bar-hidden'
$barHiddenDir = Split-Path -Parent $barHidden
$kc = (Get-Command komorebic.exe -ErrorAction SilentlyContinue).Source
if (-not $kc) { $kc = "$env:ProgramFiles\komorebi\bin\komorebic.exe" }
$yc = (Get-Command yasbc.exe -ErrorAction SilentlyContinue).Source
if (-not $yc) { $yc = @("$env:ProgramFiles\YASB\yasbc.exe", "$env:LOCALAPPDATA\Programs\YASB\yasbc.exe") | Where-Object { Test-Path $_ } | Select-Object -First 1 }
$yasbRunning = [bool](Get-Process -Name 'yasb' -ErrorAction SilentlyContinue)

function Paused { try { return [bool]((& $kc state | Out-String | ConvertFrom-Json).is_paused) } catch { return $false } }

if ($Mode -eq 'on') {
    if (Test-Path $flag) { exit }
    $didPause = -not (Paused)
    $didHideBar = -not (Test-Path $barHidden)
    if ($didPause -and (Test-Path $kc)) { & $kc toggle-pause | Out-Null }
    if ($didHideBar) {
        if ($yc -and $yasbRunning) { & $yc hide-bar | Out-Null }
        if (-not (Test-Path $barHiddenDir)) { New-Item -ItemType Directory -Force -Path $barHiddenDir | Out-Null }
        Set-Content -Path $barHidden -Value 'game-mode' -Encoding UTF8
    }
    $pauseTag = if ($didPause) { 'paused' } else { 'kept' }
    $barTag = if ($didHideBar) { 'hid-bar' } else { 'kept-bar' }
    Set-Content $flag "$pauseTag|$barTag"
} else {
    if (-not (Test-Path $flag)) { exit }
    $what = (Get-Content $flag -Raw).Trim()
    $parts = $what -split '\|'
    $didPause = ($parts[0] -eq 'paused')
    $didHideBar = ($parts.Count -gt 1 -and $parts[1] -eq 'hid-bar')
    if ($didPause -and (Paused) -and (Test-Path $kc)) { & $kc toggle-pause | Out-Null }
    $reason = ''
    if (Test-Path $barHidden) {
        try { $reason = (Get-Content $barHidden -Raw).Trim() } catch { }
    }
    if ($didHideBar -and $reason -eq 'game-mode') {
        if ($yc -and $yasbRunning) { & $yc show-bar | Out-Null }
        Remove-Item $barHidden -Force
    }
    Remove-Item $flag -Force
}
