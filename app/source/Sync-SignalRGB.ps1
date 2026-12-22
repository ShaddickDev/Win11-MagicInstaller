# Sync-SignalRGB.ps1 - Syncs the active Win11 Magic Install theme palette to SignalRGB
# using a local custom HTML Canvas effect (no SignalRGB Pro required).
#   Sync-SignalRGB.ps1 -Enable           enable sync and apply current theme
#   Sync-SignalRGB.ps1 -Disable          disable sync
#   Sync-SignalRGB.ps1 -Toggle           toggle sync on/off (applies if turned on)
#   Sync-SignalRGB.ps1 -Sync             apply current theme if sync is enabled
#   Sync-SignalRGB.ps1 -Sync -Wait       the same, then keep the effect on until SignalRGB's first-run screens are done
# Log: ~\.config\desktop-theme\signalrgb-sync.log
param(
    [switch]$Sync,
    [switch]$Enable,
    [switch]$Disable,
    [switch]$Toggle,
    [switch]$Wait,
    [string]$Background = '',
    [string]$Accent = ''
)

$ErrorActionPreference = 'SilentlyContinue'
$effectName = 'Win11 Magic Theme'

$stateDir = Join-Path $env:USERPROFILE '.config\desktop-theme'
$flagFile = Join-Path $stateDir 'signalrgb-sync'
$logFile = Join-Path $stateDir 'signalrgb-sync.log'
New-Item -ItemType Directory -Force -Path $stateDir | Out-Null

function Write-Log([string]$text) {
    try {
        if ((Test-Path -LiteralPath $logFile) -and (Get-Item -LiteralPath $logFile).Length -gt 100KB) {
            [IO.File]::WriteAllLines($logFile, [string[]]@(Get-Content -LiteralPath $logFile -Tail 200))
        }
        [IO.File]::AppendAllText($logFile, "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')  $text`r`n")
    } catch { }
}

if ($Toggle) { if (Test-Path -LiteralPath $flagFile) { $Disable = $true } else { $Enable = $true } }
if ($Disable) {
    Remove-Item -LiteralPath $flagFile -Force -ErrorAction SilentlyContinue
    Write-Log 'Sync turned off.'
    return
}
if ($Enable) {
    Set-Content -LiteralPath $flagFile -Value 'on' -Encoding ASCII
    Write-Log 'Sync turned on.'
}
if (-not (Test-Path -LiteralPath $flagFile)) { return }

# One at a time. Picking themes quickly starts several of these: each reads the colours only once it is its turn,
# so the last one always ends on the theme that is really on.
$turn = $null
try {
    $turn = New-Object System.Threading.Mutex($false, 'Local\Win11MagicSignalRgbSync')
    try { [void]$turn.WaitOne(60000) } catch [System.Threading.AbandonedMutexException] { }
} catch { $turn = $null }

function Normalize-Hex {
    param([string]$Value, [string]$Fallback)
    if (-not $Value) { return $Fallback }
    $clean = $Value.Trim().TrimStart('#')
    if ($clean -match '^[0-9a-fA-F]{6}$') {
        return ('#' + $clean.ToLowerInvariant())
    }
    return $Fallback
}

$bg = ''
$ac = ''

if ($Background) { $bg = Normalize-Hex $Background '' }
if ($Accent) { $ac = Normalize-Hex $Accent '' }

if (-not $bg -or -not $ac) {
    $currentTheme = ''
    $curFile = Join-Path $stateDir 'current-theme'
    if (Test-Path -LiteralPath $curFile) {
        $first = Get-Content -LiteralPath $curFile -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($first) { $currentTheme = $first.Trim() }
    }

    # Base colours from themes.json for current-theme
    $themeBg = ''
    $themeAc = ''
    $themesCandidates = @(
        (Join-Path $PSScriptRoot 'themes.json'),
        (Join-Path $stateDir 'themes.json'),
        'C:\Windows\Setup\Scripts\themes.json'
    )
    $themesPath = $themesCandidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if ($themesPath -and $currentTheme) {
        try {
            $themesObj = Get-Content -LiteralPath $themesPath -Raw | ConvertFrom-Json
            $t = $themesObj.$currentTheme
            if ($t) {
                if ($t.background) { $themeBg = Normalize-Hex $t.background '' }
                if ($t.accent) { $themeAc = Normalize-Hex $t.accent '' }
            }
        }
        catch { }
    }

    # Override with live palette.json when its theme matches current-theme (or when current-theme is unset)
    $palBg = ''
    $palAc = ''
    $palFile = Join-Path $stateDir 'palette.json'
    if (Test-Path -LiteralPath $palFile) {
        try {
            $pal = Get-Content -LiteralPath $palFile -Raw | ConvertFrom-Json
            if ($pal -and (-not $currentTheme -or ($pal.theme -eq $currentTheme))) {
                if ($pal.background) { $palBg = Normalize-Hex $pal.background '' }
                if ($pal.accent) { $palAc = Normalize-Hex $pal.accent '' }
            }
        }
        catch { }
    }

    if (-not $bg) {
        if ($palBg) { $bg = $palBg }
        elseif ($themeBg) { $bg = $themeBg }
        else { $bg = '#2e3440' }
    }
    if (-not $ac) {
        if ($palAc) { $ac = $palAc }
        elseif ($themeAc) { $ac = $themeAc }
        else { $ac = '#88c0d0' }
    }
}

