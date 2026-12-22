// Shell.cs - ultra-lean custom desktop shell host (replaces explorer.exe as Winlogon Shell).
// Eliminates explorer.exe, StartMenuExperienceHost, SearchHost, Widgets, and ShellExperienceHost overhead
// while hosting the per-monitor bottom-most wallpaper canvas, desktop context menu, and desktop stack supervisor
// (komorebi, whkd, Bar.exe/YASB, Notify-Bar.ps1, Desktop-Shell.ps1).
// Compiled on Windows by Build-Tools.ps1 into "Win11 Magic Install Shell.exe" (strict C# 5).
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32;

static class ShellApp
{
    [DllImport("user32.dll")] static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr ctx);

    public const string MutexName = "Local\\Win11MagicShell";
    public const string ReloadEventName = "Local\\Win11MagicShellReload";
    public const string QuitEventName = "Local\\Win11MagicShellQuit";
    public const string LaunchEventName = "Local\\Win11MagicShellLaunch";

    [STAThread]
    static void Main(string[] args)
    {
        bool fresh;
        using (Mutex m = new Mutex(true, MutexName, out fresh))
        {
            if (!fresh)
            {
                SignalEvent(ReloadEventName);
                return;
            }

            try { SetProcessDpiAwarenessContext((IntPtr)(-4)); }
            catch { try { SetProcessDPIAware(); } catch { } }

            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);

            bool noLaunch = false;
            for (int i = 0; i < args.Length; i++)
            {
                if (string.Equals(args[i], "--canvas-only", StringComparison.OrdinalIgnoreCase))
                    noLaunch = true;
            }

            string dir = Path.GetDirectoryName(Application.ExecutablePath);
            using (EventWaitHandle reloadEv = new EventWaitHandle(false, EventResetMode.AutoReset, ReloadEventName))
            using (EventWaitHandle quitEv = new EventWaitHandle(false, EventResetMode.AutoReset, QuitEventName))
            using (EventWaitHandle launchEv = new EventWaitHandle(false, EventResetMode.AutoReset, LaunchEventName))
            using (ShellController ctrl = new ShellController(dir, noLaunch, reloadEv, quitEv, launchEv))
            {
                ctrl.Start();
                Application.Run(ctrl);
            }
        }
    }

    static void SignalEvent(string name)
    {
        try
        {
            EventWaitHandle ev = EventWaitHandle.OpenExisting(name);
            ev.Set();
            ev.Dispose();
        }
        catch { }
    }
}

sealed class ShellTheme
{
    public Color Bg = Color.FromArgb(46, 52, 64);
    public Color Bg2 = Color.FromArgb(59, 66, 82);
    public Color Fg = Color.FromArgb(216, 222, 233);
    public Color Accent = Color.FromArgb(136, 192, 208);
    public Color Border = Color.FromArgb(67, 76, 94);
    public Color Hover = Color.FromArgb(76, 86, 106);

    static Color Hex(string h) { return Color.FromArgb(Convert.ToInt32(h, 16) | unchecked((int)0xFF000000)); }
    static Color Mix(Color a, Color b, double f)
    {
        return Color.FromArgb((int)(a.R + (b.R - a.R) * f), (int)(a.G + (b.G - a.G) * f), (int)(a.B + (b.B - a.B) * f));
    }
    static Color? PickHex(string text, string key)
    {
        Match m = Regex.Match(text, "\"" + key + "\"\\s*:\\s*\"#([0-9a-fA-F]{6})\"");
        return m.Success ? (Color?)Hex(m.Groups[1].Value) : null;
    }

    public static ShellTheme Load(string stateDir)
    {
        ShellTheme t = new ShellTheme();
        try
        {
            string pj = Path.Combine(stateDir, "palette.json");
            if (File.Exists(pj))
            {
                string json = File.ReadAllText(pj);
                t.Bg = PickHex(json, "background") ?? t.Bg;
                t.Fg = PickHex(json, "foreground") ?? t.Fg;
                t.Accent = PickHex(json, "accent") ?? t.Accent;
            }
        }
        catch { }
        t.Bg2 = Mix(t.Bg, t.Fg, 0.08);
        t.Border = Mix(t.Bg, t.Fg, 0.16);
        t.Hover = Mix(t.Bg, t.Fg, 0.22);
        return t;
    }
}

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

