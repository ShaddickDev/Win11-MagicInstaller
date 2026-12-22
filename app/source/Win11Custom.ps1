# Win11Custom.ps1 - the Win11 Magic Install app on the installed PC (same look as the USB builder).
#   Win11Custom.ps1               the menu: setup status and problems, run setup again, themes, bar layout,
#                                 performance mode, displays, tiling desktop, Omarchy menu, keybindings, updates, WinUtil
#   Win11Custom.ps1 -Setup        the progress screen firstlogon.ps1 opens while it sets the PC up
#   Win11Custom.ps1 -Page theme   straight to the theme picker (Super+Ctrl+Shift+Space)
#   Win11Custom.ps1 -Page bar     straight to the bar layout & screen edge picker
# Closing it never stops setup; it only shows what firstlogon.ps1 writes to progress.json.
param([switch]$Setup, [string]$Page = '')
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
$S = 'C:\Windows\Setup\Scripts'
$progFile = Join-Path $S 'progress.json'
if ($Setup) {
    $m = New-Object System.Threading.Mutex($false, 'Local\CustomSetupProgress')
    if (-not $m.WaitOne(0)) { exit 0 }
}
# ================================================================ the TUI
# A small window (not full screen), Nord colours, redrawn in place. Keys: arrows, Enter, Esc, Q.
$WinW = 72; $WinH = 40
$Host.UI.RawUI.WindowTitle = 'Win11 Magic Install'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
try {
    [Console]::SetWindowSize(1, 1)
    [Console]::SetBufferSize($WinW + 1, $WinH + 1)   # one spare column, so full-width lines never wrap
    [Console]::SetWindowSize($WinW + 1, $WinH + 1)
} catch { }
Add-Type -Namespace W11Tui -Name Con -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern System.IntPtr GetStdHandle(int h);
[DllImport("kernel32.dll")] public static extern bool GetConsoleMode(System.IntPtr h, out uint m);
[DllImport("kernel32.dll")] public static extern bool SetConsoleMode(System.IntPtr h, uint m);
'@
$h = [W11Tui.Con]::GetStdHandle(-11); $mode = 0
if ([W11Tui.Con]::GetConsoleMode($h, [ref]$mode)) { [void][W11Tui.Con]::SetConsoleMode($h, $mode -bor 4) }
# Turn off QuickEdit: a stray click in a classic console window otherwise freezes the app until a key is pressed
$hin = [W11Tui.Con]::GetStdHandle(-10); $imode = 0
if ([W11Tui.Con]::GetConsoleMode($hin, [ref]$imode)) { [void][W11Tui.Con]::SetConsoleMode($hin, (($imode -band (-bnot 0x40)) -bor 0x80)) }
[Console]::CursorVisible = $false

$E = [char]27
function Fg([string]$hex) { "$E[38;2;$([Convert]::ToInt32($hex.Substring(1,2),16));$([Convert]::ToInt32($hex.Substring(3,2),16));$([Convert]::ToInt32($hex.Substring(5,2),16))m" }
function BgAnsi([string]$hex) { "$E[48;2;$([Convert]::ToInt32($hex.Substring(1,2),16));$([Convert]::ToInt32($hex.Substring(3,2),16));$([Convert]::ToInt32($hex.Substring(5,2),16))m" }
function Mix-Hex([string]$a, [string]$b, [double]$f) {
    $ar = [Convert]::ToInt32($a.Substring(1,2),16); $ag = [Convert]::ToInt32($a.Substring(3,2),16); $ab = [Convert]::ToInt32($a.Substring(5,2),16)
    $br = [Convert]::ToInt32($b.Substring(1,2),16); $bgc = [Convert]::ToInt32($b.Substring(3,2),16); $bb = [Convert]::ToInt32($b.Substring(5,2),16)
    '#{0:x2}{1:x2}{2:x2}' -f [int]($ar + ($br - $ar) * $f), [int]($ag + ($bgc - $ag) * $f), [int]($ab + ($bb - $ab) * $f)
}
$BG = "$E[48;2;46;52;64m"                    # nord0
$cFg = Fg '#d8dee9'; $cHi = Fg '#eceff4'; $cDim = Fg '#4c566a'; $cMut = Fg '#81a1c1'; $cAcc = Fg '#88c0d0'
$cOk = Fg '#a3be8c'; $cWarn = Fg '#ebcb8b'; $cBad = Fg '#bf616a'; $cSel = "$E[48;2;59;66;82m"   # nord1 row highlight
$B1 = "$E[1m"; $B0 = "$E[22m"
$ch = @{ tl = [char]0x256D; tr = [char]0x256E; bl = [char]0x2570; br = [char]0x256F; hz = [char]0x2500; vt = [char]0x2502
         full = [char]0x2588; empty = [char]0x2591; half = [char]0x2592; dot = [char]0x25CF; ring = [char]0x25CB; ptr = [char]0x25B8; mid = [char]0x00B7 }
$Inner = $WinW - 4

