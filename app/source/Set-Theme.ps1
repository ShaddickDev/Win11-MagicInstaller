# Set-Theme.ps1 - Theme switcher for Windows.
#   Set-Theme.ps1 tokyo-night        apply a theme (and one of its wallpapers)
#   Set-Theme.ps1 -List              list themes
#   Set-Theme.ps1 -KeepWallpaper     recolour everything for the wallpaper that's on screen now, without changing it
#                                    (Desktop-Shell runs this with -Auto whenever the wallpaper changes, from the
#                                    bar's wallpaper picker, "Next wallpaper", Windows Settings or anything else)
# Applies the palette to: komorebi borders, the YASB bar, Flow Launcher, Windows Terminal, the wallpaper,
# Windows light/dark mode and accent colour, and Spotify (Spicetify) when installed.
# Palettes are the popular community colour schemes. Like pywal on Linux, the bar, borders, launcher, terminal
# and Windows accent then take their background tint and accent colour from the wallpaper itself, so the two
# always match (the theme still decides light or dark, the text colour and the terminal's other colours).
# Turn that off with the theme dropdown's "Match bar to wallpaper" (or create ~\.config\desktop-theme\no-wallpaper-match).
param([string]$Name, [switch]$List, [switch]$NoSpotify, [switch]$KeepWallpaper, [switch]$Auto)

$ErrorActionPreference = 'Continue'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$themes = Get-Content (Join-Path $here 'themes.json') -Raw | ConvertFrom-Json
$cfg = Join-Path $env:USERPROFILE '.config'
$state = Join-Path $cfg 'desktop-theme'
New-Item -ItemType Directory -Force -Path $state | Out-Null
$matchWall = -not (Test-Path (Join-Path $state 'no-wallpaper-match'))

if ($KeepWallpaper -and -not $Name) {
    $Name = (Get-Content (Join-Path $state 'current-theme') -ErrorAction SilentlyContinue | Select-Object -First 1)
    if (-not $Name) { $Name = 'nord' }
}
if ($List -or -not $Name) {
    $themes.PSObject.Properties | ForEach-Object { '{0,-18} {1}' -f $_.Name, $_.Value.name }
    if (-not $Name) { return }
}
$t = $themes.$Name
if (-not $t) { Write-Host "No theme called '$Name'. Use -List to see them." -ForegroundColor Red; exit 1 }

function Hex([string]$c) { $c.TrimStart('#').ToLower() }
function Rgb([string]$c) { $h = Hex $c; return @([Convert]::ToInt32($h.Substring(0, 2), 16), [Convert]::ToInt32($h.Substring(2, 2), 16), [Convert]::ToInt32($h.Substring(4, 2), 16)) }
function Mix([string]$a, [string]$b, [double]$f) {
    $x = Rgb $a; $y = Rgb $b
    '#{0:x2}{1:x2}{2:x2}' -f [int]($x[0] + ($y[0] - $x[0]) * $f), [int]($x[1] + ($y[1] - $x[1]) * $f), [int]($x[2] + ($y[2] - $x[2]) * $f)
}
function ToHsl([double]$r, [double]$g, [double]$b) {
    $r /= 255; $g /= 255; $b /= 255
    $mx = [Math]::Max($r, [Math]::Max($g, $b)); $mn = [Math]::Min($r, [Math]::Min($g, $b)); $l = ($mx + $mn) / 2
    if ($mx -eq $mn) { return @(0.0, 0.0, $l) }
    $d = $mx - $mn
    $s = if ($l -gt 0.5) { $d / (2 - $mx - $mn) } else { $d / ($mx + $mn) }
    $h = if ($mx -eq $r) { ($g - $b) / $d + $(if ($g -lt $b) { 6 } else { 0 }) } elseif ($mx -eq $g) { ($b - $r) / $d + 2 } else { ($r - $g) / $d + 4 }
    return @(($h * 60), $s, $l)
}
function FromHsl([double]$h, [double]$s, [double]$l) {
    $c = (1 - [Math]::Abs(2 * $l - 1)) * $s; $hp = (($h % 360) + 360) % 360 / 60; $x = $c * (1 - [Math]::Abs($hp % 2 - 1)); $m = $l - $c / 2
    $rgb = switch ([int][Math]::Floor($hp)) { 0 { $c, $x, 0 } 1 { $x, $c, 0 } 2 { 0, $c, $x } 3 { 0, $x, $c } 4 { $x, 0, $c } default { $c, 0, $x } }
    '#{0:x2}{1:x2}{2:x2}' -f [int][Math]::Round(($rgb[0] + $m) * 255), [int][Math]::Round(($rgb[1] + $m) * 255), [int][Math]::Round(($rgb[2] + $m) * 255)
}
function Luma([string]$c) {
    $v = Rgb $c | ForEach-Object { $x = $_ / 255; if ($x -le 0.03928) { $x / 12.92 } else { [Math]::Pow(($x + 0.055) / 1.055, 2.4) } }
    0.2126 * $v[0] + 0.7152 * $v[1] + 0.0722 * $v[2]
}
function Contrast([string]$a, [string]$b) { $x = Luma $a; $y = Luma $b; ([Math]::Max($x, $y) + 0.05) / ([Math]::Min($x, $y) + 0.05) }

