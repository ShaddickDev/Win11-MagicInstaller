# Uses the dock, the Alt+Tab switcher and the desktop widgets (Dock.cs) on Windows, with real windows, mouse and keys.
# Changes the current account's theme files, so run it on a CI machine:
#   powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File scripts\test-dock.ps1
# Leaves pictures in .\dock-pictures.
$ErrorActionPreference = 'Stop'
$src = Join-Path (Split-Path $PSScriptRoot) 'app\source'
$work = Join-Path $env:TEMP 'w11m-dock-test'
$pics = Join-Path (Get-Location) 'dock-pictures'
$state = Join-Path $env:USERPROFILE '.config\desktop-theme'
$wmDir = Join-Path $env:LOCALAPPDATA 'Win11MagicWM'
Remove-Item $work, "$state\dock*" -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path $work, $pics, $state, $wmDir | Out-Null
$utf8 = New-Object System.Text.UTF8Encoding($false)
$script:failed = 0
function Check($ok, [string]$what) { if ($ok) { Write-Host "ok    $what" } else { Write-Host "FAIL  $what" -ForegroundColor Red; $script:failed++ } }
function Wait-For([scriptblock]$test, [double]$seconds = 6) { $end = (Get-Date).AddSeconds($seconds); do { if (& $test) { return $true }; Start-Sleep -Milliseconds 60 } while ((Get-Date) -lt $end); return $false }

Add-Type -ReferencedAssemblies System.Drawing @'
using System; using System.Drawing; using System.Runtime.InteropServices; using System.Text;
public static class W {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindow(string c, string t);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] static extern void mouse_event(uint f, int x, int y, int d, UIntPtr e);
    [DllImport("user32.dll")] static extern void keybd_event(byte v, byte s, uint f, UIntPtr e);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct DEVMODE {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string name; public short a1, a2, size, a3; public int fields, x, y, o, fo;
        public short color, duplex, yRes, tt, collate; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string form; public short px; public int bits, width, height, flags, freq, a, b, c, d, e, f, g, h; }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool EnumDisplaySettings(string dev, int n, ref DEVMODE m);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int ChangeDisplaySettings(ref DEVMODE m, int flags);
    [DllImport("user32.dll")] static extern int GetSystemMetrics(int i);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern bool SystemParametersInfo(uint a, uint b, string s, uint f);
    public static void Resize(int w, int h) { DEVMODE m = new DEVMODE(); m.size = (short)Marshal.SizeOf(typeof(DEVMODE)); EnumDisplaySettings(null, -1, ref m); m.width = w; m.height = h; m.fields = 0x180000; ChangeDisplaySettings(ref m, 0); }
    public static Rectangle Screen() { return new Rectangle(0, 0, GetSystemMetrics(0), GetSystemMetrics(1)); }
    public static RECT Rect(IntPtr h) { RECT r; GetWindowRect(h, out r); return r; }
    [DllImport("user32.dll")] static extern bool RegisterHotKey(IntPtr h, int id, uint m, uint v);
    [DllImport("user32.dll")] static extern bool UnregisterHotKey(IntPtr h, int id);
    public static bool AltTabFree() { bool ok = RegisterHotKey(IntPtr.Zero, 77, 1, 9); if (ok) UnregisterHotKey(IntPtr.Zero, 77); return ok; }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowEx(IntPtr p, IntPtr a, string c, string t);
    public static IntPtr NextFolder(IntPtr after) { return FindWindowEx(IntPtr.Zero, after, "CabinetWClass", null); }
    public static void Press(params byte[] keys) { foreach (byte k in keys) Key(k, false); System.Threading.Thread.Sleep(60); Array.Reverse(keys); foreach (byte k in keys) Key(k, true); }
    public static IntPtr Find(string t) { return FindWindow(null, t); }    // PowerShell would pass "" for the class
    public static string Title(IntPtr h) { StringBuilder b = new StringBuilder(300); GetWindowText(h, b, 300); return b.ToString(); }
    public static bool Shown(string t) { IntPtr h = FindWindow(null, t); return h != IntPtr.Zero && IsWindowVisible(h); }
    public static void Click(int x, int y) { SetCursorPos(x, y); System.Threading.Thread.Sleep(250); mouse_event(2, 0, 0, 0, UIntPtr.Zero); System.Threading.Thread.Sleep(40); mouse_event(4, 0, 0, 0, UIntPtr.Zero); }
    public static void Drag(int x, int y, int x2, int y2) { SetCursorPos(x, y); System.Threading.Thread.Sleep(250); mouse_event(2, 0, 0, 0, UIntPtr.Zero); for (int i = 1; i <= 20; i++) { SetCursorPos(x + (x2 - x) * i / 20, y + (y2 - y) * i / 20); System.Threading.Thread.Sleep(20); } mouse_event(4, 0, 0, 0, UIntPtr.Zero); }
    public static void Key(byte v, bool up) { keybd_event(v, 0, up ? 2u : 0u, UIntPtr.Zero); }
}
'@
[void][W]::SetProcessDPIAware()
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
[W]::Resize(1920, 1080); Start-Sleep -Seconds 1
$screen = [W]::Screen()
function Save-Shot([string]$name) { $b = New-Object System.Drawing.Bitmap $screen.Width, $screen.Height; $g = [System.Drawing.Graphics]::FromImage($b); $g.CopyFromScreen(0, 0, 0, 0, $b.Size); $g.Dispose(); $b.Save("$pics\$name.png")
    # Small copies in the log, for whoever can read the log but not download the pictures
    $s = New-Object System.Drawing.Bitmap $b, 1280, 720; $m = New-Object System.IO.MemoryStream; $s.Save($m, [System.Drawing.Imaging.ImageFormat]::Jpeg)
    $t = [Convert]::ToBase64String($m.ToArray()); for ($i = 0; $i -lt $t.Length; $i += 4000) { Write-Host "PIC $name $($t.Substring($i, [Math]::Min(4000, $t.Length - $i)))" }
    $s.Dispose(); $b.Dispose() }