# A row is a list of (text, colour) pieces (Seg); Row turns it into one padded line of the box.
function Seg([string]$t, [string]$c = $cFg) { [pscustomobject]@{ t = $t; c = $c } }
function Row { param([object[]]$p, [switch]$Sel)
    $vis = 0; $sb = New-Object System.Text.StringBuilder
    foreach ($x in $p) {
        if ($null -eq $x) { continue }
        $t = [string]$x.t
        if ($vis + $t.Length -gt $Inner) { $t = $t.Substring(0, [Math]::Max(0, $Inner - $vis - 1)) + [char]0x2026 }
        [void]$sb.Append($x.c + $t); $vis += $t.Length
    }
    $fill = ' ' * [Math]::Max(0, $Inner - $vis)
    $rowBg = if ($Sel) { $cSel } else { $BG }
    "$BG$cDim$($ch.vt) $rowBg" + $sb.ToString() + $fill + "$BG $cDim$($ch.vt)"
}
function Blank { Row @() }
function Frame([string]$title, [string]$right, [object[]]$rows, [string]$keys) {
    $top = "$($ch.tl)$($ch.hz) "; $tt = "$title "; $rr = if ($right) { " $right " } else { '' }
    $topLine = "$BG$cDim$top$B1$cAcc$tt$B0$cDim" + ([string]$ch.hz * ($WinW - $top.Length - $tt.Length - $rr.Length - 2)) + "$cMut$rr$cDim$($ch.hz)$($ch.tr)"
    $kk = " $keys "
    $botLine = "$BG$cDim$($ch.bl)$($ch.hz)$cMut$kk$cDim" + ([string]$ch.hz * ($WinW - $kk.Length - 3)) + "$($ch.br)"
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add($topLine)
    foreach ($r in $rows) { if ($lines.Count -lt $WinH - 1) { $lines.Add($r) } }
    while ($lines.Count -lt $WinH - 1) { $lines.Add((Blank)) }
    $lines.Add($botLine)
    [Console]::SetCursorPosition(0, 0)
    [Console]::Write(($lines -join "`n") + "$E[0m")
}
function Bar([double]$f, [int]$w, [switch]$Done) {
    $f = [Math]::Max(0.0, [Math]::Min(1.0, [double]$f)); $n = [int][Math]::Floor($f * $w)
    $col = if ($Done) { $cOk } else { $cAcc }
    $tail = if (-not $Done -and $n -lt $w) { $p = if (([Environment]::TickCount / 400) % 2 -lt 1) { $cAcc } else { $cMut }; Seg ([string]$ch.half) $p; $n++ } else { $null }
    $pieces = @((Seg ([string]$ch.full * [int][Math]::Floor($f * $w)) $col))
    if ($tail) { $pieces += , $tail }
    $pieces += , (Seg ([string]$ch.empty * ($w - $n)) $cDim)
    $pieces += , (Seg ('  {0,3}%' -f [int][Math]::Floor($f * 100)) "$B1$cHi")
    $pieces += , (Seg '' $B0)
    , $pieces
}
function Key { try { if ([Console]::KeyAvailable) { return [Console]::ReadKey($true) } } catch { }; $null }
function Size([double]$b) { if ($b -ge 1GB) { '{0:N1} GB' -f ($b / 1GB) } else { '{0:N0} MB' -f ($b / 1MB) } }
function Clock([TimeSpan]$t) { if ($t.TotalHours -ge 1) { '{0:h\:mm\:ss}' -f $t } else { '{0:mm\:ss}' -f $t } }
[Console]::Write("$BG$E[2J")

# ---------------------------------------------------------------- generic screens
function Pick([string]$title, [string[]]$items, [int]$sel = 0, [string]$hint = '') {
    while ($true) {
        $rows = @((Blank))
        if ($hint) { $rows += (Row @((Seg "  $hint" $cMut))); $rows += (Blank) }
        for ($i = 0; $i -lt $items.Count; $i++) {
            if ($i -eq $sel) { $rows += (Row @((Seg " $($ch.ptr) " $cAcc), (Seg $items[$i] "$B1$cHi"), (Seg '' $B0)) -Sel) }
            else { $rows += (Row @((Seg '   '), (Seg $items[$i] $cFg))) }
        }
        Frame $title '' $rows "$([char]0x2191)$([char]0x2193) move $($ch.mid) Enter choose $($ch.mid) Esc back"
        $k = [Console]::ReadKey($true)
        switch ($k.Key) {
            'UpArrow' { $sel = ($sel - 1 + $items.Count) % $items.Count }
            'DownArrow' { $sel = ($sel + 1) % $items.Count }
            'Enter' { return $sel }
            'Escape' { return -1 }
        }
    }
}
function Message([string]$title, [object[]]$rows, [string]$keys = 'Enter back') {
    Frame $title '' $rows $keys
    while ($true) { $k = [Console]::ReadKey($true); if ($k.Key -in 'Enter', 'Escape', 'Q') { return $k.Key } ; if ($k.Key -eq 'L') { Start-Process notepad.exe "$S\firstlogon.log" } }
}
function Ask([string]$title, [object[]]$rows, [string]$yes, [string]$no = 'No, go back') {
    $sel = 0
    while ($true) {
        $r = @($rows) + @((Blank))
        $opts = @($no, $yes)
        for ($i = 0; $i -lt 2; $i++) {
            if ($i -eq $sel) { $r += (Row @((Seg " $($ch.ptr) " $cAcc), (Seg $opts[$i] "$B1$cHi"), (Seg '' $B0)) -Sel) } else { $r += (Row @((Seg '   '), (Seg $opts[$i] $cFg))) }
        }
        Frame $title '' $r "$([char]0x2191)$([char]0x2193) move $($ch.mid) Enter choose $($ch.mid) Esc back"
        $k = [Console]::ReadKey($true)
        switch ($k.Key) { 'UpArrow' { $sel = 1 - $sel } 'DownArrow' { $sel = 1 - $sel } 'Enter' { return ($sel -eq 1) } 'Escape' { return $false } }
    }
}