# The wallpaper's colours, pywal-style: shrink the picture, then take
#   tint   - the hue of its darkest third (brightest third on light themes): the bar's background
#   accent - its most common vivid hue: borders, the bar's highlights, the launcher, the Windows accent
# Returns $null for a picture that can't be read; accent is $null for a black-and-white one (the theme's is kept).
function Get-WallColours([string]$path) {
    try { $img = [System.Drawing.Image]::FromFile($path) } catch { return $null }
    try {
        $sw = 96; $sh = 54
        $bmp = New-Object System.Drawing.Bitmap $sw, $sh
        $gr = [System.Drawing.Graphics]::FromImage($bmp)
        $gr.InterpolationMode = 'HighQualityBilinear'
        $gr.DrawImage($img, 0, 0, $sw, $sh); $gr.Dispose()
    } catch { return $null } finally { $img.Dispose() }
    $px = New-Object 'System.Collections.Generic.List[double[]]'
    $bins = @{}
    for ($y = 0; $y -lt $sh; $y++) {
        for ($x = 0; $x -lt $sw; $x++) {
            $p = $bmp.GetPixel($x, $y)
            $mx = [Math]::Max($p.R, [Math]::Max($p.G, $p.B)); $mn = [Math]::Min($p.R, [Math]::Min($p.G, $p.B))
            $px.Add([double[]]@($p.R, $p.G, $p.B, (0.299 * $p.R + 0.587 * $p.G + 0.114 * $p.B)))
            $sat = if ($mx -gt 0) { ($mx - $mn) / $mx } else { 0 }; $val = $mx / 255
            if ($sat -ge 0.18 -and $val -ge 0.25) {
                $k = [int][Math]::Floor($p.GetHue() / 20) % 18; $wgt = $sat * $val
                if (-not $bins[$k]) { $bins[$k] = [double[]]@(0, 0, 0, 0) }
                $bins[$k][0] += $p.R * $wgt; $bins[$k][1] += $p.G * $wgt; $bins[$k][2] += $p.B * $wgt; $bins[$k][3] += $wgt
            }
        }
    }
    $bmp.Dispose()
    $sorted = @($px | Sort-Object { $_[3] })
    $third = [int]($sorted.Count / 3)
    $part = if ($t.light) { $sorted[($sorted.Count - $third)..($sorted.Count - 1)] } else { $sorted[0..($third - 1)] }
    $r = ($part | ForEach-Object { $_[0] } | Measure-Object -Average).Average
    $g = ($part | ForEach-Object { $_[1] } | Measure-Object -Average).Average
    $b = ($part | ForEach-Object { $_[2] } | Measure-Object -Average).Average
    $accent = $null
    $top = $bins.GetEnumerator() | Sort-Object { $_.Value[3] } -Descending | Select-Object -First 1
    if ($top -and $top.Value[3] -ge $px.Count * 0.004) {    # enough of the picture is coloured (not a black-and-white one)
        $w = $top.Value[3]; $accent = ToHsl ($top.Value[0] / $w) ($top.Value[1] / $w) ($top.Value[2] / $w)
    }
    [pscustomobject]@{ Tint = (ToHsl $r $g $b); Accent = $accent }
}

