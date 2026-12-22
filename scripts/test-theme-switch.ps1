# Changes themes for real on Windows, with the native bar running and stand-ins for SignalRGB and Spicetify, and checks that
# the desktop follows right away, that quick changes end on the last one, and that the slow part never holds up the fast one.
# Changes the current account's theme, so run it on a CI machine:
#   powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\test-theme-switch.ps1
# With -Before <app\source of an older version> it also times that version and checks that the colours are still the same.
param([string]$Before = '')
$ErrorActionPreference = 'Stop'
$src = Join-Path (Split-Path -Parent $PSScriptRoot) 'app\source'
$script:bad = 0
function Check([bool]$ok, [string]$what) { if ($ok) { Write-Host "ok    $what" } else { Write-Host "FAIL  $what"; $script:bad++ } }
$csc = "$env:SystemRoot\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
$work = Join-Path $env:TEMP 'w11m-theme-test'
$state = Join-Path $env:USERPROFILE '.config\desktop-theme'
$yasb = Join-Path $env:USERPROFILE '.config\yasb\styles.css'
$pics = Join-Path ([Environment]::GetFolderPath('MyPictures')) 'Wallpapers'
$vortx = Join-Path $env:LOCALAPPDATA 'VortxEngine'
$spice = Join-Path $env:LOCALAPPDATA 'spicetify'
$calls = Join-Path $vortx 'calls.txt'; $spiceCalls = Join-Path $spice 'calls.txt'
Remove-Item $state, $pics, $work -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Force -Path $work, $state, $pics, $vortx, $spice, (Split-Path $yasb) | Out-Null
$utf8 = New-Object System.Text.UTF8Encoding($false)
function Build([string]$out, [string]$cs) { & $csc /nologo /codepage:65001 /target:winexe /optimize+ "/out:$out" /r:System.Windows.Forms.dll /r:System.Drawing.dll $cs; if ($LASTEXITCODE -ne 0) { throw "$cs does not compile" } }

Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @'
using System; using System.Drawing; using System.Drawing.Imaging; using System.Runtime.InteropServices;
public static class T {
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindow(string c, string t);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr h);
    [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr h, IntPtr dc);
    [DllImport("gdi32.dll")] static extern uint GetPixel(IntPtr dc, int x, int y);
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
    public static string BarColour() {
        IntPtr h = FindWindow(null, "Win11MagicBar"); RECT r; if (h == IntPtr.Zero || !GetWindowRect(h, out r)) return "";
        IntPtr dc = GetDC(IntPtr.Zero); uint c = GetPixel(dc, (r.L + r.R) / 2, r.T + 3); ReleaseDC(IntPtr.Zero, dc);
        return "#" + (c & 255).ToString("x2") + ((c >> 8) & 255).ToString("x2") + ((c >> 16) & 255).ToString("x2");
    }
    // A photo-like picture: soft colour areas with grain, so the file is as big as a real wallpaper
    public static void Picture(string file, int w, int h, Color a, Color b, Color spot, int seed) {
        Random rnd = new Random(seed);
        using (Bitmap bmp = new Bitmap(w, h, PixelFormat.Format24bppRgb)) {
            BitmapData d = bmp.LockBits(new Rectangle(0, 0, w, h), ImageLockMode.WriteOnly, PixelFormat.Format24bppRgb);
            byte[] row = new byte[d.Stride];
            for (int y = 0; y < h; y++) {
                for (int x = 0; x < w; x++) {
                    double f = (x / (double)w + y / (double)h) / 2, dx = x / (double)w - 0.7, dy = y / (double)h - 0.4, s = Math.Max(0, 1 - Math.Sqrt(dx * dx + dy * dy) * 3);
                    int n = rnd.Next(-6, 7);
                    row[x * 3] = B(a.B + (b.B - a.B) * f, spot.B, s, n); row[x * 3 + 1] = B(a.G + (b.G - a.G) * f, spot.G, s, n); row[x * 3 + 2] = B(a.R + (b.R - a.R) * f, spot.R, s, n);
                }
                Marshal.Copy(row, 0, (IntPtr)(d.Scan0.ToInt64() + (long)y * d.Stride), d.Stride);
            }
            bmp.UnlockBits(d); bmp.Save(file, ImageFormat.Png);
        }
    }
    static byte B(double v, int spot, double s, int n) { return (byte)Math.Max(0, Math.Min(255, v + (spot - v) * s + n)); }
}
'@
[void][T]::SetProcessDPIAware()
$themes = 'nord', 'gruvbox', 'catppuccin-latte', 'tokyo-night'
$known = (Get-Content "$src\themes.json" -Raw | ConvertFrom-Json).PSObject.Properties.Name
$themes = @($themes | Where-Object { $known -contains $_ })
$looks = @(@('#101a2c', '#33507a', '#e08a3c'), @('#1c1008', '#6a4a20', '#3cb06a'), @('#d8e4f0', '#f4e8dc', '#c04878'), @('#0c0818', '#4a2a70', '#30c0e0'))
for ($i = 0; $i -lt $themes.Count; $i++) {
    $c = $looks[$i] | ForEach-Object { [System.Drawing.ColorTranslator]::FromHtml($_) }
    [T]::Picture((Join-Path $pics "$($themes[$i])-a.png"), 3840, 2160, $c[0], $c[1], $c[2], $i)
}
Write-Host "Wallpapers: $((Get-ChildItem $pics | ForEach-Object { '{0:n1} MB' -f ($_.Length / 1MB) }) -join ', '), 3840x2160"