function Seg2([string]$t, [string]$hex) { Seg $t (Fg $hex) }
function Read-Text([string]$title, [object[]]$rows, [string]$prompt, [string]$value = '') {
    while ($true) {
        $r = @($rows) + @((Blank), (Row @((Seg "  $prompt " $cMut), (Seg $value "$B1$cHi"), (Seg '_' $cAcc), (Seg '' $B0))))
        Frame $title '' $r "type or paste (Ctrl+V) $($ch.mid) Enter OK $($ch.mid) Esc back"
        $k = [Console]::ReadKey($true)
        if ($k.Key -eq 'Escape') { return $null }
        if ($k.Key -eq 'Enter') { return $value.Trim() }
        if ($k.Key -eq 'Backspace') { if ($value) { $value = $value.Substring(0, $value.Length - 1) }; continue }
        if ($k.Key -eq 'V' -and ($k.Modifiers -band [ConsoleModifiers]::Control)) { try { $value += (Get-Clipboard -Raw).Trim() } catch { }; continue }
        if ($k.KeyChar -and [int]$k.KeyChar -ge 32 -and $value.Length -lt 80) { $value += $k.KeyChar }
    }
}
function Setup-Weather {
    $has = [bool][Environment]::GetEnvironmentVariable('YASB_WEATHER_API_KEY', 'User')
    $intro = @((Blank),
        (Row @((Seg '  The bar gets its weather from weatherapi.com, which needs a free key.' $cFg))),
        (Row @((Seg '  1. Sign up (free) on the page that just opened, then copy the API key' $cFg))),
        (Row @((Seg '     shown on your dashboard.' $cFg))),
        (Row @((Seg '  2. Paste it below. Leave it empty to keep the current one.' $cFg))))
    if (-not $has) { Start-Process 'https://www.weatherapi.com/signup.aspx' }
    else { $intro[1] = (Row @((Seg '  A weather key is set. Paste a new one, or press Enter to keep it.' $cFg))) }
    $key = Read-Text 'Weather' $intro 'Key:'
    if ($null -eq $key) { return '' }
    $loc = Read-Text 'Weather' @((Blank), (Row @((Seg '  Your town (for example Manchester or a postcode).' $cFg))),
        (Row @((Seg '  Leave it empty to work it out from your internet connection.' $cMut)))) 'Town:'
    if ($null -eq $loc) { return '' }
    if (-not $loc) { $loc = 'auto:ip' }
    if (-not $key -and -not $has) { return 'No key entered, so the weather stays hidden.' }
    $script:busyText = 'Turning the weather on and restarting the bar...'; Busy
    $out = & "$S\Set-Weather.ps1" -Key $key -Location $loc -Restart
    "$out"
}
function Run-Hidden([string]$file, [string]$arguments = '', [switch]$Admin, [switch]$NoWait) {
    $a = "-NoProfile -ExecutionPolicy Bypass -File `"$file`" $arguments"
    $p = @{ FilePath = 'powershell.exe'; ArgumentList = $a; WindowStyle = 'Hidden'; PassThru = $true }
    if ($Admin) { $p.Verb = 'RunAs' }
    try { $proc = Start-Process @p -ErrorAction Stop } catch { return $false }
    if ($NoWait) { return $true }
    while (-not $proc.HasExited) { Busy; Start-Sleep -Milliseconds 120 }
    $true
}
$script:busyText = ''
function Busy {
    $spin = [string]'|/-\'[[int][Math]::Floor(([Environment]::TickCount / 120) % 4)]
    Frame 'Win11 Magic Install' '' @((Blank), (Row @((Seg "  $spin  " $cAcc), (Seg $script:busyText "$B1$cHi"), (Seg '' $B0)))) 'working'
}

# ---------------------------------------------------------------- state of this PC
function Get-Progress { try { Get-Content $progFile -Raw -ErrorAction Stop | ConvertFrom-Json } catch { $null } }
# firstlogon.ps1 holds this mutex while it runs. (An elevated process's command line is hidden from a
# normal one, so looking at processes alone would miss it.)
function Setup-Running {
    $m = $null
    try { if ([System.Threading.Mutex]::TryOpenExisting('Local\CustomFirstLogonRunning', [ref]$m)) { $m.Dispose(); return $true } }
    catch [System.UnauthorizedAccessException] { return $true } catch { }
    [bool](Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue | Where-Object CommandLine -like '*firstlogon.ps1*')
}
$ProblemsFile = Join-Path ([Environment]::GetFolderPath('Desktop')) 'SETUP-PROBLEMS.txt'
function Get-Problems { if (Test-Path $ProblemsFile) { @(Get-Content $ProblemsFile | Where-Object { $_.Trim() }) } else { @() } }
$themes = Get-Content (Join-Path $S 'themes.json') -Raw -ErrorAction SilentlyContinue | ConvertFrom-Json
$ThemeDir = Join-Path $env:USERPROFILE '.config\desktop-theme'
$ThemeState = Join-Path $ThemeDir 'current-theme'
$BarState = Join-Path $ThemeDir 'bar-layout'
$PaletteFile = Join-Path $ThemeDir 'palette.json'
$SignalRgbState = Join-Path $ThemeDir 'signalrgb-sync'
function Get-SignalRgbSync { Test-Path $SignalRgbState }
function Get-Theme { $t = (Get-Content $ThemeState -ErrorAction SilentlyContinue | Select-Object -First 1); if ($t) { $t.Trim() } else { 'nord' } }
function Get-BarLayout { $b = (Get-Content $BarState -ErrorAction SilentlyContinue | Select-Object -First 1); if ($b) { $b.Trim() } else { 'shibumi-top' } }
function Apply-LiveTheme {
    $id = Get-Theme
    $bgHex = '#2e3440'; $fgHex = '#d8dee9'; $acHex = '#88c0d0'
    if ($themes -and $themes.$id) {
        $t = $themes.$id
        if ($t.background -match '^#[0-9a-fA-F]{6}$') { $bgHex = $t.background }
        if ($t.foreground -match '^#[0-9a-fA-F]{6}$') { $fgHex = $t.foreground }
        if ($t.accent -match '^#[0-9a-fA-F]{6}$') { $acHex = $t.accent }
    }
    try {
        if (Test-Path $PaletteFile) {
            $pal = Get-Content $PaletteFile -Raw -ErrorAction Stop | ConvertFrom-Json
            if ($pal.theme -eq $id) {
                if ($pal.background -match '^#[0-9a-fA-F]{6}$') { $bgHex = $pal.background }
                if ($pal.foreground -match '^#[0-9a-fA-F]{6}$') { $fgHex = $pal.foreground }
                if ($pal.accent -match '^#[0-9a-fA-F]{6}$') { $acHex = $pal.accent }
            }
        }
    } catch { }
    $script:BG = BgAnsi $bgHex
    $script:cFg = Fg $fgHex
    $script:cHi = Fg (Mix-Hex $fgHex '#ffffff' 0.25)
    $script:cDim = Fg (Mix-Hex $bgHex $fgHex 0.28)
    $script:cMut = Fg (Mix-Hex $bgHex $fgHex 0.58)
    $script:cAcc = Fg $acHex
    $script:cSel = BgAnsi (Mix-Hex $bgHex $fgHex 0.10)
}
$BarLayouts = @(
    @('omarchy-top',    'Flat strip bar (Top)'),
    @('omarchy-bottom', 'Flat strip bar (Bottom)'),
    @('shibumi-top',    'Floating pills (Top)'),
    @('shibumi-bottom', 'Floating pills (Bottom)'),
    @('islands-top',    'Three islands bar (Top)'),
    @('dock-bottom',    'Compact dock bar (Bottom)'),
    @('native-top',     'Minimal native bar (Top edge)'),
    @('native-bottom',  'Minimal native bar (Bottom edge)'),
    @('native-left',    'Minimal native bar (Left edge)'),
    @('native-right',   'Minimal native bar (Right edge)')
)
function Get-BarLabel([string]$id) {
    foreach ($x in $BarLayouts) { if ($x[0] -eq $id) { return $x[1] } }
    $id
}
Apply-LiveTheme
function Get-Ultimate {
    $line = powercfg /list | Select-String 'Ultimate Performance' | Select-Object -First 1
    $active = (powercfg /getactivescheme) -join ' '
    [bool]($line -and $line.Line -match '([0-9a-f]{8}-[0-9a-f-]{27})' -and $active -match $Matches[1])
}

# ---------------------------------------------------------------- setup progress, one bar
function Show-Setup([switch]$Standalone) {
    $shown = 0.0
    [Console]::Write("$BG$E[2J")
    while ($true) {
        $p = Get-Progress
        $finished = $p.state -eq 'done'
        $running = $finished -or (Setup-Running)
        $steps = @($p.steps)
        $elapsed = if ($p.started) { (Get-Date) - [datetime]$p.started } else { [TimeSpan]::Zero }
        $total = [Math]::Max(1, [int]$p.total)
        $target = if ($finished) { 1.0 } else { [Math]::Min(0.97, [Math]::Max(0, $steps.Count - 1) / [double]$total) }
        $shown += ($target - $shown) * 0.15; if ($finished -or [Math]::Abs($target - $shown) -lt 0.002) { $shown = $target }
        $now = if ($steps.Count) { [string]$steps[-1] } else { 'Starting' }
        $rows = @((Blank), (Blank), (Row (@((Seg '  ')) + (Bar $shown ($Inner - 10) -Done:$finished))), (Blank))
        if ($finished) {
            $probs = [int]$p.problems
            $rows += (Row @((Seg '  All done.' "$B1$cOk"), (Seg '' $B0)))
            $rows += if ($probs) { Row @((Seg "  $probs thing(s) need a look: P shows them (also SETUP-PROBLEMS.txt)." $cWarn)) } else { Row @((Seg '  Everything installed.' $cFg)) }
            $rows += (Blank)
            if ($Standalone) { $rows += (Row @((Seg '  Your desktop is ready. You can close this window.' $cMut))) }
            $keys = if ($Standalone) { "P problems $($ch.mid) Esc close" } else { "P problems $($ch.mid) Esc back" }
        } elseif (-not $running) {
            $rows += (Row @((Seg "  Setup stopped at: $now" "$B1$cWarn"), (Seg '' $B0)))
            $rows += (Row @((Seg '  It carries on by itself at the next sign-in, or pick' $cFg)))
            $rows += (Row @((Seg '  Run setup again in the menu.' $cFg)))
            $keys = 'Esc menu'
        } else {
            $rows += (Row @((Seg "  $now" "$B1$cHi"), (Seg '' $B0)))
            $rows += (Row @((Seg "  $([string]$p.detail)" $cMut)))
            $rows += (Blank)
            $rows += (Row @((Seg '  Keep using the PC. Closing this window does not stop setup.' $cDim)))
            if ([int]$p.problems) { $rows += (Row @((Seg "  $([int]$p.problems) problem(s) so far, listed at the end." $cWarn))) }
            $keys = if ($Standalone) { 'setting up' + [char]0x2026 } else { 'Esc back' }
        }
        Frame $(if ($finished) { 'Setup finished' } else { 'Setting up your PC' }) (Clock $elapsed) $rows $keys
        $k = Key
        if ($k) {
            if ($k.Key -eq 'P' -and $finished) { Show-Problems; [Console]::Write("$BG$E[2J") }
            elseif ($k.Key -eq 'Escape' -and (-not $Standalone -or -not $running)) { return }
        }
        Start-Sleep -Milliseconds 80
    }
}
function Show-Problems {
    $list = Get-Problems
    if (-not $list.Count) { $list = @('No problems were recorded.') }
    $rows = @((Blank))
    foreach ($l in $list | Select-Object -First ($WinH - 6)) { $rows += (Row @((Seg "  $($ch.dot) " $cWarn), (Seg $l $cFg))) }
    $rows += (Blank); $rows += (Row @((Seg "  Full details: $S\firstlogon.log (L opens it)" $cDim)))
    Frame 'Setup problems' '' $rows "L open the log $($ch.mid) Enter back"
    while ($true) {
        $k = [Console]::ReadKey($true)
        if ($k.Key -eq 'L') { Start-Process notepad.exe "$S\firstlogon.log" }
        if ($k.Key -in 'Enter', 'Escape') { return }
    }
}

# ---------------------------------------------------------------- themes, with colour swatches
function Pick-Theme {
    $ids = @($themes.PSObject.Properties.Name)
    $cur = Get-Theme
    $sel = [Math]::Max(0, [array]::IndexOf($ids, $cur))
    $top = 0; $view = $WinH - 6
    [Console]::Write("$BG$E[2J")
    while ($true) {
        if ($sel -lt $top) { $top = $sel }; if ($sel -ge $top + $view) { $top = $sel - $view + 1 }
        $rows = @((Blank))
        for ($i = $top; $i -lt [Math]::Min($ids.Count, $top + $view); $i++) {
            $t = $themes.($ids[$i])
            $sw = @(); foreach ($c in 'foreground', 'accent', 'color1', 'color2', 'color3', 'color4', 'color5', 'color6') { if ($t.$c) { $sw += (Seg2 ([string]$ch.full * 2) $t.$c) } }
            $name = ($t.name + $(if ($ids[$i] -eq $cur) { '  (now)' } else { '' })).PadRight(28)
            $p = @((Seg $(if ($i -eq $sel) { " $($ch.ptr) " } else { '   ' }) $cAcc), (Seg $name $(if ($i -eq $sel) { "$B1$cHi" } else { $cFg })), (Seg '' $B0)) + $sw
            $rows += (Row $p -Sel:($i -eq $sel))
        }
        Frame 'Change theme' "$($sel + 1)/$($ids.Count)" $rows "$([char]0x2191)$([char]0x2193) move $($ch.mid) Enter apply $($ch.mid) Esc back"
        $k = [Console]::ReadKey($true)
        switch ($k.Key) {
            'UpArrow' { $sel = ($sel - 1 + $ids.Count) % $ids.Count }
            'DownArrow' { $sel = ($sel + 1) % $ids.Count }
            'Enter' {
                $script:busyText = "Applying $($themes.($ids[$sel]).name): bar, borders, terminal, wallpaper, Spotify..."
                [void](Run-Hidden "$S\Set-Theme.ps1" $ids[$sel])
                Apply-LiveTheme
                return "Theme: $($themes.($ids[$sel]).name)."
            }
            'Escape' { return '' }
        }
    }
}

# ---------------------------------------------------------------- bar layout & screen edge
function Pick-Bar {
    $cur = Get-BarLayout
    $sel = 0
    for ($i = 0; $i -lt $BarLayouts.Count; $i++) { if ($BarLayouts[$i][0] -eq $cur) { $sel = $i; break } }
    [Console]::Write("$BG$E[2J")
    while ($true) {
        $rows = @((Blank), (Row @((Seg '  Choose the status bar style and which screen edge it docks to.' $cMut))), (Blank))
        for ($i = 0; $i -lt $BarLayouts.Count; $i++) {
            $id = $BarLayouts[$i][0]
            $label = $BarLayouts[$i][1] + $(if ($id -eq $cur) { '  (now)' } else { '' })
            if ($i -eq $sel) { $rows += (Row @((Seg " $($ch.ptr) " $cAcc), (Seg $label "$B1$cHi"), (Seg '' $B0)) -Sel) }
            else { $rows += (Row @((Seg '   '), (Seg $label $cFg))) }
        }
        $rows += (Blank)
        $rows += (Row @((Seg '  Super+Shift+Space toggles the bar on/off.' $cDim)))
        Frame 'Bar layout & screen edge' "$($sel + 1)/$($BarLayouts.Count)" $rows "$([char]0x2191)$([char]0x2193) move $($ch.mid) Enter apply $($ch.mid) Esc back"
        $k = [Console]::ReadKey($true)
        switch ($k.Key) {
            'UpArrow' { $sel = ($sel - 1 + $BarLayouts.Count) % $BarLayouts.Count }
            'DownArrow' { $sel = ($sel + 1) % $BarLayouts.Count }
            'Enter' {
                $chosen = $BarLayouts[$sel][0]
                $chosenName = $BarLayouts[$sel][1]
                $setBar = Join-Path $S 'Set-Bar.ps1'
                if (-not (Test-Path $setBar)) { return 'Set-Bar.ps1 is missing. Update this PC or run setup again.' }
                $script:busyText = "Switching bar to $chosenName..."
                [void](Run-Hidden $setBar $chosen)
                return "Bar: $chosenName."
            }
            'Escape' { return '' }
        }
    }
}

# ---------------------------------------------------------------- other tools
function Restart-Desktop {
    $script:busyText = 'Restarting komorebi, whkd and the bar...'
    Busy
    $kc = Get-Command komorebic.exe -ErrorAction SilentlyContinue
    if ($kc) { & $kc.Source stop --whkd 2>$null | Out-Null }
    Get-Process komorebi, whkd, yasb -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -eq 'Win11 Magic Install Bar' } | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 2
    # komorebi won't read a settings file that starts with a BOM (older theme switcher wrote one): strip it
    $kj = Join-Path ([Environment]::GetEnvironmentVariable('KOMOREBI_CONFIG_HOME', 'User')) 'komorebi.json'
    try {
        $raw = [IO.File]::ReadAllBytes($kj)
        if ($raw.Length -gt 3 -and $raw[0] -eq 0xEF -and $raw[1] -eq 0xBB -and $raw[2] -eq 0xBF) { [IO.File]::WriteAllBytes($kj, [byte[]]$raw[3..($raw.Length - 1)]) }
    } catch { }
    $startup = (Join-Path $env:LOCALAPPDATA 'CustomDesktop\Autostart')
    if (-not (Test-Path (Join-Path $startup 'komorebi.lnk'))) { $startup = [Environment]::GetFolderPath('Startup') }   # older installs
    # komorebi without --whkd; whkd on its own, so the keys work even if komorebi doesn't
    $kl = Join-Path $startup 'komorebi.lnk'
    if (Test-Path $kl) {
        $wsh = New-Object -ComObject WScript.Shell; $lnk = $wsh.CreateShortcut($kl)
        if ($lnk.Arguments -match '--whkd') { $lnk.Arguments = $lnk.Arguments -replace '\s*--whkd', ''; $lnk.Save() }
        $wl = Join-Path $startup 'whkd.lnk'
        $whkd = (Get-Command whkd.exe -ErrorAction SilentlyContinue).Source
        if (-not (Test-Path $wl) -and $whkd) { $l2 = $wsh.CreateShortcut($wl); $l2.TargetPath = 'conhost.exe'; $l2.Arguments = "--headless `"$whkd`""; $l2.WindowStyle = 7; $l2.Save() }
    }
    foreach ($n in 'komorebi', 'whkd', 'yasb') {
        $l = Join-Path $startup "$n.lnk"
        if (Test-Path $l) { & "$S\Launch-AsUser.ps1" -Target $l; Busy; Start-Sleep -Seconds 2 }   # unelevated, zero explorer.exe
    }
    Start-Sleep -Seconds 2
    $k = [bool](Get-Process komorebi -ErrorAction SilentlyContinue); $h = [bool](Get-Process whkd -ErrorAction SilentlyContinue)
    if ($k -and $h) { 'Tiling desktop and keys restarted.' }
    elseif ($h) { 'Keys are back, but komorebi did not start. See %TEMP%\komorebi_plaintext.log.*' }
    else { 'komorebi / whkd did not start. Try signing out and in.' }
}
function Show-WindowsUpdate {
    $log = "$S\update.log"; $done = "$S\update.done"
    $started = Get-Date
    if (-not (Run-Hidden "$S\Update-Now.ps1" '' -Admin -NoWait)) { return 'Windows Update needs the admin prompt. Nothing ran.' }
    $t0 = Get-Date; [Console]::Write("$BG$E[2J")
    while (-not ((Test-Path $done) -and (Get-Item $done).LastWriteTime -gt $started)) {   # a fresh result, not last time's
        $last = (Get-Content $log -Tail 1 -ErrorAction SilentlyContinue) -replace '^\S+\s+', ''
        $f = 1 - [Math]::Exp(-((Get-Date) - $t0).TotalSeconds / 300)
        Frame 'Windows Update' (Clock ((Get-Date) - $t0)) @((Blank), (Blank), (Row (@((Seg '  ')) + (Bar $f ($Inner - 10)))), (Blank),
            (Row @((Seg '  Installing every update Windows has, drivers included' "$B1$cHi"), (Seg '' $B0))),
            (Row @((Seg "  $last" $cMut))), (Blank), (Row @((Seg '  Edge and the Intel display driver are skipped on purpose.' $cDim)))) 'Esc stop watching (it carries on)'
        $k = Key; if ($k -and $k.Key -eq 'Escape') { return 'Windows Update carries on in the background.' }
        Start-Sleep -Milliseconds 150
    }
    $r = Get-Content $done -Raw
    if ($r -like 'ok*') { $need = Select-String -Path $log -Pattern 'reboot needed: True' -Quiet; if ($need) { 'Updates installed. Restart to finish them.' } else { 'Windows is up to date.' } }
    else { "Windows Update: $r" }
}
# Quick update from a newer build: the newest win11-magic-install zip (or extracted folder) in Downloads or on
# the Desktop. New scripts, keybinds, bar and settings in about 20 seconds; apps stay, no restart.
function Update-FromZip {
    $places = @([Environment]::GetFolderPath('Desktop'), (Join-Path $env:USERPROFILE 'Downloads'))
    $cands = foreach ($pl in $places) {
        foreach ($n in 'win11-magic-install', 'win11-custom') {     # and the name it had before
            Get-ChildItem -LiteralPath $pl -Filter "$n*.zip" -File -ErrorAction SilentlyContinue
            Get-ChildItem -LiteralPath $pl -Filter "$n*" -Directory -ErrorAction SilentlyContinue | Where-Object { Test-Path (Join-Path $_.FullName 'app\source\firstlogon.ps1') }
        }
    }
    $pick = $cands | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $pick) { return 'No win11-magic-install zip or folder found in Downloads or on the Desktop.' }
    $rows = @((Blank), (Row @((Seg '  Update this PC from:' "$B1$cHi"), (Seg '' $B0))),
        (Row @((Seg "  $($pick.Name)  ($($pick.LastWriteTime.ToString('d MMM HH:mm')))" $cAcc))), (Blank),
        (Row @((Seg '  New scripts, keybinds, bar, borders and settings. Your apps stay' $cFg))),
        (Row @((Seg '  as they are and the PC does not restart.' $cFg))))
    if (-not (Ask 'Update this PC' $rows 'Yes, update')) { return '' }
    $script:busyText = 'Unpacking the new build...'; Busy
    $src = $pick.FullName
    if ($pick -is [IO.FileInfo]) {
        $tmp = Join-Path $env:TEMP 'w11-update'
        Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        try { Expand-Archive -LiteralPath $src -DestinationPath $tmp -Force } catch { return "Could not unpack $($pick.Name): $($_.Exception.Message)" }
        $src = $tmp
    }
    $source = Get-ChildItem -LiteralPath $src -Recurse -Filter 'Apply-Update.ps1' -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $source) { return "$($pick.Name) is an older build without the quick update. Use Run setup again." }
    # An older build than the one on this PC: only when you say so
    $extra = ''; $new = $null; $have = $null
    $cmdFile = Join-Path (Split-Path -Parent $source.DirectoryName) 'autowipe.cmd'
    if ((Test-Path -LiteralPath $cmdFile) -and [IO.File]::ReadAllText($cmdFile) -match '(?m)^set "AWVER=(\d+(\.\d+){1,3})"') { $new = [version]$Matches[1] }
    if ($new -and (Test-Path "$S\version.txt") -and [version]::TryParse(([IO.File]::ReadAllText("$S\version.txt")).Trim(), [ref]$have) -and $new -lt $have) {
        $rows = @((Blank), (Row @((Seg "  $($pick.Name) is older than what this PC has." "$B1$cHi"), (Seg '' $B0))), (Blank),
            (Row @((Seg "  It is version $new. This PC has $have." $cFg))),
            (Row @((Seg '  Going back removes the fixes made since then.' $cWarn))))
        if (-not (Ask 'Put an older version on this PC' $rows "Yes, go back to $new")) { return 'Nothing changed.' }
        if (Select-String -LiteralPath $source.FullName -Pattern 'AllowOlder' -SimpleMatch -Quiet) { $extra = ' -AllowOlder' }
    }
    $started = Get-Date
    $script:busyText = 'Updating this PC (about 20 seconds)...'
    if (-not (Run-Hidden $source.FullName "-Source `"$($source.DirectoryName)`"$extra" -Admin)) { return 'The update needs the admin prompt. Nothing changed.' }
    $done = "$S\update-desktop.done"
    $r = if ((Test-Path $done) -and (Get-Item $done).LastWriteTime -ge $started) { (Get-Content $done -Raw).Trim() } else { 'no result (see update-desktop.log)' }
    if ($r -eq 'ok') { 'Updated: keys, bar, borders and settings are the new ones.' }
    elseif ($r -like 'not updated*') { "This PC was $r" }
    else { "Updated, with $r" }
}

function Run-SetupAgain {
    $rows = @((Blank), (Row @((Seg '  Run the first sign-in setup again?' "$B1$cHi"), (Seg '' $B0))), (Blank),
        (Row @((Seg '  It re-checks and re-installs the apps, the tiling desktop, the bar,' $cFg))),
        (Row @((Seg '  themes and settings. Anything already installed is skipped.' $cFg))),
        (Row @((Seg '  The PC restarts when it has finished.' $cWarn))))
    if (-not (Ask 'Run setup again' $rows 'Yes, run setup again')) { return '' }
    # The done marker sits in a folder only admins can change, so it is removed by the elevated process itself.
    $cmd = "Remove-Item '$S\firstlogon.done' -Force -ErrorAction SilentlyContinue; & '$S\firstlogon.ps1'"
    try { Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"$cmd`"" -ErrorAction Stop }
    catch { return 'Setup needs the admin prompt. Nothing ran.' }
    $t0 = Get-Date
    while (-not (Setup-Running) -and ((Get-Date) - $t0).TotalSeconds -lt 20) { $script:busyText = 'Starting setup...'; Busy; Start-Sleep -Milliseconds 200 }
    Show-Setup
    ''
}

