# Set-Displays.ps1 - every monitor at its native resolution and its highest refresh rate, arranged like the PC
# had them before. The app saves that arrangement in profile.json ("displays": each screen's EDID name, resolution,
# position, main screen): from this PC's Linux desktop (Hyprland, sway, KDE, X11) or Windows when the stick is for
# this PC, or from Check This PC when it's for another one. Without it (or if the screens differ): one clean row in
# the order Windows sees them, the main screen being the one you picked or the best one.
# Runs during setup, at each sign-in until a real graphics driver is in (the first run is often on Windows' basic
# display driver, which has no high refresh rates), and from Start > Desktop > Fix displays.
#   -Capture  prints this PC's current arrangement as JSON (the Windows app saves it for the stick); changes nothing
#   -AtLogon  the sign-in run: removes its own sign-in task once the graphics driver is in and every screen is set
param([string]$Main = '', [switch]$Capture, [switch]$AtLogon)
$S = 'C:\Windows\Setup\Scripts'
$Prof = $null; try { $Prof = Get-Content "$S\profile.json" -Raw -ErrorAction Stop | ConvertFrom-Json } catch { }
if (-not $Main -and $Prof) { $Main = [string]$Prof.mainScreen }
$log = "$S\displays.log"
function Log([string]$m) { if ($Capture) { return }; try { Add-Content $log "$(Get-Date -Format s)  $m" } catch { } }

Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public static class Displays {
    [StructLayout(LayoutKind.Sequential)] public struct LUID { public uint Low; public int High; }
    [StructLayout(LayoutKind.Sequential)] struct RATIONAL { public uint Num, Den; }
    [StructLayout(LayoutKind.Sequential)] struct PATH_SOURCE { public LUID adapterId; public uint id, modeInfoIdx, statusFlags; }
    [StructLayout(LayoutKind.Sequential)] struct PATH_TARGET {
        public LUID adapterId; public uint id, modeInfoIdx; public int outputTechnology, rotation, scaling;
        public RATIONAL refreshRate; public int scanLineOrdering, targetAvailable; public uint statusFlags;
    }
    [StructLayout(LayoutKind.Sequential)] struct PATH_INFO { public PATH_SOURCE source; public PATH_TARGET target; public uint flags; }
    [StructLayout(LayoutKind.Explicit, Size = 64)] struct MODE_INFO { [FieldOffset(0)] public int infoType; }
    [StructLayout(LayoutKind.Sequential)] struct HEADER { public int type; public uint size; public LUID adapterId; public uint id; }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct SOURCE_NAME {
        public HEADER header; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string gdiName;
    }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct TARGET_NAME {
        public HEADER header; public uint flags; public int outputTechnology; public ushort edidManufactureId, edidProductCodeId;
        public uint connectorInstance;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)] public string friendlyName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string devicePath;
    }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] public struct DEVMODE {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
        public short dmSpecVersion, dmDriverVersion, dmSize, dmDriverExtra;
        public int dmFields, dmPositionX, dmPositionY, dmDisplayOrientation, dmDisplayFixedOutput;
        public short dmColor, dmDuplex, dmYResolution, dmTTOption, dmCollate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
        public short dmLogPixels;
        public int dmBitsPerPel, dmPelsWidth, dmPelsHeight, dmDisplayFlags, dmDisplayFrequency;
        public int dmICMMethod, dmICMIntent, dmMediaType, dmDitherType, dmReserved1, dmReserved2, dmPanningWidth, dmPanningHeight;
    }
    [DllImport("user32.dll")] static extern int GetDisplayConfigBufferSizes(uint flags, out uint paths, out uint modes);
    [DllImport("user32.dll")] static extern int QueryDisplayConfig(uint flags, ref uint numPaths, [Out] PATH_INFO[] paths, ref uint numModes, [Out] MODE_INFO[] modes, IntPtr topology);
    [DllImport("user32.dll")] static extern int DisplayConfigGetDeviceInfo(ref SOURCE_NAME info);
    [DllImport("user32.dll")] static extern int DisplayConfigGetDeviceInfo(ref TARGET_NAME info);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool EnumDisplaySettings(string dev, int mode, ref DEVMODE dm);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int ChangeDisplaySettingsEx(string dev, ref DEVMODE dm, IntPtr hwnd, uint flags, IntPtr param);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int ChangeDisplaySettingsEx(string dev, IntPtr dm, IntPtr hwnd, uint flags, IntPtr param);

    public class Screen {
        public string Gdi, Name, Maker; public int Product; public DEVMODE Current, Best;
        public List<DEVMODE> Modes = new List<DEVMODE>();
        public override string ToString() {
            return Gdi + " '" + Name + "' now " + Current.dmPelsWidth + "x" + Current.dmPelsHeight + "@" + Current.dmDisplayFrequency +
                   " best " + Best.dmPelsWidth + "x" + Best.dmPelsHeight + "@" + Best.dmDisplayFrequency;
        }
    }

    static DEVMODE NewMode() { DEVMODE d = new DEVMODE(); d.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE)); return d; }

    public static List<Screen> List() {
        List<Screen> list = new List<Screen>();
        uint np, nm;
        if (GetDisplayConfigBufferSizes(2, out np, out nm) != 0) return list;   // QDC_ONLY_ACTIVE_PATHS
        PATH_INFO[] paths = new PATH_INFO[np]; MODE_INFO[] modes = new MODE_INFO[nm];
        if (QueryDisplayConfig(2, ref np, paths, ref nm, modes, IntPtr.Zero) != 0) return list;
        for (int i = 0; i < np; i++) {
            SOURCE_NAME s = new SOURCE_NAME();
            s.header.type = 1; s.header.size = (uint)Marshal.SizeOf(typeof(SOURCE_NAME));
            s.header.adapterId = paths[i].source.adapterId; s.header.id = paths[i].source.id;
            if (DisplayConfigGetDeviceInfo(ref s) != 0) continue;
            TARGET_NAME t = new TARGET_NAME();
            t.header.type = 2; t.header.size = (uint)Marshal.SizeOf(typeof(TARGET_NAME));
            t.header.adapterId = paths[i].target.adapterId; t.header.id = paths[i].target.id;
            string name = DisplayConfigGetDeviceInfo(ref t) == 0 ? t.friendlyName : "";
            if (list.Exists(x => x.Gdi == s.gdiName)) continue;   // cloned outputs
            Screen sc = new Screen(); sc.Gdi = s.gdiName; sc.Name = (name ?? "").Trim();
            if (DisplayConfigGetDeviceInfo(ref t) == 0) {
                // EDID maker id (3 letters, stored byte-swapped here) and product code, for telling screens apart
                int v = ((t.edidManufactureId & 0xFF) << 8) | (t.edidManufactureId >> 8);
                sc.Maker = "" + (char)(((v >> 10) & 31) + 64) + (char)(((v >> 5) & 31) + 64) + (char)((v & 31) + 64);
                sc.Product = t.edidProductCodeId;
            }
            sc.Current = NewMode(); EnumDisplaySettings(sc.Gdi, -1, ref sc.Current);   // ENUM_CURRENT_SETTINGS
            // Native resolution = the largest one; then the highest refresh rate at it (32-bit, not interlaced)
            DEVMODE best = sc.Current; DEVMODE m = NewMode();
            for (int k = 0; EnumDisplaySettings(sc.Gdi, k, ref m); k++) {
                if (m.dmBitsPerPel < 32 || (m.dmDisplayFlags & 2) != 0) { m = NewMode(); continue; }
                sc.Modes.Add(m);
                long a = (long)m.dmPelsWidth * m.dmPelsHeight, b = (long)best.dmPelsWidth * best.dmPelsHeight;
                if (a > b || (a == b && m.dmDisplayFrequency > best.dmDisplayFrequency)) best = m;
                m = NewMode();
            }
            sc.Best = best;
            list.Add(sc);
        }
        return list;
    }

    // The highest refresh rate at w x h (32-bit, not interlaced), or the native mode if this screen has no w x h
    public static DEVMODE At(Screen sc, int w, int h) {
        bool found = false; DEVMODE best = sc.Best;
        foreach (DEVMODE m in sc.Modes) {
            if (m.dmPelsWidth != w || m.dmPelsHeight != h) continue;
            if (!found || m.dmDisplayFrequency > best.dmDisplayFrequency) { best = m; found = true; }
        }
        return best;
    }

    // One screen's mode and position, held until Commit(). Returns "" or the error.
    public static string Set(Screen sc, DEVMODE d, int x, int y, bool primary) {
        d.dmFields = 0x20 | 0x80000 | 0x100000 | 0x400000 | 0x40000;   // POSITION | PELSWIDTH | PELSHEIGHT | DISPLAYFREQUENCY | BITSPERPEL
        d.dmPositionX = x; d.dmPositionY = y;
        uint flags = 0x01 | 0x10000000;                                // CDS_UPDATEREGISTRY | CDS_NORESET
        if (primary) flags |= 0x10;                                    // CDS_SET_PRIMARY
        int r = ChangeDisplaySettingsEx(sc.Gdi, ref d, IntPtr.Zero, flags, IntPtr.Zero);
        return r == 0 ? "" : sc.Gdi + " code " + r + "; ";
    }
    public static string Commit() {
        int a = ChangeDisplaySettingsEx(null, IntPtr.Zero, IntPtr.Zero, 0, IntPtr.Zero);
        return a == 0 ? "" : "apply code " + a;
    }

    // Puts main at 0,0 and the rest side by side to its left, vertically centred on it. Returns "" or the error.
    public static string Apply(List<Screen> screens, Screen main, bool keep) {
        string err = "";
        int x = 0;
        foreach (Screen sc in screens) {
            DEVMODE d = sc.Best;
            d.dmFields = 0x20 | 0x80000 | 0x100000 | 0x400000 | 0x40000;   // POSITION | PELSWIDTH | PELSHEIGHT | DISPLAYFREQUENCY | BITSPERPEL
            uint flags = 0x01 | 0x10000000;                                // CDS_UPDATEREGISTRY | CDS_NORESET
            if (keep) d.dmFields &= ~0x20;                                // resolution and refresh only, positions as they are
            else if (sc == main) { d.dmPositionX = 0; d.dmPositionY = 0; flags |= 0x10; }   // CDS_SET_PRIMARY
            else {
                x -= d.dmPelsWidth;
                d.dmPositionX = x; d.dmPositionY = (main.Best.dmPelsHeight - d.dmPelsHeight) / 2;
            }
            int r = ChangeDisplaySettingsEx(sc.Gdi, ref d, IntPtr.Zero, flags, IntPtr.Zero);
            if (r != 0) err += sc.Gdi + " code " + r + "; ";
        }
        int a = ChangeDisplaySettingsEx(null, IntPtr.Zero, IntPtr.Zero, 0, IntPtr.Zero);   // apply everything at once
        if (a != 0) err += "apply code " + a;
        return err;
    }
}
'@

