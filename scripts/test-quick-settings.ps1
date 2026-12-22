# Opens the panel behind the bar's icons (QuickSettings.cs) on every page, checks that nothing goes wrong and that a click
# on another icon switches the page instead of closing it. Leaves pictures in %TEMP%\w11m-panel-test\pictures.
#   powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\test-quick-settings.ps1
$ErrorActionPreference = 'Stop'
$src = Join-Path (Split-Path -Parent $PSScriptRoot) 'app\source'
$script:bad = 0
function Check([bool]$ok, [string]$what) { if ($ok) { Write-Host "ok    $what" } else { Write-Host "FAIL  $what"; $script:bad++ } }
function Wait-For([scriptblock]$test, [int]$seconds = 10) {
    for ($i = 0; $i -lt $seconds * 10; $i++) { if (& $test) { return $true }; Start-Sleep -Milliseconds 100 }
    return $false
}
$csc = "$env:SystemRoot\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
$work = Join-Path $env:TEMP 'w11m-panel-test'; $pics = Join-Path $work 'pictures'
New-Item -ItemType Directory -Force -Path $pics | Out-Null
$exe = Join-Path $work 'Win11 Magic Install QuickSettings.exe'
& $csc /nologo /codepage:65001 /target:winexe "/out:$exe" /r:System.Windows.Forms.dll /r:System.Drawing.dll "$src\QuickSettings.cs"
if ($LASTEXITCODE -ne 0) { throw 'QuickSettings.cs does not compile' }
Copy-Item "$src\themes.json" $work -Force
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class P {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindow(string c, string t);
    public static IntPtr Find(string title) { return FindWindow(null, title); }     // PowerShell would pass "" for null
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    public static RECT Rect(IntPtr h) { RECT r; GetWindowRect(h, out r); return r; }
}
'@
[void][P]::SetProcessDPIAware()
$title = 'Win11 Magic Install QuickSettings'
function Get-Panel { [P]::Find($title) }
function Save-Shot([string]$name) {
    $r = [P]::Rect((Get-Panel)); $b = New-Object System.Drawing.Bitmap ($r.R - $r.L), ($r.B - $r.T)
    $g = [System.Drawing.Graphics]::FromImage($b); $g.CopyFromScreen($r.L, $r.T, 0, 0, $b.Size); $g.Dispose()
    $b.Save("$pics\panel-$name.png"); $b.Dispose()
}
$p = Start-Process $exe -ArgumentList '--tab sound' -PassThru
# Visible, not just there: while it starts, Windows Forms makes the window twice, and the first handle is soon gone
Check (Wait-For { [P]::IsWindowVisible((Get-Panel)) }) 'the panel opens'
$h = Get-Panel
foreach ($tab in 'wifi', 'bluetooth', 'sound', 'notifications') {
    Start-Process $exe -ArgumentList "--tab $tab" -Wait
    Start-Sleep -Seconds $(if ($tab -eq 'bluetooth') { 7 } else { 2 })
    $now = (Get-Content (Join-Path $env:TEMP 'win11magic-qs.tab') -Raw).Trim()
    Check (-not $p.HasExited -and (Get-Panel) -eq $h -and $now -eq $tab) "another icon switches it to $tab without closing it"
    if (-not $p.HasExited) { Save-Shot $tab }
    Check ([P]::Find('Microsoft .NET Framework') -eq [IntPtr]::Zero) "no error on $tab"
}
Start-Process $exe -ArgumentList '--tab notifications' -Wait
Check ($p.WaitForExit(5000)) 'the same icon again closes it'
if (-not $p.HasExited) { $p | Stop-Process -Force }
if ($script:bad) { Write-Host "$script:bad check(s) failed"; exit 1 }
Write-Host 'All checks passed.'; exit 0