sealed class ShellController : ApplicationContext
{
    public readonly string ScriptsDir;
    public readonly string StateDir;
    public readonly string HiddenFlag;
    public readonly string AutostartDir;
    public readonly string LaunchQueueDir;

    readonly bool canvasOnly;
    readonly EventWaitHandle reloadEv;
    readonly EventWaitHandle quitEv;
    readonly EventWaitHandle launchEv;
    readonly List<DesktopCanvasForm> canvases = new List<DesktopCanvasForm>();

    System.Windows.Forms.Timer tickTimer;
    volatile bool exiting;
    bool displayDirty;
    int tickCount;

    public ShellTheme Theme = new ShellTheme();
    public Bitmap Wallpaper;
    string currentWallPath = "";
    DateTime lastWallWrite = DateTime.MinValue;
    DateTime lastPaletteWrite = DateTime.MinValue;
    Form contextPopup;

    public ShellController(string scriptsDir, bool noLaunch, EventWaitHandle reload, EventWaitHandle quit, EventWaitHandle launch)
    {
        ScriptsDir = File.Exists(Path.Combine(scriptsDir, "Set-Bar.ps1")) ? scriptsDir : @"C:\Windows\Setup\Scripts";
        canvasOnly = noLaunch;
        reloadEv = reload;
        quitEv = quit;
        launchEv = launch;

        string home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        string local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        StateDir = Path.Combine(home, @".config\desktop-theme");
        HiddenFlag = Path.Combine(local, @"CustomDesktop\bar-hidden");
        AutostartDir = Path.Combine(local, @"CustomDesktop\Autostart");
        LaunchQueueDir = Path.Combine(local, @"Win11MagicShell\launch");
        try { Directory.CreateDirectory(LaunchQueueDir); } catch { }

        SystemEvents.DisplaySettingsChanged += OnDisplayChanged;
        SystemEvents.SessionEnding += OnSessionEnding;
    }

    public void Start()
    {
        LoadThemeAndWallpaper(true);
        RebuildCanvases();

        if (!canvasOnly)
            ThreadPool.QueueUserWorkItem(delegate { LaunchDesktopStack(); RunPendingRunOnce(); });

        tickTimer = new System.Windows.Forms.Timer();
        tickTimer.Interval = 100;
        tickTimer.Tick += OnTick;
        tickTimer.Start();
    }

    void OnDisplayChanged(object s, EventArgs e) { displayDirty = true; }
    void OnSessionEnding(object s, SessionEndingEventArgs e) { Shutdown(); }

    void OnTick(object sender, EventArgs e)
    {
        if (exiting) return;
        try
        {
            if (quitEv.WaitOne(0)) { Shutdown(); return; }
            if (launchEv.WaitOne(0)) { DrainLaunchQueue(); }
            if (reloadEv.WaitOne(0))
            {
                LoadThemeAndWallpaper(false);    // reads the picture again only when it is another one
                RedrawCanvases();
                return;
            }
        }
        catch { }

        if (displayDirty)
        {
            displayDirty = false;
            RebuildCanvases();
        }

        tickCount++;
        // Drain any un-signaled IPC launch requests every ~500ms
        if ((tickCount % 5) == 0) DrainLaunchQueue();
        // Check wallpaper & palette every ~1.2s
        if ((tickCount % 12) == 0)
        {
            if (LoadThemeAndWallpaper(false)) RedrawCanvases();
        }
        // Lightweight watchdog every ~6s
        if (!canvasOnly && (tickCount % 60) == 0)
        {
            EnsureCoreHelpersRunning();
        }
    }