$bg = Normalize-Hex $bg '#2e3440'
$ac = Normalize-Hex $ac '#88c0d0'

# SignalRGB looks in the real Documents folder, which OneDrive may have moved
$docs = [Environment]::GetFolderPath('MyDocuments')
if (-not $docs) { $docs = Join-Path $env:USERPROFILE 'Documents' }
$effectsDir = Join-Path $docs 'WhirlwindFX\Effects'
New-Item -ItemType Directory -Force -Path $effectsDir | Out-Null
$effectFile = Join-Path $effectsDir "$effectName.html"

$html = @"
<!DOCTYPE html>
<html>
<head>
  <title>Win11 Magic Theme</title>
  <meta description="Ambient gradient synced with the Win11 Magic Install desktop theme">
  <meta publisher="Win11 Magic Install">
  <meta property="color1" label="Background" type="color" default="$bg">
  <meta property="color2" label="Accent" type="color" default="$ac">
  <meta property="speed" label="Speed" type="number" min="1" max="10" default="3">
</head>
<body style="margin:0;padding:0;background:#000;overflow:hidden;">
  <canvas id="exCanvas" width="320" height="200"></canvas>
  <script>
    var canvas = document.getElementById("exCanvas");
    var ctx = canvas.getContext("2d");
    var phase = 0;
    var last = Date.now();

    function hexToRgb(hex, fallback) {
      if (typeof hex !== "string") return fallback;
      var s = hex.replace("#", "").trim();
      if (s.length !== 6) return fallback;
      var n = parseInt(s, 16);
      if (isNaN(n)) return fallback;
      return [(n >> 16) & 255, (n >> 8) & 255, n & 255];
    }

    function mix(a, b, t) {
      return [
        Math.round(a[0] + (b[0] - a[0]) * t),
        Math.round(a[1] + (b[1] - a[1]) * t),
        Math.round(a[2] + (b[2] - a[2]) * t)
      ];
    }

    function rgbCss(c) {
      return "rgb(" + c[0] + "," + c[1] + "," + c[2] + ")";
    }

    function render() {
      var c1 = hexToRgb(typeof color1 !== "undefined" ? color1 : "$bg", [46, 52, 64]);
      var c2 = hexToRgb(typeof color2 !== "undefined" ? color2 : "$ac", [136, 192, 208]);
      var sp = (typeof speed !== "undefined" && !isNaN(Number(speed))) ? Number(speed) : 3;
      // by the clock, not per frame: the same speed on a 60 Hz and a 280 Hz screen
      var now = Date.now();
      phase += 0.008 * sp * Math.max(0, Math.min((now - last) / 16.67, 6));
      last = now;

      var w = canvas.width;
      var h = canvas.height;
      var shift = (Math.sin(phase) + 1) * 0.5;
      var mid = mix(c1, c2, 0.35 + shift * 0.25);

      var grad = ctx.createLinearGradient(0, 0, w, h);
      grad.addColorStop(0, rgbCss(c1));
      grad.addColorStop(0.5, rgbCss(mid));
      grad.addColorStop(1, rgbCss(c2));
      ctx.fillStyle = grad;
      ctx.fillRect(0, 0, w, h);

      var gx = w * (0.25 + 0.5 * ((Math.cos(phase * 0.7) + 1) * 0.5));
      var gy = h * (0.3 + 0.4 * shift);
      var rad = ctx.createRadialGradient(gx, gy, 10, gx, gy, w * 0.75);
      rad.addColorStop(0, "rgba(" + c2[0] + "," + c2[1] + "," + c2[2] + ",0.55)");
      rad.addColorStop(1, "rgba(" + c1[0] + "," + c1[1] + "," + c1[2] + ",0)");
      ctx.fillStyle = rad;
      ctx.fillRect(0, 0, w, h);

      window.requestAnimationFrame(render);
    }

    window.requestAnimationFrame(render);
  </script>
</body>
</html>
"@

# SignalRGB reads an effect's code when it starts and keeps running that copy, so it has to be restarted once when the
# code is newer than the running SignalRGB (an update, or the first time). Colours don't count: they go by URL.
$codeFile = Join-Path $stateDir 'signalrgb-effect'
$sha = [System.Security.Cryptography.SHA256]::Create()
$code = [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($html.Replace($bg, '').Replace($ac, '')))).Replace('-', '')
$known = @(Get-Content -LiteralPath $codeFile -ErrorAction SilentlyContinue)      # code, when it was written, colours last sent
$codeSince = [long]0
if (-not (Test-Path -LiteralPath $effectFile) -or $known[0] -ne $code -or -not [long]::TryParse([string]$known[1], [ref]$codeSince)) {
    $codeSince = [DateTime]::UtcNow.Ticks
    $known = @()
}
function Save-Known([string]$sent) {
    try { [IO.File]::WriteAllLines($codeFile, [string[]]@($code, [string]$codeSince, $sent)) } catch { }
}
Save-Known ([string]$known[2])
try { [System.IO.File]::WriteAllText($effectFile, $html, (New-Object System.Text.UTF8Encoding($false))) }
catch { Write-Log "Could not write ${effectFile}: $_" }

