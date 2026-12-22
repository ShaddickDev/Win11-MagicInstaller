# Set-Theme.ps1 - Theme switcher for Windows.
#   Set-Theme.ps1 tokyo-night        apply a theme (and one of its wallpapers)
#   Set-Theme.ps1 -List              list themes
#   Set-Theme.ps1 -KeepWallpaper     recolour everything for the wallpaper that's on screen now, without changing it
#                                    (-Auto: only when that wallpaper is new; the wallpaper watchers use it)
#   Set-Theme.ps1 -Next              the theme's next wallpaper
#   Set-Theme.ps1 nord -Rest -Id n   only the slow part of change n (ThemeSwitch.cs starts this, nobody else should)
# A theme change has two parts:
#   1. ThemeSwitch.cs, well under a second: the bar, borders, dock, wallpaper, Windows light/dark and accent, the lights.
#      The menus run it as "Win11 Magic Install ThemeSwitch.exe"; this script loads the same code.
#   2. The rest, below: komorebi, Windows Terminal, Flow Launcher, the lock screen and, last because it is by far the
#      slowest, Spotify (Spicetify). A newer change takes over from an older one that is still busy here.
# Palettes are the popular community colour schemes. Like pywal on Linux, the background tint and accent colour are
# then taken from the wallpaper, so the two always match (the theme still decides light or dark, the text colour and
# the terminal's other colours). Turn that off with the theme dropdown's "Match bar to wallpaper"
# (or create ~\.config\desktop-theme\no-wallpaper-match).
param([string]$Name, [switch]$List, [switch]$NoSpotify, [switch]$KeepWallpaper, [switch]$Auto, [switch]$Next, [switch]$Rest, [string]$Id, [switch]$NoLights)

$ErrorActionPreference = 'Continue'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$themes = Get-Content (Join-Path $here 'themes.json') -Raw | ConvertFrom-Json
$cfg = Join-Path $env:USERPROFILE '.config'
$state = Join-Path $cfg 'desktop-theme'
New-Item -ItemType Directory -Force -Path $state | Out-Null

