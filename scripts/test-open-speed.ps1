# Opens the launcher, the menus and folders on Windows the way the desktop does (real shortcut keys, through the window
# manager) and times each from the key press until it is on the screen.
#   powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\test-open-speed.ps1 -Wm path\to\win11-magic-wm.exe
# With -Source and -Compare it times an older version and checks nothing.
param([Parameter(Mandatory = $true)][string]$Wm, [string]$Source = '', [switch]$Compare)
$ErrorActionPreference = 'Stop'
if (-not $Source) { $Source = Join-Path (Split-Path -Parent $PSScriptRoot) 'app\source' }
$script:bad = 0
function Check([bool]$ok, [string]$what) { if ($ok) { Write-Host "ok    $what" } else { Write-Host "FAIL  $what"; $script:bad++ } }
$work = Join-Path $env:TEMP $(if ($Compare) { 'w11m-open-before' } else { 'w11m-open' })
$state = Join-Path $env:USERPROFILE '.config\desktop-theme'
$files = Join-Path $env:LOCALAPPDATA 'Files'
Remove-Item $work -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path $work, $state, $files | Out-Null
$utf8 = New-Object System.Text.UTF8Encoding($false)
[IO.File]::WriteAllText("$state\current-theme", 'nord', $utf8)
[IO.File]::WriteAllText("$state\bar-layout", 'native-top', $utf8)
Copy-Item "$Source\*.ps1", "$Source\*.json", "$Source\menu.txt" $work
Copy-Item $Wm "$work\Win11 Magic Install WM.exe"
$csc = "$env:SystemRoot\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
$refs = '/r:System.Windows.Forms.dll', '/r:System.Drawing.dll'
foreach ($t in @('Launcher', 'Launcher'), @('Menu', 'Menu'), @('QuickSettings', 'QuickSettings'), @('ThemeMenu', 'Themes'), @('Keybinds', 'Keybinds'), @('Capture', 'Capture'), @('Ready', 'Ready')) {
    if (-not (Test-Path "$Source\$($t[0]).cs")) { continue }
    & $csc /nologo /codepage:65001 /target:winexe /optimize+ "/out:$work\Win11 Magic Install $($t[1]).exe" @refs "$Source\$($t[0]).cs"
    if ($LASTEXITCODE -ne 0) { throw "$($t[0]).cs does not compile" }
}
# Stands in for the Files app: a window, straight away
[IO.File]::WriteAllText("$work\files.cs", 'using System.Windows.Forms; class F { [System.STAThread] static void Main(string[] a) { Form f = new Form(); f.Text = "Files " + string.Join(" ", a); Application.Run(f); } }')
& $csc /nologo /target:winexe "/out:$files\Files.App.Launcher.exe" @refs "$work\files.cs"