# ---------------------------------------------------------------- wallpaper
# Picked first, so the colours below can be taken from it.
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms
if (-not ('Wall.Native' -as [type])) {
    Add-Type -Namespace Wall -Name Native -MemberDefinition '[DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int SystemParametersInfo(int a, int b, string c, int d);'
}
function Set-LockScreen([string]$file) {
    # Same picture on the lock screen and the sign-in screen (Windows' own per-user lock screen API, no admin needed)
    if ($PSVersionTable.PSEdition -ne 'Desktop') { return }
    try {
        Add-Type -AssemblyName System.Runtime.WindowsRuntime
        $asTaskOp = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
            $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' } | Select-Object -First 1
        $asTaskAct = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
            $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncAction' } | Select-Object -First 1
        [void][Windows.Storage.StorageFile, Windows.Storage, ContentType = WindowsRuntime]
        [void][Windows.System.UserProfile.LockScreen, Windows.System.UserProfile, ContentType = WindowsRuntime]
        $fileTask = $asTaskOp.MakeGenericMethod([Windows.Storage.StorageFile]).Invoke($null, @([Windows.Storage.StorageFile]::GetFileFromPathAsync($file)))
        [void]$fileTask.Wait(15000)
        $setTask = $asTaskAct.Invoke($null, @([Windows.System.UserProfile.LockScreen]::SetImageFileAsync($fileTask.Result)))
        [void]$setTask.Wait(15000)
    } catch { Write-Host "Lock screen picture skipped: $_" -ForegroundColor Yellow }
}
$synced = Join-Path $state 'synced-wallpaper'
if ($KeepWallpaper) {
    # The wallpaper that's on screen now (Windows keeps a copy of it when the original isn't a plain file)
    $wall = (Get-ItemProperty 'HKCU:\Control Panel\Desktop' -Name WallPaper -ErrorAction SilentlyContinue).WallPaper
    if (-not $wall -or -not (Test-Path -LiteralPath $wall)) { $wall = Join-Path $env:APPDATA 'Microsoft\Windows\Themes\TranscodedWallpaper' }
    if (-not (Test-Path -LiteralPath $wall)) { $wall = $null }
    if ($Auto) {
        # Desktop-Shell saw the wallpaper change: nothing to do if matching is off or these colours are already on
        if (-not $matchWall -or -not $wall) { return }
        $stamp = "$Name|$wall|$((Get-Item -LiteralPath $wall).LastWriteTimeUtc.Ticks)"
        if ((Get-Content $synced -ErrorAction SilentlyContinue | Select-Object -First 1) -eq $stamp) { return }
        Set-LockScreen $wall
    }
} else {
    # A wallpaper generated in the theme's colours (part of "Next wallpaper"'s rotation)
    $screens = [System.Windows.Forms.Screen]::AllScreens
    # [int]: Measure-Object returns doubles, and New-Object then picks Bitmap(string, bool) ("Parameter is not valid")
    [int]$w = ($screens | ForEach-Object { $_.Bounds.Width } | Measure-Object -Maximum).Maximum
    [int]$h = ($screens | ForEach-Object { $_.Bounds.Height } | Measure-Object -Maximum).Maximum
    if ($w -lt 640 -or $h -lt 480) { $w = 2560; $h = 1440 }
    $bmp = New-Object System.Drawing.Bitmap -ArgumentList ([int]$w), ([int]$h)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $c = { param($hex) $v = Rgb $hex; [System.Drawing.Color]::FromArgb($v[0], $v[1], $v[2]) }
    $rect = New-Object System.Drawing.Rectangle 0, 0, $w, $h
    $grad = New-Object System.Drawing.Drawing2D.LinearGradientBrush $rect, (& $c $t.background), (& $c (Mix $t.background $t.accent 0.18)), 60
    $g.FillRectangle($grad, $rect)
    # soft accent glow, bottom right
    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $path.AddEllipse([int]($w * 0.45), [int]($h * 0.35), [int]($w * 0.9), [int]($h * 1.1))
    $glow = New-Object System.Drawing.Drawing2D.PathGradientBrush $path
    $glow.CenterColor = [System.Drawing.Color]::FromArgb(70, (& $c $t.accent))
    $glow.SurroundColors = @([System.Drawing.Color]::FromArgb(0, (& $c $t.accent)))
    $g.FillPath($glow, $path)
    $glow.Dispose(); $path.Dispose(); $grad.Dispose()
    $wall = Join-Path $state "wallpaper-$Name.png"
    $bmp.Save($wall, [System.Drawing.Imaging.ImageFormat]::Png)
    $pics = Join-Path ([Environment]::GetFolderPath('MyPictures')) 'Wallpapers'
    New-Item -ItemType Directory -Force -Path $pics | Out-Null
    Copy-Item $wall (Join-Path $pics "theme-$Name.png") -Force
    $g.Dispose(); $bmp.Dispose()
    Set-ItemProperty 'HKCU:\Control Panel\Desktop' -Name WallpaperStyle -Value '10'
    Set-ItemProperty 'HKCU:\Control Panel\Desktop' -Name TileWallpaper -Value '0'
    # Community wallpapers for this theme (e.g. nord-*.png from linuxdotexe/nordic-wallpapers) win over the generated one
    # (fetched for this theme first if there are none yet; "catppuccin-*" doesn't count "catppuccin-latte-*")
    $longer = @($themes.PSObject.Properties.Name | Where-Object { $_ -like "$Name-*" })
    $isMine = { param($f) $f.Name -like "$Name-*" -and $f.Extension -match '^\.(png|jpe?g)$' -and -not ($longer | Where-Object { $f.Name -like "$_-*" }) }
    $community = @(Get-ChildItem $pics -File -ErrorAction SilentlyContinue | Where-Object { & $isMine $_ })
    if (-not $community -and (Test-Path (Join-Path $PSScriptRoot 'Get-Wallpapers.ps1'))) {
        & (Join-Path $PSScriptRoot 'Get-Wallpapers.ps1') $Name | Out-Null
        $community = @(Get-ChildItem $pics -File -ErrorAction SilentlyContinue | Where-Object { & $isMine $_ })
    }
    if ($community) { $wall = ($community | Get-Random).FullName }
    # Marked as synced + current-theme written BEFORE changing wallpaper so Desktop-Shell's watcher matches the new theme
    Set-Content (Join-Path $state 'current-theme') $Name
    Set-Content $synced "$Name|$wall|$((Get-Item -LiteralPath $wall).LastWriteTimeUtc.Ticks)"
    [Wall.Native]::SystemParametersInfo(20, 0, $wall, 3) | Out-Null
    Set-LockScreen $wall
}