$screens = [Displays]::List()
if ($Capture) {
    # This PC's arrangement, in the same form the Linux app saves (positions in pixels, so lw/lh = w/h)
    # screens without an EDID name (most laptop panels) are kept: they match on maker + product code
    ConvertTo-Json -Depth 3 -Compress -InputObject @($screens | Where-Object { $_.Name -or $_.Product } | ForEach-Object {
        [pscustomobject]@{ w = $_.Current.dmPelsWidth; h = $_.Current.dmPelsHeight; hz = $_.Current.dmDisplayFrequency
            x = $_.Current.dmPositionX; y = $_.Current.dmPositionY; lw = $_.Current.dmPelsWidth; lh = $_.Current.dmPelsHeight
            primary = ($_.Current.dmPositionX -eq 0 -and $_.Current.dmPositionY -eq 0); name = $_.Name; maker = $_.Maker; product = $_.Product }
    })
    exit 0
}
if ($screens.Count -eq 0) { Log 'No displays found'; exit 0 }
$gpu = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | ForEach-Object Name)
Log "graphics: $($gpu -join ', ')"
# ($sc, not $s: PowerShell ignores case, so $s would overwrite the $S folder above)
foreach ($sc in $screens) { Log "found  $sc ($($sc.Maker) $($sc.Product))" }

