# Sync-SignalRGB.ps1 - Syncs the active Win11 Magic Install theme palette to SignalRGB
# using a local custom HTML Canvas effect (no SignalRGB Pro required).
#   Sync-SignalRGB.ps1 -Enable           enable sync and apply current theme
#   Sync-SignalRGB.ps1 -Disable          disable sync
#   Sync-SignalRGB.ps1 -Toggle           toggle sync on/off (applies if turned on)
#   Sync-SignalRGB.ps1 -Sync             apply current theme if sync is enabled
param(
    [switch]$Sync,
    [switch]$Enable,
    [switch]$Disable,
    [switch]$Toggle,
    [string]$Background = '',
    [string]$Accent = ''
)

$ErrorActionPreference = 'SilentlyContinue'

$stateDir = Join-Path $env:USERPROFILE '.config\desktop-theme'
$flagFile = Join-Path $stateDir 'signalrgb-sync'
New-Item -ItemType Directory -Force -Path $stateDir | Out-Null

$shouldSync = $false

if ($Disable) {
    if (Test-Path -LiteralPath $flagFile) {
        Remove-Item -LiteralPath $flagFile -Force -ErrorAction SilentlyContinue
    }
    return
}
elseif ($Enable) {
    Set-Content -LiteralPath $flagFile -Value '1' -Encoding ASCII
    $shouldSync = $true
}
elseif ($Toggle) {
    if (Test-Path -LiteralPath $flagFile) {
        Remove-Item -LiteralPath $flagFile -Force -ErrorAction SilentlyContinue
        return
    }
    else {
        Set-Content -LiteralPath $flagFile -Value '1' -Encoding ASCII
        $shouldSync = $true
    }
}
elseif ($Sync -or (Test-Path -LiteralPath $flagFile)) {
    if (Test-Path -LiteralPath $flagFile) {
        $shouldSync = $true
    }
}

if (-not $shouldSync) {
    return
}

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

$effectsDir = Join-Path $env:USERPROFILE 'Documents\WhirlwindFX\Effects'
New-Item -ItemType Directory -Force -Path $effectsDir | Out-Null
$effectFile = Join-Path $effectsDir 'Win11 Magic Theme.html'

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
      phase += 0.008 * sp;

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

[System.IO.File]::WriteAllText($effectFile, $html, (New-Object System.Text.UTF8Encoding($false)))

# Locate SignalRgbLauncher.exe (preferred) or locate it alongside running SignalRgb.exe
$launcher = Join-Path $env:LOCALAPPDATA 'VortxEngine\SignalRgbLauncher.exe'
if (-not (Test-Path -LiteralPath $launcher)) {
    $launcher = $null
    $proc = Get-Process -Name 'SignalRgb' -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($proc -and $proc.Path) {
        $dir1 = Split-Path -Parent $proc.Path
        $dir2 = Split-Path -Parent $dir1
        foreach ($cand in @((Join-Path $dir1 'SignalRgbLauncher.exe'), (Join-Path $dir2 'SignalRgbLauncher.exe'))) {
            if (Test-Path -LiteralPath $cand) {
                $launcher = $cand
                break
            }
        }
    }
}

if ($launcher -and (Test-Path -LiteralPath $launcher)) {
    $bgHex = $bg.TrimStart('#')
    $acHex = $ac.TrimStart('#')
    $urlArg = "--url=`"effect/apply/Win11%20Magic%20Theme?color1=$bgHex&color2=$acHex&-silentlaunch-`""
    try {
        Start-Process -FilePath $launcher -ArgumentList $urlArg -WindowStyle Hidden | Out-Null
    }
    catch { }
}
