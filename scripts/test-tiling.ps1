# Runs the window manager for real on Windows, with real windows and a real mouse:
#   new windows split the focused tile, closing gives the space back, minimized windows return to their place,
#   dragging and resizing tiles with the mouse, workspaces, full-screen video, games, and recovery after a crash.
# Moves every window on the desktop, so run it on a CI machine:
#   powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\test-tiling.ps1 path\to\win11-magic-wm.exe
param([Parameter(Mandatory = $true)][string]$Wm)
$ErrorActionPreference = 'Stop'
$script:bad = 0
function Check([bool]$ok, [string]$what) { if ($ok) { Write-Host "ok    $what" } else { Write-Host "FAIL  $what"; $script:bad++; Show } }
function Wait-For([scriptblock]$test, [int]$seconds = 6) {
    for ($i = 0; $i -lt $seconds * 20; $i++) { if (& $test) { return $true }; Start-Sleep -Milliseconds 50 }
    return $false
}
$work = Join-Path $env:TEMP 'w11m-tiling-test'
New-Item -ItemType Directory -Force -Path $work | Out-Null
$wmExe = Join-Path $work 'Win11 Magic Install WM.exe'
Copy-Item $Wm $wmExe -Force
$stateFile = Join-Path $env:LOCALAPPDATA 'Win11MagicWM\state.json'

$csc = "$env:SystemRoot\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
Set-Content (Join-Path $work 'app.cs') @'
using System; using System.Drawing; using System.Windows.Forms;
static class P { [System.Runtime.InteropServices.DllImport("user32.dll")] static extern bool SetProcessDPIAware();
    [STAThread] static void Main(string[] a) { SetProcessDPIAware();
        Form f = new Form(); f.Text = a[0]; f.StartPosition = FormStartPosition.Manual; f.Bounds = new Rectangle(150, 120, 420, 300);
        if (a.Length > 1 && a[1] == "full") { f.FormBorderStyle = FormBorderStyle.None; f.Bounds = Screen.PrimaryScreen.Bounds; }
        if (a.Length > 1 && a[1] == "wide") f.MinimumSize = new Size(Screen.PrimaryScreen.Bounds.Width * 65 / 100, 200);
        // Like many real programs: puts its window back where it was last time just after opening
        if (a.Length > 1 && a[1] == "late") { Timer t = new Timer(); t.Interval = 700; t.Tick += delegate { t.Stop(); f.Bounds = new Rectangle(90, 60, 500, 350); }; t.Start(); }
        Application.Run(f); } }
'@
$app = Join-Path $work 'TestApp.exe'
& $csc /nologo /target:winexe "/out:$app" /r:System.Windows.Forms.dll /r:System.Drawing.dll (Join-Path $work 'app.cs')
if ($LASTEXITCODE -ne 0) { throw 'the test window does not compile' }
Copy-Item $app (Join-Path $work 'chrome.exe') -Force
Copy-Item $app (Join-Path $work 'cs2.exe') -Force