Add-Type -ReferencedAssemblies System.Drawing @'
using System; using System.Collections.Generic; using System.Diagnostics; using System.Runtime.InteropServices; using System.Text; using System.Threading;
public static class O {
    delegate bool EnumProc(IntPtr h, IntPtr l);
    [StructLayout(LayoutKind.Sequential)] struct RECT { public int L, T, R, B; }
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc f, IntPtr l);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] static extern void keybd_event(byte v, byte s, uint f, UIntPtr e);
    [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr h);
    [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr h, IntPtr dc);
    [DllImport("gdi32.dll")] static extern uint GetPixel(IntPtr dc, int x, int y);
    [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleDC(IntPtr dc);
    [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleBitmap(IntPtr dc, int w, int h);
    [DllImport("gdi32.dll")] static extern IntPtr SelectObject(IntPtr dc, IntPtr o);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr o);
    [DllImport("gdi32.dll")] static extern bool DeleteDC(IntPtr dc);
    [DllImport("gdi32.dll")] static extern bool BitBlt(IntPtr to, int x, int y, int w, int h, IntPtr from, int fx, int fy, uint op);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindow(string c, string t);
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
    public static IntPtr Last;
    public static double Seen;    // when the window was first there, drawn or not
    public static bool Exists(string t) { return FindWindow(null, t) != IntPtr.Zero; }
    public static string Title(IntPtr h) { StringBuilder b = new StringBuilder(300); GetWindowText(h, b, 300); return b.ToString(); }
    public static uint Pid(IntPtr h) { uint p; GetWindowThreadProcessId(h, out p); return p; }
    static HashSet<IntPtr> Shown() { HashSet<IntPtr> s = new HashSet<IntPtr>(); EnumWindows(delegate(IntPtr h, IntPtr l) { RECT r; if (IsWindowVisible(h) && GetWindowRect(h, out r) && r.R - r.L > 100 && r.B - r.T > 60) s.Add(h); return true; }, IntPtr.Zero); return s; }
    // Reads the screen once: every read waits for the next frame, so four of them would add up to 60 ms to the times
    static bool Drawn(RECT r) {
        IntPtr dc = GetDC(IntPtr.Zero), mem = CreateCompatibleDC(dc), bmp = CreateCompatibleBitmap(dc, 28, 10), old = SelectObject(mem, bmp);
        BitBlt(mem, 0, 0, 28, 10, dc, r.L + 14, r.B - 25, 0x40CC0020);
        bool ok = true; for (int i = 0; i < 4; i++) if (GetPixel(mem, i * 9, 9 - i * 3) == 0xFFFFFF) ok = false;
        SelectObject(mem, old); DeleteObject(bmp); DeleteDC(mem); ReleaseDC(IntPtr.Zero, dc); return ok;
    }
    static bool Down(byte v, bool up) { keybd_event(v, 0, up ? 2u : 0u, UIntPtr.Zero); return true; }
    public static void Press(byte[] keys) { foreach (byte k in keys) Down(k, false); for (int i = keys.Length - 1; i >= 0; i--) Down(keys[i], true); }
    // The shortcut, or for keys that Windows Server keeps for itself (held): what Windows sends the window manager for them
    public static void Send(byte[] keys, int held) { if (held == 0) Press(keys); else PostMessage(FindWindow("Win11MagicWmHost", null), 0x312, (IntPtr)held, IntPtr.Zero); }
    // Milliseconds until a new window is there and has drawn itself over the white desktop; -1 if it never comes
    public static double Time(byte[] keys, int held, int ms) {
        HashSet<IntPtr> before = Shown(); Stopwatch w = Stopwatch.StartNew(); Send(keys, held); Last = IntPtr.Zero; Seen = -1;
        while (w.ElapsedMilliseconds < ms) {
            foreach (IntPtr h in Shown()) { RECT r; if (before.Contains(h) || !GetWindowRect(h, out r)) continue; if (Seen < 0) Seen = w.Elapsed.TotalMilliseconds; if (Drawn(r)) { Last = h; return w.Elapsed.TotalMilliseconds; } }
            Thread.Sleep(1);
        }
        return -1;
    }
}
'@
[void][O]::SetProcessDPIAware()
# A white desktop with nothing on it, so a window that has drawn itself stands out
Add-Type -Name D -Namespace N -MemberDefinition '[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern bool SystemParametersInfo(uint a, uint b, string s, uint f); [DllImport("user32.dll")] public static extern bool SetSysColors(int n, int[] e, int[] c);'
[void][N.D]::SystemParametersInfo(20, 0, '', 3); [void][N.D]::SetSysColors(1, @(1), @(0xFFFFFF))
# As on an installed PC: Windows' own Win+key shortcuts are off, so ours can be registered
$policy = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer'
New-Item $policy -Force | Out-Null; Set-ItemProperty $policy NoWinKeys 1 -Type DWord
Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue; Start-Sleep -Seconds 4
if (-not (Get-Process explorer -ErrorAction SilentlyContinue)) { Start-Process explorer; Start-Sleep -Seconds 4 }
(New-Object -ComObject Shell.Application).MinimizeAll(); Start-Sleep -Seconds 1