# Stand-ins: SignalRGB notes what it is sent, Spicetify takes its time
Set-Content "$work\app.cs" 'class A { static void Main() { System.Threading.Thread.Sleep(1800000); } }'
Set-Content "$work\launcher.cs" 'class L { static void Main(string[] a) { System.IO.File.AppendAllText(System.AppDomain.CurrentDomain.BaseDirectory + "calls.txt", string.Join(" ", a) + "\r\n"); } }'
Set-Content "$work\spice.cs" 'class S { static void Main(string[] a) { if (a.Length > 0 && a[0] == "apply") System.Threading.Thread.Sleep(6000); System.IO.File.AppendAllText(System.AppDomain.CurrentDomain.BaseDirectory + "calls.txt", string.Join(" ", a) + "\r\n"); } }'
Build "$vortx\SignalRgb.exe" "$work\app.cs"; Build "$vortx\SignalRgbLauncher.exe" "$work\launcher.cs"
$new = Join-Path $work 'new'
New-Item -ItemType Directory -Force -Path $new | Out-Null
$need = 'Set-Theme.ps1', 'Next-Wallpaper.ps1', 'Sync-SignalRGB.ps1', 'Launch-AsUser.ps1', 'themes.json'
Copy-Item ($need | ForEach-Object { "$src\$_" }) $new
Copy-Item "$src\ThemeSwitch.cs" $new
$exe = Join-Path $new 'Win11 Magic Install ThemeSwitch.exe'
Build $exe "$src\ThemeSwitch.cs"
Build "$new\Win11 Magic Install Bar.exe" "$src\Bar.cs"
[IO.File]::WriteAllText((Join-Path $state 'bar-layout'), 'native-top', $utf8)
[IO.File]::WriteAllText((Join-Path $state 'signalrgb-sync'), 'on', $utf8)
Copy-Item "$src\config\yasb\styles.css" $yasb -Force
$selected = 'HKCU:\Software\WhirlwindFX\SignalRgb\effects\selected'
New-Item $selected -Force | Out-Null; Set-ItemProperty $selected -Name name -Value 'Win11 Magic Theme'
# The effect is already loaded: the sync ran once before SignalRGB started
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$new\Sync-SignalRGB.ps1" -Sync -ErrorAction SilentlyContinue | Out-Null
Start-Sleep 1
Get-Process SignalRgb -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Process "$vortx\SignalRgb.exe"
$bar = Start-Process "$new\Win11 Magic Install Bar.exe" -PassThru