function Get-SignalRgb { Get-Process -Name 'SignalRgb' -ErrorAction SilentlyContinue | Select-Object -First 1 }

# Locate SignalRgbLauncher.exe (preferred) or locate it alongside running SignalRgb.exe
function Find-Launcher {
    $l = Join-Path $env:LOCALAPPDATA 'VortxEngine\SignalRgbLauncher.exe'
    if (Test-Path -LiteralPath $l) { return $l }
    $proc = Get-SignalRgb
    if ($proc -and $proc.Path) {
        $dir1 = Split-Path -Parent $proc.Path
        foreach ($d in $dir1, (Split-Path -Parent $dir1)) {
            $l = Join-Path $d 'SignalRgbLauncher.exe'
            if (Test-Path -LiteralPath $l) { return $l }
        }
    }
}

# The effect SignalRGB is showing now ('' when it can't be read)
function Get-CurrentEffect {
    [string](Get-ItemProperty 'HKCU:\Software\WhirlwindFX\SignalRgb\effects\selected' -ErrorAction SilentlyContinue).name
}

function Send-Effect {
    $urlArg = "--url=`"effect/apply/$([uri]::EscapeDataString($effectName))?color1=$($bg.TrimStart('#'))&color2=$($ac.TrimStart('#'))&-silentlaunch-`""
    try {
        # As you, never elevated: setup runs this as administrator, and SignalRGB would inherit that
        $asUser = Join-Path $PSScriptRoot 'Launch-AsUser.ps1'
        if (Test-Path -LiteralPath $asUser) { & $asUser -Target $launcher -Arguments $urlArg | Out-Null }
        else { Start-Process -FilePath $launcher -ArgumentList $urlArg -WindowStyle Hidden -ErrorAction Stop | Out-Null }
        Write-Log "Sent $bg / $ac to SignalRGB."
    }
    catch { Write-Log "Could not start ${launcher}: $_" }
}

$launcher = Find-Launcher
if (-not $launcher) {
    Write-Log 'SignalRGB is not installed. The effect is saved and is used once it is.'
}
else {
    $running = [bool](Get-SignalRgb)
    $restart = $false
    if ($running) {
        $started = (Get-SignalRgb).StartTime
        $restart = if ($started) { $started.ToUniversalTime().Ticks -lt $codeSince } else { -not $known }
    }
    if ($restart) {
        Write-Log 'The effect is new or was updated: restarting SignalRGB once so it loads it.'
        Get-Process -Name 'SignalRgb' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
        for ($i = 0; $i -lt 20 -and (Get-SignalRgb); $i++) { Start-Sleep -Milliseconds 250 }
        $running = [bool](Get-SignalRgb)
        if ($running) { Write-Log 'SignalRGB could not be closed. Restart it once yourself to load the effect.' }
    }
    # Sending it again starts the effect over, which shows as a blink: not when these colours are already on
    if ($running -and -not $Enable -and $known[2] -eq "$bg $ac" -and (Get-CurrentEffect) -eq $effectName) {
        Write-Log "$bg / $ac is already on."
    }
    else { Send-Effect; Save-Known "$bg $ac" }
    if (-not $running) {
        # It was starting up, and may have missed that: send it once more when it is ready
        for ($i = 0; $i -lt 60 -and -not (Get-SignalRgb); $i++) { Start-Sleep -Milliseconds 500 }
        if (Get-SignalRgb) { Start-Sleep -Seconds 8; Send-Effect }
        else { Write-Log 'SignalRGB did not start.' }
    }
}
if ($turn) { try { $turn.ReleaseMutex() } catch { } }

# Fresh install: SignalRGB's welcome screens hold the request back and then pick an effect of their own. For up to
# 15 minutes, put ours back whenever another one shows, until it has stayed on for a minute.
if ($Wait -and $launcher) {
    $kept = 0
    for ($i = 0; $i -lt 90 -and $kept -lt 6; $i++) {
        Start-Sleep -Seconds 10
        if (-not (Test-Path -LiteralPath $flagFile)) { break }       # turned off meanwhile
        $shown = Get-CurrentEffect
        if ($shown -eq $effectName) { $kept++; continue }
        $kept = 0
        if (-not $shown -and $i % 6 -ne 5) { continue }               # nothing picked yet: once a minute is enough
        # through a normal sync, so it uses the colours of the theme that is on by now
        if (Get-SignalRgb) { & $PSCommandPath -Sync }
    }
    Write-Log "First-run wait finished; SignalRGB shows '$(Get-CurrentEffect)'."
}