if (($KeepWallpaper -or $Next) -and -not $Name) {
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

# ---------------------------------------------------------------- part 1: what you see
if (-not ('ThemeSwitch' -as [type])) {
    # The built program when there is one (read into memory, so an update can still replace the file), or else its source
    $swExe = Join-Path $here 'Win11 Magic Install ThemeSwitch.exe'; $swCs = Join-Path $here 'ThemeSwitch.cs'
    $built = Get-Item -LiteralPath $swExe -ErrorAction SilentlyContinue
    $source = Get-Item -LiteralPath $swCs -ErrorAction SilentlyContinue
    try {
        if (-not $built -or ($source -and $source.LastWriteTime -gt $built.LastWriteTime)) { throw 'not built yet' }
        [void][Reflection.Assembly]::Load([IO.File]::ReadAllBytes($swExe))
    } catch {
        Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing, System.Core -TypeDefinition ([IO.File]::ReadAllText($swCs))
    }
}
if (-not $Rest) {
    # A theme without its own wallpapers yet: fetch them first, so it starts with one of those
    $getWalls = Join-Path $here 'Get-Wallpapers.ps1'
    if (-not $KeepWallpaper -and -not $Next -and -not [ThemeSwitch]::HasCommunity($here, $Name) -and (Test-Path $getWalls)) { & $getWalls $Name | Out-Null }
    $ask = New-Object ThemeRequest
    $ask.Theme = $Name; $ask.Keep = [bool]$KeepWallpaper; $ask.Auto = [bool]$Auto; $ask.Next = [bool]$Next; $ask.StartRest = $false
    $Id = [ThemeSwitch]::Apply($here, $ask)
    if (-not $Id) { return }      # -Auto, and these colours are already on
}

# ---------------------------------------------------------------- part 2: the rest, one change at a time
function Get-Palette {
    # (being replaced at this very moment: look again)
    for ($n = 0; $n -lt 5; $n++) {
        try { return [IO.File]::ReadAllText((Join-Path $state 'palette.json')) | ConvertFrom-Json } catch { Start-Sleep -Milliseconds 20 }
    }
}
function Test-Newest { "$((Get-Palette).id)" -eq $Id }
$restClock = [Diagnostics.Stopwatch]::StartNew()
$turn = [ThemeSwitch]::Take('Win11MagicThemeRest', 60000)
$pal = Get-Palette
$bg = $pal.background; $fg = $pal.foreground; $ac = $pal.accent; $wall = $pal.wallpaper
$newest = "$($pal.id)" -eq $Id
if ($newest) {

# SignalRGB: ThemeSwitch has usually sent the colours already; this covers a first run, an updated effect or SignalRGB being closed
# (-NoLights: ThemeSwitch has started this sync itself)
$sigSyncScript = Join-Path $here 'Sync-SignalRGB.ps1'
if (-not $NoLights -and (Test-Path -LiteralPath (Join-Path $state 'signalrgb-sync')) -and (Test-Path -LiteralPath $sigSyncScript)) {
    try {
        Start-Process -FilePath 'conhost.exe' -ArgumentList "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$sigSyncScript`" -Sync" -WindowStyle Hidden | Out-Null
    } catch { }
}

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
$flowXaml = Join-Path $flowThemes 'Minimal.xaml'
$flowSame = (Test-Path $flowXaml) -and [IO.File]::ReadAllText($flowXaml) -eq $xaml
if (-not $flowSame) { [IO.File]::WriteAllText($flowXaml, $xaml, (New-Object System.Text.UTF8Encoding($false))) }
# Flow loads its theme when it starts: restart it if it's running (through its own shortcut, so never elevated)
$flowSettings = Join-Path $env:APPDATA 'FlowLauncher\Settings\Settings.json'
if (Test-Path $flowSettings) {
    try {
        $fsj = Get-Content $flowSettings -Raw | ConvertFrom-Json
        $look = [ordered]@{ Theme = 'Minimal'; UseDropShadowEffect = $false; UseClock = $false; UseDate = $false; WindowSize = 644; MaxResultsToShow = 6
            QueryBoxFont = 'JetBrainsMono Nerd Font'; ResultFont = 'JetBrainsMono Nerd Font'; ResultSubFont = 'JetBrainsMono Nerd Font'
            QueryBoxFontSize = 20; ResultItemFontSize = 17; ResultSubItemFontSize = 12 }
        foreach ($k in $look.Keys) { if ("$($fsj.$k)" -ne "$($look[$k])") { $flowSame = $false } }
        foreach ($k in $look.Keys) { $fsj | Add-Member -NotePropertyName $k -NotePropertyValue $look[$k] -Force }
    } catch { $fsj = $null }
}
$flowProc = Get-Process Flow.Launcher -ErrorAction SilentlyContinue
if ($flowSame) { }      # already looks like this
elseif ($flowProc) {
    $flowProc | Stop-Process -Force; Start-Sleep -Milliseconds 400
    if ($fsj) { [IO.File]::WriteAllText($flowSettings, ($fsj | ConvertTo-Json -Depth 20), (New-Object System.Text.UTF8Encoding($false))) }
    $fl = Join-Path $env:LOCALAPPDATA 'CustomDesktop\Autostart\flow.lnk'
    if (-not (Test-Path $fl)) { $fl = Join-Path ([Environment]::GetFolderPath('Startup')) 'flow.lnk' }
    if (Test-Path $fl) { & "$here\Launch-AsUser.ps1" -Target $fl }
} elseif ($fsj) { [IO.File]::WriteAllText($flowSettings, ($fsj | ConvertTo-Json -Depth 20), (New-Object System.Text.UTF8Encoding($false))) }

}
[ThemeSwitch]::Release($turn)

# ---------------------------------------------------------------- lock screen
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
# (the wallpaper you picked, or a new one the watcher saw; skipped when yet another one is on screen by now)
if ((-not $KeepWallpaper -or $Auto) -and $wall -and $newest -and "$((Get-Palette).wallpaper)" -eq $wall) { Set-LockScreen $wall }

# The next switch shouldn't have to read a big picture: get the colours of all wallpapers ready, in the background
$swExe = Join-Path $here 'Win11 Magic Install ThemeSwitch.exe'
if (Test-Path -LiteralPath $swExe) { try { Start-Process -FilePath $swExe -ArgumentList '-Prewarm' | Out-Null } catch { } }
[ThemeSwitch]::Log("$Name ${Id}: terminal, launcher and lock screen $(if ($newest) { "done after another $($restClock.ElapsedMilliseconds) ms" } else { 'left to a newer change' })")

# A theme without its own wallpapers yet started with a plain one: fetch them now and switch to one of them
if ($Rest -and -not $KeepWallpaper -and $newest -and -not [ThemeSwitch]::HasCommunity($here, $Name) -and (Test-Path (Join-Path $here 'Get-Wallpapers.ps1'))) {
    & (Join-Path $here 'Get-Wallpapers.ps1') $Name | Out-Null
    if ([ThemeSwitch]::HasCommunity($here, $Name) -and (Test-Newest)) {
        $ask = New-Object ThemeRequest
        $ask.Theme = $Name; $ask.NoSpotify = [bool]$NoSpotify
        [void][ThemeSwitch]::Apply($here, $ask)      # starts its own slow part, Spotify included
        return
    }
}

# ---------------------------------------------------------------- Spotify (Spicetify)
$spicetify = Get-Command spicetify.exe -ErrorAction SilentlyContinue
if (-not $spicetify -and (Test-Path "$env:LOCALAPPDATA\spicetify\spicetify.exe")) { $spicetify = Get-Item "$env:LOCALAPPDATA\spicetify\spicetify.exe" }
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
# (Spotify keeps the theme's own palette, so a wallpaper change leaves it alone)
# -n: Spotify is not restarted, so music never stops. It has the new colours the next time it is opened.
# Last, and on its own turn: it takes 10 seconds or more, and nothing else waits for it.
if ($spicetify -and -not $NoSpotify -and -not $KeepWallpaper -and -not $Next) {
    $spotTurn = [ThemeSwitch]::Take('Win11MagicThemeSpotify', 120000)
    if ("$((Get-Palette).theme)" -ne $Name) { [ThemeSwitch]::Release($spotTurn); return }      # another theme was picked meanwhile
    $restClock.Restart()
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
    & $exe apply -n @bypass 2>&1 | Out-Null
    [ThemeSwitch]::Log("$Name ${Id}: Spotify done after another $($restClock.ElapsedMilliseconds) ms")
    [ThemeSwitch]::Release($spotTurn)
}
Write-Host "Theme: $($t.name)$(if ($pal.fromWallpaper) { ' (colours from the wallpaper)' })"
