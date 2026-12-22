# Desktop-Shell.ps1 - small background helper, started hidden at every sign-in (scheduled task, elevated
# so it also works over admin windows). It does:
#   1. Tap Super or Super+Space   -> Win11 Magic Install Launcher (Ctrl+Esc opens Start menu as backup)
#      Super + Alt + Space        -> Win11 Magic Install Menu (Omarchy system menu)
#      Super + Escape             -> Power / system menu (Menu.exe system)
#      Super + K                  -> Keybindings palette (Keybinds.exe)
#      Super + Ctrl + V           -> Clipboard history (Launcher.exe --clipboard)
#      Print / Shift+Print / Alt+Print -> Instant ShareX capture (region / full / active window)
#   2. Keeps the Windows taskbar switched off on every screen, even after Explorer restarts
#   3. Notifications belong to the bar (or fallback toast positioning respecting bar-layout edge)
#   4. Hyprland mouse: Super + left-drag moves/swaps, Super + right-drag resizes from nearest edge/corner,
#      Super + scroll switches workspace.
#   5. Lightweight clipboard history poller -> %LOCALAPPDATA%\CustomDesktop\clipboard.tsv
#   6. Maximise button keeps gaps via komorebi monocle.
#   7. Game mode pauses tiling and hides active bar (YASB + native).
#   8. New windows open on the screen the mouse is on.
#   9. Wallpaper watcher triggers Set-Theme.ps1 -KeepWallpaper -Auto -NoSpotify.
$ErrorActionPreference = 'Stop'
$m = New-Object System.Threading.Mutex($false, 'Local\DesktopShell')
try { if (-not $m.WaitOne(0)) { exit 0 } } catch [System.Threading.AbandonedMutexException] { }

Add-Type -ReferencedAssemblies System.Windows.Forms -TypeDefinition @'
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;

// Asks Ready.cs, which keeps the launcher and menus loaded, to open one of them. False: it isn't running, so start the .exe.
static class Ready
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct COPYDATA { public IntPtr Id; public int Size; public string Text; }
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindow(string cls, string title);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SendMessageTimeout(IntPtr h, uint msg, IntPtr w, ref COPYDATA l, uint flags, uint ms, out IntPtr result);
    [DllImport("user32.dll")] static extern bool AllowSetForegroundWindow(int pid);

    public static bool Open(string exe, string args)
    {
        IntPtr h = FindWindow(null, "Win11MagicReady"), done;
        if (h == IntPtr.Zero) return false;
        COPYDATA d = new COPYDATA();
        d.Text = System.IO.Path.GetFileName(exe) + "\t" + args;
        d.Size = d.Text.Length * 2;
        AllowSetForegroundWindow(-1);
        return SendMessageTimeout(h, 0x4A, IntPtr.Zero, ref d, 2, 1000, out done) != IntPtr.Zero && done == (IntPtr)1;
    }
}