# ---------------------------------------------------------------- colours (the theme's, tinted by the wallpaper)
$bg = $t.background; $fg = $t.foreground; $ac = $t.accent
if ($matchWall -and $wall) {
    $wc = Get-WallColours $wall
    if ($wc) {
        $tb = Rgb $t.background; $base = ToHsl $tb[0] $tb[1] $tb[2]
        # Background: the theme's own lightness, in the wallpaper's hue (kept gentle, so text stays easy to read)
        $tintS = [Math]::Min($wc.Tint[1] * 1.4, 0.38)
        if ($tintS -lt 0.04) { $tintS = 0 }
        $bg = FromHsl $wc.Tint[0] $tintS $base[2]
        if ($wc.Accent) {
            $aS = [Math]::Min([Math]::Max($wc.Accent[1], 0.45), 0.85)
            $aL = if ($t.light) { [Math]::Min([Math]::Max($wc.Accent[2], 0.32), 0.48) } else { [Math]::Min([Math]::Max($wc.Accent[2], 0.6), 0.78) }
            $cand = FromHsl $wc.Accent[0] $aS $aL
            # Readable on the bar: push it lighter (darker on light themes) until it stands out from the background
            for ($i = 0; $i -lt 10 -and (Contrast $cand $bg) -lt 3.0; $i++) {
                $aL = if ($t.light) { $aL - 0.04 } else { $aL + 0.03 }
                $cand = FromHsl $wc.Accent[0] $aS ([Math]::Min([Math]::Max($aL, 0.05), 0.95))
            }
            $ac = $cand
        }
        if ((Contrast $fg $bg) -lt 4.5) { $bg = $t.background }   # never at the cost of readable text
    }
}
$surface = Mix $bg $fg 0.08
$muted = Mix $bg $fg 0.45

# ---------------------------------------------------------------- komorebi borders
$komo = Join-Path $cfg 'komorebi\komorebi.json'
if (Test-Path $komo) {
    $j = Get-Content $komo -Raw | ConvertFrom-Json
    $j.PSObject.Properties.Remove('theme')
    # Hyprland-style 2 px border: accent on the focused window, a dim grey on the others, yellow-ish on stacks (groups)
    $colours = [ordered]@{ single = $ac; stack = $(if ($t.color3) { $t.color3 } else { $ac }); monocle = $ac; floating = $ac; unfocused = (Mix $bg $fg 0.25) }
    $j | Add-Member -NotePropertyName border_width -NotePropertyValue 2 -Force
    $j | Add-Member -NotePropertyName border_offset -NotePropertyValue -1 -Force
    # Windows snap straight into place: komorebi's slide animation moves each window frame by frame,
    # which apps redraw late, so dragging and retiling looked glitchy. Off unless you turn it back on.
    if (-not (Test-Path (Join-Path $state 'keep-animations'))) {
        if ($j.animation) { $j.animation | Add-Member -NotePropertyName enabled -NotePropertyValue $false -Force }
    }   # sits on the window's edge: no see-through gap between border and app
    $j | Add-Member -NotePropertyName border_colours -NotePropertyValue $colours -Force
    # No BOM: komorebi refuses a settings file that starts with one ("expected value at line 1 column 1")
    [IO.File]::WriteAllText($komo, ($j | ConvertTo-Json -Depth 20), (New-Object System.Text.UTF8Encoding($false)))
    $komorebic = (Get-Command komorebic.exe -ErrorAction SilentlyContinue).Source
    if (-not $komorebic -and (Test-Path "$env:ProgramFiles\komorebi\bin\komorebic.exe")) { $komorebic = "$env:ProgramFiles\komorebi\bin\komorebic.exe" }
    if ($komorebic -and (Get-Process komorebi -ErrorAction SilentlyContinue)) { & $komorebic reload-configuration | Out-Null }
}

