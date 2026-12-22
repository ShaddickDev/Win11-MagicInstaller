# Runs the native bar and the SignalRGB sync for real on Windows, with a stand-in for SignalRGB:
#   1. Bar.cs: takes its strip of the screen, keeps it through a theme change, moves edge without restarting,
#      goes under full-screen windows, and gives the strip back when it closes
#      Then again with a stand-in window manager and made-up sound: workspace buttons, clicks and the visualiser.
#      Leaves pictures of the bar in %TEMP%\w11m-bar-test\pictures.
#   2. Sync-SignalRGB.ps1: on/off, a new effect restarts SignalRGB once, colours follow the theme
# Changes the current account's theme files, so run it on a CI machine:
#   powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\test-bar-and-lights.ps1
$ErrorActionPreference = 'Stop'
$src = Join-Path (Split-Path -Parent $PSScriptRoot) 'app\source'
$script:bad = 0
function Check([bool]$ok, [string]$what) { if ($ok) { Write-Host "ok    $what" } else { Write-Host "FAIL  $what"; $script:bad++ } }
function Wait-For([scriptblock]$test, [int]$seconds = 10) {
    for ($i = 0; $i -lt $seconds * 10; $i++) { if (& $test) { return $true }; Start-Sleep -Milliseconds 100 }
    return $false
}
$csc = "$env:SystemRoot\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
$work = Join-Path $env:TEMP 'w11m-bar-test'
New-Item -ItemType Directory -Force -Path $work | Out-Null
$state = Join-Path $env:USERPROFILE '.config\desktop-theme'
New-Item -ItemType Directory -Force -Path $state | Out-Null
$utf8 = New-Object System.Text.UTF8Encoding($false)
function Set-State([string]$file, [string]$text) { [IO.File]::WriteAllText((Join-Path $state $file), $text, $utf8) }
function Set-Palette([string]$bg, [string]$ac) { Set-State 'palette.json' "{ `"theme`": `"nord`", `"background`": `"$bg`", `"foreground`": `"#d8dee9`", `"accent`": `"$ac`" }" }

# ---- 1. the native bar
Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -TypeDefinition @'
using System; using System.Text; using System.Drawing; using System.Runtime.InteropServices;
public static class W {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindow(string c, string t);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr h, int i);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] static extern bool SystemParametersInfo(uint a, uint b, ref RECT r, uint f);
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] static extern void mouse_event(uint f, int x, int y, int d, UIntPtr e);
    public static void Click(int x, int y) { SetCursorPos(x, y); System.Threading.Thread.Sleep(150); mouse_event(2, 0, 0, 0, UIntPtr.Zero); mouse_event(4, 0, 0, 0, UIntPtr.Zero); }
    public static void Wheel(int d) { mouse_event(0x800, 0, 0, d, UIntPtr.Zero); }
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] public struct DEVMODE {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string name; public short specVersion, driverVersion, size, driverExtra; public int fields, posX, posY, orientation, fixedOutput;
        public short color, duplex, yRes, ttOption, collate; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string form; public short logPixels; public int bits, width, height, flags, freq;
        public int a, b, c, d, e, f, g, h; }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool EnumDisplaySettings(string dev, int n, ref DEVMODE m);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int ChangeDisplaySettings(ref DEVMODE m, int flags);
    public static int Resize(int w, int h) { DEVMODE m = new DEVMODE(); m.size = (short)Marshal.SizeOf(typeof(DEVMODE)); EnumDisplaySettings(null, -1, ref m); m.width = w; m.height = h; m.fields = 0x180000; return ChangeDisplaySettings(ref m, 0); }
    [DllImport("user32.dll")] static extern int GetSystemMetrics(int i);
    public static Rectangle Screen() { return new Rectangle(0, 0, GetSystemMetrics(0), GetSystemMetrics(1)); }
    public static IntPtr Bar() { return FindWindow(null, "Win11MagicBar"); }
    public static RECT Rect(IntPtr h) { RECT r; GetWindowRect(h, out r); return r; }
    public static RECT Work() { RECT r = new RECT(); SystemParametersInfo(0x30, 0, ref r, 0); return r; }
    public static bool TopMost(IntPtr h) { return (GetWindowLong(h, -20) & 8) != 0; }
}
'@
[void][W]::SetProcessDPIAware()
$barExe = Join-Path $work 'Win11 Magic Install Bar.exe'
& $csc /nologo /codepage:65001 /target:winexe "/out:$barExe" /r:System.Windows.Forms.dll /r:System.Drawing.dll "$src\Bar.cs"
if ($LASTEXITCODE -ne 0) { throw 'Bar.cs does not compile' }
Copy-Item "$src\themes.json" $work -Force
Remove-Item (Join-Path $env:LOCALAPPDATA 'CustomDesktop\bar-hidden'), (Join-Path $state 'bar.log') -Force -ErrorAction SilentlyContinue
Set-State 'current-theme' 'nord'; Set-State 'bar-layout' 'native-top'; Set-Palette '#2e3440' '#88c0d0'
function Signal([string]$n) { $e = [System.Threading.EventWaitHandle]::OpenExisting("Local\$n"); [void]$e.Set(); $e.Dispose() }
$before = [W]::Work()
# --edge bottom on purpose: the saved layout (top) has to win
$bar = Start-Process $barExe -ArgumentList '--edge bottom' -PassThru
Check (Wait-For { [W]::Bar() -ne [IntPtr]::Zero }) 'the bar starts'
Check (Wait-For { [W]::Work().T -gt $before.T }) "the bar takes its strip at the top (work area $($before.T) -> $([W]::Work().T))"
$h = [W]::Bar(); $r = [W]::Rect($h)
Check ($r.T -le $before.T -and $r.B -eq [W]::Work().T) 'the saved edge wins over --edge'