# ---- the arrangement saved from the PC the stick was built on
$want = @(); if ($Prof -and $Prof.displays) { $want = @($Prof.displays) }
$pairs = [System.Collections.Generic.List[object]]::new()
if ($want.Count) {
    $free = [System.Collections.Generic.List[object]]::new(); foreach ($w in ($want | Sort-Object { [int]$_.x }, { [int]$_.y })) { $free.Add($w) }
    # same EDID name first (identical models: left to right on both), then same maker + product code
    foreach ($sc in ($screens | Sort-Object { $_.Current.dmPositionX })) {
        $w = $free | Where-Object { $_.name -and $sc.Name -and ([string]$_.name).Trim() -eq $sc.Name } | Select-Object -First 1
        if (-not $w) { $w = $free | Where-Object { $_.product -and [int]$_.product -eq $sc.Product -and [string]$_.maker -eq $sc.Maker } | Select-Object -First 1 }
        if ($w) { [void]$free.Remove($w); $pairs.Add([pscustomobject]@{ S = $sc; W = $w; X = 0; Y = 0; Placed = $false }) }
    }
}

$err = ''
if ($pairs.Count) {
    foreach ($p in $pairs) {
        $p | Add-Member Mode ([Displays]::At($p.S, [int]$p.W.w, [int]$p.W.h))
        $p | Add-Member PW $p.Mode.dmPelsWidth; $p | Add-Member PH $p.Mode.dmPelsHeight
        $p | Add-Member LX ([int]$p.W.x); $p | Add-Member LY ([int]$p.W.y)
        $p | Add-Member LW ([Math]::Max(1, [int]$(if ($p.W.lw) { $p.W.lw } else { $p.W.w })))
        $p | Add-Member LH ([Math]::Max(1, [int]$(if ($p.W.lh) { $p.W.lh } else { $p.W.h })))
    }
    # Rebuild the layout screen by screen next to the neighbour it touches there, in Windows' pixels (Linux
    # positions are in scaled units, so they can't be copied 1:1 when screens use different scaling)
    $order = @($pairs | Sort-Object LX, LY)
    $order[0].Placed = $true
    for ($oi = 1; $oi -lt $order.Count; $oi++) {
        $m = $order[$oi]
        $best = $null; $bestScore = -1; $how = ''
        foreach ($p in $order | Where-Object Placed) {
            $yOver = [Math]::Min($m.LY + $m.LH, $p.LY + $p.LH) - [Math]::Max($m.LY, $p.LY)
            $xOver = [Math]::Min($m.LX + $m.LW, $p.LX + $p.LW) - [Math]::Max($m.LX, $p.LX)
            $cand = @()
            if ([Math]::Abs($m.LX - ($p.LX + $p.LW)) -le 2 -and $yOver -gt 0) { $cand += , @('right', $yOver) }
            if ([Math]::Abs($p.LX - ($m.LX + $m.LW)) -le 2 -and $yOver -gt 0) { $cand += , @('left', $yOver) }
            if ([Math]::Abs($m.LY - ($p.LY + $p.LH)) -le 2 -and $xOver -gt 0) { $cand += , @('below', $xOver) }
            if ([Math]::Abs($p.LY - ($m.LY + $m.LH)) -le 2 -and $xOver -gt 0) { $cand += , @('above', $xOver) }
            if (-not $cand) {   # not touching there: the nearest one, side by side or stacked by which way it lies
                $dx = ($m.LX + $m.LW / 2) - ($p.LX + $p.LW / 2); $dy = ($m.LY + $m.LH / 2) - ($p.LY + $p.LH / 2)
                $dir = if ([Math]::Abs($dx) -ge [Math]::Abs($dy)) { if ($dx -ge 0) { 'right' } else { 'left' } } else { if ($dy -ge 0) { 'below' } else { 'above' } }
                $cand += , @($dir, (-1 * [Math]::Sqrt($dx * $dx + $dy * $dy)) - 100000)
            }
            foreach ($c in $cand) { if ($c[1] -gt $bestScore -or -not $best) { $best = $p; $bestScore = $c[1]; $how = $c[0] } }
        }
        $p = $best
        switch ($how) {
            'right' { $m.X = $p.X + $p.PW; $m.Y = $p.Y + [int][Math]::Round(($m.LY - $p.LY) * $p.PH / $p.LH) }
            'left'  { $m.X = $p.X - $m.PW; $m.Y = $p.Y + [int][Math]::Round(($m.LY - $p.LY) * $p.PH / $p.LH) }
            'below' { $m.Y = $p.Y + $p.PH; $m.X = $p.X + [int][Math]::Round(($m.LX - $p.LX) * $p.PW / $p.LW) }
            'above' { $m.Y = $p.Y - $m.PH; $m.X = $p.X + [int][Math]::Round(($m.LX - $p.LX) * $p.PW / $p.LW) }
        }
        $m.Placed = $true
    }
    # main screen: the one you picked, else the main one there, else Windows' current one
    $prim = $null
    if ($Main) { $prim = $pairs | Where-Object { $_.S.Name -like "*$Main*" } | Select-Object -First 1 }
    if (-not $prim) { $prim = $pairs | Where-Object { $_.W.primary } | Select-Object -First 1 }
    if (-not $prim) { $prim = $pairs | Where-Object { $_.S.Current.dmPositionX -eq 0 -and $_.S.Current.dmPositionY -eq 0 } | Select-Object -First 1 }
    if (-not $prim) { $prim = $order[0] }
    $ox = $prim.X; $oy = $prim.Y
    foreach ($p in $pairs) { $p.X -= $ox; $p.Y -= $oy }
    # screens that weren't there when the stick was made: to the right of everything
    $right = ($pairs | ForEach-Object { $_.X + $_.PW } | Measure-Object -Maximum).Maximum
    foreach ($sc in $screens | Where-Object { $pairs.S -notcontains $_ }) {
        $err += [Displays]::Set($sc, $sc.Best, $right, 0, $false); $right += $sc.Best.dmPelsWidth
    }
    foreach ($p in $pairs) { $err += [Displays]::Set($p.S, $p.Mode, $p.X, $p.Y, ($p -eq $prim)) }
    $err += [Displays]::Commit()
    if ($err) { Log "problem: $err" }
    else { Log "set like the PC the stick was built on: $(@($pairs | ForEach-Object { "$($_.S.Name) $($_.PW)x$($_.PH)@$($_.Mode.dmDisplayFrequency) at $($_.X),$($_.Y)" }) -join '; '), main $($prim.S.Name)" }
} else {
    # No saved arrangement for these screens (a PC that wasn't checked, or different screens now): a clean row in
    # the order Windows sees them, every screen at its best mode, centred on the main one with no gaps. The main
    # one is the screen you picked, else the best one (most pixels x refresh rate, so a gaming monitor wins).
    $mainScreen = if ($Main) { $screens | Where-Object { $_.Name -like "*$Main*" } | Select-Object -First 1 } else { $null }
    if (-not $mainScreen) { $mainScreen = $screens | Sort-Object { [long]$_.Best.dmPelsWidth * $_.Best.dmPelsHeight * $_.Best.dmDisplayFrequency } -Descending | Select-Object -First 1 }
    $row = @($screens | Sort-Object { $_.Current.dmPositionX })
    $x = 0; $pos = @{}
    foreach ($sc in $row) { $pos[$sc.Gdi] = $x; $x += $sc.Best.dmPelsWidth }
    $ox = $pos[$mainScreen.Gdi]; $mh = $mainScreen.Best.dmPelsHeight
    foreach ($sc in $row) {
        $err += [Displays]::Set($sc, $sc.Best, $pos[$sc.Gdi] - $ox, [int](($mh - $sc.Best.dmPelsHeight) / 2), ($sc -eq $mainScreen))
    }
    $err += [Displays]::Commit()
    if ($err) { Log "problem: $err" }
    else { Log "set in a row: $(@($row | ForEach-Object { "$($_.Name) $($_.Best.dmPelsWidth)x$($_.Best.dmPelsHeight)@$($_.Best.dmDisplayFrequency)" }) -join ' | '), main $($mainScreen.Name)$(if (-not $Main) { ' (the best screen)' })" }
}
$now = [Displays]::List()
foreach ($sc in $now) { Log "now    $sc" }