    void DrainLaunchQueue()
    {
        try
        {
            if (!Directory.Exists(LaunchQueueDir)) return;
            string[] reqs = Directory.GetFiles(LaunchQueueDir, "*.req");
            for (int i = 0; i < reqs.Length; i++)
            {
                string reqFile = reqs[i];
                string[] lines = null;
                try
                {
                    lines = File.ReadAllLines(reqFile, Encoding.UTF8);
                    File.Delete(reqFile);
                }
                catch { continue; }
                if (lines == null || lines.Length == 0) continue;
                string target = (lines[0] ?? "").Trim();
                string args = lines.Length > 1 ? (lines[1] ?? "").Trim() : "";
                if (target.Length > 0) RunNormal(target, args);
            }
        }
        catch { }
    }

    void RunPendingRunOnce()
    {
        try
        {
            using (RegistryKey k = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\RunOnce", true))
            {
                if (k == null) return;
                string[] names = k.GetValueNames();
                for (int i = 0; i < names.Length; i++)
                {
                    string cmd = k.GetValue(names[i]) as string;
                    try { k.DeleteValue(names[i], false); } catch { }
                    if (string.IsNullOrEmpty(cmd)) continue;
                    string lower = cmd.ToLowerInvariant();
                    if (lower.Contains("customsetup") || lower.Contains("firstlogon.ps1")) continue;
                    string runCmd = cmd.Trim();
                    while (runCmd.StartsWith("!") || runCmd.StartsWith("*")) runCmd = runCmd.Substring(1).TrimStart();
                    if (runCmd.Length == 0) continue;
                    RunHidden("cmd.exe", "/c \"" + runCmd + "\"");
                }
            }
        }
        catch { }
    }

    static DateTime Stamp(string path)
    {
        try { return File.Exists(path) ? File.GetLastWriteTimeUtc(path) : DateTime.MinValue; }
        catch { return DateTime.MinValue; }
    }

    static string ReadWallpaperPath()
    {
        try
        {
            using (RegistryKey k = Registry.CurrentUser.OpenSubKey(@"Control Panel\Desktop"))
            {
                if (k != null)
                {
                    string v = k.GetValue("WallPaper") as string;
                    if (!string.IsNullOrEmpty(v) && File.Exists(v)) return v;
                }
            }
        }
        catch { }
        try
        {
            string wd = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyPictures), "Wallpapers");
            if (Directory.Exists(wd))
            {
                string[] files = Directory.GetFiles(wd, "*.*");
                for (int i = 0; i < files.Length; i++)
                {
                    string ext = Path.GetExtension(files[i]).ToLowerInvariant();
                    if (ext == ".png" || ext == ".jpg" || ext == ".jpeg") return files[i];
                }
            }
        }
        catch { }
        return "";
    }

    bool LoadThemeAndWallpaper(bool force)
    {
        bool changed = false;
        DateTime ps = Stamp(Path.Combine(StateDir, "palette.json"));
        if (force || ps != lastPaletteWrite)
        {
            lastPaletteWrite = ps;
            Theme = ShellTheme.Load(StateDir);
            changed = true;
        }
        string wp = ReadWallpaperPath();
        DateTime ws = Stamp(wp);
        if (force || wp != currentWallPath || ws != lastWallWrite)
        {
            currentWallPath = wp;
            lastWallWrite = ws;
            Bitmap old = Wallpaper;
            Wallpaper = null;
            if (!string.IsNullOrEmpty(wp) && File.Exists(wp))
            {
                try
                {
                    byte[] bytes = File.ReadAllBytes(wp);
                    using (MemoryStream ms = new MemoryStream(bytes))
                    using (Image img = Image.FromStream(ms))
                        Wallpaper = new Bitmap(img);
                }
                catch { Wallpaper = null; }
            }
            if (old != null) { try { old.Dispose(); } catch { } }
            changed = true;
        }
        return changed;
    }

    void RebuildCanvases()
    {
        DestroyCanvases();
        Screen[] screens = Screen.AllScreens;
        for (int i = 0; i < screens.Length; i++)
        {
            DesktopCanvasForm f = new DesktopCanvasForm(this, screens[i]);
            canvases.Add(f);
            f.ShowBottomMost();
        }
    }

    void DestroyCanvases()
    {
        for (int i = 0; i < canvases.Count; i++)
        {
            try { canvases[i].Close(); canvases[i].Dispose(); } catch { }
        }
        canvases.Clear();
    }

    void RedrawCanvases()
    {
        for (int i = 0; i < canvases.Count; i++)
            if (!canvases[i].IsDisposed) canvases[i].Invalidate();
    }

    string GetBarLayout()
    {
        try
        {
            string lf = Path.Combine(StateDir, "bar-layout");
            if (File.Exists(lf))
            {
                string v = File.ReadAllText(lf).Trim().ToLowerInvariant();
                if (v.Length > 0) return v;
            }
        }
        catch { }
        return "native-top";
    }

    static bool IsProcessRunning(string name)
    {
        try
        {
            Process[] ps = Process.GetProcessesByName(name);
            try { return ps.Length > 0; }
            finally { for (int i = 0; i < ps.Length; i++) { try { ps[i].Dispose(); } catch { } } }
        }
        catch { return false; }
    }

    static string FindExe(string primary, string fallbackName)
    {
        if (!string.IsNullOrEmpty(primary) && File.Exists(primary)) return primary;
        string local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        string[] cands = new string[]
        {
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), fallbackName),
            Path.Combine(local, @"Microsoft\WinGet\Links\" + Path.GetFileName(fallbackName)),
            Path.Combine(local, @"Programs\" + fallbackName)
        };
        for (int i = 0; i < cands.Length; i++)
            if (File.Exists(cands[i])) return cands[i];
        return Path.GetFileName(fallbackName);
    }

    bool UseRustWm()
    {
        string wmExe = Path.Combine(ScriptsDir, "Win11 Magic Install WM.exe");
        if (!File.Exists(wmExe)) return false;
        try
        {
            string ef = Path.Combine(StateDir, "wm-engine");
            if (File.Exists(ef))
            {
                string v = File.ReadAllText(ef).Trim().ToLowerInvariant();
                if (v == "komorebi") return false;
            }
        }
        catch { }
        return true;
    }

    void LaunchDesktopStack()
    {
        bool rustWm = UseRustWm();

        // 1. Hotkeys & WM engine (Rust Safe WM has zero global hooks; legacy mode uses DesktopShell + komorebi + whkd)
        if (rustWm)
        {
            if (!IsProcessRunning("Win11 Magic Install WM"))
                RunTool("Win11 Magic Install WM.exe", "");
        }
        else
        {
            RunHidden("schtasks.exe", "/Run /TN \"\\Custom\\DesktopShell\"");
        }

        // 2. Active status bar first so work area is reserved right away
        string layout = GetBarLayout();
        if (!File.Exists(HiddenFlag))
        {
            if (layout.StartsWith("native-"))
            {
                if (!IsProcessRunning("Win11 Magic Install Bar"))
                    RunTool("Win11 Magic Install Bar.exe", "--edge " + layout.Substring(7));
            }
            else if (!IsProcessRunning("yasb"))
            {
                string yasb = FindExe(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), @"YASB\yasb.exe"), @"YASB\yasb.exe");
                if (File.Exists(yasb)) RunNormal(yasb, "");
                else RunTool("Win11 Magic Install Bar.exe", "--edge " + (layout.EndsWith("-bottom") ? "bottom" : "top"));
            }
        }

        RunTool("Win11 Magic Install Dock.exe", "");    // already running: it only reloads

        // 3. Legacy tiling WM (komorebi) + keybinds (whkd) only when not using Rust Safe WM
        if (!rustWm)
        {
            if (!IsProcessRunning("komorebi"))
            {
                string kc = FindExe(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), @"komorebi\bin\komorebic.exe"), @"komorebi\bin\komorebic.exe");
                RunHidden("conhost.exe", "--headless \"" + kc + "\" start");
            }
            if (!IsProcessRunning("whkd"))
            {
                string whkd = FindExe(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), @"whkd\bin\whkd.exe"), @"whkd\bin\whkd.exe");
                RunHidden("conhost.exe", "--headless \"" + whkd + "\"");
            }
        }

        // 4. Bar notifications listener
        RunScript("Notify-Bar.ps1", "");

        // 5. Any user autostart shortcuts (excluding ones already started above)
        try
        {
            if (Directory.Exists(AutostartDir))
            {
                string[] lnks = Directory.GetFiles(AutostartDir, "*.lnk");
                for (int i = 0; i < lnks.Length; i++)
                {
                    string bn = Path.GetFileNameWithoutExtension(lnks[i]).ToLowerInvariant();
                    if (bn == "wm" || bn == "komorebi" || bn == "whkd" || bn == "yasb" || bn == "notify") continue;
                    OpenTarget(lnks[i]);
                }
            }
        }
        catch { }

        // 6. Background finish-later task if still pending
        if (File.Exists(Path.Combine(ScriptsDir, "later.json")))
            RunHidden("schtasks.exe", "/Run /TN \"CustomFinishLater\"");
    }

    void EnsureCoreHelpersRunning()
    {
        try
        {
            string layout = GetBarLayout();
            if (layout.StartsWith("native-") && !File.Exists(HiddenFlag) && !IsProcessRunning("Win11 Magic Install Bar"))
                RunTool("Win11 Magic Install Bar.exe", "--edge " + layout.Substring(7));
            if (UseRustWm())
            {
                if (!IsProcessRunning("Win11 Magic Install WM"))
                    RunTool("Win11 Magic Install WM.exe", "");
            }
            else if (!IsProcessRunning("whkd"))
            {
                string whkd = FindExe(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), @"whkd\bin\whkd.exe"), @"whkd\bin\whkd.exe");
                if (File.Exists(whkd)) RunHidden("conhost.exe", "--headless \"" + whkd + "\"");
            }
        }
        catch { }
    }

    public void RunTool(string exeName, string args)
    {
        string path = Path.Combine(ScriptsDir, exeName);
        if (File.Exists(path) && !Ready.Open(path, args)) RunNormal(path, args);
    }

    public void RunScript(string scriptName, string args)
    {
        string path = Path.Combine(ScriptsDir, scriptName);
        if (!File.Exists(path)) return;
        string psArgs = "--headless powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -File \"" + path + "\""
            + (string.IsNullOrEmpty(args) ? "" : (" " + args));
        RunHidden("conhost.exe", psArgs);
    }

    public void OpenTarget(string target)
    {
        ThreadPool.QueueUserWorkItem(delegate
        {
            try
            {
                ProcessStartInfo psi = new ProcessStartInfo(target);
                psi.UseShellExecute = true;
                Process.Start(psi);
            }
            catch { }
        });
    }

    static void RunNormal(string exe, string args)
    {
        ThreadPool.QueueUserWorkItem(delegate
        {
            try
            {
                ProcessStartInfo psi = new ProcessStartInfo(exe, args ?? "");
                psi.UseShellExecute = true;
                Process.Start(psi);
            }
            catch { }
        });
    }

    static void RunHidden(string exe, string args)
    {
        ThreadPool.QueueUserWorkItem(delegate
        {
            try
            {
                ProcessStartInfo psi = new ProcessStartInfo(exe, args ?? "");
                psi.UseShellExecute = false;
                psi.CreateNoWindow = true;
                psi.WindowStyle = ProcessWindowStyle.Hidden;
                Process.Start(psi);
            }
            catch { }
        });
    }

    public void ShowDesktopMenu(Point screenPt)
    {
        if (contextPopup != null)
        {
            try { if (!contextPopup.IsDisposed) contextPopup.Close(); } catch { }
            contextPopup = null;
        }
        DesktopContextMenu m = new DesktopContextMenu(this, screenPt);
        contextPopup = m;
        m.FormClosed += delegate { if (contextPopup == m) contextPopup = null; };
        m.Show();
        m.Activate();
    }

    public void Shutdown()
    {
        if (exiting) return;
        exiting = true;
        try { SystemEvents.DisplaySettingsChanged -= OnDisplayChanged; } catch { }
        try { SystemEvents.SessionEnding -= OnSessionEnding; } catch { }
        if (tickTimer != null) { tickTimer.Stop(); tickTimer.Dispose(); tickTimer = null; }
        if (contextPopup != null) { try { contextPopup.Close(); } catch { } contextPopup = null; }
        DestroyCanvases();
        if (Wallpaper != null) { try { Wallpaper.Dispose(); } catch { } Wallpaper = null; }
        ExitThread();
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing) Shutdown();
        base.Dispose(disposing);
    }
}