Add-Type -TypeDefinition @'
using System; using System.Threading; using System.Runtime.InteropServices;
public static class T {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindow(string c, string t);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool ShowWindowAsync(IntPtr h, int n);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr a, int x, int y, int w, int t, uint f);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] static extern void mouse_event(uint f, int x, int y, uint d, UIntPtr e);
    [DllImport("user32.dll")] static extern void keybd_event(byte k, byte s, uint f, UIntPtr e);
    [DllImport("user32.dll")] static extern bool SystemParametersInfo(uint a, uint b, ref RECT r, uint f);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h, int a, out RECT r, int s);
    [DllImport("user32.dll")] static extern bool AllowSetForegroundWindow(int pid);
    public static void Allow() { AllowSetForegroundWindow(-1); }
    [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
    public static IntPtr Host() { return FindWindow("Win11MagicWmHost", null); }
    public static IntPtr Find(string t) { return FindWindow(null, t); } // PowerShell turns $null into an empty string
    public static RECT Rect(IntPtr h) { RECT r; DwmGetWindowAttribute(h, 9, out r, 16); return r; }
    public static RECT Work() { RECT r = new RECT(); SystemParametersInfo(0x30, 0, ref r, 0); return r; }
    public static void Click(int x, int y) { SetCursorPos(x, y); Thread.Sleep(60); mouse_event(2, 0, 0, 0, UIntPtr.Zero); Thread.Sleep(40); mouse_event(4, 0, 0, 0, UIntPtr.Zero); Thread.Sleep(150); }
    public static void Drag(int x, int y, int tx, int ty) {
        SetCursorPos(x, y); Thread.Sleep(150); mouse_event(2, 0, 0, 0, UIntPtr.Zero); Thread.Sleep(150);
        for (int i = 1; i <= 20; i++) { SetCursorPos(x + (tx - x) * i / 20, y + (ty - y) * i / 20); mouse_event(1, 0, 0, 0, UIntPtr.Zero); Thread.Sleep(25); }
        Thread.Sleep(150); mouse_event(4, 0, 0, 0, UIntPtr.Zero); Thread.Sleep(100); }
    public static void WinKey(byte k) { keybd_event(0x5B, 0, 0, UIntPtr.Zero); keybd_event(k, 0, 0, UIntPtr.Zero); Thread.Sleep(50); keybd_event(k, 0, 2, UIntPtr.Zero); keybd_event(0x5B, 0, 2, UIntPtr.Zero); Thread.Sleep(100); }
}
'@
[void][T]::SetProcessDPIAware()
function Win([string]$t) { [T]::Find($t) }
function Open([string]$t, [string]$kind = '', [string]$exe = $app) {
    $p = Start-Process $exe -ArgumentList "$t $kind" -PassThru
    if (-not (Wait-For { (Win $t) -ne [IntPtr]::Zero })) { throw "window $t did not open" }
    $p
}
function Close-Win([string]$t) { [void][T]::PostMessage((Win $t), 0x10, [IntPtr]::Zero, [IntPtr]::Zero) }
function Click-Win([string]$t) { $r = [T]::Rect((Win $t)); [T]::Click([int](($r.L + $r.R) / 2), [int](($r.T + $r.B) / 2)) }
function Wm-Cmd([string]$c) { & $wmExe cmd $c | Out-Null; Start-Sleep -Milliseconds 100 }
function State { try { [IO.File]::ReadAllText($stateFile) | ConvertFrom-Json } catch { $null } }
function Show {
    foreach ($t in 'A', 'B', 'C', 'D', 'video', 'game') { $h = Win $t; if ($h -ne [IntPtr]::Zero) { $r = [T]::Rect($h); Write-Host "      $t $($r.L),$($r.T) - $($r.R),$($r.B) visible $([T]::IsWindowVisible($h))" } }
    if (Test-Path $stateFile) { Write-Host "      $([IO.File]::ReadAllText($stateFile))" }
}
# Tiles as fractions of the work area, e.g. @(0, 0, .5, 1) for the left half. Allows for gaps and rounding.
function At([string]$t, $f) {
    $h = Win $t; if ($h -eq [IntPtr]::Zero -or -not [T]::IsWindowVisible($h)) { return $false }
    $r = [T]::Rect($h); $w = [T]::Work(); $x = $w.R - $w.L; $y = $w.B - $w.T
    [math]::Abs($r.L - $w.L - $f[0] * $x) -le 14 -and [math]::Abs($r.T - $w.T - $f[1] * $y) -le 14 -and
    [math]::Abs($r.R - $w.L - $f[2] * $x) -le 14 -and [math]::Abs($r.B - $w.T - $f[3] * $y) -le 14
}
$full = @(0, 0, 1, 1); $left = @(0, 0, .5, 1); $right = @(.5, 0, 1, 1); $rightTop = @(.5, 0, 1, .5); $rightBottom = @(.5, .5, 1, 1)

# As on an installed PC: Windows' own Win+key shortcuts are off, so ours can be registered
$policy = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer'
New-Item $policy -Force | Out-Null; Set-ItemProperty $policy NoWinKeys 1 -Type DWord
Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue; Start-Sleep -Seconds 4
if (-not (Get-Process explorer -ErrorAction SilentlyContinue)) { Start-Process explorer; Start-Sleep -Seconds 4 }