function Get-Palette { for ($n = 0; $n -lt 20; $n++) { try { return [IO.File]::ReadAllText("$state\palette.json") | ConvertFrom-Json } catch { Start-Sleep -Milliseconds 20 } } }
function Get-Wall { (Get-ItemProperty 'HKCU:\Control Panel\Desktop').WallPaper }
function Read-File([string]$f) { try { [IO.File]::ReadAllText($f) } catch { '' } }
function Wait-Quiet {     # until no theme script is busy any more
    for ($n = 0; $n -lt 600; $n++) {
        if (-not (Get-CimInstance Win32_Process -Filter "Name='powershell.exe' or Name='Win11 Magic Install ThemeSwitch.exe'" | Where-Object { $_.CommandLine -match 'Set-Theme|Sync-SignalRGB|Next-Wallpaper|ThemeSwitch' -and $_.ProcessId -ne $PID })) { return }
        Start-Sleep -Milliseconds 200
    }
    throw 'theme scripts are still busy after two minutes'
}
# Milliseconds from starting it until each part shows the new theme
function Measure-Switch([string]$file, [string]$arguments, [string]$theme) {
    Wait-Quiet
    $wall0 = Get-Wall; $lights0 = (Read-File $calls).Length; $pal0 = (Read-File "$state\palette.json")
    $done = [ordered]@{ bar = 0; yasb = 0; wallpaper = 0; lights = 0 }; $want = ''
    $sw = [Diagnostics.Stopwatch]::StartNew()
    Start-Process $file -ArgumentList $arguments -WindowStyle Hidden
    while ($sw.ElapsedMilliseconds -lt 20000 -and @($done.Values | Where-Object { $_ -eq 0 }).Count) {
        if (-not $done.yasb -and (Read-File $yasb) -match "now: $theme\)") { $done.yasb = $sw.ElapsedMilliseconds }
        if (-not $done.wallpaper -and (Get-Wall) -ne $wall0) { $done.wallpaper = $sw.ElapsedMilliseconds }
        if (-not $done.lights -and (Read-File $calls).Length -gt $lights0) { $done.lights = $sw.ElapsedMilliseconds }
        if (-not $want) { $p = Read-File "$state\palette.json"; if ($p -ne $pal0 -and $p -match '"background":\s*"(#\w{6})"') { $want = $Matches[1] } }
        if (-not $done.bar -and $want -and [T]::BarColour() -eq $want) { $done.bar = $sw.ElapsedMilliseconds }
        Start-Sleep -Milliseconds 5
    }
    Wait-Quiet
    [pscustomobject]$done
}
# The desktop itself; a part that never followed counts as a minute. The lights are left out: this machine runs everything
# as administrator, where they go through the sync script (two PowerShell starts). They have two checks of their own.
function Get-Slowest($m) { ($m.bar, $m.yasb, $m.wallpaper | ForEach-Object { if ($_) { $_ } else { 60000 } } | Measure-Object -Maximum).Maximum }
function Show([string]$what, $m) { Write-Host ("time  {0,-34} native bar {1,6} ms   YASB colours {2,6} ms   wallpaper {3,6} ms   lights {4,6} ms" -f $what, $m.bar, $m.yasb, $m.wallpaper, $m.lights) }
$ps = '--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File'