# ---------------------------------------------------------------- YASB bar (Shibumi layout, recoloured)
$yasbDir = Join-Path $cfg 'yasb'
New-Item -ItemType Directory -Force -Path $yasbDir | Out-Null
$yasbCss = Join-Path $yasbDir 'styles.css'
$shipped = 'C:\Windows\Setup\Files\yasb\styles.css'
$barLayout = (Get-Content (Join-Path $state 'bar-layout') -ErrorAction SilentlyContinue | Select-Object -First 1)
if ($barLayout) { $barLayout = $barLayout.Trim() }
try {
    $cssText = if (Test-Path $yasbCss) { [IO.File]::ReadAllText($yasbCss) } else { '' }
    if ($cssText -notmatch 'theme-colors-start' -and (Test-Path $shipped)) { $cssText = [IO.File]::ReadAllText($shipped) }
    if ($cssText -match 'theme-colors-start') {
        $vars = @"
    /* theme-colors-start (Set-Theme.ps1 rewrites this block; now: $Name) */
    --background: $bg;
    --background2: $(Mix $bg $fg 0.15);
    --accent: $ac;
    --text: $fg;
    --accentText: $bg;
    --hover: $(Mix $bg $fg 0.25);
    --mutedBG: $surface;
    --border: $(Mix $bg $fg 0.15);
    --redFlash: $($t.color1);
    --subtext: $(Mix $bg $fg 0.7);
    /* theme-colors-end */
"@
        $cssText = [regex]::Replace($cssText, '(?s)[ \t]*/\* theme-colors-start.*?theme-colors-end \*/\r?\n', ($vars -replace '\$', '$$$$') + "`n")
        [IO.File]::WriteAllText($yasbCss, $cssText, (New-Object System.Text.UTF8Encoding($false)))
    } elseif ($barLayout -notlike 'native-*') {
        Write-Host 'YASB styles.css has no colour block; bar left as it is.'
    }
} catch {
    if ($barLayout -notlike 'native-*') { Write-Host "YASB styles.css update skipped: $_" -ForegroundColor Yellow }
}

# ---------------------------------------------------------------- Windows Terminal
$scheme = [ordered]@{
    name = 'Desktop theme'; background = $bg; foreground = $fg; cursorColor = $fg; selectionBackground = (Mix $bg $ac 0.35)
    black = $t.color0; red = $t.color1; green = $t.color2; yellow = $t.color3; blue = $t.color4; purple = $t.color5; cyan = $t.color6; white = $t.color7
    brightBlack = $t.color8; brightRed = $t.color9; brightGreen = $t.color10; brightYellow = $t.color11; brightBlue = $t.color12; brightPurple = $t.color13; brightCyan = $t.color14; brightWhite = $t.color15
}
$wtDir = Join-Path $env:LOCALAPPDATA 'Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState'
New-Item -ItemType Directory -Force -Path $wtDir | Out-Null
$wtFile = Join-Path $wtDir 'settings.json'
try {
    if (Test-Path $wtFile) {
        $raw = (Get-Content $wtFile -Raw) -replace '(?m)^\s*//.*$', ''
        $wt = $raw | ConvertFrom-Json
    } else { $wt = [pscustomobject]@{} }
    $schemes = @(@($wt.schemes) | Where-Object { $_ -and $_.name -ne 'Desktop theme' }) + [pscustomobject]$scheme
    $wt | Add-Member -NotePropertyName schemes -NotePropertyValue $schemes -Force
    if (-not $wt.profiles) { $wt | Add-Member -NotePropertyName profiles -NotePropertyValue ([pscustomobject]@{}) -Force }
    if ($wt.profiles -is [array]) { $wt.profiles = [pscustomobject]@{ list = $wt.profiles } }
    if (-not $wt.profiles.defaults) { $wt.profiles | Add-Member -NotePropertyName defaults -NotePropertyValue ([pscustomobject]@{}) -Force }
    $wt.profiles.defaults | Add-Member -NotePropertyName colorScheme -NotePropertyValue 'Desktop theme' -Force
    $font = [pscustomobject]@{ face = 'JetBrainsMono Nerd Font'; size = 11 }
    $wt.profiles.defaults | Add-Member -NotePropertyName font -NotePropertyValue $font -Force
    $wt.profiles.defaults | Add-Member -NotePropertyName opacity -NotePropertyValue 95 -Force
    $wt.profiles.defaults | Add-Member -NotePropertyName padding -NotePropertyValue '12' -Force
    [IO.File]::WriteAllText($wtFile, ($wt | ConvertTo-Json -Depth 20), (New-Object System.Text.UTF8Encoding($false)))
} catch { Write-Host "Windows Terminal theme skipped: $_" -ForegroundColor Yellow }