# A plain wallpaper gradient, and the Nord colours
$b = New-Object System.Drawing.Bitmap $screen.Width, $screen.Height; $g = [System.Drawing.Graphics]::FromImage($b)
$br = New-Object System.Drawing.Drawing2D.LinearGradientBrush $screen, ([System.Drawing.Color]::FromArgb(94, 129, 172)), ([System.Drawing.Color]::FromArgb(180, 142, 173)), 60
$g.FillRectangle($br, $screen); $g.Dispose(); $b.Save("$work\wall.bmp", [System.Drawing.Imaging.ImageFormat]::Bmp); $b.Dispose()
[void][W]::SystemParametersInfo(20, 0, "$work\wall.bmp", 3)
[IO.File]::WriteAllText("$state\current-theme", 'nord', $utf8)
[IO.File]::WriteAllText("$state\palette.json", '{"theme":"nord","background":"#2e3440","foreground":"#d8dee9","accent":"#81a1c1"}', $utf8)
Remove-Item "$wmDir\state.json" -Force -ErrorAction SilentlyContinue

# Stand-ins: an app that opens a window where it is told to, and the window manager's pipe
$csc = "$env:SystemRoot\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
$refs = '/r:System.Windows.Forms.dll', '/r:System.Drawing.dll'
[IO.File]::WriteAllText("$work\app.cs", @'
using System; using System.Drawing; using System.Windows.Forms;
class A { [STAThread] static void Main(string[] a) { Form f = new Form(); f.Text = a[0]; f.StartPosition = FormStartPosition.Manual;
    f.Bounds = new Rectangle(int.Parse(a[1]), int.Parse(a[2]), int.Parse(a[3]), int.Parse(a[4])); f.BackColor = ColorTranslator.FromHtml(a[5]);
    if (a.Length > 6 && a[6] == "dialog") { OpenFileDialog d = new OpenFileDialog(); d.Title = a[0]; d.ShowDialog(); return; }
    if (a.Length > 6) { f.FormBorderStyle = FormBorderStyle.None; f.Bounds = Screen.PrimaryScreen.Bounds; f.TopMost = true; } Application.Run(f); } }
'@)
[IO.File]::WriteAllText("$work\wm.cs", @'
using System; using System.IO; using System.IO.Pipes; using System.Text;
class M { static void Main(string[] a) { while (true) using (NamedPipeServerStream p = new NamedPipeServerStream("Win11MagicWM", PipeDirection.InOut, 1, PipeTransmissionMode.Message)) {
    p.WaitForConnection(); byte[] b = new byte[1024]; int n = p.Read(b, 0, b.Length); File.AppendAllText(a[0], Encoding.UTF8.GetString(b, 0, n) + "\r\n"); p.Write(new byte[] { 111, 107 }, 0, 2); p.WaitForPipeDrain(); } } }
'@)
foreach ($n in 'Alpha', 'Beta', 'Game') { & $csc /nologo /target:winexe "/out:$work\$n.exe" @refs "$work\app.cs" }
& $csc /nologo /target:winexe "/out:$work\wm.exe" "$work\wm.cs"
$dockExe = Join-Path $work 'Win11 Magic Install Dock.exe'
& $csc /nologo /codepage:65001 /target:winexe /optimize+ "/out:$dockExe" @refs "$src\Dock.cs"
if ($LASTEXITCODE -ne 0) { throw 'Dock.cs does not compile' }
function Open-App([string]$exe, [string[]]$with) { Start-Process "$work\$exe.exe" -ArgumentList $with; [void](Wait-For { [W]::Shown($with[0]) }); [W]::Find($with[0]) }
function Line([string]$exe) { $p = "$work\$exe.exe"; "$($p.ToLowerInvariant())`t$exe`t$p`t`t$p" }
[IO.File]::WriteAllText("$state\dock-pins.txt", (((Line 'Alpha'), (Line 'Beta')) -join "`r`n"), $utf8)
(New-Object -ComObject Shell.Application).MinimizeAll(); Start-Sleep -Seconds 1
[void][W]::SetCursorPos(900, 400)

$ek = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer'
Remove-ItemProperty $ek -Name AltTabSettings -ErrorAction SilentlyContinue
# As setup does it: Explorer gives up its Win shortcuts, and the Files app (a stand-in that notes what it is asked) opens folders
$policy = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\Explorer'
if (-not (Test-Path $policy)) { New-Item $policy -Force | Out-Null }
New-ItemProperty $policy -Name NoWinKeys -Value 1 -PropertyType DWord -Force | Out-Null
$files = Join-Path $env:LOCALAPPDATA 'Files\Files.App.Launcher.exe'
New-Item -ItemType Directory -Force -Path (Split-Path $files) | Out-Null
$note = 'using System; using System.IO; class N { static void Main(string[] a) { File.AppendAllText(Path.Combine(Path.GetTempPath(), "w11m-dock-test\\") + Path.GetFileNameWithoutExtension(Environment.GetCommandLineArgs()[0]) + ".txt", "[" + string.Join("|", a) + "]\r\n"); } }'
[IO.File]::WriteAllText("$work\note.cs", $note)
& $csc /nologo /target:winexe "/out:$files" "$work\note.cs"
function Get-Folders { $n = 0; $x = [IntPtr]::Zero; while (($x = [W]::NextFolder($x)) -ne [IntPtr]::Zero) { if ([W]::IsWindowVisible($x)) { $n++ } }; $n }
function Close-Folders { foreach ($w in @((New-Object -ComObject Shell.Application).Windows())) { try { $w.Quit() } catch { } }; [void](Wait-For { (Get-Folders) -eq 0 }) }
Check (-not [W]::AltTabFree()) 'Explorer holds Alt+Tab to begin with'
$dock = Start-Process $dockExe -PassThru
Check (Wait-For { (Get-ItemProperty $ek).AltTabSettings -eq 1 }) 'the dock asks Explorer to leave Alt+Tab to it'
# The next sign-in, as far as Explorer is concerned
Stop-Process -Name explorer -Force
if (-not (Wait-For { Get-Process explorer -ErrorAction SilentlyContinue } 5)) { Start-Process explorer.exe }
Start-Sleep -Seconds 9
(New-Object -ComObject Shell.Application).MinimizeAll(); Start-Sleep -Seconds 1

Check (Wait-For { [W]::Shown('Win11MagicDock') }) 'the dock comes out on an empty desktop'
Check (Wait-For { [W]::Shown('Win11MagicWidgets') }) 'the widgets show'
$h = [W]::Find('Win11MagicDock')
Start-Sleep -Seconds 1
$r = [W]::Rect($h)
Save-Shot '1-desktop'
$front = [W]::GetForegroundWindow()
# Inside the window: 90 clear at each side; the dock has 12 padding, the 44 button, 8, a 17 separator, then the first icon
$iconY = $r.B - 34; $icon1 = $r.L + 90 + 12 + 44 + 8 + 17 + 22; $icon2 = $icon1 + 52
[W]::SetCursorPos($icon2, $iconY) | Out-Null; Start-Sleep -Milliseconds 500
Save-Shot '2-hover'
Check ([W]::GetForegroundWindow() -eq $front) 'pointing at the dock does not take the focus'

# Windows: covering, revealing, clicking
$a = Open-App 'Alpha' @('Alpha', '60', '60', '800', '500', '#3b4252')
$bw = Open-App 'Beta' @('Beta', '300', '200', '1000', '600', '#5e81ac')
[void][W]::SetForegroundWindow($bw); [void][W]::SetCursorPos(900, 300); Start-Sleep -Milliseconds 900
Check ([W]::Shown('Win11MagicDock')) 'it stays while no window is over it'
[W]::Click($icon1, $iconY)
Check (Wait-For { [W]::GetForegroundWindow() -eq $a }) 'clicking an app brings its window to the front'
Start-Sleep -Milliseconds 600
Save-Shot '3-windows'
[W]::Click($icon1, $iconY)
Check (Wait-For { [W]::IsIconic($a) }) 'clicking it again minimises it'
$cover = Open-App 'Alpha' @('Cover', '400', '500', '1200', '580', '#4c566a')
[void][W]::SetCursorPos(900, 200)
Check (Wait-For { -not [W]::Shown('Win11MagicDock') }) 'it hides when a window covers it'
[void][W]::SetCursorPos(960, $screen.Bottom - 1)
Check (Wait-For { [W]::Shown('Win11MagicDock') }) 'the mouse on the bottom edge brings it back'
[void][W]::SetCursorPos(900, 200)
Check (Wait-For { -not [W]::Shown('Win11MagicDock') }) 'and it hides again when the mouse leaves'

# Alt+Tab
[void][W]::SetForegroundWindow($bw); Start-Sleep -Milliseconds 700
[void][W]::SetForegroundWindow($cover); Start-Sleep -Milliseconds 700
$from = [W]::Title([W]::GetForegroundWindow())
[W]::Key(0x12, $false); [W]::Key(9, $false); [W]::Key(9, $true)
Check (Wait-For { [W]::Shown('Win11MagicSwitcher') -and [W]::Rect([W]::Find('Win11MagicSwitcher')).L -gt -1000 } 3) 'holding Alt+Tab shows our switcher'
Start-Sleep -Milliseconds 500
Save-Shot '4-alt-tab'
[W]::Key(0x12, $true)
Check (Wait-For { [W]::GetForegroundWindow() -eq $bw }) "letting go switches to the window before (from '$from' to '$([W]::Title([W]::GetForegroundWindow()))')"
Check (-not [W]::Shown('Win11MagicSwitcher')) 'and the switcher closes'

# A window the window manager has hidden on workspace 3
[void][W]::ShowWindow($a, 0)
$wmLog = "$work\wm.txt"
$wm = Start-Process "$work\wm.exe" -ArgumentList "`"$wmLog`"" -PassThru
[IO.File]::WriteAllText("$wmDir\state.json", "{`"active_workspace`":0,`"shield`":false,`"windows`":[{`"id`":$($a.ToInt64()),`"monitor`":0,`"workspace`":2}]}", $utf8)
Get-Process Alpha | Where-Object { $_.MainWindowTitle -eq 'Cover' } | Stop-Process -Force
[void](Wait-For { [W]::Shown('Win11MagicDock') }); Start-Sleep -Milliseconds 800
[W]::Click($icon1, $iconY)
Check (Wait-For { (Get-Content $wmLog -ErrorAction SilentlyContinue) -contains "focus-window $($a.ToInt64())" }) 'clicking an app on another workspace asks the window manager for it'

# A full-screen game: everything goes away, Alt+Tab is Windows' own again
Save-Shot '5-other-workspace'
$game = Open-App 'Game' @('Game', '0', '0', '10', '10', '#000000', 'full')
[void][W]::SetForegroundWindow($game)
Check (Wait-For { -not [W]::Shown('Win11MagicDock') -and -not [W]::Shown('Win11MagicWidgets') } 15) 'the dock and widgets leave a full-screen game alone'
[W]::Key(0x12, $false); [W]::Key(9, $false); [W]::Key(9, $true); Start-Sleep -Milliseconds 500
Check (-not [W]::Shown('Win11MagicSwitcher')) "Alt+Tab in a game is Windows' own"
[W]::Key(0x1B, $false); [W]::Key(0x1B, $true); [W]::Key(0x12, $true)
Get-Process Game | Stop-Process -Force
Check (Wait-For { [W]::Shown('Win11MagicDock') -and [W]::Shown('Win11MagicWidgets') } 10) 'and they come back afterwards'

# Explorer: one way in
Start-Process explorer.exe -ArgumentList 'C:\Windows\Web'
Check (Wait-For { (Get-Content "$work\Files.App.Launcher.txt" -ErrorAction SilentlyContinue) -contains '[C:\Windows\Web]' } 15) 'a folder that another program opens in Explorer goes to the Files app'
Check (Wait-For { (Get-Folders) -eq 0 }) 'and its Explorer window closes'
foreach ($verb in 'open', 'explore') { $k = "HKCU:\SOFTWARE\Classes\Folder\shell\$verb\command"; New-Item $k -Force | Out-Null; New-ItemProperty $k -Name '(default)' -Value "`"$files`" `"%1`"" -Force | Out-Null; New-ItemProperty $k -Name DelegateExecute -Value '' -Force | Out-Null }
[W]::Press(0x5B, 0x53)
Check (Wait-For { (Get-Folders) -eq 1 } 15) 'Win+S opens Explorer, also with Files as the default file manager'
Start-Sleep -Seconds 3
Check ((Get-Folders) -eq 1) 'and it stays open'
Save-Shot '6-explorer'
Close-Folders
Start-Process $dockExe -ArgumentList '--explorer-key', 'ctrl+alt+e' -Wait; Start-Sleep -Seconds 1
[W]::Press(0x11, 0x12, 0x45)
Check (Wait-For { (Get-Folders) -eq 1 } 15) 'the shortcut can be changed'
Close-Folders
Start-Sleep -Seconds 8
# With Files as the default file manager, Windows asks Files itself for Control Panel. This is about a window that Explorer opened
foreach ($verb in 'open', 'explore') { Remove-Item "HKCU:\SOFTWARE\Classes\Folder\shell\$verb" -Recurse -Force }
Start-Process control.exe
Check (Wait-For { (Get-Folders) -eq 1 } 15) 'Control Panel, which Files cannot show, still opens'
Start-Sleep -Seconds 3; Check ((Get-Folders) -eq 1) 'and stays open'
Close-Folders
$dlg = Open-App 'Beta' @('Picker', '0', '0', '10', '10', '#000000', 'dialog')
Start-Sleep -Seconds 2
Check ([W]::Shown('Picker')) 'an open dialog inside a program is left alone'
Save-Shot '7-dialog'

# Settings: the window, dragging, and each change on the dock itself
Get-Process Beta, control -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
(New-Object -ComObject Shell.Application).MinimizeAll(); [void][W]::SetCursorPos(900, 400); Start-Sleep -Seconds 1
function Set-Dock([string]$what) { Start-Process $dockExe -ArgumentList '--set', $what -Wait; Start-Sleep -Milliseconds 900 }
function Get-Pins { @(Get-Content "$state\dock-pins.txt" | ForEach-Object { $_.Split("`t")[1] }) -join ',' }
[void](Wait-For { [W]::Shown('Win11MagicDock') })
$r = [W]::Rect([W]::Find('Win11MagicDock')); $iconY = $r.B - 34; $icon1 = $r.L + 90 + 12 + 44 + 8 + 17 + 22
[W]::Drag($icon1, $iconY, ($icon1 + 52), $iconY)
Check (Wait-For { (Get-Pins) -eq 'Beta,Alpha' }) "dragging a pinned app gives it another place ($(Get-Pins))"
[void][W]::SetCursorPos(900, 400)
Set-Dock 'size=64'
Check (([W]::Rect([W]::Find('Win11MagicDock')).B - [W]::Rect([W]::Find('Win11MagicDock')).T) -eq 126) 'the icon size can be changed'
Set-Dock 'size=9999'; Set-Dock 'edge=sideways'
Check (([W]::Rect([W]::Find('Win11MagicDock')).B - [W]::Rect([W]::Find('Win11MagicDock')).T) -eq 142) 'a value that is too large becomes the largest, and nonsense is ignored'
Set-Dock 'size=44'; Set-Dock 'clock=on'
foreach ($e in 'left', 'right', 'top') {
    Set-Dock "edge=$e"
    $r = [W]::Rect([W]::Find('Win11MagicDock'))
    Check ([W]::Shown('Win11MagicDock') -and $(if ($e -eq 'left') { $r.L -eq 12 } elseif ($e -eq 'right') { $r.R -eq $screen.Right - 12 } else { $r.T -eq 12 })) "it can be at the $e"
    if ($e -eq 'left') { Save-Shot '8-left' }
}
Start-Process $dockExe -ArgumentList '--settings' -Wait
Check (Wait-For { [W]::Shown('Dock settings') }) 'the settings window opens'
Start-Sleep -Seconds 1
Save-Shot '9-settings-apps'
[W]::Press(0x11, 0x09); Start-Sleep -Milliseconds 500; Save-Shot '10-settings-look'
[W]::Press(0x28); [W]::Press(0x27); Start-Sleep -Milliseconds 700
Check ((Get-Content "$state\dock.txt") -contains 'size=45') 'the settings window changes and saves a setting with the keyboard'
[W]::Press(0x11, 0x09); Start-Sleep -Milliseconds 500; Save-Shot '11-settings-place'
[W]::Press(0x1B)
Check (Wait-For { -not [W]::Shown('Dock settings') }) 'Esc closes it'
$ev = [System.Threading.EventWaitHandle]::OpenExisting('Local\Win11MagicDockQuit'); [void]$ev.Set(); $ev.Dispose(); [void]$dock.WaitForExit(5000)
$dock = Start-Process $dockExe -PassThru
Check ((Wait-For { [W]::Shown('Win11MagicDock') }) -and [W]::Rect([W]::Find('Win11MagicDock')).T -lt 20 -and (Get-Pins) -eq 'Beta,Alpha') 'everything is still there after a restart'
Set-Dock 'edge=bottom'; Set-Dock 'size=44'; Start-Sleep -Seconds 2

# Load, switches and closing
$dock.Refresh(); $cpu = $dock.TotalProcessorTime.TotalMilliseconds; Start-Sleep -Seconds 5; $dock.Refresh()
$load = [Math]::Round(($dock.TotalProcessorTime.TotalMilliseconds - $cpu) / 50, 1)
Check ($load -lt 5) "idle load is $load% of one core, $([int]($dock.WorkingSet64 / 1MB)) MB of memory"
Start-Process $dockExe -ArgumentList '--toggle widgets' -Wait
Check (Wait-For { -not [W]::Shown('Win11MagicWidgets') }) 'the menu switch turns the widgets off'
Check ($dock.HandleCount -lt 1500) "$($dock.HandleCount) handles"
$ev = [System.Threading.EventWaitHandle]::OpenExisting('Local\Win11MagicDockQuit'); [void]$ev.Set(); $ev.Dispose()
Check ($dock.WaitForExit(5000)) 'it closes when asked'
$log = Join-Path $state 'dock.log'
Check (-not (Test-Path $log)) "no errors in dock.log $(if (Test-Path $log) { Get-Content $log -Raw })"
Get-Process Alpha, Beta -ErrorAction SilentlyContinue | Stop-Process -Force
$wm | Stop-Process -Force -ErrorAction SilentlyContinue
if ($script:failed) { Write-Host "$($script:failed) checks failed" -ForegroundColor Red; exit 1 }
Write-Host 'All dock checks passed'