$oldColours = @{}
if ($Before) {
    $old = Join-Path $work 'old'
    New-Item -ItemType Directory -Force -Path $old | Out-Null
    Copy-Item ($need | ForEach-Object { "$Before\$_" }) $old
    foreach ($round in 1, 2) {
        foreach ($t in $themes) {
            $m = Measure-Switch 'conhost.exe' "$ps `"$old\Set-Theme.ps1`" $t" $t
            $p = Get-Palette; $oldColours[$t] = "$($p.background) $($p.accent)"
            Show "before: $t" $m
        }
    }
}

Remove-Item "$state\wallpaper-colours.tsv" -Force -ErrorAction SilentlyContinue
Start-Process $exe $themes[-1] -Wait; Wait-Quiet       # and its background part reads the other wallpapers ahead
$slowest = 0; $slowestLights = 0
foreach ($round in 1, 2) {
    foreach ($t in $themes) {
        $m = Measure-Switch $exe $t $t
        Show "now: $t" $m
        $slowest = [Math]::Max($slowest, (Get-Slowest $m))
        $slowestLights = [Math]::Max($slowestLights, $(if ($m.lights) { $m.lights } else { 60000 }))
        $p = Get-Palette
        if ($Before) { Check ("$($p.background) $($p.accent)" -eq $oldColours[$t]) "$t has the same colours as before ($($p.background) $($p.accent), before $($oldColours[$t]))" }
        Check ((Read-File $yasb).Contains("--accent: $($p.accent);") -and (Read-File $calls).TrimEnd().EndsWith("color1=$($p.background.TrimStart('#'))&color2=$($p.accent.TrimStart('#'))&-silentlaunch-")) "$t reached the YASB bar and the lights"
    }
}
Check ($slowest -lt 3000) "the bars and the wallpaper follow within 3 seconds, also on this slow machine (slowest: $slowest ms)"
# A wide limit: as administrator the lights wait for PowerShell to start, which took up to 7.2 seconds on a slow test machine.
# It is here so that this route can't get slower unnoticed; the one people use has the 3 seconds further down.
Check ($slowestLights -lt 15000) "the lights follow within 15 seconds as administrator (slowest: $slowestLights ms)"
Check (-not $bar.HasExited) 'the bar is still the same one'
$wt = Read-File "$env:LOCALAPPDATA\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json"
Check ($wt.Contains((Get-Palette).background)) 'Windows Terminal follows in the background'
Check (@((Read-File "$state\wallpaper-colours.tsv").Trim() -split "`n").Count -ge $themes.Count) 'the colours of the other wallpapers are ready'

# The wallpaper watcher runs this after each change: nothing to do when it was ours
$id = (Get-Palette).id
Start-Process $exe '-KeepWallpaper -Auto -NoSpotify' -Wait
Check ((Get-Palette).id -eq $id) 'our own wallpaper change is not done twice'

# Next wallpaper, from the program and from the script older shortcuts use
[T]::Picture((Join-Path $pics "$($themes[0])-b.png"), 1920, 1080, [System.Drawing.Color]::DarkGreen, [System.Drawing.Color]::Black, [System.Drawing.Color]::Gold, 9)
Start-Process $exe $themes[0] -Wait; Wait-Quiet
$seen = @{}; foreach ($n in 1, 2) { Start-Process $exe '-Next' -Wait; $seen[(Get-Wall)] = 1 }; Wait-Quiet
$w = Get-Wall
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$new\Next-Wallpaper.ps1"
Check ($seen.Count -eq 2 -and (Get-Wall) -ne $w -and (Get-Palette).wallpaper -eq (Get-Wall)) 'next wallpaper goes on to another one, with matching colours'

# Spotify is slow (6 seconds here): it must not hold up anything, and only the last theme picked counts
Build "$spice\spicetify.exe" "$work\spice.cs"
$m = Measure-Switch $exe $themes[1] $themes[1]
Show 'now, with a slow Spotify' $m
Check ((Get-Slowest $m) -lt 3000) 'a slow Spotify does not hold up the desktop'
Check ((Read-File $spiceCalls) -match "color_scheme $($themes[1])\b[\s\S]*apply -n\b") 'Spotify still gets the theme, without a restart that would stop the music'
foreach ($t in $themes[2], $themes[3], $themes[0]) { Start-Process $exe $t; Start-Sleep -Milliseconds 700 }
Start-Sleep 1; Wait-Quiet
$p = Get-Palette
Check ($p.theme -eq $themes[0] -and (Read-File "$state\current-theme").Trim() -eq $themes[0] -and (Get-Wall) -eq $p.wallpaper) 'three quick picks end on the last one'
Check ((Read-File $calls).TrimEnd().EndsWith("color1=$($p.background.TrimStart('#'))&color2=$($p.accent.TrimStart('#'))&-silentlaunch-")) 'so do the lights'
Check (@((Read-File $spiceCalls).Trim() -split "`r?`n" | Where-Object { $_ -match 'color_scheme' })[-1] -match "color_scheme $($themes[0])\b") 'and Spotify'
Remove-Item "$spice\spicetify.exe" -Force

# This machine runs everything as administrator, and SignalRGB must not be started like that: the lights then wait for the
# sync script. As a normal user, which is how the menus run it, they are told directly.
$m = Measure-Switch 'runas.exe' "/trustlevel:0x20000 `"\`"$exe\`" $($themes[2]) -NoSpotify`"" $themes[2]
Show 'now, as a normal user' $m
Check ($m.lights -gt 0 -and $m.lights -lt 3000 -and (Read-File "$state\theme-switch.log") -match ', lights \d+ ms') "the lights are told directly ($($m.lights) ms)"

# Another program has the YASB colours open at that moment
$hold = [IO.File]::Open($yasb, 'Open', 'Read', 'Read')
$p = Start-Process $exe "$($themes[3]) -NoSpotify" -PassThru; Start-Sleep -Milliseconds 400; $hold.Dispose()
[void]$p.WaitForExit(10000); Wait-Quiet
Check ((Read-File $yasb) -match "now: $($themes[3])\)") 'the YASB bar gets its colours even when the file was in use'

# Without the built program, Set-Theme.ps1 compiles the same code itself
Rename-Item $exe 'gone.exe'
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$new\Set-Theme.ps1" $themes[1] -NoSpotify | Out-Host
Check ((Get-Palette).theme -eq $themes[1]) 'Set-Theme.ps1 works without the built program'
Wait-Quiet

$log = Read-File "$state\theme-switch.log"
Write-Host "---- theme-switch.log`n$log"
Check ($log -notmatch 'Failed|YASB:|Lights:|Prewarm:|did not start') 'no errors in theme-switch.log'
try { $e = [System.Threading.EventWaitHandle]::OpenExisting('Local\Win11MagicBarQuit'); [void]$e.Set(); $e.Dispose() } catch { }
Get-Process SignalRgb -ErrorAction SilentlyContinue | Stop-Process -Force
if ($script:bad) { Write-Host "$script:bad check(s) failed"; exit 1 }
Write-Host 'All checks passed.'; exit 0
