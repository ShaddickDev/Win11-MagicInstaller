# Quit-App.ps1 - Super+Q. Closes the focused window like Alt+F4, then, if that app has no windows left,
# ends it completely, so apps that hide in the tray (Discord, Steam, Spotify...) really quit.
# If the app asks something first (like "Save changes?"), its window stays and nothing is killed.
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public static class QuitApp {
    delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc fn, IntPtr l);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern int GetWindowTextLength(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint cmd);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h, int attr, out int v, int size);
    // Visible, titled, top-level, not cloaked (komorebi cloaks windows on other workspaces, so those count too)
    public static int CountWindows(HashSet<uint> pids) {
        int n = 0;
        EnumWindows(delegate (IntPtr h, IntPtr l) {
            uint pid; GetWindowThreadProcessId(h, out pid);
            if (!pids.Contains(pid) || GetWindowTextLength(h) == 0 || GetWindow(h, 4) != IntPtr.Zero) return true;
            int cloaked = 0; DwmGetWindowAttribute(h, 14, out cloaked, 4);
            if (IsWindowVisible(h) || cloaked != 0) n++;
            return true;
        }, IntPtr.Zero);
        return n;
    }
}
'@

$h = [QuitApp]::GetForegroundWindow()
if ($h -eq [IntPtr]::Zero) { exit }
$procId = [uint32]0; [void][QuitApp]::GetWindowThreadProcessId($h, [ref]$procId)
$p = Get-Process -Id $procId -ErrorAction SilentlyContinue
if (-not $p) { exit }

# Never end Windows itself or the desktop's own pieces (their windows still get a normal close)
$keep = 'explorer', 'dwm', 'csrss', 'winlogon', 'ShellExperienceHost', 'StartMenuExperienceHost', 'SearchHost',
'TextInputHost', 'LockApp', 'ApplicationFrameHost', 'komorebi', 'komorebi-bar', 'whkd', 'yasb', 'Flow.Launcher',
'powershell', 'pwsh', 'conhost', 'svchost', 'sihost', 'taskmgr', 'SystemSettings'

[void][QuitApp]::PostMessage($h, 0x0112, [IntPtr]0xF060, [IntPtr]::Zero)   # WM_SYSCOMMAND SC_CLOSE = Alt+F4
if ($keep -contains $p.ProcessName) { exit }

# Every process of the same app (same .exe) counts: Chrome, Discord, Spotify and Steam run several
$path = try { $p.Path } catch { $null }
$same = @(if ($path) { Get-Process -Name $p.ProcessName -ErrorAction SilentlyContinue | Where-Object { try { $_.Path -eq $path } catch { $false } } } else { $p })
$ids = New-Object 'System.Collections.Generic.HashSet[uint32]'
foreach ($s in $same) { [void]$ids.Add([uint32]$s.Id) }

Start-Sleep -Milliseconds 1500
if ([QuitApp]::CountWindows($ids) -eq 0) {
    foreach ($s in $same) { Stop-Process -Id $s.Id -Force -ErrorAction SilentlyContinue }
}