# ================================================================ start
trap { $script:note = "Something went wrong: $($_.Exception.Message)"; continue }
if ($Setup) { $Host.UI.RawUI.WindowTitle = 'Setting up your PC'; Show-Setup -Standalone }
if ($Page -eq 'theme') { $Host.UI.RawUI.WindowTitle = 'Change theme'; [void](Pick-Theme); exit 0 }
if ($Page -eq 'bar') { $Host.UI.RawUI.WindowTitle = 'Bar layout & screen edge'; [void](Pick-Bar); exit 0 }
if ($Page -eq 'weather') { $Host.UI.RawUI.WindowTitle = 'Weather'; $n = Setup-Weather; if ($n) { Message 'Weather' @((Blank), (Row @((Seg "  $n" $cFg)))) | Out-Null }; exit 0 }
if ($Page -eq 'wu') { $Host.UI.RawUI.WindowTitle = 'Windows updates'; $n = Show-WindowsUpdate; if ($n) { Message 'Windows updates' @((Blank), (Row @((Seg "  $n" $cFg)))) | Out-Null }; exit 0 }

$sel = 1; $note = ''; $lastScan = [datetime]::MinValue
[Console]::Write("$BG$E[2J")
while ($true) {
    if (((Get-Date) - $lastScan).TotalSeconds -ge 3) {
        $prog = Get-Progress; $setupOn = Setup-Running; $probs = Get-Problems
        $themeId = Get-Theme; $themeName = if ($themes.$themeId) { $themes.$themeId.name } else { $themeId }
        $barId = Get-BarLayout; $barLabel = Get-BarLabel $barId
        $ult = Get-Ultimate
        $srgbOn = Get-SignalRgbSync
        Apply-LiveTheme
        $lastScan = Get-Date
    }
    $menu = New-Object System.Collections.Generic.List[object]
    $menu.Add(@('', 'SETUP'))
    if ($setupOn) { $menu.Add(@('progress', 'Show setup progress')) }
    if ($probs.Count) { $menu.Add(@('problems', "Show the $($probs.Count) setup problem(s)")) }
    if (-not $setupOn) { $menu.Add(@('upzip', 'Update from the newest zip (quick)')) }
    if (-not $setupOn) { $menu.Add(@('again', 'Run setup again (repair)')) }
    $menu.Add(@('', 'DESKTOP'))
    $menu.Add(@('theme', 'Change theme (Super+Ctrl+Shift+Space)'))
    $menu.Add(@('bar', 'Bar layout & screen edge'))
    $menu.Add(@('weather', $(if ([Environment]::GetEnvironmentVariable('YASB_WEATHER_API_KEY', 'User')) { 'Weather: change town or key' } else { 'Weather: turn it on (free key)' })))
    $menu.Add(@('perf', $(if ($ult) { 'Turn performance mode off' } else { 'Turn performance mode on' })))
    $menu.Add(@('displays', 'Fix displays (refresh rate and layout)'))
    $menu.Add(@('tiling', 'Restart the tiling desktop and bar'))
    $menu.Add(@('menu', 'Open System menu (Super+Alt+Space)'))
    $menu.Add(@('keys', 'Show keybindings (Super+K)'))
    $menu.Add(@('signalrgb', $(if ($srgbOn) { 'SignalRGB theme sync: on' } else { 'SignalRGB theme sync: off' })))
    $menu.Add(@('hardware', 'Scan peripherals & apps'))
    $menu.Add(@('', 'UPDATES'))
    $menu.Add(@('update', 'Update all apps (topgrade)'))
    $menu.Add(@('wu', 'Install Windows updates now'))
    $menu.Add(@('', 'MORE'))
    $menu.Add(@('winutil', 'WinUtil (Chris Titus Tech)'))
    $menu.Add(@('log', 'Open the setup log'))
    $menu.Add(@('quit', 'Quit'))
    if ($sel -ge $menu.Count) { $sel = $menu.Count - 1 }
    while ($menu[$sel][0] -eq '') { $sel = ($sel + 1) % $menu.Count }

    $rows = @((Blank))
    $rows += if ($setupOn) { Row @((Seg '  Setup       ' $cMut), (Seg "$($ch.dot) " $cAcc), (Seg "running: $(@($prog.steps)[-1])" $cHi)) }
             elseif ($prog.state -eq 'done' -or (Test-Path "$S\firstlogon.done")) { Row @((Seg '  Setup       ' $cMut), (Seg "$($ch.dot) " $cOk), (Seg 'finished' $cHi)) }
             else { Row @((Seg '  Setup       ' $cMut), (Seg "$($ch.ring) " $cWarn), (Seg 'not finished: it carries on at next sign-in' $cFg)) }
    $rows += if ($probs.Count) { Row @((Seg '  Problems    ' $cMut), (Seg "$($ch.dot) " $cWarn), (Seg "$($probs.Count) to look at" $cFg)) }
             else { Row @((Seg '  Problems    ' $cMut), (Seg "$($ch.dot) " $cOk), (Seg 'none' $cFg)) }
    $rows += Row @((Seg '  Theme       ' $cMut), (Seg "$($ch.dot) " $cAcc), (Seg $themeName $cFg))
    $rows += Row @((Seg '  Bar         ' $cMut), (Seg "$($ch.dot) " $cAcc), (Seg $barLabel $cFg))
    $rows += Row @((Seg '  Power       ' $cMut), (Seg "$($ch.dot) " $(if ($ult) { $cOk } else { $cDim })), (Seg $(if ($ult) { 'Ultimate Performance' } else { 'Balanced' }) $cFg))
    for ($i = 0; $i -lt $menu.Count; $i++) {
        $label = $menu[$i][1]
        if ($menu[$i][0] -eq '') { $rows += (Blank); $rows += (Row @((Seg "  $label" $cDim))) }
        elseif ($i -eq $sel) { $rows += (Row @((Seg " $($ch.ptr) " $cAcc), (Seg $label "$B1$cHi"), (Seg '' $B0)) -Sel) }
        else { $rows += (Row @((Seg '   '), (Seg $label $cFg))) }
    }
    $rows += (Blank)
    $rows += if ($note) { Row @((Seg "  $note" $cWarn)) } else { Row @((Seg "  Super+Space Apps $($ch.mid) Super+Alt+Space Menu $($ch.mid) Super+K Keys $($ch.mid) Super+Esc System" $cDim)) }
    Frame 'Win11 Magic Install' $themeName $rows "$([char]0x2191)$([char]0x2193) move $($ch.mid) Enter select $($ch.mid) Q quit"

    $k = Key
    if (-not $k) { Start-Sleep -Milliseconds 100; continue }
    $note = ''; $action = $null
    switch ($k.Key) {
        'UpArrow' { do { $sel = ($sel - 1 + $menu.Count) % $menu.Count } while ($menu[$sel][0] -eq '') }
        'DownArrow' { do { $sel = ($sel + 1) % $menu.Count } while ($menu[$sel][0] -eq '') }
        'Enter' { $action = $menu[$sel][0] }
        'Q' { $action = 'quit' }
        'Escape' { $action = 'quit' }
    }
    switch ($action) {
        'quit' { [Console]::Write("$E[0m"); Clear-Host; [Console]::CursorVisible = $true; exit 0 }
        'progress' { Show-Setup }
        'problems' { Show-Problems }
        'upzip' { $note = Update-FromZip }
        'again' { $note = Run-SetupAgain }
        'theme' { $note = Pick-Theme }
        'bar' { $note = Pick-Bar }
        'weather' { $note = Setup-Weather }
        'perf' {
            $script:busyText = 'Switching power plan...'
            [void](Run-Hidden "$S\Performance-Mode.ps1" $(if ($ult) { 'off' } else { 'on' }))
            $note = if (Get-Ultimate) { 'Performance mode is on (Ultimate Performance).' } else { 'Performance mode is off (Balanced).' }
        }
        'displays' {
            $script:busyText = 'Setting the highest refresh rate and the screen layout...'
            [void](Run-Hidden "$S\Set-Displays.ps1")
            $note = 'Displays set. Details in displays.log.'
        }
        'tiling' { $note = Restart-Desktop }
        'menu' {
            $menuExe = Join-Path $S 'Win11 Magic Install Menu.exe'
            if (Test-Path $menuExe) { Start-Process $menuExe; $note = 'Opened the System menu (Super+Alt+Space).' }
            else { $note = 'Win11 Magic Install Menu.exe is missing. Run setup again.' }
        }
        'keys' {
            $keysExe = Join-Path $S 'Win11 Magic Install Keybinds.exe'
            if (Test-Path $keysExe) { Start-Process $keysExe }
            else { Start-Process conhost.exe -ArgumentList "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$S\Keybinds.ps1`"" }
        }
        'signalrgb' {
            $srgbScript = Join-Path $S 'Sync-SignalRGB.ps1'
            if (Test-Path $srgbScript) {
                $script:busyText = 'Toggling SignalRGB theme sync...'
                [void](Run-Hidden $srgbScript $(if (Get-SignalRgbSync) { '-Disable' } else { '-Enable' }))
                $note = if ((Get-SignalRgbSync) -and -not (Test-Path (Join-Path $env:LOCALAPPDATA 'VortxEngine\SignalRgbLauncher.exe'))) { 'Sync is on, but SignalRGB is not installed yet.' }
                elseif (Get-SignalRgbSync) { 'SignalRGB theme sync is on.' } else { 'SignalRGB theme sync is off.' }
            } else { $note = 'Sync-SignalRGB.ps1 is missing. Run setup again.' }
        }
        'hardware' {
            $scanScript = Join-Path $S 'Scan-Hardware.ps1'
            if (Test-Path $scanScript) {
                Start-Process conhost.exe -ArgumentList "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$scanScript`" -Interactive"
                $note = 'Peripheral & app scanner opened in its own window.'
            } else { $note = 'Scan-Hardware.ps1 is missing. Run setup again.' }
        }
        'update' {
            $tg = Get-Command topgrade.exe -ErrorAction SilentlyContinue
            if ($tg) { Start-Process conhost.exe -ArgumentList "powershell.exe -NoProfile -Command `"& '$($tg.Source)'; Read-Host 'Done. Press Enter to close'`""; $note = 'topgrade is running in its own window.' }
            else { $note = 'topgrade is not installed yet. Run setup again.' }
        }
        'wu' { $note = Show-WindowsUpdate }
        'winutil' {
            $l = Join-Path ([Environment]::GetFolderPath('Programs')) 'WinUtil (Chris Titus Tech).lnk'
            if (Test-Path $l) { & "$S\Launch-AsUser.ps1" -Target $l } else { $note = 'WinUtil shortcut is missing. Run setup again.' }
        }
        'log' { Start-Process notepad.exe "$S\firstlogon.log" }
    }
    if ($action) { [Console]::Write("$BG$E[2J"); $lastScan = [datetime]::MinValue }
}