# ---------------------------------------------------------------- Flow Launcher (the launcher on Super)
# A minimal launcher: a plain box with a 2 px accent border, a big search line,
# app icons with one-line names (no subtitles), the picked row lightly shaded with its name in the accent colour.
$flowThemes = Join-Path $env:APPDATA 'FlowLauncher\Themes'
New-Item -ItemType Directory -Force -Path $flowThemes | Out-Null
$fBg = '#F2' + (Hex $bg); $fSel = Mix $bg $fg 0.07; $fMuted = Mix $bg $fg 0.4
$xaml = @"
<?xml version="1.0" encoding="UTF-8"?>
<!-- Written by Set-Theme.ps1 ($Name). Minimal launcher. -->
<ResourceDictionary xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" xmlns:system="clr-namespace:System;assembly=mscorlib">
    <ResourceDictionary.MergedDictionaries>
        <ResourceDictionary Source="pack://application:,,,/Themes/Base.xaml" />
    </ResourceDictionary.MergedDictionaries>
    <CornerRadius x:Key="ItemRadius">0</CornerRadius>
    <Thickness x:Key="ItemMargin">0</Thickness>
    <Thickness x:Key="ResultMargin">10 0 10 10</Thickness>
    <system:Double x:Key="ResultItemHeight">50</system:Double>
    <Style x:Key="WindowRadius" TargetType="{x:Type Border}"><Setter Property="CornerRadius" Value="0" /></Style>
    <Style x:Key="WindowBorderStyle" BasedOn="{StaticResource BaseWindowBorderStyle}" TargetType="{x:Type Border}">
        <Setter Property="Background" Value="$fBg" />
        <Setter Property="BorderBrush" Value="$ac" />
        <Setter Property="BorderThickness" Value="2" />
        <Setter Property="CornerRadius" Value="0" />
        <Setter Property="Padding" Value="10 10 10 0" />
    </Style>
    <Style x:Key="WindowStyle" BasedOn="{StaticResource BaseWindowStyle}" TargetType="{x:Type Window}" />
    <Style x:Key="QueryBoxStyle" BasedOn="{StaticResource BaseQueryBoxStyle}" TargetType="{x:Type TextBox}">
        <Setter Property="Foreground" Value="$fg" />
        <Setter Property="CaretBrush" Value="$ac" />
        <Setter Property="SelectionBrush" Value="$ac" />
        <Setter Property="FontSize" Value="20" />
        <Setter Property="Padding" Value="0 0 10 0" />
    </Style>
    <Style x:Key="QuerySuggestionBoxStyle" BasedOn="{StaticResource BaseQuerySuggestionBoxStyle}" TargetType="{x:Type TextBox}">
        <Setter Property="Foreground" Value="$fMuted" />
        <Setter Property="FontSize" Value="20" />
        <Setter Property="Padding" Value="0 0 10 0" />
    </Style>
    <Style x:Key="SearchIconStyle" BasedOn="{StaticResource BaseSearchIconStyle}" TargetType="{x:Type Path}">
        <Setter Property="Visibility" Value="Collapsed" />
    </Style>
    <Style x:Key="SeparatorStyle" BasedOn="{StaticResource BaseSeparatorStyle}" TargetType="{x:Type Rectangle}">
        <Setter Property="Fill" Value="Transparent" />
        <Setter Property="Height" Value="10" />
    </Style>
    <Style x:Key="PendingLineStyle" BasedOn="{StaticResource BasePendingLineStyle}" TargetType="{x:Type Line}">
        <Setter Property="Stroke" Value="$ac" />
    </Style>
    <Style x:Key="ItemTitleStyle" BasedOn="{StaticResource BaseItemTitleStyle}" TargetType="{x:Type TextBlock}">
        <Setter Property="Foreground" Value="$fg" />
        <Setter Property="FontSize" Value="17" />
        <Setter Property="VerticalAlignment" Value="Center" />
    </Style>
    <Style x:Key="ItemTitleSelectedStyle" BasedOn="{StaticResource BaseItemTitleSelectedStyle}" TargetType="{x:Type TextBlock}">
        <Setter Property="Foreground" Value="$ac" />
        <Setter Property="FontSize" Value="17" />
        <Setter Property="VerticalAlignment" Value="Center" />
    </Style>
    <Style x:Key="ItemSubTitleStyle" BasedOn="{StaticResource BaseItemSubTitleStyle}" TargetType="{x:Type TextBlock}">
        <Setter Property="Visibility" Value="Collapsed" />
    </Style>
    <Style x:Key="ItemSubTitleSelectedStyle" BasedOn="{StaticResource BaseItemSubTitleSelectedStyle}" TargetType="{x:Type TextBlock}">
        <Setter Property="Visibility" Value="Collapsed" />
    </Style>
    <Style x:Key="ItemNumberStyle" BasedOn="{StaticResource BaseItemNumberStyle}" TargetType="{x:Type TextBlock}">
        <Setter Property="Foreground" Value="$fMuted" />
    </Style>
    <SolidColorBrush x:Key="ItemSelectedBackgroundColor">$fSel</SolidColorBrush>
    <Style x:Key="ItemGlyph" BasedOn="{StaticResource BaseGlyphStyle}" TargetType="{x:Type TextBlock}">
        <Setter Property="Foreground" Value="$fg" />
    </Style>
    <Style x:Key="ItemHotkeyStyle" BasedOn="{StaticResource BaseItemHotkeyStyle}" TargetType="{x:Type TextBlock}">
        <Setter Property="Foreground" Value="$fMuted" />
    </Style>
    <Style x:Key="ItemHotkeySelectedStyle" BasedOn="{StaticResource BaseItemHotkeySelectedStyle}" TargetType="{x:Type TextBlock}">
        <Setter Property="Foreground" Value="$ac" />
    </Style>
    <Style x:Key="ThumbStyle" BasedOn="{StaticResource BaseThumbStyle}" TargetType="{x:Type Thumb}">
        <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="{x:Type Thumb}">
            <Border Background="$fMuted" BorderThickness="0" CornerRadius="0" DockPanel.Dock="Right" />
        </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ScrollBarStyle" BasedOn="{StaticResource BaseScrollBarStyle}" TargetType="{x:Type ScrollBar}">
        <Setter Property="Width" Value="0" />
    </Style>
    <Style x:Key="ClockBox" BasedOn="{StaticResource BaseClockBox}" TargetType="{x:Type TextBlock}"><Setter Property="Foreground" Value="$fMuted" /></Style>
    <Style x:Key="DateBox" BasedOn="{StaticResource BaseDateBox}" TargetType="{x:Type TextBlock}"><Setter Property="Foreground" Value="$fMuted" /></Style>
    <Style x:Key="PreviewBorderStyle" BasedOn="{StaticResource BasePreviewBorderStyle}" TargetType="{x:Type Border}"><Setter Property="BorderBrush" Value="$fSel" /></Style>
    <Style x:Key="PreviewItemTitleStyle" BasedOn="{StaticResource BasePreviewItemTitleStyle}" TargetType="{x:Type TextBlock}"><Setter Property="Foreground" Value="$fg" /></Style>
    <Style x:Key="PreviewItemSubTitleStyle" BasedOn="{StaticResource BasePreviewItemSubTitleStyle}" TargetType="{x:Type TextBlock}"><Setter Property="Foreground" Value="$fMuted" /></Style>
    <Style x:Key="PreviewGlyph" BasedOn="{StaticResource BasePreviewGlyph}" TargetType="{x:Type TextBlock}"><Setter Property="Foreground" Value="$fg" /></Style>