function Get-Pixel { $b = New-Object System.Drawing.Bitmap 1, 1; $g = [System.Drawing.Graphics]::FromImage($b); $g.CopyFromScreen([int](($r.L + $r.R) / 2), $r.T + 3, 0, 0, $b.Size); $c = $b.GetPixel(0, 0); $g.Dispose(); $b.Dispose(); $c.ToArgb().ToString('x8').Substring(2) }
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
$top = [W]::Work().T; $moved = $false
Set-Palette '#112233' '#ff8800'; Signal 'Win11MagicBarReload'
for ($i = 0; $i -lt 30; $i++) { if ([W]::Work().T -ne $top -or [W]::Bar() -ne $h) { $moved = $true }; Start-Sleep -Milliseconds 30 }
Check (-not $moved) 'a theme change keeps the same bar and never gives its strip away'
Check (Wait-For { (Get-Pixel) -eq '112233' } 5) "a theme change recolours it (now $(Get-Pixel))"

$full = New-Object System.Windows.Forms.Form
$full.FormBorderStyle = 'None'; $full.StartPosition = 'Manual'; $full.Bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds; $full.Text = 'full'
$full.Show(); [void][W]::SetForegroundWindow($full.Handle); $full.Activate()
$under = $false; for ($i = 0; $i -lt 30 -and -not $under; $i++) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 100; $under = -not [W]::TopMost($h) }
if ([W]::GetForegroundWindow() -eq $full.Handle) {
    Check $under 'the bar goes under a full-screen window'
    $full.Bounds = New-Object System.Drawing.Rectangle 200, 200, 300, 200
    $back = $false; for ($i = 0; $i -lt 30 -and -not $back; $i++) { [System.Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 100; $back = [W]::TopMost($h) }
    Check $back 'and comes back on top afterwards'
} else { Write-Host 'skip  full-screen check: this machine gives windows no focus' }
$full.Close(); $full.Dispose()

foreach ($edge in 'left', 'bottom') {
    Set-State 'bar-layout' "native-$edge"
    $ok = Wait-For { $n = [W]::Bar(); if ($n -eq [IntPtr]::Zero) { return $false }; $q = [W]::Rect($n); if ($edge -eq 'left') { $q.L -eq $before.L -and ($q.R - $q.L) -lt 200 } else { $q.T -gt 200 } }
    Check ($ok -and -not $bar.HasExited) "the bar moves to the $edge by itself"
}
Signal 'Win11MagicBarQuit'
Check ($bar.WaitForExit(5000)) 'the bar closes'
Check (Wait-For { $n = [W]::Work(); $n.T -eq $before.T -and $n.B -eq $before.B -and $n.L -eq $before.L }) 'and gives its strip back'
$log = Join-Path $state 'bar.log'
Check (-not (Test-Path $log)) "no errors in bar.log $(if (Test-Path $log) { Get-Content $log -Raw })"

# The same bar beside a window manager, with sound. The stand-in answers on the real one's pipe and notes each command.
[void][W]::Resize(1920, 1080)
Start-Sleep -Seconds 1
[System.Windows.Forms.Application]::DoEvents()
$screen = [W]::Screen()
$pics = Join-Path $work 'pictures'
New-Item -ItemType Directory -Force -Path $pics | Out-Null
$wmLog = Join-Path $work 'wm-commands.txt'
$wmDir = Join-Path $env:LOCALAPPDATA 'Win11MagicWM'
New-Item -ItemType Directory -Force -Path $wmDir | Out-Null
Remove-Item $wmLog -Force -ErrorAction SilentlyContinue
Set-Content "$work\wm.cs" @'
using System; using System.IO; using System.IO.Pipes; using System.Text;
class M { static void Main(string[] a) { while (true) using (NamedPipeServerStream p = new NamedPipeServerStream("Win11MagicWM", PipeDirection.InOut, 1, PipeTransmissionMode.Message)) {
    p.WaitForConnection(); byte[] b = new byte[1024]; int n = p.Read(b, 0, b.Length);
    File.AppendAllText(a[0], Encoding.UTF8.GetString(b, 0, n) + "\r\n"); p.Write(new byte[] { 111, 107 }, 0, 2); p.WaitForPipeDrain(); } } }
'@
$wmExe = Join-Path $work 'Win11 Magic Install WM.exe'
& $csc /nologo /target:winexe "/out:$wmExe" "$work\wm.cs"
$testExe = Join-Path $work 'BarTest.exe'
& $csc /nologo /codepage:65001 /define:BAR_TEST_AUDIO /target:winexe "/out:$testExe" /r:System.Windows.Forms.dll /r:System.Drawing.dll "$src\Bar.cs"
function Set-Wm([int]$active) {
    # The first monitor is a decoy somewhere else, and is the focused one: the bar has to pick its own
    $no = (@('false') * 10) -join ','; $used = 'true,false,false,true,false,false,true,false,false,false'
    [IO.File]::WriteAllText("$wmDir\state.json", "{`"active_workspace`":8,`"layout`":`"DECOY`",`"populated`":[$no],`"monitors`":[{`"x`":-5000,`"y`":0,`"w`":1920,`"h`":1080,`"focused`":true,`"active_workspace`":8,`"layout`":`"DECOY`",`"populated`":[$no]},{`"x`":$($screen.X),`"y`":$($screen.Y),`"w`":$($screen.Width),`"h`":$($screen.Height),`"focused`":false,`"active_workspace`":$active,`"layout`":`"BSP`",`"populated`":[$used]}]}", $utf8)
}
function Get-Shot([int]$x, [int]$y, [int]$w, [int]$h) { $b = New-Object System.Drawing.Bitmap $w, $h; $g = [System.Drawing.Graphics]::FromImage($b); $g.CopyFromScreen($x, $y, 0, 0, $b.Size); $g.Dispose(); $b }
function Test-Accent([int]$x, [int]$y) { $b = Get-Shot $x $y 1 1; $c = $b.GetPixel(0, 0); $b.Dispose(); $c.ToArgb().ToString('x8').Substring(2) -eq '88c0d0' }
function Get-Commands { @(Get-Content $wmLog -ErrorAction SilentlyContinue) }
Set-Palette '#2e3440' '#88c0d0'; Set-State 'bar-layout' 'native-top'; Set-Wm 0
$wm = Start-Process $wmExe -ArgumentList "`"$wmLog`"" -PassThru
$bar = Start-Process $testExe -PassThru
# The window exists for a moment before it gets its place, so wait for the full width
Check (Wait-For { $q = [W]::Rect([W]::Bar()); ($q.R - $q.L) -eq $screen.Width -and [W]::Work().T -eq $q.B }) 'the bar spans the monitor'
$r = [W]::Rect([W]::Bar()); $k = ($r.B - $r.T) / 34; $mid = [int](($r.T + $r.B) / 2)
# From the left: 8 margin, 30 menu, 28 folders, 6 gap, 3 padding, then the active workspace (34) and the others (24 each)
Check (Wait-For { Test-Accent ($r.L + [int](80 * $k)) $mid }) 'the first workspace of this monitor is marked, not the focused monitor''s'
[W]::Click($r.L + [int](121 * $k), $mid)
$at = "$([int][Math]::Floor($screen.X + $screen.Width / 2)) $([int][Math]::Floor($screen.Y + $screen.Height / 2))"
Check (Wait-For { (Get-Commands) -contains "focus-workspace 1 $at" }) "clicking workspace 2 switches this monitor to it ($((Get-Commands) -join '; '))"
Set-Wm 1
Check (Wait-For { Test-Accent ($r.L + [int](104 * $k)) $mid } 3) 'and the mark moves when the window manager has switched'
[W]::Wheel(-120)
Check (Wait-For { (Get-Commands) -contains "cycle-workspace next $at" }) 'scrolling on the bar goes to the next workspace'
[W]::SetCursorPos($screen.X + 400, $screen.Y + 500) | Out-Null
$seen = @{}
for ($i = 0; $i -lt 12; $i++) {
    $b = Get-Shot ($r.L + [int]($screen.Width / 2 - 170 * $k)) $r.T ([int](90 * $k)) ($r.B - $r.T); $sum = 0
    for ($x = 0; $x -lt $b.Width; $x++) { for ($y = 0; $y -lt $b.Height; $y += 3) { $sum = ($sum * 31 + $b.GetPixel($x, $y).ToArgb()) % 1000000007 } }
    $b.Dispose(); $seen["$sum"] = 1; Start-Sleep -Milliseconds 120
}
Check ($seen.Count -ge 4) "the visualiser moves with the sound ($($seen.Count) different pictures of 12)"
$shot = Get-Shot $r.L $r.T ($r.R - $r.L) ($r.B - $r.T); $shot.Save("$pics\bar-top.png")
$edges = @(@(0, 0), @(0, 10), @(300, 0)) | ForEach-Object { $shot.GetPixel($_[0], $_[1]).ToArgb().ToString('x8').Substring(2) }
$shot.Dispose()
Check (@($edges | Where-Object { $_ -ne '2e3440' }).Count -eq 0) "no pale line along the edge of the bar ($(@($edges) -join ' '))"
$cpu = $bar.TotalProcessorTime.TotalMilliseconds; Start-Sleep -Seconds 5; $bar.Refresh()
$load = [Math]::Round(($bar.TotalProcessorTime.TotalMilliseconds - $cpu) / 50, 1)
Check ($load -lt 15) "it stays light while sound plays ($load% of one core)"
Set-State 'bar-layout' 'native-left'
[void](Wait-For { $q = [W]::Rect([W]::Bar()); ($q.R - $q.L) -lt 200 }); Start-Sleep -Seconds 1
$q = [W]::Rect([W]::Bar()); $shot = Get-Shot $q.L $q.T ($q.R - $q.L) ($q.B - $q.T); $shot.Save("$pics\bar-left.png"); $shot.Dispose()
Signal 'Win11MagicBarQuit'
Check ($bar.WaitForExit(5000)) 'it closes with the sound still on'
$wm | Stop-Process -Force -ErrorAction SilentlyContinue
Check (-not (Test-Path $log)) "still no errors in bar.log $(if (Test-Path $log) { Get-Content $log -Raw })"

# ---- 2. SignalRGB
$scripts = Join-Path $work 'scripts'
New-Item -ItemType Directory -Force -Path $scripts | Out-Null
Copy-Item "$src\Sync-SignalRGB.ps1", "$src\themes.json" $scripts -Force    # without Launch-AsUser.ps1: started directly
$sync = Join-Path $scripts 'Sync-SignalRGB.ps1'
$vortx = Join-Path $env:LOCALAPPDATA 'VortxEngine'
New-Item -ItemType Directory -Force -Path $vortx | Out-Null
$calls = Join-Path $vortx 'calls.txt'
Set-Content "$work\app.cs" 'class A { static void Main() { System.Threading.Thread.Sleep(600000); } }'
Set-Content "$work\launcher.cs" @'
using System; using System.IO; using System.Diagnostics;
class L { static void Main(string[] a) {
    string d = AppDomain.CurrentDomain.BaseDirectory;
    File.AppendAllText(d + "calls.txt", string.Join(" ", a) + "\r\n");
    if (Process.GetProcessesByName("SignalRgb").Length == 0) Process.Start(new ProcessStartInfo(d + "SignalRgb.exe") { UseShellExecute = true });
} }
'@
& $csc /nologo /target:winexe "/out:$vortx\SignalRgb.exe" "$work\app.cs"
& $csc /nologo /target:winexe "/out:$vortx\SignalRgbLauncher.exe" "$work\launcher.cs"
$effect = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'WhirlwindFX\Effects\Win11 Magic Theme.html'
$flag = Join-Path $state 'signalrgb-sync'
Remove-Item $effect, $flag, $calls, (Join-Path $state 'signalrgb-effect') -Force -ErrorAction SilentlyContinue
function Run-Sync([string[]]$a) { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $sync @a | Out-Null }
function Get-Calls { @(Get-Content $calls -ErrorAction SilentlyContinue) }
function Get-Id { (Get-Process SignalRgb -ErrorAction SilentlyContinue | Select-Object -First 1).Id }

Run-Sync '-Sync'
Check (-not (Test-Path $effect)) 'nothing happens while sync is off'
Start-Process "$vortx\SignalRgb.exe"; [void](Wait-For { Get-Id }); $old = Get-Id
Set-Palette '#112233' '#ff8800'
Run-Sync '-Enable'
Check ((Test-Path $flag) -and (Test-Path $effect)) 'turning it on writes the effect'
Check ((Get-Id) -and (Get-Id) -ne $old) 'SignalRGB is restarted, so it finds the new effect'
$want = '--url=effect/apply/Win11%20Magic%20Theme?color1=112233&color2=ff8800&-silentlaunch-'
[void](Wait-For { (Get-Calls)[-1] -eq $want })
Check ((Get-Calls)[-1] -eq $want) "the theme's colours are sent ($((Get-Calls)[-1]))"
$old = Get-Id
Set-Palette '#445566' '#00ff88'
Run-Sync '-Sync'
[void](Wait-For { (Get-Calls)[-1] -like '*445566*' })
Check ((Get-Calls)[-1] -like '*color1=445566&color2=00ff88*' -and (Get-Id) -eq $old) 'a theme change sends the new colours without a restart'
# As after an update: the new effect is already on disk, but SignalRGB has been running since before that
$codeFile = Join-Path $state 'signalrgb-effect'
Remove-Item $codeFile -Force
Run-Sync '-Sync'
$new = Get-Id
Check ($new -and $new -ne $old) 'an updated effect restarts SignalRGB once'
Run-Sync '-Sync'
Check ((Get-Id) -eq $new) 'and only once'
$selected = 'HKCU:\Software\WhirlwindFX\SignalRgb\effects\selected'
New-Item $selected -Force | Out-Null; Set-ItemProperty $selected -Name name -Value 'Win11 Magic Theme'
$n = @(Get-Calls).Count
Run-Sync '-Sync'
Check (@(Get-Calls).Count -eq $n) 'colours that are already on are not sent again'
Run-Sync '-Disable'; Run-Sync '-Sync'
Check (-not (Test-Path $flag) -and @(Get-Calls).Count -eq $n) 'turning it off stops it'
Check ((Get-Content (Join-Path $state 'signalrgb-sync.log') -Raw) -match 'Sync turned off') 'what it did is in signalrgb-sync.log'
Get-Process SignalRgb -ErrorAction SilentlyContinue | Stop-Process -Force

if ($script:bad) { Write-Host "$script:bad check(s) failed"; exit 1 }
Write-Host 'All checks passed.'; exit 0