sealed class DesktopCanvasForm : Form
{
    static readonly IntPtr HWND_BOTTOM = new IntPtr(1);
    const uint SWP_NOSIZE = 0x0001;
    const uint SWP_NOMOVE = 0x0002;
    const uint SWP_NOACTIVATE = 0x0010;
    const int WS_EX_TOOLWINDOW = 0x00000080;
    const int WS_EX_NOACTIVATE = 0x08000000;
    const int WM_WINDOWPOSCHANGING = 0x0046;
    const int WM_MOUSEACTIVATE = 0x0021;
    const int WM_SYSCOMMAND = 0x0112;
    const int MA_NOACTIVATE = 3;

    [StructLayout(LayoutKind.Sequential)]
    struct WINDOWPOS
    {
        public IntPtr hwnd;
        public IntPtr hwndInsertAfter;
        public int x, y, cx, cy;
        public uint flags;
    }

    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr hWnd, IntPtr hWndInsertAfter, int x, int y, int cx, int cy, uint uFlags);

    readonly ShellController ctrl;
    readonly Screen scr;

    public DesktopCanvasForm(ShellController controller, Screen screen)
    {
        ctrl = controller;
        scr = screen;
        Text = "Win11MagicShellCanvas";
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        StartPosition = FormStartPosition.Manual;
        Bounds = scr.Bounds;
        DoubleBuffered = true;
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint | ControlStyles.OptimizedDoubleBuffer, true);

        MouseUp += delegate(object s, MouseEventArgs me)
        {
            if (me.Button == MouseButtons.Right)
                ctrl.ShowDesktopMenu(Cursor.Position);
        };
    }

    protected override bool ShowWithoutActivation { get { return true; } }

    protected override CreateParams CreateParams
    {
        get
        {
            CreateParams cp = base.CreateParams;
            cp.ExStyle |= WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE;
            return cp;
        }
    }

    public void ShowBottomMost()
    {
        Bounds = scr.Bounds;
        Show();
        SetWindowPos(Handle, HWND_BOTTOM, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    }

    protected override void WndProc(ref Message m)
    {
        if (m.Msg == WM_SYSCOMMAND) return;
        if (m.Msg == WM_MOUSEACTIVATE)
        {
            m.Result = new IntPtr(MA_NOACTIVATE);
            return;
        }
        if (m.Msg == WM_WINDOWPOSCHANGING)
        {
            WINDOWPOS wp = (WINDOWPOS)Marshal.PtrToStructure(m.LParam, typeof(WINDOWPOS));
            wp.hwndInsertAfter = HWND_BOTTOM;
            Marshal.StructureToPtr(wp, m.LParam, true);
        }
        base.WndProc(ref m);
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        using (SolidBrush bg = new SolidBrush(ctrl.Theme.Bg))
            g.FillRectangle(bg, ClientRectangle);

        Bitmap bmp = ctrl.Wallpaper;
        if (bmp != null)
        {
            try
            {
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                float scale = Math.Max((float)Width / bmp.Width, (float)Height / bmp.Height);
                int dw = (int)Math.Ceiling(bmp.Width * scale);
                int dh = (int)Math.Ceiling(bmp.Height * scale);
                int dx = (Width - dw) / 2;
                int dy = (Height - dh) / 2;
                g.DrawImage(bmp, new Rectangle(dx, dy, dw, dh));
            }
            catch { }
        }
    }
}