</ResourceDictionary>
"@
[IO.File]::WriteAllText((Join-Path $flowThemes 'Minimal.xaml'), $xaml, (New-Object System.Text.UTF8Encoding($false)))
# Flow loads its theme when it starts: restart it if it's running (through its own shortcut, so never elevated)
$flowSettings = Join-Path $env:APPDATA 'FlowLauncher\Settings\Settings.json'
if (Test-Path $flowSettings) {
    try {
        $fsj = Get-Content $flowSettings -Raw | ConvertFrom-Json
        $look = [ordered]@{ Theme = 'Minimal'; UseDropShadowEffect = $false; UseClock = $false; UseDate = $false; WindowSize = 644; MaxResultsToShow = 6
            QueryBoxFont = 'JetBrainsMono Nerd Font'; ResultFont = 'JetBrainsMono Nerd Font'; ResultSubFont = 'JetBrainsMono Nerd Font'
            QueryBoxFontSize = 20; ResultItemFontSize = 17; ResultSubItemFontSize = 12 }
        foreach ($k in $look.Keys) { $fsj | Add-Member -NotePropertyName $k -NotePropertyValue $look[$k] -Force }
    } catch { $fsj = $null }
}
$flowProc = Get-Process Flow.Launcher -ErrorAction SilentlyContinue
if ($flowProc) {
    $flowProc | Stop-Process -Force; Start-Sleep -Milliseconds 400
    if ($fsj) { [IO.File]::WriteAllText($flowSettings, ($fsj | ConvertTo-Json -Depth 20), (New-Object System.Text.UTF8Encoding($false))) }
    $fl = Join-Path $env:LOCALAPPDATA 'CustomDesktop\Autostart\flow.lnk'
    if (-not (Test-Path $fl)) { $fl = Join-Path ([Environment]::GetFolderPath('Startup')) 'flow.lnk' }
    if (Test-Path $fl) { & "$here\Launch-AsUser.ps1" -Target $fl }
} elseif ($fsj) { [IO.File]::WriteAllText($flowSettings, ($fsj | ConvertTo-Json -Depth 20), (New-Object System.Text.UTF8Encoding($false))) }

# ---------------------------------------------------------------- Windows light/dark + accent
$pers = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
Set-ItemProperty $pers -Name AppsUseLightTheme -Value ([int]$t.light) -Type DWord
Set-ItemProperty $pers -Name SystemUsesLightTheme -Value ([int]$t.light) -Type DWord
$a = Rgb $ac
$abgr = [BitConverter]::ToInt32([byte[]]@($a[0], $a[1], $a[2], 0xff), 0)
Set-ItemProperty 'HKCU:\Software\Microsoft\Windows\DWM' -Name AccentColor -Value $abgr -Type DWord -ErrorAction SilentlyContinue