$wmProc = Start-Process "$work\Win11 Magic Install WM.exe" -PassThru
Start-Sleep -Seconds 2
$W = [byte]0x5B; $ctrl = [byte]0x11; $shift = [byte]0x10; $alt = [byte]0x12
$ways = @(
    @('Super+Space (launcher)', @($W, [byte]0x20), 1),
    @('Super+Alt+Space (menu)', @($W, $alt, [byte]0x20), 2),
    @('Super+Esc (power menu)', @($W, [byte]0x1B), 3),
    @('Super+A (quick settings)', @($W, [byte]0x41), 4),
    @('Super+K (shortcuts)', @($W, [byte]0x4B), 6),
    @('Super+Ctrl+Shift+Space (themes)', @($W, $ctrl, $shift, [byte]0x20), 16),
    @('Super+Ctrl+V (clipboard)', @($W, $ctrl, [byte]0x56), 7),
    @('Super+E (folder, stand-in app)', @($W, [byte]0x45), 9)
)
if (-not $Compare) {
    for ($i = 0; $i -lt 100 -and -not [O]::Exists('Win11MagicReady'); $i++) { Start-Sleep -Milliseconds 100 }
    Check ([O]::Exists('Win11MagicReady')) 'the window manager starts the program that keeps the menus loaded'
}
Start-Sleep -Seconds 12
$ready = Get-Process 'Win11 Magic Install Ready' -ErrorAction SilentlyContinue
# Windows Server keeps some Win+key combinations for itself, whatever the policy says
$held = @((Get-Content (Join-Path $env:LOCALAPPDATA 'Win11MagicWM\state.json') -Raw | ConvertFrom-Json).failed_hotkeys)
Write-Host "      shortcuts held by Windows here: $held"
function Held([int]$id) { if ($held -contains $id) { $id } else { 0 } }
$launcher = $ways[0]; $power = $ways[2]
$slow = @()
foreach ($way in $ways) {
    $times = @(); $seen = @(); $front = 0
    for ($i = 0; $i -lt 6; $i++) {
        $cpu = if ($ready) { $ready.Refresh(); $ready.TotalProcessorTime.TotalMilliseconds }
        $t = [O]::Time([byte[]]$way[1], (Held $way[2]), 5000)
        $times += [Math]::Round($t); $seen += [Math]::Round([O]::Seen)
        if ($ready -and $i -eq 0) { $ready.Refresh(); $work1 = [Math]::Round($ready.TotalProcessorTime.TotalMilliseconds - $cpu) }
        if ($t -lt 0) { continue }
        $h = [O]::Last
        Start-Sleep -Milliseconds 250
        if ([O]::GetForegroundWindow() -eq $h) { $front++ }
        if (-not $Compare -and $way[0] -notmatch 'folder' -and [O]::Pid($h) -ne $ready.Id) { $slow += $way[0] }
        [void][O]::PostMessage($h, 0x10, [IntPtr]::Zero, [IntPtr]::Zero)
        for ($n = 0; $n -lt 60 -and [O]::IsWindow($h); $n++) { Start-Sleep -Milliseconds 50 }
        Start-Sleep -Milliseconds 700
    }
    $rest = @($times | Select-Object -Skip 1 | Sort-Object)
    Write-Host ("TIME  {0,-34} first {1,5} ms, then {2,5} ms   [{3}]   there at [{4}]   processor, first: {5}" -f $way[0], $times[0], $rest[2], ($times -join ', '), ($seen -join ', '), $work1)
    if (-not $Compare) {
        Check (@($times | Where-Object { $_ -lt 0 }).Count -eq 0 -and $front -eq 6) "$($way[0]): opens and gets the keyboard every time ($front of 6)"
        # Starting a program for it takes 100 ms or more on the same machine
        $usual = @($seen | Sort-Object)[3]
        if ($way[0] -notmatch 'folder') { Check ($usual -ge 0 -and $usual -lt 80) "$($way[0]): its window is there at once ($usual ms)" }
    }
}
if (-not $Compare) {
    Check ($slow.Count -eq 0) "every menu came from the loaded program $($slow | Select-Object -Unique)"
    $ready.Refresh()
    Write-Host ("MEM   loaded menus: {0:n0} MB working set, {1:n0} MB private, {2} handles" -f ($ready.WorkingSet64 / 1MB), ($ready.PrivateMemorySize64 / 1MB), $ready.HandleCount)
    $cpu = $ready.TotalProcessorTime.TotalMilliseconds; Start-Sleep -Seconds 5; $ready.Refresh()
    Check (($ready.TotalProcessorTime.TotalMilliseconds - $cpu) -lt 20) 'it does nothing while no menu is open'

    # The same shortcut again closes it
    [void][O]::Time([byte[]]$launcher[1], (Held 1), 8000); $h = [O]::Last; Start-Sleep -Milliseconds 400
    [O]::Send([byte[]]$launcher[1], (Held 1))
    for ($n = 0; $n -lt 60 -and [O]::IsWindow($h); $n++) { Start-Sleep -Milliseconds 50 }
    Check ($h -ne [IntPtr]::Zero -and -not [O]::IsWindow($h)) 'the same shortcut closes the launcher again'
    Start-Sleep -Milliseconds 500

    # An update can replace a menu while it is loaded, and the new one is used
    $menu = "$work\Win11 Magic Install Menu.exe"
    [IO.File]::WriteAllText("$work\new.cs", 'using System.Windows.Forms; class F { [System.STAThread] static void Main(string[] a) { Form f = new Form(); f.Text = "New menu " + string.Join(",", a); f.BackColor = System.Drawing.Color.Navy; Application.Run(f); } }')
    & $csc /nologo /target:winexe "/out:$menu" @refs "$work\new.cs"
    Check ($LASTEXITCODE -eq 0) 'a loaded menu can be replaced'
    [void][O]::Time([byte[]]$power[1], (Held 3), 8000)
    Check ([O]::Title([O]::Last) -eq 'New menu system') "and the new one opens ($([O]::Title([O]::Last)))"
    [void][O]::PostMessage([O]::Last, 0x10, [IntPtr]::Zero, [IntPtr]::Zero); Start-Sleep -Milliseconds 500

    # Without it, everything still opens, and it comes back
    Stop-Process -Id $ready.Id -Force; Start-Sleep -Milliseconds 500
    $t = [O]::Time([byte[]]$launcher[1], (Held 1), 8000)
    Check ($t -gt 0) "the launcher opens without it too ($([Math]::Round($t)) ms)"
    for ($i = 0; $i -lt 60 -and -not [O]::Exists('Win11MagicReady'); $i++) { Start-Sleep -Milliseconds 100 }
    Check ([O]::Exists('Win11MagicReady')) 'and it is started again'

    # What the desktop starts for you as administrator must not run at the scheduled tasks' low priority
    & "$work\Launch-AsUser.ps1" -Target "$files\Files.App.Launcher.exe" -Arguments 'priority'
    for ($i = 0; $i -lt 80 -and -not [O]::Exists('Files priority'); $i++) { Start-Sleep -Milliseconds 100 }
    $p = Get-Process 'Files.App.Launcher' -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -eq 'Files priority' } | Select-Object -First 1
    Check ("$($p.PriorityClass)" -eq 'Normal') "programs started from an update run at normal priority ($($p.PriorityClass))"
    if (Test-Path "$env:LOCALAPPDATA\CustomDesktop\ready.log") { Get-Content "$env:LOCALAPPDATA\CustomDesktop\ready.log"; Check $false 'nothing was logged as an error' }
}
Get-Process 'Win11 Magic Install*', 'Files.App.Launcher' -ErrorAction SilentlyContinue | Stop-Process -Force
if ($script:bad) { Write-Host "$script:bad failed"; exit 1 }
Write-Host 'Done'