public static class DesktopShell {
    delegate IntPtr HookProc(int code, IntPtr w, IntPtr l);
    [StructLayout(LayoutKind.Sequential)] struct KBD { public uint vk, scan, flags, time; public IntPtr extra; }
    [StructLayout(LayoutKind.Sequential)] struct KEYBDINPUT { public ushort vk, scan; public uint flags, time; public IntPtr extra; }
    [StructLayout(LayoutKind.Sequential)] struct INPUT { public uint type; public KEYBDINPUT ki; public uint pad1, pad2; }
    [StructLayout(LayoutKind.Sequential)] struct RECT { public int l, t, r, b; }
    [StructLayout(LayoutKind.Sequential)] struct APPBARDATA { public int cbSize; public IntPtr hWnd; public uint msg, edge; public RECT rc; public IntPtr lParam; }
    [DllImport("user32.dll")] static extern IntPtr SetWindowsHookEx(int id, HookProc fn, IntPtr mod, uint thread);
    [DllImport("user32.dll")] static extern bool UnhookWindowsHookEx(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr CallNextHookEx(IntPtr h, int code, IntPtr w, IntPtr l);
    [DllImport("kernel32.dll")] static extern IntPtr GetModuleHandle(string name);
    [DllImport("user32.dll")] static extern uint SendInput(uint n, INPUT[] inputs, int size);
    [DllImport("user32.dll")] static extern short GetAsyncKeyState(int vk);
    [DllImport("user32.dll")] static extern IntPtr FindWindow(string cls, string title);
    [DllImport("user32.dll")] static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string cls, string title);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int cmd);
    [DllImport("shell32.dll")] static extern UIntPtr SHAppBarMessage(uint msg, ref APPBARDATA d);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
    [StructLayout(LayoutKind.Sequential)] struct ANIMINFO { public uint cb; public int min; }
    [DllImport("user32.dll")] static extern bool SystemParametersInfo(uint a, uint b, ref ANIMINFO c, uint d);
    [StructLayout(LayoutKind.Sequential)] struct MSLL { public int x, y; public uint data, flags, time; public IntPtr extra; }
    [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(long pt);
    [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr h, uint flags);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] static extern bool ReleaseCapture();
    [DllImport("user32.dll")] static extern IntPtr GetShellWindow();
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, System.Text.StringBuilder s, int n);
    [DllImport("shell32.dll")] static extern int SHQueryUserNotificationState(out int state);
    [DllImport("user32.dll")] static extern bool IsZoomed(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int idx);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll")] static extern uint GetDpiForWindow(IntPtr h);
    [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr ctx);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, System.Text.StringBuilder s, int n);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
    [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
    [DllImport("advapi32.dll")] static extern bool OpenProcessToken(IntPtr proc, uint access, out IntPtr token);
    [DllImport("advapi32.dll")] static extern bool DuplicateTokenEx(IntPtr existing, uint desired, IntPtr attr, int impLevel, int tokenType, out IntPtr newToken);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool CreateProcessWithTokenW(IntPtr token, uint logonFlags, string app, string cmd, uint createFlags, IntPtr env, string curDir, ref STARTUPINFO si, out PROCESS_INFORMATION pi);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll")] static extern bool SetProcessWorkingSetSize(IntPtr h, IntPtr min, IntPtr max);
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct STARTUPINFO {
        public int cb;
        public string lpReserved, lpDesktop, lpTitle;
        public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
        public short wShowWindow, cbReserved2;
        public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct PROCESS_INFORMATION { public IntPtr hProcess, hThread; public uint dwProcessId, dwThreadId; }
    [StructLayout(LayoutKind.Sequential)] struct MONINFO { public int cbSize; public RECT mon, work; public uint flags; }
    [DllImport("user32.dll")] static extern IntPtr MonitorFromPoint(long pt, uint flags);
    [DllImport("user32.dll")] static extern bool GetMonitorInfo(IntPtr m, ref MONINFO mi);

    // ---- 8. new windows open on the screen under the mouse
    delegate void WinEventProc(IntPtr hook, uint ev, IntPtr h, int obj, int child, uint thread, uint time);
    delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern IntPtr SetWinEventHook(uint min, uint max, IntPtr mod, WinEventProc fn, uint pid, uint tid, uint flags);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc fn, IntPtr l);
    [DllImport("user32.dll")] static extern bool IsWindow(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint cmd);
    [DllImport("user32.dll")] static extern bool GetCursorPos(out long pt);
    [DllImport("user32.dll")] static extern IntPtr MonitorFromWindow(IntPtr h, uint flags);
    static WinEventProc showProc = OnShow;
    static readonly System.Collections.Generic.HashSet<IntPtr> seen = new System.Collections.Generic.HashSet<IntPtr>();
    static bool NormalWindow(IntPtr h) {
        if (!IsWindowVisible(h) || GetAncestor(h, 2) != h || GetWindow(h, 4) != IntPtr.Zero || IsShellClass(h)) return false;   // top level, not owned
        int st = GetWindowLong(h, -16), ex = GetWindowLong(h, -20);
        return (st & 0x00C00000) == 0x00C00000 && (ex & 0x80) == 0 && (ex & 0x08000000) == 0;                   // title bar; not a tool or no-activate window
    }
    static void OnShow(IntPtr hook, uint ev, IntPtr h, int obj, int child, uint thread, uint time) {
        if (obj != 0 || child != 0 || h == IntPtr.Zero || gameOn) return;
        try {
            if (seen.Contains(h) || !NormalWindow(h)) return;
            seen.Add(h);
            if (seen.Count > 4000) seen.RemoveWhere(delegate(IntPtr x) { return !IsWindow(x); });
            long pt; if (!GetCursorPos(out pt)) return;
            IntPtr mc = MonitorFromPoint(pt, 2), mw = MonitorFromWindow(h, 2);
            if (mc == mw) return;
            ThreadPool.QueueUserWorkItem(delegate { PlaceOn(h, mc); });
        } catch { }
    }
    static string KomorebiState() {
        try {
            string k = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), @"komorebi\bin\komorebic.exe");
            ProcessStartInfo i = new ProcessStartInfo(System.IO.File.Exists(k) ? k : "komorebic.exe", "state");
            i.UseShellExecute = false; i.CreateNoWindow = true; i.RedirectStandardOutput = true;
            using (Process p = Process.Start(i)) {
                if (p == null) return "";
                System.Threading.Tasks.Task<string> t = p.StandardOutput.ReadToEndAsync();
                if (!p.WaitForExit(3000)) { try { p.Kill(); } catch { } return ""; }
                return t.Wait(1000) ? t.Result : "";
            }
        } catch { return ""; }
    }
    // Tiled by komorebi: ask komorebi to move it to that screen (it keeps the tiling right).
    // Not tiled (dialogs, floating apps): centre it on that screen.
    static void PlaceOn(IntPtr h, IntPtr mon) {
        try {
            for (int attempt = 0; attempt < 3; attempt++) {
                Thread.Sleep(attempt == 0 ? 250 : 400);
                if (!IsWindow(h) || !IsWindowVisible(h)) return;
                if (MonitorFromWindow(h, 2) == mon) return;
                if (komorebiUp) {
                    string st = KomorebiState();
                    if (System.Text.RegularExpressions.Regex.IsMatch(st, "\"hwnd\":\\s*" + h.ToInt64() + "\\b")) {
                        if (GetForegroundWindow() != h) return;                    // komorebi moves the focused window: only when it's this one
                        int idx = 0, found = -1;
                        foreach (System.Text.RegularExpressions.Match m in System.Text.RegularExpressions.Regex.Matches(st, "\"id\":\\s*(-?\\d+)")) {
                            long parsedId;
                            if (long.TryParse(m.Groups[1].Value, out parsedId) && parsedId == mon.ToInt64()) { found = idx; break; }
                            idx++;
                        }
                        if (found >= 0) Komorebic("move-to-monitor " + found);
                        return;
                    }
                    if (attempt < 2) continue;                                      // komorebi may not have picked it up yet
                }
                if (IsZoomed(h)) return;
                RECT r; MONINFO mi = new MONINFO(); mi.cbSize = Marshal.SizeOf(mi);
                if (!GetWindowRect(h, out r) || !GetMonitorInfo(mon, ref mi)) return;
                int w = Math.Min(r.r - r.l, mi.work.r - mi.work.l), hh = Math.Min(r.b - r.t, mi.work.b - mi.work.t);
                int x = mi.work.l + (mi.work.r - mi.work.l - w) / 2, y = mi.work.t + (mi.work.b - mi.work.t - hh) / 2;
                SetWindowPos(h, IntPtr.Zero, x, y, w, hh, 0x0004 | 0x0010);        // NOZORDER NOACTIVATE
                return;
            }
        } catch { }
    }

    static readonly IntPtr Mark = (IntPtr)0x4F4D4152;   // tags the keys we send ourselves
    static HookProc proc = Hook, mproc = MouseHook;
    static IntPtr hook = IntPtr.Zero, mhook = IntPtr.Zero;
    static bool dragging, mouseUsed;   // mouseUsed: Super was used for something Windows never saw
    static int lastWheel;
    static int gameTicks; static bool gameOn;
    static volatile bool komorebiUp;
    static IntPtr lastMax = IntPtr.Zero; static int lastMaxAt;
    const string LauncherExe = @"C:\Windows\Setup\Scripts\Win11 Magic Install Launcher.exe";
    const string MenuExe = @"C:\Windows\Setup\Scripts\Win11 Magic Install Menu.exe";
    const string KeybindsExe = @"C:\Windows\Setup\Scripts\Win11 Magic Install Keybinds.exe";
    const string QuickSettingsExe = @"C:\Windows\Setup\Scripts\Win11 Magic Install QuickSettings.exe";
    static string lastClip;
    static string clipFilePath;
    static string barLayout = "shibumi-top";
    static DateTime barLayoutStamp = DateTime.MinValue;

    // Maximised with the title-bar button or a double-click: restore it and let komorebi expand it
    // with the gaps (monocle). Super + Alt + F (F11) is untouched: that's a real fullscreen, not a maximise.
    static void KeepGaps() {
        if (!komorebiUp || gameOn) return;
        IntPtr w = GetForegroundWindow();
        if (w == IntPtr.Zero || !IsZoomed(w) || IsShellClass(w)) return;
        int style = GetWindowLong(w, -16);
        if ((style & 0x00C00000) != 0x00C00000) return;                 // only normal windows with a title bar
        if (w == lastMax && (uint)(Environment.TickCount - lastMaxAt) < 1500u) return;
        lastMax = w; lastMaxAt = Environment.TickCount;
        ShowWindow(w, 9);                                                 // SW_RESTORE
        Komorebic("toggle-monocle");
    }
    static bool winDown, used, spaceHeld, escHeld, kHeld, printHeld;
    static bool altGrDown, altGrUsed;
    static int downAt, altGrDownAt;
    static string dictMarker = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), @".config\desktop-theme\dictation-enabled");
    static string flowExe;
    static int whkdPid = -1;
    static IntPtr lastTray = IntPtr.Zero;
    static volatile bool barOwns;     // Notify-Bar is running and showing notifications itself

    static bool HasProcess(string name) {
        Process[] ps = Process.GetProcessesByName(name);
        try { return ps.Length > 0; }
        finally { for (int i = 0; i < ps.Length; i++) { try { ps[i].Dispose(); } catch { } } }
    }

    static bool TryQueueViaCustomShell(string exe, string args) {
        try {
            if (!HasProcess("Win11 Magic Install Shell")) return false;
            string qDir = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), @"Win11MagicShell\launch");
            System.IO.Directory.CreateDirectory(qDir);
            string id = Guid.NewGuid().ToString("N");
            string tmp = System.IO.Path.Combine(qDir, id + ".tmp");
            string req = System.IO.Path.Combine(qDir, id + ".req");
            string text = string.IsNullOrEmpty(args) ? (exe + "\r\n") : (exe + "\r\n" + args + "\r\n");
            System.IO.File.WriteAllText(tmp, text, new System.Text.UTF8Encoding(false));
            System.IO.File.Move(tmp, req);
            try {
                System.Threading.EventWaitHandle ev = System.Threading.EventWaitHandle.OpenExisting("Local\\Win11MagicShellLaunch");
                ev.Set();
                ev.Dispose();
            } catch { }
            return true;
        } catch { return false; }
    }

    static uint FindUnelevatedShellPid() {
        IntPtr shell = GetShellWindow();
        if (shell != IntPtr.Zero) {
            uint pid;
            GetWindowThreadProcessId(shell, out pid);
            if (pid != 0) return pid;
        }
        try {
            Process[] ps = Process.GetProcessesByName("Win11 Magic Install Shell");
            if (ps.Length > 0) {
                uint pid = (uint)ps[0].Id;
                for (int i = 0; i < ps.Length; i++) { try { ps[i].Dispose(); } catch { } }
                return pid;
            }
        } catch { }
        return 0;
    }

    static void StartAsUser(string exe, string args) {
        if (string.IsNullOrEmpty(exe) || Ready.Open(exe, args)) return;
        // URIs (ms-screenclip:, ms-settings:, etc.) and .lnk shortcuts route cleanly through Shell.exe IPC (zero explorer.exe)
        bool isUri = exe.IndexOf(':') > 1 && !exe.StartsWith("\\\\") && !(exe.Length > 2 && exe[1] == ':' && (exe[2] == '\\' || exe[2] == '/'));
        if (isUri || exe.EndsWith(".lnk", StringComparison.OrdinalIgnoreCase)) {
            if (TryQueueViaCustomShell(exe, args)) return;
            try { Process.Start(new ProcessStartInfo(exe, args ?? "") { UseShellExecute = true }); return; } catch { }
        }
        IntPtr proc = IntPtr.Zero, tok = IntPtr.Zero, dup = IntPtr.Zero;
        try {
            uint pid = FindUnelevatedShellPid();
            if (pid != 0) {
                proc = OpenProcess(0x0400, false, pid);
                if (proc != IntPtr.Zero && OpenProcessToken(proc, 0x000B, out tok)) {
                    if (DuplicateTokenEx(tok, 0x02000000, IntPtr.Zero, 2, 1, out dup)) {
                        STARTUPINFO si = new STARTUPINFO();
                        si.cb = Marshal.SizeOf(typeof(STARTUPINFO));
                        si.lpDesktop = "winsta0\\default";
                        string cmd = "\"" + exe + "\"" + (string.IsNullOrEmpty(args) ? "" : (" " + args));
                        string cwd = System.IO.Path.GetDirectoryName(exe);
                        PROCESS_INFORMATION pi;
                        if (CreateProcessWithTokenW(dup, 1, null, cmd, 0, IntPtr.Zero, string.IsNullOrEmpty(cwd) ? null : cwd, ref si, out pi)) {
                            if (pi.hThread != IntPtr.Zero) CloseHandle(pi.hThread);
                            if (pi.hProcess != IntPtr.Zero) CloseHandle(pi.hProcess);
                            return;
                        }
                    }
                }
            }
        } catch { }
        finally {
            if (dup != IntPtr.Zero) CloseHandle(dup);
            if (tok != IntPtr.Zero) CloseHandle(tok);
            if (proc != IntPtr.Zero) CloseHandle(proc);
        }
        if (TryQueueViaCustomShell(exe, args)) return;
        try { Process.Start(new ProcessStartInfo(exe, args ?? "") { UseShellExecute = true }); } catch { }
    }

    static INPUT Key(ushort vk, bool up) {
        INPUT i = new INPUT(); i.type = 1; i.ki.vk = vk; i.ki.flags = up ? 2u : 0u; i.ki.extra = Mark; return i;
    }
    static void Send(params INPUT[] keys) { SendInput((uint)keys.Length, keys, Marshal.SizeOf(typeof(INPUT))); }

    static IntPtr Hook(int code, IntPtr w, IntPtr l) {
        if (code >= 0) {
            KBD k = (KBD)Marshal.PtrToStructure(l, typeof(KBD));
            if (k.extra != Mark) {
                int msg = w.ToInt32();
                bool down = msg == 0x100 || msg == 0x104, up = msg == 0x101 || msg == 0x105;
                bool isWin = k.vk == 0x5B || k.vk == 0x5C;
                if (k.vk == 0xA5) {
                    // AltGr (Right Alt) tap: toggle offline dictation (Handy / Superwhisper) when enabled.
                    // Holding AltGr with another key still works normally for special characters (@, €, £, etc.).
                    if (down && !altGrDown) { altGrDown = true; altGrUsed = false; altGrDownAt = Environment.TickCount; }
                    else if (up && altGrDown) {
                        altGrDown = false;
                        bool tap = !altGrUsed && (uint)(Environment.TickCount - altGrDownAt) < 450u;
                        if (tap && System.IO.File.Exists(dictMarker)) {
                            ThreadPool.QueueUserWorkItem(ToggleDictation);
                        }
                    }
                } else if (altGrDown && down && k.vk != 0xA2 && k.vk != 0x11 && k.vk != 0xA5) {
                    altGrUsed = true;
                }
                if (isWin) {
                    if (down && !winDown) { winDown = true; used = false; mouseUsed = false; downAt = Environment.TickCount; }
                    else if (up && winDown) {
                        winDown = false;
                        if (!used) {
                            // Super tapped on its own: hide release from Start menu with a dummy key, then open Launcher
                            bool tap = (uint)(Environment.TickCount - downAt) < 700u;
                            Send(Key(0xE8, false), Key(0xE8, true), Key((ushort)k.vk, true));
                            if (tap) ThreadPool.QueueUserWorkItem(ShowLauncher);
                            return (IntPtr)1;
                        }
                        if (mouseUsed) { Send(Key(0xE8, false), Key(0xE8, true), Key((ushort)k.vk, true)); return (IntPtr)1; }
                    }
                } else if (k.vk == 0x2C) {
                    if (up && printHeld) {
                        printHeld = false;
                        return (IntPtr)1;
                    }
                    if (down) {
                        if (!printHeld) {
                            printHeld = true;
                            if (winDown) { used = true; mouseUsed = true; }
                            bool shift = (GetAsyncKeyState(0x10) & 0x8000) != 0;
                            bool alt = (GetAsyncKeyState(0x12) & 0x8000) != 0;
                            string mode = shift ? "-PrintScreen" : (alt ? "-ActiveWindow" : "-RectangleRegion");
                            ThreadPool.QueueUserWorkItem(CaptureScreen, mode);
                        }
                        return (IntPtr)1;
                    }
                } else if (k.vk == 0x20 && up && spaceHeld) {
                    spaceHeld = false; return (IntPtr)1;
                } else if (k.vk == 0x1B && up && escHeld) {
                    escHeld = false; return (IntPtr)1;
                } else if (k.vk == 0x4B && up && kHeld) {
                    kHeld = false; return (IntPtr)1;
                } else if (winDown && down) {
                    bool isMod = k.vk == 0x10 || k.vk == 0xA0 || k.vk == 0xA1 || k.vk == 0x11 || k.vk == 0xA2 || k.vk == 0xA3 || k.vk == 0x12 || k.vk == 0xA4 || k.vk == 0xA5;
                    if (isMod) {
                        used = true;
                    } else {
                        bool alt = (GetAsyncKeyState(0x12) & 0x8000) != 0;
                        bool ctrl = (GetAsyncKeyState(0x11) & 0x8000) != 0;
                        bool shift = (GetAsyncKeyState(0x10) & 0x8000) != 0;
                        if (k.vk == 0x20 && alt && !ctrl && !shift) {                          // Super+Alt+Space: System menu
                            used = true; mouseUsed = true; spaceHeld = true; ThreadPool.QueueUserWorkItem(ShowMenu); return (IntPtr)1;
                        }
                        if (k.vk == 0x20 && !alt && !ctrl && !shift && !used) {                // Super+Space: Launcher
                            used = true; mouseUsed = true; spaceHeld = true; ThreadPool.QueueUserWorkItem(ShowLauncher); return (IntPtr)1;
                        }
                        if (k.vk == 0x1B && !alt && !ctrl && !shift && !used) {                // Super+Escape: power / system menu
                            used = true; mouseUsed = true; escHeld = true; ThreadPool.QueueUserWorkItem(ShowSystemMenu); return (IntPtr)1;
                        }
                        if (k.vk == 0x4B && !alt && !ctrl && !shift && !used) {                // Super+K: keybindings palette
                            used = true; mouseUsed = true; kHeld = true; ThreadPool.QueueUserWorkItem(ShowKeybinds); return (IntPtr)1;
                        }
                        if (k.vk == 0x56 && ctrl && !alt && !shift) {                          // Super+Ctrl+V: clipboard history
                            used = true; mouseUsed = true; ThreadPool.QueueUserWorkItem(ShowClipboard); return (IntPtr)1;
                        }
                        if (k.vk == 0x41 && !alt && !ctrl && !shift && !used) {                // Super+A: integrated QuickSettings (Wi-Fi/BT/Noti)
                            used = true; mouseUsed = true; ThreadPool.QueueUserWorkItem(ShowQuickSettings); return (IntPtr)1;
                        }
                        if (k.vk == 0x4E && !alt && !ctrl && !shift && !used) {                // Super+N: Notifications
                            used = true; mouseUsed = true; ThreadPool.QueueUserWorkItem(BarList); return (IntPtr)1;
                        }
                        used = true;
                    }
                }
            }
        }
        return CallNextHookEx(hook, code, w, l);
    }

    static void ToggleDictation(object _) {
        try {
            Thread.Sleep(40);
            string local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            string[] cands = new string[] {
                System.IO.Path.Combine(local, @"Programs\Handy\Handy.exe"),
                System.IO.Path.Combine(local, @"Handy\Handy.exe"),
                System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), @"Handy\Handy.exe"),
                System.IO.Path.Combine(local, @"Programs\superwhisper\superwhisper.exe")
            };
            bool running = HasProcess("Handy") || HasProcess("superwhisper");
            if (!running) {
                for (int i = 0; i < cands.Length; i++) {
                    if (System.IO.File.Exists(cands[i])) { StartAsUser(cands[i], ""); Thread.Sleep(450); break; }
                }
            }
            // Send Ctrl+Space (Handy's default toggle dictation shortcut)
            Send(Key(0xA2, false), Key(0x20, false), Key(0x20, true), Key(0xA2, true));
        } catch { }
    }

    static void ShowLauncher(object _) {
        Thread.Sleep(25);
        if (System.IO.File.Exists(LauncherExe)) { StartAsUser(LauncherExe, ""); return; }
        if (!HasProcess("Flow.Launcher")) {
            if (flowExe != null && System.IO.File.Exists(flowExe)) StartAsUser(flowExe, "");
            return;
        }
        Send(Key(0x12, false), Key(0x20, false), Key(0x20, true), Key(0x12, true));
    }

    static void ShowSystemMenu(object _) {
        if (System.IO.File.Exists(MenuExe)) StartAsUser(MenuExe, "system");
    }

    static void ShowKeybinds(object _) {
        if (System.IO.File.Exists(KeybindsExe)) StartAsUser(KeybindsExe, "");
    }

    static string FindShareX() {
        string pf = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles);
        if (!string.IsNullOrEmpty(pf)) {
            string p1 = System.IO.Path.Combine(pf, @"ShareX\ShareX.exe");
            if (System.IO.File.Exists(p1)) return p1;
        }
        string pf86 = Environment.GetEnvironmentVariable("ProgramFiles(x86)");
        if (!string.IsNullOrEmpty(pf86)) {
            string p2 = System.IO.Path.Combine(pf86, @"ShareX\ShareX.exe");
            if (System.IO.File.Exists(p2)) return p2;
        }
        return null;
    }

    static void CaptureScreen(object state) {
        string arg = state as string;
        if (string.IsNullOrEmpty(arg)) arg = "-RectangleRegion";
        if (arg == "-ActiveWindow") Send(Key(0xE8, false), Key(0xE8, true));
        string cap = @"C:\Windows\Setup\Scripts\Win11 Magic Install Capture.exe";
        if (System.IO.File.Exists(cap)) {
            string mode = arg == "-PrintScreen" ? "--screen" : (arg == "-ActiveWindow" ? "--window" : "--region");
            StartAsUser(cap, mode);
            return;
        }
        string sx = FindShareX();
        if (sx != null) {
            StartAsUser(sx, arg);
            return;
        }
        StartAsUser("ms-screenclip:", "");
    }

    static IntPtr ResizeCmdForPoint(IntPtr hwnd, int mx, int my) {
        RECT r;
        if (!GetWindowRect(hwnd, out r)) return (IntPtr)0xF008;
        int w = Math.Max(1, r.r - r.l), h = Math.Max(1, r.b - r.t);
        double fx = (mx - r.l) / (double)w;
        double fy = (my - r.t) / (double)h;
        bool left = fx < 0.33, right = fx > 0.67;
        bool top = fy < 0.33, bot = fy > 0.67;
        if (top && left) return (IntPtr)0xF004;
        if (top && right) return (IntPtr)0xF005;
        if (bot && left) return (IntPtr)0xF007;
        if (bot && right) return (IntPtr)0xF008;
        if (left) return (IntPtr)0xF001;
        if (right) return (IntPtr)0xF002;
        if (top) return (IntPtr)0xF003;
        return (IntPtr)0xF006;
    }

    // Super + left-drag: move/swap window. Super + right-drag: resize from nearest edge/corner.
    // Super + scroll: switch workspace.
    static IntPtr MouseHook(int code, IntPtr w, IntPtr l) {
        if (code >= 0 && (winDown || dragging)) {
            MSLL m = (MSLL)Marshal.PtrToStructure(l, typeof(MSLL));
            int msg = w.ToInt32();
            if ((m.flags & 1) == 0) {                                   // real mouse input, not injected
                if (msg == 0x201 && winDown) {                           // left button down: move
                    long pt = ((long)m.y << 32) | (uint)m.x;
                    IntPtr t = GetAncestor(WindowFromPoint(pt), 2);
                    if (t != IntPtr.Zero && t != GetShellWindow() && !IsShellClass(t)) {
                        used = true; mouseUsed = true; dragging = true;
                        SetForegroundWindow(t); ReleaseCapture();
                        PostMessage(t, 0x0112, (IntPtr)0xF012, IntPtr.Zero);   // WM_SYSCOMMAND, SC_MOVE
                        return (IntPtr)1;
                    }
                } else if (msg == 0x204 && winDown) {                    // right button down: resize
                    long pt = ((long)m.y << 32) | (uint)m.x;
                    IntPtr t = GetAncestor(WindowFromPoint(pt), 2);
                    if (t != IntPtr.Zero && t != GetShellWindow() && !IsShellClass(t)) {
                        used = true; mouseUsed = true; dragging = true;
                        SetForegroundWindow(t); ReleaseCapture();
                        PostMessage(t, 0x0112, ResizeCmdForPoint(t, m.x, m.y), IntPtr.Zero);   // WM_SYSCOMMAND, SC_SIZE
                        return (IntPtr)1;
                    }
                } else if ((msg == 0x202 || msg == 0x205) && dragging) {
                    dragging = false;
                } else if (msg == 0x20A && winDown) {                    // Super + scroll: workspaces
                    used = true; mouseUsed = true;
                    if ((uint)(Environment.TickCount - lastWheel) > 180u) {
                        lastWheel = Environment.TickCount;
                        short delta = (short)(m.data >> 16);
                        Komorebic(delta < 0 ? "cycle-workspace next" : "cycle-workspace previous");
                    }
                    return (IntPtr)1;
                }
            }
        }
        return CallNextHookEx(mhook, code, w, l);
    }

    static bool IsShellClass(IntPtr h) {
        System.Text.StringBuilder sb = new System.Text.StringBuilder(64);
        GetClassName(h, sb, 64);
        string c = sb.ToString();
        if (c == "Progman" || c == "WorkerW" || c == "Shell_TrayWnd" || c == "Shell_SecondaryTrayWnd" || c.StartsWith("Qt")) return true;
        System.Text.StringBuilder tb = new System.Text.StringBuilder(64);
        GetWindowText(h, tb, 64);
        string t = tb.ToString();
        return t == "Win11MagicBar" || t == "Win11MagicShellCanvas";
    }

    static void Run(string exe, string args) {
        ThreadPool.QueueUserWorkItem(delegate {
            try {
                ProcessStartInfo i = new ProcessStartInfo(exe, args);
                i.UseShellExecute = false; i.CreateNoWindow = true; i.WindowStyle = ProcessWindowStyle.Hidden;
                Process.Start(i);
            } catch { }
        });
    }
    static void Komorebic(string args) {
        string k = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), @"komorebi\bin\komorebic.exe");
        Run(System.IO.File.Exists(k) ? k : "komorebic.exe", args);
    }

    // Full-screen game or app (Windows' own "busy"/"D3D full screen" state) for about 3 s: game mode on
    static void GameCheck() {
        int s; bool full = SHQueryUserNotificationState(out s) == 0 && (s == 2 || s == 3);
        if (full == gameOn) { gameTicks = 0; return; }
        if (++gameTicks < 2) return;
        gameTicks = 0; gameOn = full;
        Run("conhost.exe", "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\\Windows\\Setup\\Scripts\\Game-Mode.ps1 " + (full ? "on" : "off"));
    }

    static void ShowMenu(object _) {
        Send(Key(0xE8, false), Key(0xE8, true));   // so letting go of Alt doesn't open the app's menu bar
        if (System.IO.File.Exists(MenuExe)) StartAsUser(MenuExe, "");
    }

    static void ShowClipboard(object _) {
        for (int i = 0; i < 60 && ((GetAsyncKeyState(0x5B) & 0x8000) != 0 || (GetAsyncKeyState(0x5C) & 0x8000) != 0 || (GetAsyncKeyState(0x11) & 0x8000) != 0); i++) Thread.Sleep(15);
        if (System.IO.File.Exists(LauncherExe)) { StartAsUser(LauncherExe, "--clipboard"); return; }
        if (!HasProcess("Flow.Launcher")) return;
        Send(Key(0x11, false), Key(0x12, false), Key(0x10, false), Key(0x56, false), Key(0x56, true), Key(0x10, true), Key(0x12, true), Key(0x11, true));
    }

    static void PollClipboard() {
        try {
            if (Thread.CurrentThread.GetApartmentState() != ApartmentState.STA) return;
            if (!Clipboard.ContainsText()) return;
            string cur = Clipboard.GetText();
            if (string.IsNullOrEmpty(cur) || cur.Trim().Length == 0 || cur == lastClip) return;
            lastClip = cur;
            if (cur.Length > 200000) return;
            if (string.IsNullOrEmpty(clipFilePath)) {
                string d = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "CustomDesktop");
                System.IO.Directory.CreateDirectory(d);
                clipFilePath = System.IO.Path.Combine(d, "clipboard.tsv");
            }
            string encoded = Convert.ToBase64String(System.Text.Encoding.UTF8.GetBytes(cur));
            System.Collections.Generic.List<string> lines = new System.Collections.Generic.List<string>();
            lines.Add(encoded);
            if (System.IO.File.Exists(clipFilePath)) {
                foreach (string line in System.IO.File.ReadAllLines(clipFilePath, System.Text.Encoding.UTF8)) {
                    if (line.Length > 0 && line != encoded) {
                        lines.Add(line);
                        if (lines.Count >= 60) break;
                    }
                }
            }
            string tmp = clipFilePath + ".tmp";
            System.IO.File.WriteAllLines(tmp, lines.ToArray(), new System.Text.UTF8Encoding(false));
            if (System.IO.File.Exists(clipFilePath)) System.IO.File.Delete(clipFilePath);
            System.IO.File.Move(tmp, clipFilePath);
        } catch (ExternalException) { }
        catch { }
    }

    static void RefreshBarLayout() {
        try {
            string f = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".config\\desktop-theme\\bar-layout");
            if (!System.IO.File.Exists(f)) return;
            DateTime st = System.IO.File.GetLastWriteTimeUtc(f);
            if (st == barLayoutStamp) return;
            barLayoutStamp = st;
            string v = System.IO.File.ReadAllText(f).Trim().ToLowerInvariant();
            if (v.Length > 0) barLayout = v;
        } catch { }
    }

    static void ShowQuickSettings(object _) {
        try {
            if (System.IO.File.Exists(QuickSettingsExe)) {
                StartAsUser(QuickSettingsExe, "");
                return;
            }
        } catch { }
        BarList(_);
    }

    static void BarList(object _) {
        try {
            if (System.IO.File.Exists(QuickSettingsExe)) {
                StartAsUser(QuickSettingsExe, "--tab notifications");
                return;
            }
            string d = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "BarNotify");
            System.IO.File.WriteAllText(System.IO.Path.Combine(d, "toggle"), "");
        } catch { }
    }

    static void ResetStuckState() {
        if (winDown && (GetAsyncKeyState(0x5B) & 0x8000) == 0 && (GetAsyncKeyState(0x5C) & 0x8000) == 0) {
            winDown = false; used = false; mouseUsed = false;
        }
        if (spaceHeld && (GetAsyncKeyState(0x20) & 0x8000) == 0) spaceHeld = false;
        if (escHeld && (GetAsyncKeyState(0x1B) & 0x8000) == 0) escHeld = false;
        if (kHeld && (GetAsyncKeyState(0x4B) & 0x8000) == 0) kHeld = false;
        if (printHeld && (GetAsyncKeyState(0x2C) & 0x8000) == 0) printHeld = false;
        if (dragging && (GetAsyncKeyState(0x01) & 0x8000) == 0 && (GetAsyncKeyState(0x02) & 0x8000) == 0) dragging = false;
    }

    static void InstallHook() {
        ResetStuckState();
        if (hook != IntPtr.Zero) UnhookWindowsHookEx(hook);
        hook = SetWindowsHookEx(13, proc, GetModuleHandle(null), 0);
        if (mhook != IntPtr.Zero) UnhookWindowsHookEx(mhook);
        mhook = SetWindowsHookEx(14, mproc, GetModuleHandle(null), 0);
    }

    // 9. Wallpaper watcher: once a new wallpaper has been on screen for one tick (so flicking through the
    //    picker doesn't start a run per picture), recolour everything to match it. Set-Theme skips the
    //    work when it set that wallpaper itself or when "Match bar to wallpaper" is off.
    static string wallSeen, wallPending;
    static void WallpaperCheck() {
        string now = null;
        try {
            using (var k = Microsoft.Win32.Registry.CurrentUser.OpenSubKey("Control Panel\\Desktop"))
                if (k != null) now = k.GetValue("WallPaper") as string;
        } catch { return; }
        now = now ?? "";
        if (wallSeen == null) { wallSeen = now; return; }               // the one already there at sign-in
        if (now == wallSeen) { wallPending = null; return; }
        if (now != wallPending) { wallPending = now; return; }           // changed: wait one more tick
        wallSeen = now; wallPending = null;
        try {
            const string fast = @"C:\Windows\Setup\Scripts\Win11 Magic Install ThemeSwitch.exe";
            bool direct = System.IO.File.Exists(fast);
            Process.Start(new ProcessStartInfo(direct ? fast : "conhost.exe", (direct ? "" : "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\\Windows\\Setup\\Scripts\\Set-Theme.ps1 ") + "-KeepWallpaper -Auto -NoSpotify")
                { UseShellExecute = false, CreateNoWindow = true });
        } catch { }
    }

    static int trimTickCount;
    static readonly string shellModePath = System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), @".config\desktop-theme\shell-mode");
    static readonly string[] BloatHosts = { "Widgets", "WidgetService", "SearchHost", "StartMenuExperienceHost", "CrossDeviceResume", "PhoneExperienceHost" };

    static void TrimMinimalExplorer() {
        if (gameOn) return;   // a game is running: leave Explorer alone, it needs it for Alt+Tab, Game Bar and overlays
        trimTickCount++;
        if ((trimTickCount % 25) != 1) return; // every ~25s: zero game overhead
        try {
            string mode = System.IO.File.Exists(shellModePath) ? System.IO.File.ReadAllText(shellModePath).Trim().ToLowerInvariant() : "minimal";
            if (mode != "minimal" && mode != "minimal-explorer") return;
            foreach (string name in BloatHosts) {
                Process[] ps = Process.GetProcessesByName(name);
                for (int i = 0; i < ps.Length; i++) {
                    try { ps[i].Kill(); } catch { }
                    finally { try { ps[i].Dispose(); } catch { } }
                }
            }
            Process[] exs = Process.GetProcessesByName("explorer");
            for (int i = 0; i < exs.Length; i++) {
                // Earlier versions lowered its priority, which every program it opens takes over
                try { if (exs[i].PriorityClass == ProcessPriorityClass.BelowNormal) exs[i].PriorityClass = ProcessPriorityClass.Normal; } catch { }
                finally { try { exs[i].Dispose(); } catch { } }
            }
        } catch { }
    }

    static void Tick(object s, EventArgs e) {
        ResetStuckState();
        WallpaperCheck();
        RefreshBarLayout();
        PollClipboard();
        TrimMinimalExplorer();
        // Stay first in line for the keyboard: re-hook whenever whkd (re)starts
        Process[] p = Process.GetProcessesByName("whkd");
        int pid = 0;
        try { if (p.Length > 0) pid = p[0].Id; }
        finally { foreach (Process pr in p) pr.Dispose(); }
        if (pid != whkdPid) { whkdPid = pid; InstallHook(); }
        GameCheck();
        Process[] kp = Process.GetProcessesByName("komorebi");
        try { komorebiUp = kp.Length > 0; }
        finally { foreach (Process pr in kp) pr.Dispose(); }
        try { Mutex bm; barOwns = Mutex.TryOpenExisting("Local\\BarNotifyActive", out bm); if (bm != null) bm.Dispose(); } catch { barOwns = false; }
        // Keep the Windows taskbar off
        IntPtr tray = IntPtr.Zero;   // not the native bar's stand-in (Bar.cs, TrayHost), which has a title
        while ((tray = FindWindowEx(IntPtr.Zero, tray, "Shell_TrayWnd", null)) != IntPtr.Zero && tray == FindWindow("Shell_TrayWnd", "Win11MagicTray")) { }
        if (tray != IntPtr.Zero) {
            if (tray != lastTray) {
                APPBARDATA d = new APPBARDATA(); d.cbSize = Marshal.SizeOf(d); d.hWnd = tray; d.lParam = (IntPtr)1;   // auto-hide: frees the space
                SHAppBarMessage(0x0A, ref d);
                lastTray = tray;
                // Hidden taskbar at the top (newer Windows 11 can do that): minimised windows fly up into the bar.
                // Still at the bottom: no minimise animation, so nothing ever flies to the bottom of the screen.
                RECT tr; ANIMINFO ai = new ANIMINFO(); ai.cb = 8;
                ai.min = (GetWindowRect(tray, out tr) && tr.t < 100) ? 1 : 0;
                SystemParametersInfo(0x0049, 8, ref ai, 3);
            }
            if (IsWindowVisible(tray)) ShowWindow(tray, 0);
            IntPtr sw = IntPtr.Zero;
            while ((sw = FindWindowEx(IntPtr.Zero, sw, "Shell_SecondaryTrayWnd", null)) != IntPtr.Zero)
                if (IsWindowVisible(sw)) ShowWindow(sw, 0);
        }
    }

    // Toast pop-ups live in a ShellExperienceHost window called "New notification". Moving that window
    // (what TopNotify and notifications-at-top do) puts every toast at the top right, under the bar.
    static readonly string[] ToastTitles = { "New notification", "Neue Benachrichtigung", "Nouvelle notification", "Nueva notificaci\u00f3n" };
    static void MoveToasts(object s, EventArgs e) {
        try { KeepGaps(); } catch { }
        foreach (string title in ToastTitles) {
            IntPtr w = IntPtr.Zero;
            while ((w = FindWindowEx(IntPtr.Zero, w, "Windows.UI.Core.CoreWindow", title)) != IntPtr.Zero) {
                if (!IsWindowVisible(w)) continue;
                RECT r; if (!GetWindowRect(w, out r)) continue;
                MONINFO mi = new MONINFO(); mi.cbSize = Marshal.SizeOf(mi);
                if (!GetMonitorInfo(MonitorFromPoint(0, 1), ref mi)) continue;       // main screen
                double k = GetDpiForWindow(w) / 96.0; if (k <= 0) k = 1;
                int x, y;
                if (barLayout.EndsWith("-bottom")) {
                    x = mi.work.r - (r.r - r.l) - (int)(8 * k);
                    y = mi.work.b - (r.b - r.t) - (int)(8 * k);
                } else if (barLayout.EndsWith("-left")) {
                    x = mi.work.l + (int)(8 * k);
                    y = mi.work.t + (int)(8 * k);
                } else if (barLayout.EndsWith("-right")) {
                    x = mi.work.r - (r.r - r.l) - (int)(8 * k);
                    y = mi.work.t + (int)(8 * k);
                } else {
                    x = mi.mon.r - (r.r - r.l) - (int)(4 * k);
                    y = Math.Max(mi.work.t + (int)(4 * k), mi.mon.t + (int)(50 * k));
                }
                if (barOwns) { x = -32000; y = -32000; }                                // the bar shows it instead
                if (r.l != x || r.t != y) SetWindowPos(w, IntPtr.Zero, x, y, 0, 0, 0x0001 | 0x0004 | 0x0010);   // NOSIZE NOZORDER NOACTIVATE
            }
        }
    }

    public static void Run(string flow) {
        flowExe = flow;
        try { SetProcessDpiAwarenessContext((IntPtr)(-4)); } catch { }                // real pixels on scaled screens
        System.Windows.Forms.Timer nt = new System.Windows.Forms.Timer();
        nt.Interval = 60; nt.Tick += MoveToasts; nt.Start();
        System.Windows.Forms.Timer t = new System.Windows.Forms.Timer();
        t.Interval = 1500; t.Tick += Tick; t.Start();
        Tick(null, EventArgs.Empty);
        if (hook == IntPtr.Zero) InstallHook();
        EnumWindows(delegate(IntPtr h, IntPtr l) { seen.Add(h); return true; }, IntPtr.Zero);   // only windows that open from now on
        SetWinEventHook(0x8002, 0x8002, IntPtr.Zero, showProc, 0, 0, 0x0002);                      // EVENT_OBJECT_SHOW, out of context, skip our own
        Application.Run();
    }
}
'@

$flow = @("$env:LOCALAPPDATA\FlowLauncher\Flow.Launcher.exe", "$env:ProgramFiles\FlowLauncher\Flow.Launcher.exe") |
    Where-Object { Test-Path $_ } | Select-Object -First 1
[DesktopShell]::Run($flow)