# Nothing else on the desktop to tile
Get-Process | Where-Object { $_.MainWindowHandle -ne 0 -and $_.Id -ne $PID -and $_.ProcessName -notin 'explorer', 'powershell', 'cmd', 'conhost' } | ForEach-Object { Write-Host "open: $($_.ProcessName) '$($_.MainWindowTitle)'" }
Remove-Item $stateFile, (Join-Path (Split-Path $stateFile) 'layout.txt') -Force -ErrorAction SilentlyContinue
$wmProc = Start-Process $wmExe -PassThru
Check (Wait-For { (State).online }) 'the window manager starts'
Wm-Cmd 'focus-workspace 4' # away from anything that was already open
$procs = @()
try {
    $procs += Open 'A'
    Check (Wait-For { At 'A' $full }) 'one window fills the screen'
    Click-Win 'A'; $procs += Open 'B'
    Check (Wait-For { (At 'A' $left) -and (At 'B' $right) }) 'a second one splits it'
    Click-Win 'B'; $procs += Open 'C'
    Check (Wait-For { (At 'A' $left) -and (At 'B' $rightTop) -and (At 'C' $rightBottom) }) 'a third one splits the focused tile'
    Click-Win 'A'; $procs += Open 'D' 'late'
    Start-Sleep -Milliseconds 1500
    Check (Wait-For { (At 'B' $rightTop) -and (At 'C' $rightBottom) }) 'opening from the left tile leaves the right ones alone'
    Check (Wait-For { (At 'A' @(0, 0, .5, .5)) -and (At 'D' @(0, .5, .5, 1)) }) 'a program that restores its old size is put back in its tile'

    Close-Win 'D'
    Check (Wait-For { (At 'A' $left) -and (At 'B' $rightTop) -and (At 'C' $rightBottom) }) 'closing gives the space to the neighbour only'
    [void][T]::ShowWindowAsync((Win 'B'), 6)
    Check (Wait-For { (At 'A' $left) -and (At 'C' $right) }) 'minimizing makes room'
    [void][T]::ShowWindowAsync((Win 'B'), 9)
    Check (Wait-For { (At 'A' $left) -and (At 'B' $rightTop) -and (At 'C' $rightBottom) }) 'a restored window returns to its place'
    [void][T]::SetWindowPos((Win 'C'), [IntPtr]::Zero, 40, 40, 300, 200, 0x14)
    Check (Wait-For { At 'C' $rightBottom }) 'a window that moves by itself is put back'

    # ---- the mouse
    $a = [T]::Rect((Win 'A')); $b = [T]::Rect((Win 'B')); $c = [T]::Rect((Win 'C'))
    [T]::Drag($a.L + 150, $a.T + 14, $b.R - 60, [int]($b.T + ($b.B - $b.T) * 0.8))
    Check (Wait-For { (At 'B' @(0, 0, .5, .5)) -and (At 'A' @(0, .5, .5, 1)) -and (At 'C' $right) }) 'dropping a tile on the lower half of another one puts it below that one'
    $r = @('A', 'B', 'C') | ForEach-Object { [T]::Rect((Win $_)) }
    $area = 0; foreach ($q in $r) { $area += ($q.R - $q.L) * ($q.B - $q.T) }
    $w = [T]::Work(); Check ($area -gt 0.9 * ($w.R - $w.L) * ($w.B - $w.T)) 'and the tiles still fill the screen'
    foreach ($t in 'A', 'B', 'C') { Close-Win $t }
    [void](Wait-For { (Win 'A') -eq [IntPtr]::Zero -and (Win 'B') -eq [IntPtr]::Zero -and (Win 'C') -eq [IntPtr]::Zero })
    $procs += Open 'A'; [void](Wait-For { At 'A' $full }); Click-Win 'A'; $procs += Open 'B'; [void](Wait-For { At 'B' $right }); Click-Win 'B'
    $a = [T]::Rect((Win 'A')); $mid = [int](($a.T + $a.B) / 2); $shift = [int](([T]::Work().R - [T]::Work().L) * 0.15)
    [T]::Drag($a.R + 1, $mid, $a.R - $shift, $mid)
    Check (Wait-For { (At 'A' @(0, 0, .35, 1)) -and (At 'B' @(.35, 0, 1, 1)) }) 'dragging an edge resizes both tiles'
    Click-Win 'B'; Wm-Cmd 'resize-axis horizontal decrease'; Wm-Cmd 'resize-axis horizontal decrease'; Wm-Cmd 'resize-axis horizontal decrease'
    Check (Wait-For { (At 'A' $left) -and (At 'B' $right) }) 'resizing with the keyboard works from the right-hand tile too'
    Wm-Cmd 'toggle-split'
    Check (Wait-For { (At 'A' @(0, 0, 1, .5)) -and (At 'B' @(0, .5, 1, 1)) }) 'the split can be flipped'
    Wm-Cmd 'toggle-split'

    Close-Win 'B'; [void](Wait-For { At 'A' $full }); Click-Win 'A'; $procs += Open 'C' 'wide'
    Check (Wait-For { $a = [T]::Rect((Win 'A')); $c = [T]::Rect((Win 'C')); $w = [T]::Work(); $a.R -lt $c.L -and $c.R -le $w.R -and ($c.R - $c.L) -gt 0.6 * ($w.R - $w.L) }) 'a program with a large minimum size gets that room instead of covering its neighbour'
    Close-Win 'C'; [void](Wait-For { At 'A' $full }); Click-Win 'A'; $procs += Open 'B'; [void](Wait-For { At 'B' $right }); Click-Win 'B'

    # ---- workspaces
    # Windows Server keeps some Win+key combinations for itself, whatever the policy says
    Write-Host "      hotkeys held by Windows here: $((State).failed_hotkeys)"
    for ($i = 0; $i -lt 6; $i++) { [T]::WinKey(0x36); [T]::WinKey(0x35) } # Super+6, Super+5
    Start-Sleep -Milliseconds 600
    Check (Wait-For { (At 'A' $left) -and (At 'B' $right) }) 'switching workspaces quickly keeps every window and its place'
    Check ([T]::GetForegroundWindow() -eq (Win 'B')) 'and the window used last has the focus'
    [T]::WinKey(0x36) # Super+6
    Check (Wait-For { (State).active_workspace -eq 5 -and -not [T]::IsWindowVisible((Win 'A')) }) 'Super+6 goes to an empty workspace'
    Start-Sleep -Milliseconds 800
    $s = State
    Check ($s.active_workspace -eq 5 -and $s.populated[4] -and -not $s.populated[5]) 'and nothing is pulled along'
    $m = $s.monitors[0]
    Check ($m.w -gt 0 -and $m.focused -and $m.active_workspace -eq 5 -and $m.populated.Count -eq 10) 'state.json has every monitor'
    Check (@($s.windows | Where-Object { $_.id -eq [long](Win 'A') -and $_.monitor -eq 0 -and $_.workspace -eq 4 }).Count -eq 1) 'and says where hidden windows are'
    [T]::Allow(); Wm-Cmd "focus-window $([long](Win 'A'))"
    Check (Wait-For { (State).active_workspace -eq 4 -and [T]::GetForegroundWindow() -eq (Win 'A') }) 'a dock can bring a hidden window back'
    Click-Win 'B'; Close-Win 'B'
    Check (Wait-For { (At 'A' $full) -and [T]::GetForegroundWindow() -eq (Win 'A') }) 'closing a window focuses the one next to it'
    $procs += Open 'B'; [void](Wait-For { At 'B' $right }); Click-Win 'B'; Wm-Cmd 'focus-workspace 5'
    Wm-Cmd "focus-workspace 4 $($m.x + 5) $($m.y + 5)"
    Check (Wait-For { (At 'A' $left) -and (At 'B' $right) }) 'a command can name its monitor'

    # ---- killed while windows are hidden
    Wm-Cmd 'focus-workspace 5'; [void](Wait-For { -not [T]::IsWindowVisible((Win 'A')) })
    Stop-Process -Id $wmProc.Id -Force; $wmProc.WaitForExit()
    $wmProc = Start-Process $wmExe -PassThru
    Start-Sleep -Milliseconds 800
    Check ((State).active_workspace -eq 5 -and -not [T]::IsWindowVisible((Win 'A'))) 'a killed window manager comes back on the same workspace'
    Wm-Cmd 'focus-workspace 4'
    Check (Wait-For { (At 'A' $left) -and (At 'B' $right) }) 'with every window in its place'

    # ---- an update, and a restart of the PC: the programs open again, in another order and somewhere else
    Wm-Cmd 'resize-axis horizontal increase'; Click-Win 'B'; Wm-Cmd 'send-to-workspace 6'
    $procs += Open 'C'; [void](Wait-For { At 'C' $right }); Start-Sleep -Milliseconds 2500
    & $wmExe quit; [void]$wmProc.WaitForExit(4000)
    $wmProc = Start-Process $wmExe -PassThru; Start-Sleep -Seconds 1
    Check (Wait-For { -not [T]::IsWindowVisible((Win 'B')) -and [T]::IsWindowVisible((Win 'A')) -and [T]::IsWindowVisible((Win 'C')) }) 'an update keeps windows on their workspaces'
    $wasA = [T]::Rect((Win 'A')); $wasC = [T]::Rect((Win 'C'))
    [void][T]::SendMessage([T]::Host(), 0x11, [IntPtr]::Zero, [IntPtr]::Zero) # Windows announces a shutdown
    foreach ($t in 'A', 'B', 'C') { Close-Win $t }
    [void](Wait-For { (Win 'A') -eq [IntPtr]::Zero -and (Win 'B') -eq [IntPtr]::Zero -and (Win 'C') -eq [IntPtr]::Zero }); Start-Sleep -Seconds 2
    Stop-Process -Id $wmProc.Id -Force; $wmProc.WaitForExit()
    $wmProc = Start-Process $wmExe -PassThru; Start-Sleep -Seconds 1
    foreach ($t in 'C', 'B', 'A') { $procs += Open $t; Start-Sleep -Milliseconds 400 }
    Check (Wait-For { $a = [T]::Rect((Win 'A')); $c = [T]::Rect((Win 'C')); [math]::Abs($a.R - $wasA.R) -le 4 -and [math]::Abs($c.L - $wasC.L) -le 4 -and -not [T]::IsWindowVisible((Win 'B')) }) 'programs that open again after a restart go back to their tile and workspace'
    Close-Win 'C'; [void](Wait-For { At 'A' $full }); Wm-Cmd 'focus-workspace 6'
    Check (Wait-For { At 'B' $full }) 'also on a workspace you were not on'
    Wm-Cmd 'focus-workspace 4'

    # ---- full-screen video is not a game, a game is
    $v = Open 'video' 'full' (Join-Path $work 'chrome.exe'); $procs += $v
    $scr = [T]::Rect((Win 'video')); Start-Sleep -Seconds 3
    $now = [T]::Rect((Win 'video'))
    Check (-not (State).shield -and $now.R -eq $scr.R -and $now.B -eq $scr.B) 'a full-screen video is left alone and tiling stays on'
    $v.Kill(); $v.WaitForExit()
    $g = Open 'game' 'full' (Join-Path $work 'cs2.exe'); $procs += $g; Click-Win 'game'
    Check (Wait-For { (State).shield }) 'a game switches the shield on'
    $now = [T]::Rect((Win 'game')); Check ($now.R -eq $scr.R -and $now.B -eq $scr.B) 'and is not touched'
    $g.Kill(); $g.WaitForExit()
    Check (Wait-For { -not (State).shield }) 'the shield goes off afterwards'

    Wm-Cmd 'focus-workspace 7'
    & $wmExe quit
    Check ($wmProc.WaitForExit(4000) -and (Wait-For { [T]::IsWindowVisible((Win 'A')) -and [T]::IsWindowVisible((Win 'B')) })) 'quitting brings every window back'
} finally {
    $procs | Where-Object { $_ -and -not $_.HasExited } | Stop-Process -Force -ErrorAction SilentlyContinue
    if (-not $wmProc.HasExited) { $wmProc.Kill() }
}
if ($script:bad) { Write-Host "$($script:bad) checks failed"; exit 1 }
Write-Host 'All tiling checks passed'