# komorebi's animations run at the fastest screen's refresh rate
$hz = ($now | ForEach-Object { $_.Current.dmDisplayFrequency } | Measure-Object -Maximum).Maximum
$kj = Join-Path $env:USERPROFILE '.config\komorebi\komorebi.json'
if ($hz -ge 60 -and (Test-Path $kj)) {
    try {
        $t = [IO.File]::ReadAllText($kj)
        if ($t -notmatch "`"fps`":\s*$hz\b") {
            [IO.File]::WriteAllText($kj, ($t -replace '"fps":\s*\d+', "`"fps`": $hz"), (New-Object System.Text.UTF8Encoding($false)))
            $kc = (Get-Command komorebic.exe -ErrorAction SilentlyContinue).Source
            if ($kc -and (Get-Process komorebi -ErrorAction SilentlyContinue)) { & $kc reload-configuration 2>$null | Out-Null }
            Log "komorebi animations at $hz fps"
        }
    } catch { }
}

# The sign-in run stops once a real graphics driver is in and every screen is at its best refresh rate
if ($AtLogon) {
    $basic = [bool]($gpu | Where-Object { $_ -match 'Basic Display|Basic Render' })
    $allBest = -not ($now | Where-Object { $_.Current.dmDisplayFrequency -lt $_.Best.dmDisplayFrequency })
    $n = 0; try { $n = [int](Get-Content "$S\displays-runs.txt" -ErrorAction Stop) } catch { }
    $n++; Set-Content "$S\displays-runs.txt" $n -ErrorAction SilentlyContinue
    if ((-not $basic -and $allBest -and -not $err) -or $n -ge 10) {
        Unregister-ScheduledTask -TaskName 'CustomDisplays' -Confirm:$false -ErrorAction SilentlyContinue
        Log "sign-in check done after $n sign-in(s)"
    }
}
if ($err) { exit 1 }
