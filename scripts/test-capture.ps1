# Uses the screenshot tool for real on Windows: picks a colour and a region with the mouse, and checks that it copies,
# saves, shows its pop-up and then closes by itself instead of stopping with a .NET error window.
# Replaces the clipboard, so run it on a CI machine:
#   powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File scripts\test-capture.ps1
$ErrorActionPreference = 'Stop'
$src = Join-Path (Split-Path -Parent $PSScriptRoot) 'app\source'
$script:bad = 0
function Check([bool]$ok, [string]$what) { if ($ok) { Write-Host "ok    $what" } else { Write-Host "FAIL  $what"; $script:bad++ } }
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -TypeDefinition @'
using System; using System.Text; using System.Runtime.InteropServices;
public static class U {
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] public static extern void mouse_event(uint f, int x, int y, uint d, UIntPtr e);
    [DllImport("user32.dll")] public static extern void keybd_event(byte k, byte s, uint f, UIntPtr e);
    delegate bool Cb(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(Cb cb, IntPtr l);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    public static int Count; public static string Titles;
    public static void Look(int id) {
        Count = 0; Titles = "";
        EnumWindows(delegate(IntPtr h, IntPtr l) {
            uint p; GetWindowThreadProcessId(h, out p);
            if (p == id && IsWindowVisible(h)) { Count++; StringBuilder s = new StringBuilder(200); GetWindowText(h, s, 200); Titles += s + "|"; }
            return true; }, IntPtr.Zero);
    }
}
'@
[void][U]::SetProcessDPIAware()
$work = Join-Path $env:TEMP 'w11m-capture-test'
New-Item -ItemType Directory -Force -Path $work | Out-Null
$exe = Join-Path $work 'Win11 Magic Install Capture.exe'
& "$env:SystemRoot\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /codepage:65001 /target:winexe "/out:$exe" /r:System.Windows.Forms.dll /r:System.Drawing.dll "$src\Capture.cs"
if ($LASTEXITCODE -ne 0) { throw 'Capture.cs does not compile' }

function Start-Capture([string]$mode) {
    $p = Start-Process $exe -ArgumentList $mode -PassThru
    [void]$p.Handle
    for ($i = 0; $i -lt 100; $i++) { [U]::Look($p.Id); if ([U]::Count) { break }; Start-Sleep -Milliseconds 100 }
    Start-Sleep -Milliseconds 500
    $p
}
function Mouse([uint32]$flag) { [U]::mouse_event($flag, 0, 0, 0, [UIntPtr]::Zero); Start-Sleep -Milliseconds 150 }
# Watches until it closes: was the pop-up there, did an error window show?
function Watch-End($p, [string]$what) {
    $toast = $false; $err = ''
    for ($i = 0; $i -lt 100 -and -not $p.HasExited; $i++) {
        [U]::Look($p.Id)
        if ([U]::Titles -match 'Microsoft \.NET Framework') { $err = [U]::Titles; break }
        if ([U]::Count) { $toast = $true }
        Start-Sleep -Milliseconds 100
    }
    Check (-not $err) "${what}: no .NET error window"
    Check ($toast -and $p.HasExited) "${what}: shows its pop-up and closes by itself"
    if (-not $p.HasExited) { $p.Kill(); $p.WaitForExit() }
}

[System.Windows.Forms.Clipboard]::Clear()
$p = Start-Capture '--color'
[void][U]::SetCursorPos(300, 300); Mouse 2; Mouse 4
Watch-End $p 'colour'
Check ([System.Windows.Forms.Clipboard]::GetText() -match '^#[0-9A-F]{6}$') "colour: copied ($([System.Windows.Forms.Clipboard]::GetText()))"

$shots = Join-Path ([Environment]::GetFolderPath('MyPictures')) 'Screenshots'
$before = @(Get-ChildItem $shots -Filter *.png -ErrorAction SilentlyContinue).Count
$p = Start-Capture '--region'
[void][U]::SetCursorPos(200, 200); Mouse 2
foreach ($x in 250, 350, 500) { [void][U]::SetCursorPos($x, $x - 50); Start-Sleep -Milliseconds 80 }
Mouse 4
# Move the selection, then make it wider with the handle on its right side
[void][U]::SetCursorPos(300, 300); Mouse 2; [void][U]::SetCursorPos(330, 310); Start-Sleep -Milliseconds 80; [void][U]::SetCursorPos(340, 320); Mouse 4
[void][U]::SetCursorPos(540, 345); Mouse 2; [void][U]::SetCursorPos(570, 345); Start-Sleep -Milliseconds 80; [void][U]::SetCursorPos(600, 345); Mouse 4
[U]::keybd_event(13, 0, 0, [UIntPtr]::Zero); [U]::keybd_event(13, 0, 2, [UIntPtr]::Zero)
Start-Sleep -Milliseconds 700
$p2 = Start-Process $exe -ArgumentList '--region' -PassThru; [void]$p2.Handle
$again = -not $p2.WaitForExit(1200)
if ($again) { $p2.Kill(); $p2.WaitForExit() }
Watch-End $p 'region'
Check ([System.Windows.Forms.Clipboard]::ContainsImage()) 'region: copied'
$size = [System.Windows.Forms.Clipboard]::GetImage().Size
Check ($size.Width -eq 360 -and $size.Height -eq 250) "region: a selection can be moved and resized ($($size.Width) x $($size.Height))"
Check (@(Get-ChildItem $shots -Filter *.png -ErrorAction SilentlyContinue).Count -eq $before + 1) 'region: saved'
Check $again 'region: the next screenshot can start while the pop-up still shows'

if ($script:bad) { Write-Host "$script:bad check(s) failed"; exit 1 }
Write-Host 'All checks passed.'; exit 0