# ---------------------------------------------------------------- Spotify (Spicetify)
$spicetify = Get-Command spicetify.exe -ErrorAction SilentlyContinue
if (-not $spicetify -and (Test-Path "$env:LOCALAPPDATA\spicetify\spicetify.exe")) { $spicetify = Get-Item "$env:LOCALAPPDATA\spicetify\spicetify.exe" }
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
# (Spotify keeps the theme's own palette: re-applying it restarts Spotify, so a wallpaper change leaves it alone)
if ($spicetify -and -not $NoSpotify -and -not $KeepWallpaper) {
    $exe = if ($spicetify.Source) { $spicetify.Source } else { $spicetify.FullName }
    $themeDir = Join-Path $env:APPDATA 'spicetify\Themes\Desktop'
    New-Item -ItemType Directory -Force -Path $themeDir | Out-Null
    $ini = foreach ($p in $themes.PSObject.Properties) {
        $x = $p.Value
        $xs = Mix $x.background $x.foreground 0.08
        @"
[$($p.Name)]
text               = $(Hex $x.foreground)
subtext            = $(Hex (Mix $x.background $x.foreground 0.65))
main               = $(Hex $x.background)
main-elevated      = $(Hex $xs)
highlight          = $(Hex $xs)
highlight-elevated = $(Hex (Mix $x.background $x.foreground 0.14))
sidebar            = $(Hex $x.background)
player             = $(Hex $x.background)
card               = $(Hex $xs)
shadow             = $(Hex $x.background)
selected-row       = $(Hex $x.foreground)
button             = $(Hex $x.accent)
button-active      = $(Hex $x.accent)
button-disabled    = $(Hex (Mix $x.background $x.foreground 0.35))
tab-active         = $(Hex $xs)
notification       = $(Hex $x.accent)
notification-error = $(Hex $x.color1)
misc               = $(Hex (Mix $x.background $x.foreground 0.35))

"@
    }
    Set-Content (Join-Path $themeDir 'color.ini') ($ini -join "`n") -Encoding ASCII
    if (-not (Test-Path (Join-Path $themeDir 'user.css'))) { Set-Content (Join-Path $themeDir 'user.css') '/* theme colours only */' -Encoding ASCII }
    $bypass = @(); if ($isAdmin) { $bypass = @('--bypass-admin') }
    & $exe config current_theme Desktop color_scheme $Name @bypass | Out-Null
    & $exe apply @bypass 2>&1 | Out-Null
}

Set-Content (Join-Path $state 'current-theme') $Name
# What the bar has now, for the theme dropdown; and which wallpaper these colours were made from
$palette = [ordered]@{ theme = $Name; background = $bg; foreground = $fg; accent = $ac; wallpaper = "$wall"; fromWallpaper = [bool]($matchWall -and $wall) }
[IO.File]::WriteAllText((Join-Path $state 'palette.json'), ($palette | ConvertTo-Json), (New-Object System.Text.UTF8Encoding($false)))
# Signal the native multi-edge bar (Bar.cs), custom shell canvas (Shell.cs), and Rust Safe WM to recolour immediately
foreach ($evName in @('Local\Win11MagicBarReload', 'Local\Win11MagicShellReload')) {
    try {
        $ev = [System.Threading.EventWaitHandle]::OpenExisting($evName)
        [void]$ev.Set()
        $ev.Dispose()
    } catch { }
}
if ((Get-Process -Name 'Win11 Magic Install WM' -ErrorAction SilentlyContinue) -and (Test-Path (Join-Path $here 'Set-WM.ps1'))) {
    try { & (Join-Path $here 'Set-WM.ps1') -Cmd 'reload-theme' | Out-Null } catch { }
}
# Sync SignalRGB asynchronously when enabled so theme switching stays instant
$sigSyncFlag = Join-Path $state 'signalrgb-sync'
$sigSyncScript = Join-Path $here 'Sync-SignalRGB.ps1'
if ((Test-Path -LiteralPath $sigSyncFlag) -and (Test-Path -LiteralPath $sigSyncScript)) {
    try {
        Start-Process -FilePath 'conhost.exe' -ArgumentList "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$sigSyncScript`" -Sync -Background $bg -Accent $ac" -WindowStyle Hidden | Out-Null
    } catch { }
}
if ($KeepWallpaper -and $wall) { Set-Content $synced "$Name|$wall|$((Get-Item -LiteralPath $wall).LastWriteTimeUtc.Ticks)" }
# Refresh Explorer colours without signing out
if (-not ('Wall.Bcast' -as [type])) {
    Add-Type -Namespace Wall -Name Bcast -MemberDefinition '[DllImport("user32.dll", CharSet=CharSet.Auto)] public static extern System.IntPtr SendMessageTimeout(System.IntPtr h, uint m, System.UIntPtr w, string l, uint f, uint t, out System.UIntPtr r);'
}
$r = [UIntPtr]::Zero
[Wall.Bcast]::SendMessageTimeout([IntPtr]0xffff, 0x1A, [UIntPtr]::Zero, 'ImmersiveColorSet', 2, 2000, [ref]$r) | Out-Null
Write-Host "Theme: $($t.name)$(if ($matchWall -and $wall) { ' (colours from the wallpaper)' })"