sealed class DesktopContextMenu : Form
{
    [DllImport("user32.dll")] static extern uint GetDpiForWindow(IntPtr h);
    Font itemFont;

    public DesktopContextMenu(ShellController ctrl, Point screenPt)
    {
        ShellTheme t = ctrl.Theme;
        string local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        string filesExe = Path.Combine(local, @"Files\Files.App.Launcher.exe");
        string[,] items = new string[,]
        {
            { "App Launcher", "TOOL", "Win11 Magic Install Launcher.exe", "" },
            { "Terminal", "OPEN", "wt.exe", "" },
            { "Files", "OPEN", File.Exists(filesExe) ? filesExe : "wt.exe", "" },
            { "Quick Settings", "TOOL", "Win11 Magic Install QuickSettings.exe", "" },
            { "Next Wallpaper", "PS", "Next-Wallpaper.ps1", "" },
            { "Change Theme", "TOOL", "Win11 Magic Install Themes.exe", "--center" },
            { "Bar Layout & Edge", "TOOL", "Win11 Magic Install Menu.exe", "bar" },
            { "System Menu", "TOOL", "Win11 Magic Install Menu.exe", "" },
            { "Task Manager", "OPEN", "taskmgr.exe", "" },
            { "Switch to Classic Explorer", "PS", "Set-Shell.ps1", "-Mode explorer" }
        };

        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        TopMost = true;
        StartPosition = FormStartPosition.Manual;
        BackColor = t.Bg;
        ForeColor = t.Fg;

        double s = 1.0;
        try { uint dpi = GetDpiForWindow(Handle); if (dpi >= 96) s = dpi / 96.0; } catch { }
        int rowH = (int)(30 * s);
        int pad = (int)(6 * s);
        Size = new Size((int)(224 * s), items.GetLength(0) * rowH + pad * 2);

        Rectangle wa = Screen.FromPoint(screenPt).WorkingArea;
        int x = Math.Min(screenPt.X, wa.Right - Width - 4);
        int y = Math.Min(screenPt.Y, wa.Bottom - Height - 4);
        if (x < wa.Left + 4) x = wa.Left + 4;
        if (y < wa.Top + 4) y = wa.Top + 4;
        Location = new Point(x, y);
        KeyPreview = true;
        itemFont = new Font("Segoe UI", (float)(9.0 * s), FontStyle.Regular, GraphicsUnit.Pixel);

        Paint += delegate(object sender, PaintEventArgs pe)
        {
            using (Pen p = new Pen(t.Border, 1))
                pe.Graphics.DrawRectangle(p, 0, 0, Width - 1, Height - 1);
        };
        KeyDown += delegate(object sender, KeyEventArgs ke) { if (ke.KeyCode == Keys.Escape) Close(); };
        Deactivate += delegate { Close(); };

        for (int i = 0; i < items.GetLength(0); i++)
        {
            string label = items[i, 0];
            string kind = items[i, 1];
            string target = items[i, 2];
            string arg = items[i, 3];
            Button b = new Button();
            b.Text = "  " + label;
            b.TextAlign = ContentAlignment.MiddleLeft;
            b.Font = itemFont;
            b.FlatStyle = FlatStyle.Flat;
            b.FlatAppearance.BorderSize = 0;
            b.FlatAppearance.MouseOverBackColor = t.Hover;
            b.BackColor = t.Bg;
            b.ForeColor = (i == 0 || i == items.GetLength(0) - 1) ? t.Accent : t.Fg;
            b.SetBounds(pad, pad + i * rowH, Width - pad * 2, rowH);
            b.TabStop = false;
            b.Click += delegate
            {
                Close();
                if (kind == "TOOL") ctrl.RunTool(target, arg);
                else if (kind == "PS") ctrl.RunScript(target, arg);
                else ctrl.OpenTarget(target);
            };
            Controls.Add(b);
        }
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing && itemFont != null) { itemFont.Dispose(); itemFont = null; }
        base.Dispose(disposing);
    }
}
