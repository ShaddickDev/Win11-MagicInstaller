// Dock.cs - the floating dock, the Alt+Tab switcher and the desktop widgets.
// The dock shows your pinned and open apps and what is playing. It slides away when a window covers it and comes back
// when the mouse rests on the bottom edge. Explorer stays the real shell underneath: while a game is full screen (or the
// window manager's anti-cheat shield is up) everything here is hidden and Alt+Tab goes back to Windows' own switcher.
// No keyboard or mouse hooks: RegisterHotKey for Alt+Tab, and polling for the rest.
// Built on the PC by Build-Tools.ps1 into "Win11 Magic Install Dock.exe" (strict C# 5).
//   --toggle dock|widgets|switcher|explorer   turn one part on or off
//   --hide smart|always|never        when the dock gets out of the way
//   --explorer-key win+s             the one shortcut that opens Explorer (see ExplorerDoor)
// Settings and pins: ~\.config\desktop-theme\dock.txt and dock-pins.txt. Errors: dock.log beside them.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Drawing.Text;
using System.IO;
using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32;

static class DockApp
{
    public const string ReloadEventName = "Local\\Win11MagicDockReload";
    public const string QuitEventName = "Local\\Win11MagicDockQuit";
    public static readonly string StateDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".config\\desktop-theme");

    [STAThread]
    static void Main(string[] args)
    {
        DockSettings settings = DockSettings.Load();
        for (int i = 0; i + 1 < args.Length; i++)
        {
            string a = args[i].ToLowerInvariant(), v = args[i + 1].ToLowerInvariant();
            if (a == "--toggle") { settings.Toggle(v); settings.Save(); }
            else if (a == "--hide" && (v == "smart" || v == "always" || v == "never")) { settings.Hide = v; settings.Save(); }
            else if (a == "--explorer-key" && HotKey.Parse(v) != null) { settings.ExplorerKey = v; settings.Save(); }
        }

        bool fresh;
        using (Mutex m = new Mutex(true, "Local\\Win11MagicDock", out fresh))
        {
            if (!fresh)
            {
                try { using (EventWaitHandle ev = EventWaitHandle.OpenExisting(ReloadEventName)) ev.Set(); } catch { }
                return;
            }
            if (settings.AllOff) return;
            try { Native.SetProcessDpiAwarenessContext((IntPtr)(-4)); } catch { }
            Application.SetUnhandledExceptionMode(UnhandledExceptionMode.CatchException);
            Application.ThreadException += delegate(object s, ThreadExceptionEventArgs te) { Log(te.Exception); };
            AppDomain.CurrentDomain.UnhandledException += delegate(object s, UnhandledExceptionEventArgs ue) { Log(ue.ExceptionObject); };
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            using (EventWaitHandle reload = new EventWaitHandle(false, EventResetMode.AutoReset, ReloadEventName))
            using (EventWaitHandle quit = new EventWaitHandle(false, EventResetMode.AutoReset, QuitEventName))
            using (DockController c = new DockController(settings, reload, quit))
                Application.Run(c);
        }
    }

    public static void Log(object what)
    {
        try
        {
            Directory.CreateDirectory(StateDir);
            string f = Path.Combine(StateDir, "dock.log");
            if (File.Exists(f) && new FileInfo(f).Length > 200000) File.Delete(f);
            File.AppendAllText(f, DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + "  " + what + Environment.NewLine);
        }
        catch { }
    }
}

static class Native
{
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
    [StructLayout(LayoutKind.Sequential)] public struct POINT { public int X, Y; public POINT(int x, int y) { X = x; Y = y; } }
    [StructLayout(LayoutKind.Sequential)] public struct SIZE { public int W, H; public SIZE(int w, int h) { W = w; H = h; } }
    [StructLayout(LayoutKind.Sequential, Pack = 1)] public struct BLENDFUNCTION { public byte Op, Flags, Alpha, Format; }
    [StructLayout(LayoutKind.Sequential)]
    public struct BITMAPINFO { public int Size, Width, Height; public short Planes, Bits; public int Compression, ImageSize, X, Y, Used, Important, Mask; }
    [StructLayout(LayoutKind.Sequential)] public struct BITMAP { public int Type, Width, Height, Stride; public short Planes, Bits; public IntPtr Data; }
    [StructLayout(LayoutKind.Sequential)]
    public struct THUMB { public int Flags; public RECT Dest, Source; public byte Opacity; public int Visible, ClientOnly; }
    [StructLayout(LayoutKind.Sequential)]
    public struct MEMORYSTATUSEX { public uint Length, Load; public ulong TotalPhys, AvailPhys, TotalPage, AvailPage, TotalVirt, AvailVirt, Ext; }
    public delegate bool EnumProc(IntPtr h, IntPtr l);

    [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr c);
    [DllImport("shcore.dll")] public static extern int GetDpiForMonitor(IntPtr mon, int type, out uint x, out uint y);
    [DllImport("user32.dll")] public static extern IntPtr MonitorFromPoint(POINT p, uint flags);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
    [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr h, EnumProc cb, IntPtr l);
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] public static extern IntPtr GetWindow(IntPtr h, uint cmd);
    [DllImport("user32.dll", EntryPoint = "GetWindowLongW")] public static extern int GetWindowLong(IntPtr h, int i);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindow(string cls, string title);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string cls, string title);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool AllowSetForegroundWindow(int pid);
    [DllImport("user32.dll")] public static extern void SwitchToThisWindow(IntPtr h, bool alt);
    [DllImport("user32.dll")] public static extern bool ShowWindowAsync(IntPtr h, int cmd);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int hh, uint flags);
    [DllImport("user32.dll")] public static extern short GetAsyncKeyState(int vk);
    [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
    [DllImport("user32.dll")] public static extern bool RegisterHotKey(IntPtr h, int id, uint mods, uint vk);
    [DllImport("user32.dll")] public static extern bool UnregisterHotKey(IntPtr h, int id);
    [DllImport("user32.dll")] public static extern IntPtr GetDC(IntPtr h);
    [DllImport("user32.dll")] public static extern int ReleaseDC(IntPtr h, IntPtr dc);
    [DllImport("user32.dll")]
    public static extern bool UpdateLayeredWindow(IntPtr h, IntPtr dst, ref POINT pos, ref SIZE size, IntPtr src, ref POINT srcPos, int key, ref BLENDFUNCTION blend, int flags);
    [DllImport("gdi32.dll")] public static extern IntPtr CreateCompatibleDC(IntPtr dc);
    [DllImport("gdi32.dll")] public static extern bool DeleteDC(IntPtr dc);
    [DllImport("gdi32.dll")] public static extern IntPtr SelectObject(IntPtr dc, IntPtr o);
    [DllImport("gdi32.dll")] public static extern bool DeleteObject(IntPtr o);
    [DllImport("gdi32.dll", EntryPoint = "GetObjectW")] public static extern int GetObject(IntPtr o, int size, out BITMAP b);
    [DllImport("gdi32.dll")] public static extern int GetDIBits(IntPtr dc, IntPtr bmp, uint start, uint lines, IntPtr bits, ref BITMAPINFO bi, uint usage);
    [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr h, int attr, out int v, int size);
    [DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr h, int attr, ref int v, int size);
    [DllImport("dwmapi.dll")] public static extern int DwmRegisterThumbnail(IntPtr dst, IntPtr src, out IntPtr id);
    [DllImport("dwmapi.dll")] public static extern int DwmUnregisterThumbnail(IntPtr id);
    [DllImport("dwmapi.dll")] public static extern int DwmQueryThumbnailSourceSize(IntPtr id, out SIZE s);
    [DllImport("dwmapi.dll")] public static extern int DwmUpdateThumbnailProperties(IntPtr id, ref THUMB p);
    [DllImport("shell32.dll")] public static extern int SHQueryUserNotificationState(out int s);
    [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
    public static extern void SHCreateItemFromParsingName(string path, IntPtr ctx, [In] ref Guid iid, [MarshalAs(UnmanagedType.Interface)] out IShellItemImageFactory item);
    [DllImport("kernel32.dll")] public static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
    [DllImport("kernel32.dll")] public static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] public static extern bool QueryFullProcessImageName(IntPtr h, uint flags, StringBuilder s, ref int n);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] public static extern int GetApplicationUserModelId(IntPtr h, ref int n, StringBuilder s);
    [DllImport("kernel32.dll")] public static extern bool GetSystemTimes(out long idle, out long kernel, out long user);
    [DllImport("kernel32.dll")] public static extern bool GlobalMemoryStatusEx(ref MEMORYSTATUSEX m);

    public static string Text(IntPtr h) { StringBuilder b = new StringBuilder(400); GetWindowText(h, b, 400); return b.ToString(); }
    public static string Class(IntPtr h) { StringBuilder b = new StringBuilder(200); GetClassName(h, b, 200); return b.ToString(); }
    public static bool Down(int vk) { return (GetAsyncKeyState(vk) & 0x8000) != 0; }
}

[ComImport, Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IShellItemImageFactory
{
    [PreserveSig] int GetImage(Native.SIZE size, int flags, out IntPtr bitmap);
}

sealed class DockSettings
{
    public bool Dock = true, Widgets = true, Switcher = true, Explorer = true;    // Explorer: only through its shortcut
    public string Hide = "smart", ExplorerKey = "win+s";
    public bool AllOff { get { return !Dock && !Widgets && !Switcher && !Explorer; } }
    static string FilePath { get { return Path.Combine(DockApp.StateDir, "dock.txt"); } }

    public static DockSettings Load()
    {
        DockSettings s = new DockSettings();
        try
        {
            foreach (string line in File.ReadAllLines(FilePath))
            {
                string[] p = line.Trim().ToLowerInvariant().Split('=');
                if (p.Length != 2) continue;
                bool on = p[1] != "off";
                if (p[0] == "dock") s.Dock = on;
                else if (p[0] == "widgets") s.Widgets = on;
                else if (p[0] == "switcher") s.Switcher = on;
                else if (p[0] == "explorer") s.Explorer = on;
                else if (p[0] == "explorer-key" && HotKey.Parse(p[1]) != null) s.ExplorerKey = p[1];
                else if (p[0] == "hide" && (p[1] == "always" || p[1] == "never")) s.Hide = p[1];
            }
        }
        catch (IOException) { }
        return s;
    }

    public void Toggle(string part)
    {
        if (part == "dock") Dock = !Dock;
        else if (part == "widgets") Widgets = !Widgets;
        else if (part == "switcher") Switcher = !Switcher;
        else if (part == "explorer") Explorer = !Explorer;
    }

    public void Save()
    {
        Directory.CreateDirectory(DockApp.StateDir);
        File.WriteAllLines(FilePath, new string[] { "dock=" + (Dock ? "on" : "off"), "widgets=" + (Widgets ? "on" : "off"), "switcher=" + (Switcher ? "on" : "off"), "hide=" + Hide, "explorer=" + (Explorer ? "on" : "off"), "explorer-key=" + ExplorerKey });
    }
}

// The bar's colours (BarTheme in Bar.cs), so everything matches
sealed class DockTheme
{
    public Color Bg = Color.FromArgb(46, 52, 64), Fg = Color.FromArgb(216, 222, 233), Accent = Color.FromArgb(136, 192, 208);
    public Color Bg2, Border, Hover, Sub;

    static Color Mix(Color a, Color b, double f) { return Color.FromArgb((int)(a.R + (b.R - a.R) * f), (int)(a.G + (b.G - a.G) * f), (int)(a.B + (b.B - a.B) * f)); }
    void Pick(string json)
    {
        Bg = Hex(json, "background", Bg); Fg = Hex(json, "foreground", Fg); Accent = Hex(json, "accent", Accent);
    }
    static Color Hex(string text, string key, Color or)
    {
        Match m = Regex.Match(text, "\"" + key + "\"\\s*:\\s*\"#([0-9a-fA-F]{6})\"");
        return m.Success ? Color.FromArgb(Convert.ToInt32(m.Groups[1].Value, 16) | unchecked((int)0xFF000000)) : or;
    }

    public static DockTheme Load(string scriptsDir)
    {
        DockTheme t = new DockTheme();
        string cur = "nord";
        try { cur = File.ReadAllText(Path.Combine(DockApp.StateDir, "current-theme")).Trim(); } catch { }
        try
        {
            string all = Path.Combine(scriptsDir, "themes.json");
            if (!File.Exists(all)) all = @"C:\Windows\Setup\Scripts\themes.json";
            Match b = Regex.Match(File.ReadAllText(all), "\"" + Regex.Escape(cur) + "\"\\s*:\\s*\\{([^}]*)\\}");
            if (b.Success) t.Pick(b.Groups[1].Value);
        }
        catch { }
        try
        {
            string p = File.ReadAllText(Path.Combine(DockApp.StateDir, "palette.json"));
            Match m = Regex.Match(p, "\"theme\"\\s*:\\s*\"([^\"]*)\"");
            if (m.Success && m.Groups[1].Value == cur) t.Pick(p);
        }
        catch { }
        t.Bg2 = Mix(t.Bg, t.Fg, 0.08); t.Border = Mix(t.Bg, t.Fg, 0.16); t.Hover = Mix(t.Bg, t.Fg, 0.22); t.Sub = Mix(t.Bg, t.Fg, 0.58);
        return t;
    }
}

static class Draw
{
    static string ui, icons;
    static string FontOr(params string[] names)
    {
        foreach (string n in names)
            foreach (FontFamily f in FontFamily.Families)
                if (string.Equals(f.Name, n, StringComparison.OrdinalIgnoreCase)) return f.Name;
        return "Arial";
    }
    public static Font Ui(float px, bool bold) { if (ui == null) ui = FontOr("Segoe UI Variable Text", "Segoe UI"); return new Font(ui, px, bold ? FontStyle.Bold : FontStyle.Regular, GraphicsUnit.Pixel); }
    public static Font Icon(float px) { if (icons == null) icons = FontOr("JetBrainsMono Nerd Font", "JetBrainsMono NF", "JetBrainsMono NFP", "Segoe UI Symbol"); return new Font(icons, px, FontStyle.Regular, GraphicsUnit.Pixel); }

    public static GraphicsPath Round(RectangleF r, float rad)
    {
        GraphicsPath p = new GraphicsPath();
        float d = Math.Min(rad * 2, Math.Min(r.Width, r.Height));
        p.AddArc(r.X, r.Y, d, d, 180, 90); p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90); p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
        p.CloseFigure();
        return p;
    }
    public static void Fill(Graphics g, RectangleF r, float rad, Color c) { using (GraphicsPath p = Round(r, rad)) using (SolidBrush b = new SolidBrush(c)) g.FillPath(b, p); }
    public static void Line(Graphics g, RectangleF r, float rad, Color c, float w) { using (GraphicsPath p = Round(r, rad)) using (Pen b = new Pen(c, w)) g.DrawPath(b, p); }
    public static void Text(Graphics g, string s, Font f, Color c, RectangleF r, StringAlignment align)
    {
        using (StringFormat sf = new StringFormat(StringFormatFlags.NoWrap))
        using (SolidBrush b = new SolidBrush(c))
        {
            sf.Alignment = align; sf.LineAlignment = StringAlignment.Center; sf.Trimming = StringTrimming.EllipsisCharacter;
            g.DrawString(s, f, b, r, sf);
        }
    }
    public static void Prepare(Graphics g)
    {
        g.SmoothingMode = SmoothingMode.AntiAlias; g.InterpolationMode = InterpolationMode.HighQualityBicubic;
        g.PixelOffsetMode = PixelOffsetMode.HighQuality; g.TextRenderingHint = TextRenderingHint.AntiAliasGridFit;
    }
    public static float Scale(Screen s)
    {
        try
        {
            uint x, y;
            Point c = new Point(s.Bounds.X + s.Bounds.Width / 2, s.Bounds.Y + s.Bounds.Height / 2);
            if (Native.GetDpiForMonitor(Native.MonitorFromPoint(new Native.POINT(c.X, c.Y), 2), 0, out x, out y) == 0) return Math.Max(1f, x / 96f);
        }
        catch { }
        return 1f;
    }
}

// The icon of a program or Store app, at any size, as Explorer would show it
static class AppIcons
{
    static readonly Dictionary<string, Bitmap> cache = new Dictionary<string, Bitmap>();

    public static Bitmap Get(string path)
    {
        Bitmap b;
        if (cache.TryGetValue(path, out b)) return b;
        try { b = Load(path); } catch { b = null; }
        cache[path] = b;
        return b;
    }

    static Bitmap Load(string path)
    {
        Guid iid = new Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b");
        IShellItemImageFactory f;
        Native.SHCreateItemFromParsingName(path, IntPtr.Zero, ref iid, out f);
        IntPtr h = IntPtr.Zero;
        try
        {
            if (f.GetImage(new Native.SIZE(96, 96), 4 /* icon only */, out h) != 0) return null;
            Native.BITMAP info;
            Native.GetObject(h, Marshal.SizeOf(typeof(Native.BITMAP)), out info);
            Native.BITMAPINFO bi = new Native.BITMAPINFO();
            bi.Size = 40; bi.Width = info.Width; bi.Height = -info.Height; bi.Planes = 1; bi.Bits = 32;
            Bitmap b = new Bitmap(info.Width, info.Height, PixelFormat.Format32bppPArgb);
            BitmapData d = b.LockBits(new Rectangle(0, 0, b.Width, b.Height), ImageLockMode.WriteOnly, PixelFormat.Format32bppPArgb);
            IntPtr dc = Native.GetDC(IntPtr.Zero);
            Native.GetDIBits(dc, h, 0, (uint)info.Height, d.Scan0, ref bi, 0);
            Native.ReleaseDC(IntPtr.Zero, dc);
            b.UnlockBits(d);
            return b;
        }
        finally { if (h != IntPtr.Zero) Native.DeleteObject(h); Marshal.ReleaseComObject(f); }
    }

    public static void Paint(Graphics g, AppRef app, RectangleF r, DockTheme t)
    {
        Bitmap b = Get(app.IconPath);
        if (b != null) { g.DrawImage(b, r); return; }
        Draw.Fill(g, r, r.Width * .27f, t.Hover);
        using (Font f = Draw.Ui(r.Width * .5f, true)) Draw.Text(g, app.Name.Length > 0 ? app.Name.Substring(0, 1).ToUpperInvariant() : "?", f, t.Fg, r, StringAlignment.Center);
    }
}

// A program: what it is recognised by, and how to start it
sealed class AppRef
{
    public string Key, Name, Target, Args = "";
    public string IconPath;
    public static readonly string FilesExe = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Files\\Files.App.Launcher.exe");

    // The Files app, whichever edition is installed
    public static AppRef Files()
    {
        AppRef a = new AppRef();
        a.Key = "files-app"; a.Name = "Files"; a.Target = a.IconPath = FilesExe;
        return a;
    }

    public static AppRef FromExe(string path)
    {
        AppRef a = new AppRef();
        a.Target = a.IconPath = path;
        // Discord and similar live in app-1.2.3 folders that change with every update, and are started by Update.exe
        a.Key = Regex.Replace(path.ToLowerInvariant(), @"\\app-[\d.]+\\", @"\app-*\");
        a.Name = Path.GetFileNameWithoutExtension(path);
        try
        {
            string d = FileVersionInfo.GetVersionInfo(path).FileDescription;
            if (!string.IsNullOrEmpty(d) && d.Trim().Length > 0 && d.Length < 40) a.Name = d.Trim();
        }
        catch { }
        if (a.Key.EndsWith("\\windows\\explorer.exe")) a.Name = "Files";
        Match m = Regex.Match(path, @"^(.*)\\app-[\d.]+\\([^\\]+)$");
        if (m.Success && File.Exists(m.Groups[1].Value + "\\Update.exe")) { a.Target = m.Groups[1].Value + "\\Update.exe"; a.Args = "--processStart " + m.Groups[2].Value; }
        return a;
    }

    public static AppRef FromStore(string id, string name)
    {
        if (Regex.IsMatch(id, "^Files[A-Za-z]*_[a-z0-9]+!", RegexOptions.IgnoreCase) && File.Exists(FilesExe)) return Files();
        AppRef a = new AppRef();
        a.Key = id.ToLowerInvariant(); a.Name = name; a.IconPath = "shell:AppsFolder\\" + id;
        a.Target = "explorer.exe"; a.Args = a.IconPath;
        return a;
    }

    public string ToLine() { return string.Join("\t", new string[] { Key, Name, Target, Args, IconPath }); }
    public static AppRef FromLine(string line)
    {
        string[] p = line.Split('\t');
        if (p.Length < 5) return null;
        AppRef a = new AppRef();
        a.Key = p[0]; a.Name = p[1]; a.Target = p[2]; a.Args = p[3]; a.IconPath = p[4];
        // The versioned folder of the icon may be gone after an update: take the newest
        if (!a.IconPath.StartsWith("shell:") && !File.Exists(a.IconPath))
        {
            Match m = Regex.Match(a.IconPath, @"^(.*)\\app-[\d.]+\\([^\\]+)$");
            if (m.Success && Directory.Exists(m.Groups[1].Value))
                foreach (string d in Directory.GetDirectories(m.Groups[1].Value, "app-*"))
                    if (File.Exists(Path.Combine(d, m.Groups[2].Value))) a.IconPath = Path.Combine(d, m.Groups[2].Value);
        }
        return a;
    }

    public void Start()
    {
        try
        {
            ProcessStartInfo i = new ProcessStartInfo(Target, Args);
            i.UseShellExecute = true;
            i.WorkingDirectory = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            using (Process p = Process.Start(i)) { }
        }
        catch (Exception e) { DockApp.Log("Could not start " + Target + ": " + e.Message); }
    }
}

sealed class AppWindow
{
    public IntPtr Handle;
    public string Title;
    public AppRef App;
    public Rectangle Rect;
    public bool Minimised, OtherWorkspace;
    public int Workspace = -1;
    // Full screen has no title bar; a maximised window can be just as big when nothing reserves space
    public bool FullScreen { get { return !Minimised && !OtherWorkspace && Rect.Contains(Screen.FromRectangle(Rect).Bounds) && (Native.GetWindowLong(Handle, -16) & 0xC00000) != 0xC00000; } }
}

sealed class DockItem
{
    public AppRef App;
    public bool Pinned;
    public List<AppWindow> Windows = new List<AppWindow>();
}

// Finds the app windows, with the ones the window manager has hidden on other workspaces (listed in its state.json)
sealed class WindowList
{
    static readonly string[] OwnTools = { "bar", "dock", "shell", "setup", "launcher", "menu", "themes", "keybinds", "quicksettings", "wm", "capture", "f11" };
    static readonly string WmState = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Win11MagicWM\\state.json");
    readonly Dictionary<uint, AppRef> byPid = new Dictionary<uint, AppRef>();
    readonly Dictionary<long, int> managed = new Dictionary<long, int>();
    readonly List<IntPtr> recent = new List<IntPtr>();
    readonly uint ownPid = (uint)Process.GetCurrentProcess().Id;
    DateTime wmStamp;

    public List<AppWindow> Windows = new List<AppWindow>();
    public bool Shield, SetupRunning;
    public IntPtr LastForeground;

    public void Refresh()
    {
        ReadWindowManager();
        List<AppWindow> found = new List<AppWindow>();
        HashSet<uint> pids = new HashSet<uint>();
        SetupRunning = false;
        Native.EnumWindows(delegate(IntPtr h, IntPtr l)
        {
            AppWindow w = Look(h, pids);
            if (w != null) found.Add(w);
            return true;
        }, IntPtr.Zero);
        foreach (uint gone in new List<uint>(byPid.Keys)) if (!pids.Contains(gone)) byPid.Remove(gone);

        IntPtr fg = Native.GetForegroundWindow();
        if (found.Exists(delegate(AppWindow w) { return w.Handle == fg; }))
        {
            LastForeground = fg;
            if (recent.Count == 0 || recent[0] != fg) { recent.Remove(fg); recent.Insert(0, fg); }
        }
        recent.RemoveAll(delegate(IntPtr h) { return !Native.IsWindow(h); });
        Windows = found;
    }

    // Most recently used first; windows never focused since the dock started keep their stacking order
    public List<AppWindow> ByRecent()
    {
        List<AppWindow> r = new List<AppWindow>();
        foreach (IntPtr h in recent) { AppWindow w = Windows.Find(delegate(AppWindow x) { return x.Handle == h; }); if (w != null) r.Add(w); }
        foreach (AppWindow w in Windows) if (!r.Contains(w)) r.Add(w);
        return r;
    }

    void ReadWindowManager()
    {
        try
        {
            DateTime st = File.Exists(WmState) ? File.GetLastWriteTimeUtc(WmState) : DateTime.MinValue;
            if (st == wmStamp) return;
            string json = "";
            if (st != DateTime.MinValue)
                using (FileStream f = new FileStream(WmState, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                using (StreamReader r = new StreamReader(f)) json = r.ReadToEnd();
            wmStamp = st;
            Shield = Regex.IsMatch(json, "\"shield\"\\s*:\\s*true");
            managed.Clear();
            Match list = Regex.Match(json, "\"windows\"\\s*:\\s*\\[([^\\]]*)\\]");
            if (!list.Success) return;
            foreach (Match o in Regex.Matches(list.Groups[1].Value, "\\{[^}]*\\}"))
            {
                Match id = Regex.Match(o.Value, "\"id\"\\s*:\\s*(\\d+)"), ws = Regex.Match(o.Value, "\"workspace\"\\s*:\\s*(\\d+)");
                if (id.Success && ws.Success) managed[long.Parse(id.Groups[1].Value)] = int.Parse(ws.Groups[1].Value);
            }
        }
        catch (IOException) { }    // being written right now: next time
    }

    AppWindow Look(IntPtr h, HashSet<uint> pids)
    {
        int ws;
        bool known = managed.TryGetValue(h.ToInt64(), out ws);
        bool visible = Native.IsWindowVisible(h);
        if (!visible && !known) return null;
        int ex = Native.GetWindowLong(h, -20);
        bool appWindow = (ex & 0x40000) != 0;
        if (!appWindow && ((ex & 0x80) != 0 || (ex & 0x08000000) != 0 || Native.GetWindow(h, 4) != IntPtr.Zero)) return null;
        uint pid;
        Native.GetWindowThreadProcessId(h, out pid);
        if (pid == ownPid) return null;
        int cloaked;
        if (Native.DwmGetWindowAttribute(h, 14, out cloaked, 4) == 0 && cloaked != 0) return null;
        string title = Native.Text(h);
        if (title.Length == 0) return null;
        string cls = Native.Class(h);
        if (cls == "Progman" || cls == "WorkerW" || cls == "Shell_TrayWnd" || cls == "Shell_SecondaryTrayWnd" || cls == "Windows.UI.Core.CoreWindow") return null;
        if (cls == "ApplicationFrameWindow")    // a Store app: the frame belongs to Windows, the app is inside
        {
            uint frame = pid, inner = 0;
            Native.EnumChildWindows(h, delegate(IntPtr c, IntPtr l) { uint p; Native.GetWindowThreadProcessId(c, out p); if (p != frame) { inner = p; return false; } return true; }, IntPtr.Zero);
            if (inner == 0) return null;
            pid = inner;
        }
        pids.Add(pid);
        AppRef app;
        if (!byPid.TryGetValue(pid, out app)) { app = Identify(pid, title); byPid[pid] = app; }
        if (app == null) return null;
        string exe = Path.GetFileNameWithoutExtension(app.Key);
        if (exe == "yasb") return null;
        if (exe.StartsWith("win11 magic install "))
        {
            string tool = exe.Substring(20);
            if (tool == "setup" && visible) SetupRunning = true;
            if (Array.IndexOf(OwnTools, tool) >= 0) return null;
        }
        AppWindow w = new AppWindow();
        Native.RECT r;
        Native.GetWindowRect(h, out r);
        w.Handle = h; w.Title = title; w.App = app; w.Rect = Rectangle.FromLTRB(r.L, r.T, r.R, r.B);
        w.Minimised = Native.IsIconic(h); w.OtherWorkspace = !visible; w.Workspace = known ? ws : -1;
        return w;
    }

    static AppRef Identify(uint pid, string title)
    {
        IntPtr p = Native.OpenProcess(0x1000, false, pid);
        if (p == IntPtr.Zero) return null;
        try
        {
            int n = 1024;
            StringBuilder path = new StringBuilder(n);
            if (!Native.QueryFullProcessImageName(p, 0, path, ref n)) return null;
            int idLen = 300;
            StringBuilder id = new StringBuilder(idLen);
            AppRef a = AppRef.FromExe(path.ToString());
            if (path.ToString().IndexOf("\\WindowsApps\\", StringComparison.OrdinalIgnoreCase) >= 0 || path.ToString().IndexOf("\\SystemApps\\", StringComparison.OrdinalIgnoreCase) >= 0)
                if (Native.GetApplicationUserModelId(p, ref idLen, id) == 0)
                    return AppRef.FromStore(id.ToString(), a.Name.IndexOf(".exe", StringComparison.OrdinalIgnoreCase) >= 0 ? title : a.Name);
            return a;
        }
        finally { Native.CloseHandle(p); }
    }
}

static class Pins
{
    static string FilePath { get { return Path.Combine(DockApp.StateDir, "dock-pins.txt"); } }

    public static List<AppRef> Load()
    {
        List<AppRef> pins = new List<AppRef>();
        if (File.Exists(FilePath))
        {
            foreach (string line in File.ReadAllLines(FilePath)) { AppRef a = AppRef.FromLine(line); if (a != null) pins.Add(a); }
            return pins;
        }
        string pf = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), pf86 = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86);
        string local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), roaming = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
        if (File.Exists(AppRef.FilesExe)) pins.Add(AppRef.Files());
        else AddExe(pins, Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "explorer.exe"));
        AddExe(pins, DefaultBrowser());
        if (File.Exists(local + @"\Microsoft\WindowsApps\wt.exe")) pins.Add(AppRef.FromStore("Microsoft.WindowsTerminal_8wekyb3d8bbwe!App", "Terminal"));
        AddExe(pins, Newest(local + @"\Discord", "Discord.exe"));
        AddExe(pins, roaming + @"\Spotify\Spotify.exe");
        AddExe(pins, pf86 + @"\Steam\steam.exe");
        AddExe(pins, pf + @"\obs-studio\bin\64bit\obs64.exe");
        return pins;    // saved once you change something, so apps installed later in setup still turn up by themselves
    }

    static void AddExe(List<AppRef> pins, string path)
    {
        if (string.IsNullOrEmpty(path) || !File.Exists(path)) return;
        AppRef a = AppRef.FromExe(path);
        if (!pins.Exists(delegate(AppRef x) { return x.Key == a.Key; })) pins.Add(a);
    }

    static string Newest(string dir, string exe)
    {
        string best = null;
        DateTime when = DateTime.MinValue;
        if (Directory.Exists(dir))
            foreach (string d in Directory.GetDirectories(dir, "app-*"))
            {
                string f = Path.Combine(d, exe);
                if (File.Exists(f) && Directory.GetLastWriteTimeUtc(d) > when) { best = f; when = Directory.GetLastWriteTimeUtc(d); }
            }
        return best;
    }

    static string DefaultBrowser()
    {
        try
        {
            string id;
            using (RegistryKey k = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\Shell\Associations\UrlAssociations\https\UserChoice")) id = k == null ? null : k.GetValue("ProgId") as string;
            if (id == null) return null;
            using (RegistryKey k = Registry.ClassesRoot.OpenSubKey(id + @"\shell\open\command"))
            {
                Match m = Regex.Match((k == null ? null : k.GetValue(null) as string) ?? "", "^\"([^\"]+)\"|^(\\S+)");
                return m.Groups[1].Success ? m.Groups[1].Value : m.Groups[2].Value;
            }
        }
        catch { return null; }
    }

    public static void Save(List<AppRef> pins)
    {
        Directory.CreateDirectory(DockApp.StateDir);
        File.WriteAllLines(FilePath, pins.ConvertAll<string>(delegate(AppRef a) { return a.ToLine(); }).ToArray());
    }
}

// What is playing, read from window titles like the bar does. Kept while paused, when the player's title loses the song.
sealed class NowPlaying
{
    static readonly string[] Players = { "spotify", "tidal", "applemusic", "musicbee", "foobar2000", "vlc" };
    public string Title = "", Artist = "";
    public AppRef App;
    public bool Playing;

    public void Update(List<AppWindow> windows)
    {
        bool alive = false;
        Playing = false;
        foreach (AppWindow w in windows)
        {
            if (App != null && w.App.Key == App.Key) alive = true;
            string exe = Path.GetFileNameWithoutExtension(w.App.Key), t = w.Title;
            if (exe.Contains("!")) exe = exe.Substring(0, exe.IndexOf('!'));
            bool player = Array.Exists(Players, delegate(string p) { return exe.Contains(p); });
            Match yt = Regex.Match(t, @"^(?:\(\d+\) )?(.+) - YouTube(?: Music)?\b");
            if (Playing || (!player && !yt.Success)) continue;
            if (!player) t = yt.Groups[1].Value;
            t = t.Replace(" - VLC media player", "").Replace(" [foobar2000]", "");
            int dash = t.IndexOf(" - ");
            if (player && dash < 0 && exe != "vlc") continue;    // "Spotify Premium": nothing playing
            if (player && t == "VLC media player") continue;
            Artist = dash > 0 ? t.Substring(0, dash).Trim() : (player ? "" : "YouTube");
            Title = dash > 0 ? t.Substring(dash + 3).Trim() : t;
            App = w.App; Playing = alive = true;
        }
        if (!alive) { App = null; Title = Artist = ""; }
    }
}

// A window drawn from a bitmap with real transparency
class LayeredForm : Form
{
    protected Bitmap picture;
    byte shownAlpha;
    readonly bool clickThrough;

    public LayeredForm(string title, bool throughClicks)
    {
        clickThrough = throughClicks;
        Text = title; FormBorderStyle = FormBorderStyle.None; ShowInTaskbar = false; StartPosition = FormStartPosition.Manual;
    }
    protected override bool ShowWithoutActivation { get { return true; } }
    protected override CreateParams CreateParams
    {
        get
        {
            CreateParams cp = base.CreateParams;
            cp.ExStyle |= 0x80000 | 0x80 | 0x08000000 | (clickThrough ? 0x20 : 0);    // layered, tool window, never takes focus
            return cp;
        }
    }
    protected override void WndProc(ref Message m)
    {
        if (m.Msg == 0x21) { m.Result = (IntPtr)3; return; }    // a click must not take the focus
        base.WndProc(ref m);
    }

    public void Present(Point at, byte alpha)
    {
        if (picture == null || IsDisposed) return;
        IntPtr screen = Native.GetDC(IntPtr.Zero), mem = Native.CreateCompatibleDC(screen);
        IntPtr bmp = picture.GetHbitmap(Color.FromArgb(0)), old = Native.SelectObject(mem, bmp);
        try
        {
            Native.POINT p = new Native.POINT(at.X, at.Y), src = new Native.POINT(0, 0);
            Native.SIZE s = new Native.SIZE(picture.Width, picture.Height);
            Native.BLENDFUNCTION b = new Native.BLENDFUNCTION();
            b.Alpha = shownAlpha = alpha; b.Format = 1;
            Native.UpdateLayeredWindow(Handle, screen, ref p, ref s, mem, ref src, 0, ref b, 2);
        }
        finally { Native.SelectObject(mem, old); Native.DeleteObject(bmp); Native.DeleteDC(mem); Native.ReleaseDC(IntPtr.Zero, screen); }
    }
    public byte ShownAlpha { get { return shownAlpha; } }
    protected override void Dispose(bool disposing) { if (disposing && picture != null) { picture.Dispose(); picture = null; } base.Dispose(disposing); }
}

sealed class DockForm : LayeredForm
{
    readonly DockController c;
    public readonly Screen Screen;
    readonly float k;
    readonly List<KeyValuePair<Rectangle, object>> zones = new List<KeyValuePair<Rectangle, object>>();
    readonly System.Windows.Forms.Timer slide = new System.Windows.Forms.Timer();
    object hover;
    string drawn = "";
    Rectangle body;      // the visible dock, on the screen
    Point home;          // where the window sits when the dock is out
    float shown;         // 0 = away, 1 = out
    bool wanted;
    int edgeTicks, awayTicks;
    public bool MenuOpen;

    public DockForm(DockController controller, Screen screen) : base("Win11MagicDock", false)
    {
        c = controller; Screen = screen; k = Draw.Scale(screen); TopMost = true;
        slide.Interval = 10;
        slide.Tick += delegate { Step(); };
        MouseMove += delegate(object s, MouseEventArgs e) { SetHover(At(e.Location)); };
        MouseLeave += delegate { SetHover(null); };
        MouseUp += OnClick;
        MouseWheel += delegate(object s, MouseEventArgs e) { if (At(e.Location) is NowPlaying || (At(e.Location) as string ?? "").StartsWith("media")) c.Key(e.Delta > 0 ? (byte)0xAF : (byte)0xAE); };
    }

    int S(float v) { return (int)Math.Round(v * k); }
    object At(Point p) { foreach (KeyValuePair<Rectangle, object> z in zones) if (z.Key.Contains(p)) return z.Value; return null; }
    static string Id(object o) { DockItem i = o as DockItem; return i != null ? i.App.Key : o == null ? "" : o.ToString(); }
    void SetHover(object o) { if (Id(o) != Id(hover)) { hover = o; Redraw(); } }

    public void Redraw()
    {
        StringBuilder sig = new StringBuilder(Id(hover)).Append('|').Append(c.ThemeVersion).Append('|').Append(Screen.WorkingArea);
        foreach (DockItem i in c.Items) sig.Append('|').Append(i.App.Key).Append(i.Pinned).Append(i.Windows.Count).Append(i.Windows.Exists(c.IsFocused));
        sig.Append('|').Append(c.Media.Title).Append(c.Media.Artist).Append(c.Media.Playing);
        if (sig.ToString() == drawn) return;
        drawn = sig.ToString();
        Paint();
        if (shown > 0) Place();
    }

    new void Paint()
    {
        DockTheme t = c.Theme;
        bool media = c.Media.App != null;
        int pinned = c.Items.FindAll(delegate(DockItem i) { return i.Pinned; }).Count, n = c.Items.Count;
        bool split = pinned > 0 && pinned < n;
        int gap = S(8), pad = S(12), sep = S(17), mediaW = media ? S(236) : 0;
        int icon = S(44);
        int around = pad * 2 + sep * ((split ? 1 : 0) + (n > 0 ? 1 : 0) + (media ? 1 : 0)) + mediaW;
        int room = (int)(Screen.WorkingArea.Width * .94) - around;
        if ((icon + gap) * (n + 1) > room) icon = Math.Max(S(20), room / (n + 1) - gap);    // many apps: smaller icons
        int bodyH = icon + S(24), label = S(38), side = S(90);
        int bodyW = around + (icon + gap) * (n + 1) - gap;

        Bitmap b = new Bitmap(bodyW + side * 2, bodyH + label, PixelFormat.Format32bppPArgb);
        zones.Clear();
        using (Graphics g = Graphics.FromImage(b))
        using (Font glyph = Draw.Icon(icon * .5f)) using (Font small = Draw.Ui(S(11.5f), false)) using (Font bold = Draw.Ui(S(13), true)) using (Font ctl = Draw.Icon(S(16)))
        {
            Draw.Prepare(g);
            Rectangle bd = new Rectangle(side, label, bodyW, bodyH);
            RectangleF edge = new RectangleF(bd.X + .5f, bd.Y + .5f, bd.Width - 1, bd.Height - 1);
            Draw.Fill(g, edge, S(18), Color.FromArgb(232, t.Bg));
            Draw.Line(g, edge, S(18), t.Border, 1);
            int x = bd.X + pad, y = bd.Y + (bodyH - icon) / 2;

            Rectangle start = new Rectangle(x, y, icon, icon);
            Draw.Fill(g, start, S(12), Id(hover) == "start" ? t.Hover : t.Bg2);
            Draw.Text(g, "\U000F003B", glyph, t.Accent, start, StringAlignment.Center);
            Zone(start, bd, gap, "start");
            x += icon + gap;
            if (n > 0) x = Separator(g, t, x, bd, sep, gap);
            for (int i = 0; i < n; i++)
            {
                DockItem it = c.Items[i];
                if (split && i == pinned) x = Separator(g, t, x, bd, sep, gap);
                bool hot = Id(hover) == it.App.Key, focus = it.Windows.Exists(c.IsFocused);
                Rectangle r = new Rectangle(x, y - (hot ? S(3) : 0), icon, icon);
                if (hot || focus) Draw.Fill(g, new RectangleF(r.X - S(3), r.Y - S(3), icon + S(6), icon + S(6)), S(12), Color.FromArgb(hot ? 150 : 90, t.Hover));
                AppIcons.Paint(g, it.App, r, t);
                int dots = Math.Min(3, it.Windows.Count);
                if (focus) Draw.Fill(g, new RectangleF(x + icon / 2f - S(9), bd.Bottom - S(8), S(18), S(4)), S(2), t.Accent);
                else for (int d = 0; d < dots; d++) Draw.Fill(g, new RectangleF(x + icon / 2f - S(2) - (dots - 1) * S(3.5f) + d * S(7), bd.Bottom - S(8), S(4), S(4)), S(2), t.Sub);
                Zone(new Rectangle(x, y, icon, icon), bd, gap, it);
                if (hot) Label(g, t, small, it.App.Name, x + icon / 2, b.Width);
                x += icon + gap;
            }
            if (media)
            {
                x = Separator(g, t, x, bd, sep, gap);
                Rectangle box = new Rectangle(x, bd.Y + (bodyH - S(48)) / 2, mediaW, S(48));
                Draw.Fill(g, box, S(12), t.Bg2);
                AppIcons.Paint(g, c.Media.App, new RectangleF(box.X + S(7), box.Y + S(8), S(32), S(32)), t);
                RectangleF words = new RectangleF(box.X + S(46), box.Y + S(6), mediaW - S(46) - S(84), S(19));
                bool artist = c.Media.Artist.Length > 0;
                if (!artist) words.Y = box.Y + S(14);
                Draw.Text(g, c.Media.Title, bold, t.Fg, words, StringAlignment.Near);
                if (artist) Draw.Text(g, c.Media.Artist, small, t.Sub, new RectangleF(words.X, words.Bottom, words.Width, S(17)), StringAlignment.Near);
                string[] ids = { "media-prev", "media-play", "media-next" }, glyphs = { "\U000F04AE", c.Media.Playing ? "\U000F03E4" : "\U000F040A", "\U000F04AD" };
                for (int i = 0; i < 3; i++)
                {
                    Rectangle r = new Rectangle(box.Right - S(82) + i * S(26), box.Y + S(11), S(26), S(26));
                    if (Id(hover) == ids[i]) Draw.Fill(g, r, S(7), t.Hover);
                    Draw.Text(g, glyphs[i], ctl, t.Fg, r, StringAlignment.Center);
                    zones.Add(new KeyValuePair<Rectangle, object>(r, ids[i]));
                }
                zones.Add(new KeyValuePair<Rectangle, object>(box, "media"));
            }
            zones.Add(new KeyValuePair<Rectangle, object>(bd, "body"));
            Rectangle wa = Screen.WorkingArea;
            home = new Point(wa.X + (wa.Width - bodyW) / 2 - side, wa.Bottom - S(12) - b.Height);
            body = new Rectangle(home.X + bd.X, home.Y + bd.Y, bodyW, bodyH);
        }
        Bitmap before = picture;
        picture = b;
        if (before != null) before.Dispose();
    }

    void Zone(Rectangle r, Rectangle bd, int gap, object what) { zones.Add(new KeyValuePair<Rectangle, object>(new Rectangle(r.X - gap / 2, bd.Y, r.Width + gap, bd.Height), what)); }
    int Separator(Graphics g, DockTheme t, int x, Rectangle bd, int sep, int gap)
    {
        using (SolidBrush b = new SolidBrush(t.Hover)) g.FillRectangle(b, x + (sep - gap) / 2, bd.Y + bd.Height / 4, Math.Max(1, S(1)), bd.Height / 2);
        return x + sep;
    }
    void Label(Graphics g, DockTheme t, Font f, string text, int cx, int max)
    {
        float w = Math.Min(S(240), g.MeasureString(text, f).Width + S(18));
        RectangleF r = new RectangleF(Math.Max(0, Math.Min(max - w, cx - w / 2)), S(3), w, S(26));
        Draw.Fill(g, r, S(8), t.Bg); Draw.Line(g, r, S(8), t.Border, 1);
        Draw.Text(g, text, f, t.Fg, r, StringAlignment.Center);
    }

    // Called about 12 times a second: should the dock be out?
    public void Check(Point mouse, bool button)
    {
        if (picture == null) return;
        Rectangle b = Screen.Bounds, reach = Rectangle.Inflate(body, S(10), S(12));
        reach.Height = b.Bottom - reach.Y;
        bool covered = false, full = false;
        foreach (AppWindow w in c.List.Windows)
        {
            if (w.Minimised || w.OtherWorkspace) continue;
            if (w.Rect.IntersectsWith(body)) covered = true;
            if (w.FullScreen && w.Rect.Contains(b)) full = true;
        }
        bool over = shown > 0 && reach.Contains(mouse);
        bool edge = !button && !full && b.Contains(mouse) && mouse.Y >= Screen.WorkingArea.Bottom - 2 && mouse.X >= body.X && mouse.X <= body.Right;
        edgeTicks = edge ? edgeTicks + 1 : 0;
        bool free = c.Settings.Hide == "never" ? !full : c.Settings.Hide == "smart" && !covered;
        bool want = free || MenuOpen || (over && !full) || edgeTicks >= 2;
        awayTicks = want ? 0 : awayTicks + 1;
        if (want && !wanted) { wanted = true; slide.Start(); }
        else if (!want && wanted && awayTicks >= 4) { wanted = false; slide.Start(); }
    }

    public void HideNow() { slide.Stop(); wanted = false; shown = 0; hover = null; if (Visible) Hide(); }

    void Step()
    {
        shown = Math.Max(0, Math.Min(1, shown + (wanted ? .12f : -.12f)));
        if (shown > 0 && !Visible) { Place(); Show(); Native.SetWindowPos(Handle, (IntPtr)(-1), 0, 0, 0, 0, 0x13); }
        Place();
        if (shown <= 0) { slide.Stop(); SetHover(null); Hide(); }
        else if (shown >= 1) slide.Stop();
    }
    void Place()
    {
        float e = 1 - (1 - shown) * (1 - shown);
        Present(new Point(home.X, home.Y + (int)((1 - e) * S(28))), (byte)(255 * e));
    }

    void OnClick(object sender, MouseEventArgs e)
    {
        object what = At(e.Location);
        DockItem it = what as DockItem;
        if (e.Button == MouseButtons.Right) { ShowMenu(it); return; }
        if (it != null)
        {
            if (e.Button == MouseButtons.Middle || it.Windows.Count == 0) { it.App.Start(); return; }
            int at = it.Windows.FindIndex(c.IsFocused);
            if (at >= 0 && it.Windows.Count == 1) { Native.ShowWindowAsync(it.Windows[0].Handle, 6); return; }
            c.Focus(it.Windows[(at + 1) % it.Windows.Count]);
            return;
        }
        string id = what as string;
        if (id == "start") c.RunTool("Launcher", "");
        else if (id == "media-prev") c.Key(0xB1);
        else if (id == "media-play") c.Key(0xB3);
        else if (id == "media-next") c.Key(0xB0);
        else if (id == "media" && c.Media.App != null)
        {
            AppWindow w = c.List.Windows.Find(delegate(AppWindow x) { return x.App.Key == c.Media.App.Key; });
            if (w != null) c.Focus(w);
        }
    }

    void ShowMenu(DockItem it)
    {
        ContextMenuStrip m = new ContextMenuStrip();
        m.Renderer = new MenuLook(c.Theme); m.ForeColor = c.Theme.Fg; m.BackColor = c.Theme.Bg; m.ShowImageMargin = false; m.ShowCheckMargin = it == null;
        if (it != null)
        {
            foreach (AppWindow w in it.Windows) { AppWindow one = w; Add(m, w.Title.Length > 48 ? w.Title.Substring(0, 47) + "\u2026" : w.Title, false, delegate { c.Focus(one); }); }
            if (it.Windows.Count > 0) m.Items.Add(new ToolStripSeparator());
            Add(m, it.Windows.Count > 0 ? "New window" : "Open", false, delegate { it.App.Start(); });
            Add(m, it.Pinned ? "Unpin" : "Pin to dock", false, delegate { c.TogglePin(it.App); });
            if (it.Windows.Count > 0) Add(m, it.Windows.Count > 1 ? "Close all windows" : "Close", false, delegate { foreach (AppWindow w in it.Windows) Native.PostMessage(w.Handle, 0x10, IntPtr.Zero, IntPtr.Zero); });
        }
        else
        {
            Add(m, "Hide when a window covers it", c.Settings.Hide == "smart", delegate { c.Settings.Hide = "smart"; c.SettingsChanged(); });
            Add(m, "Always hide", c.Settings.Hide == "always", delegate { c.Settings.Hide = "always"; c.SettingsChanged(); });
            Add(m, "Never hide", c.Settings.Hide == "never", delegate { c.Settings.Hide = "never"; c.SettingsChanged(); });
            m.Items.Add(new ToolStripSeparator());
            Add(m, "Desktop widgets", c.Settings.Widgets, delegate { c.Settings.Toggle("widgets"); c.SettingsChanged(); });
            Add(m, "Our Alt+Tab", c.Settings.Switcher, delegate { c.Settings.Toggle("switcher"); c.SettingsChanged(); });
            Add(m, "Explorer only with " + c.Settings.ExplorerKey, c.Settings.Explorer, delegate { c.Settings.Toggle("explorer"); c.SettingsChanged(); });
            m.Items.Add(new ToolStripSeparator());
            Add(m, "Themes", false, delegate { c.RunTool("Themes", ""); });
            Add(m, "System menu", false, delegate { c.RunTool("Menu", ""); });
        }
        MenuOpen = true;
        m.Closed += delegate { MenuOpen = false; BeginInvoke((MethodInvoker)delegate { m.Dispose(); }); };
        Native.SetForegroundWindow(Handle);    // so a click elsewhere closes the menu
        m.Show(new Point(Cursor.Position.X, body.Y - S(6)), ToolStripDropDownDirection.AboveRight);
    }
    static void Add(ContextMenuStrip m, string text, bool on, EventHandler click)
    {
        ToolStripMenuItem i = new ToolStripMenuItem(text.Replace("&", "&&"), null, click);
        i.Checked = on; i.ForeColor = m.ForeColor; i.Padding = new Padding(0, 4, 0, 4);
        m.Items.Add(i);
    }
    protected override void Dispose(bool disposing) { if (disposing) slide.Dispose(); base.Dispose(disposing); }
}

sealed class MenuLook : ToolStripProfessionalRenderer
{
    readonly DockTheme t;
    sealed class Colours : ProfessionalColorTable
    {
        readonly DockTheme t;
        public Colours(DockTheme theme) { t = theme; UseSystemColors = false; }
        public override Color MenuItemSelected { get { return t.Hover; } }
        public override Color MenuItemSelectedGradientBegin { get { return t.Hover; } }
        public override Color MenuItemSelectedGradientEnd { get { return t.Hover; } }
        public override Color MenuItemBorder { get { return t.Hover; } }
        public override Color MenuBorder { get { return t.Border; } }
        public override Color ToolStripDropDownBackground { get { return t.Bg; } }
        public override Color ImageMarginGradientBegin { get { return t.Bg; } }
        public override Color ImageMarginGradientMiddle { get { return t.Bg; } }
        public override Color ImageMarginGradientEnd { get { return t.Bg; } }
        public override Color SeparatorDark { get { return t.Border; } }
        public override Color SeparatorLight { get { return t.Bg; } }
    }
    public MenuLook(DockTheme theme) : base(new Colours(theme)) { t = theme; }
    protected override void OnRenderItemCheck(ToolStripItemImageRenderEventArgs e)
    {
        Rectangle r = e.ImageRectangle;
        using (Pen p = new Pen(t.Accent, 2)) e.Graphics.DrawLines(p, new Point[] { new Point(r.X + 3, r.Y + r.Height / 2), new Point(r.X + r.Width / 2 - 1, r.Bottom - 4), new Point(r.Right - 3, r.Y + 4) });
    }
}

// Clock and system load on the wallpaper, under every window. Clicks go through to the desktop.
sealed class WidgetsForm : LayeredForm
{
    readonly DockController c;
    string drawn = "";
    long idle0, kernel0, user0;

    public WidgetsForm(DockController controller) : base("Win11MagicWidgets", true) { c = controller; Cpu(); }

    int Cpu()
    {
        long i, kr, u;
        if (!Native.GetSystemTimes(out i, out kr, out u)) return 0;
        long all = kr - kernel0 + (u - user0), idle = i - idle0;
        idle0 = i; kernel0 = kr; user0 = u;
        return all <= 0 ? 0 : (int)Math.Max(0, Math.Min(100, 100 - idle * 100 / all));
    }

    public void Refresh(bool force)
    {
        Native.MEMORYSTATUSEX m = new Native.MEMORYSTATUSEX();
        m.Length = (uint)Marshal.SizeOf(m);
        Native.GlobalMemoryStatusEx(ref m);
        int cpu = Cpu(), ram = (int)m.Load;
        DateTime now = DateTime.Now;
        string sig = now.ToString("yyyyMMddHHmm") + cpu + "|" + ram + "|" + c.ThemeVersion + Screen.PrimaryScreen.WorkingArea;
        if (!force && sig == drawn && Visible) return;
        drawn = sig;

        Screen s = Screen.PrimaryScreen;
        float k = Draw.Scale(s);
        DockTheme t = c.Theme;
        int w = (int)(340 * k), clockH = (int)(136 * k), gap = (int)(16 * k), sysH = (int)(116 * k), pad = (int)(22 * k);
        Bitmap b = new Bitmap(w, clockH + gap + sysH, PixelFormat.Format32bppPArgb);
        using (Graphics g = Graphics.FromImage(b))
        using (Font big = Draw.Ui(66 * k, true)) using (Font mid = Draw.Ui(16 * k, false)) using (Font bold = Draw.Ui(14 * k, true)) using (Font text = Draw.Ui(14 * k, false))
        {
            Draw.Prepare(g);
            Card(g, t, new RectangleF(0, 0, w, clockH), k);
            Draw.Text(g, now.ToShortTimeString(), big, t.Fg, new RectangleF(pad - 6 * k, 14 * k, w - pad, 78 * k), StringAlignment.Near);
            Draw.Text(g, now.ToString("dddd, d MMMM"), mid, t.Sub, new RectangleF(pad, 92 * k, w - pad * 2, 26 * k), StringAlignment.Near);
            float y = clockH + gap;
            Card(g, t, new RectangleF(0, y, w, sysH), k);
            Draw.Text(g, "System", bold, t.Fg, new RectangleF(pad, y + 14 * k, w, 22 * k), StringAlignment.Near);
            Row(g, t, "CPU", cpu, y + 42 * k, w, pad, k, text, bold);
            Row(g, t, "RAM", ram, y + 72 * k, w, pad, k, text, bold);
        }
        if (picture != null) picture.Dispose();
        picture = b;
        Rectangle wa = s.WorkingArea;
        bool first = !Visible;
        Present(new Point(wa.X + (int)(40 * k), wa.Y + (int)(40 * k)), 255);
        if (first)
        {
            Show();
            // Under every window. With our own shell its wallpaper is a window too, so go just above that one.
            IntPtr canvas = Native.FindWindow(null, "Win11MagicShellCanvas"), above = canvas == IntPtr.Zero ? IntPtr.Zero : Native.GetWindow(canvas, 3);
            Native.SetWindowPos(Handle, above != IntPtr.Zero && above != Handle ? above : (IntPtr)1, 0, 0, 0, 0, 0x13);
        }
    }

    static void Card(Graphics g, DockTheme t, RectangleF r, float k)
    {
        r = new RectangleF(r.X + .5f, r.Y + .5f, r.Width - 1, r.Height - 1);
        Draw.Fill(g, r, 18 * k, Color.FromArgb(214, t.Bg)); Draw.Line(g, r, 18 * k, t.Border, 1);
    }
    static void Row(Graphics g, DockTheme t, string name, int pct, float y, int w, int pad, float k, Font text, Font bold)
    {
        RectangleF r = new RectangleF(pad, y, w - pad * 2, 24 * k), track = new RectangleF(pad + 48 * k, y + 9 * k, w - pad * 2 - 104 * k, 7 * k);
        Draw.Text(g, name, text, t.Sub, r, StringAlignment.Near);
        Draw.Text(g, pct + "%", bold, t.Fg, r, StringAlignment.Far);
        Draw.Fill(g, track, 4 * k, t.Hover);
        if (pct > 0) Draw.Fill(g, new RectangleF(track.X, track.Y, Math.Max(track.Height, track.Width * pct / 100), track.Height), 4 * k, t.Accent);
    }
}

// Alt+Tab: live previews, most recent first. Hold Alt and press Tab (Shift+Tab goes back), arrows or the mouse; Esc cancels.
sealed class SwitcherForm : Form
{
    readonly DockController c;
    readonly System.Windows.Forms.Timer watch = new System.Windows.Forms.Timer();
    readonly List<IntPtr> thumbs = new List<IntPtr>();
    readonly List<Rectangle> cells = new List<Rectangle>();
    readonly HashSet<int> held = new HashSet<int>();
    List<AppWindow> windows = new List<AppWindow>();
    IntPtr before;
    DateTime opened;
    int selected;
    bool active, placed;
    float k = 1;

    public SwitcherForm(DockController controller)
    {
        c = controller;
        Text = "Win11MagicSwitcher"; FormBorderStyle = FormBorderStyle.None; ShowInTaskbar = false; StartPosition = FormStartPosition.Manual; TopMost = true;
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint | ControlStyles.OptimizedDoubleBuffer, true);
        int round = 2;
        try { Native.DwmSetWindowAttribute(Handle, 33, ref round, 4); } catch { }
        watch.Interval = 15;
        watch.Tick += delegate { Watch(); };
        MouseUp += delegate(object s, MouseEventArgs e) { int i = cells.FindIndex(delegate(Rectangle r) { return r.Contains(e.Location); }); if (i >= 0) { selected = i; Finish(true); } };
    }
    protected override CreateParams CreateParams { get { CreateParams cp = base.CreateParams; cp.ExStyle |= 0x80; return cp; } }

    public void Step(bool back)
    {
        if (!active)
        {
            c.List.Refresh();
            windows = c.List.ByRecent();
            if (windows.Count == 0) return;
            before = Native.GetForegroundWindow();
            // From the desktop the first Tab goes to the last used window, otherwise to the one before it
            selected = windows[0].Handle == before ? 0 : -1;
            active = true; placed = false; opened = DateTime.UtcNow;
            held.Clear();
            // Take the keyboard at once, off the screen: Windows only tells a program in front that Alt is still held when
            // the app behind runs as administrator. A quick tap switches without showing anything.
            Bounds = new Rectangle(-32000, -32000, 10, 10);
            Show();
            Native.SetForegroundWindow(Handle);
            watch.Start();
        }
        selected = selected < 0 ? 0 : (selected + (back ? windows.Count - 1 : 1)) % windows.Count;
        Invalidate();
    }

    void Watch()
    {
        if (!Native.Down(0x12)) { Finish(true); return; }
        if (Pressed(0x1B)) { Finish(false); return; }
        if (Pressed(0x27)) Step(false);
        if (Pressed(0x25)) Step(true);
        if (!placed && (DateTime.UtcNow - opened).TotalMilliseconds > 90) Place();
    }
    bool Pressed(int vk) { if (!Native.Down(vk)) { held.Remove(vk); return false; } return held.Add(vk); }

    int S(float v) { return (int)Math.Round(v * k); }

    void Place()
    {
        placed = true;
        Screen s = Screen.FromPoint(Cursor.Position);
        k = Draw.Scale(s);
        int n = windows.Count, cols = Math.Max(1, Math.Min(n, (int)(s.WorkingArea.Width * .9 / S(284))));
        int maxRows = Math.Max(1, (int)(s.WorkingArea.Height * .9 / S(212)));
        if (n > cols * maxRows) { windows.RemoveRange(cols * maxRows, n - cols * maxRows); n = windows.Count; selected = Math.Min(selected, n - 1); }
        int rows = (n + cols - 1) / cols, w = cols * S(284) + S(22), h = rows * S(212) + S(22);
        cells.Clear();
        for (int i = 0; i < n; i++)
        {
            int inRow = i / cols == rows - 1 ? n - (rows - 1) * cols : cols;    // the last row is centred
            cells.Add(new Rectangle((w - inRow * S(284)) / 2 + i % cols * S(284) + S(6), S(17) + i / cols * S(212), S(272), S(200)));
        }
        Rectangle wa = s.WorkingArea;
        SetBounds(wa.X + (wa.Width - w) / 2, wa.Y + (wa.Height - h) / 2, w, h);
        for (int i = 0; i < n; i++) AddThumb(windows[i], Preview(cells[i]));
        Native.SetWindowPos(Handle, (IntPtr)(-1), 0, 0, 0, 0, 0x13);
        Invalidate();
    }
    Rectangle Preview(Rectangle cell) { return new Rectangle(cell.X + S(10), cell.Y + S(42), cell.Width - S(20), cell.Height - S(52)); }

    void AddThumb(AppWindow w, Rectangle box)
    {
        IntPtr id;
        if (w.OtherWorkspace || w.Minimised || Native.DwmRegisterThumbnail(Handle, w.Handle, out id) != 0) return;
        thumbs.Add(id);
        Native.SIZE sz;
        if (Native.DwmQueryThumbnailSourceSize(id, out sz) != 0 || sz.W < 1 || sz.H < 1) return;
        float f = Math.Min((float)box.Width / sz.W, (float)box.Height / sz.H);
        int tw = (int)(sz.W * f), th = (int)(sz.H * f);
        Native.THUMB p = new Native.THUMB();
        p.Flags = 1 | 4 | 8; p.Opacity = 255; p.Visible = 1;
        p.Dest.L = box.X + (box.Width - tw) / 2; p.Dest.T = box.Y + (box.Height - th) / 2; p.Dest.R = p.Dest.L + tw; p.Dest.B = p.Dest.T + th;
        Native.DwmUpdateThumbnailProperties(id, ref p);
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        DockTheme t = c.Theme;
        g.Clear(t.Bg);
        if (!placed) return;
        Draw.Prepare(g);
        using (Font text = Draw.Ui(S(13), false)) using (Font small = Draw.Ui(S(12), true))
            for (int i = 0; i < cells.Count && i < windows.Count; i++)
            {
                Rectangle r = cells[i], p = Preview(r);
                AppWindow w = windows[i];
                if (i == selected) { Draw.Fill(g, r, S(12), t.Bg2); Draw.Line(g, r, S(12), t.Accent, S(2)); }
                AppIcons.Paint(g, w.App, new RectangleF(r.X + S(10), r.Y + S(9), S(24), S(24)), t);
                Draw.Text(g, w.Title, text, i == selected ? t.Fg : t.Sub, new RectangleF(r.X + S(40), r.Y + S(9), r.Width - S(76), S(24)), StringAlignment.Near);
                if (w.Workspace >= 0) Draw.Text(g, (w.Workspace + 1).ToString(), small, t.Sub, new RectangleF(r.Right - S(38), r.Y + S(9), S(28), S(24)), StringAlignment.Far);
                Draw.Fill(g, p, S(8), t.Bg2);
                AppIcons.Paint(g, w.App, new RectangleF(p.X + p.Width / 2 - S(32), p.Y + p.Height / 2 - S(32), S(64), S(64)), t);    // for windows without a preview
            }
    }

    public void Finish(bool go)
    {
        if (!active) return;
        active = false;
        watch.Stop();
        AppWindow w = go && selected >= 0 && selected < windows.Count ? windows[selected] : null;
        if (w != null) c.Focus(w); else Native.SetForegroundWindow(before);
        foreach (IntPtr id in thumbs) Native.DwmUnregisterThumbnail(id);
        thumbs.Clear();
        Hide();
    }
    protected override void Dispose(bool disposing) { if (disposing) watch.Dispose(); base.Dispose(disposing); }
}

// A shortcut written like "win+s" or "ctrl+alt+f9"
sealed class HotKey
{
    public uint Mods, Vk;
    public static HotKey Parse(string text)
    {
        HotKey k = new HotKey();
        foreach (string part in text.ToLowerInvariant().Split('+'))
        {
            string p = part.Trim();
            int f;
            if (p == "win" || p == "super") k.Mods |= 8;
            else if (p == "ctrl") k.Mods |= 2;
            else if (p == "alt") k.Mods |= 1;
            else if (p == "shift") k.Mods |= 4;
            else if (k.Vk != 0) return null;
            else if (p == "tab") k.Vk = 9;
            else if (p == "esc") k.Vk = 0x1B;
            else if (p.Length == 1 && (p[0] >= 'a' && p[0] <= 'z' || p[0] >= '0' && p[0] <= '9')) k.Vk = char.ToUpperInvariant(p[0]);
            else if (p.Length > 1 && p[0] == 'f' && int.TryParse(p.Substring(1), out f) && f >= 1 && f <= 24) k.Vk = (uint)(0x6F + f);
            else return null;
        }
        return k.Vk != 0 && (k.Mods & 11) != 0 ? k : null;    // a bare letter would take it from every program
    }
}

// One or more shortcuts that are taken and given back together
sealed class HotkeyWindow : NativeWindow, IDisposable
{
    readonly Action<int> pressed;
    HotKey[] keys;
    bool on;
    public HotkeyWindow(Action<int> onKey, params HotKey[] list) { pressed = onKey; keys = list; CreateHandle(new CreateParams()); }
    public bool On { get { return on; } }
    public void Change(params HotKey[] list) { Set(false); keys = list; }
    public void Set(bool want)
    {
        if (want == on) return;
        on = want;
        for (int i = 0; i < keys.Length; i++)
            if (!want) Native.UnregisterHotKey(Handle, i + 1);
            else if (!Native.RegisterHotKey(Handle, i + 1, keys[i].Mods, keys[i].Vk)) { Set(false); return; }
    }
    protected override void WndProc(ref Message m)
    {
        if (m.Msg == 0x312) { pressed(m.WParam.ToInt32() - 1); return; }
        base.WndProc(ref m);
    }
    public void Dispose() { Set(false); DestroyHandle(); }

    // Explorer keeps Alt+Tab for itself unless it is told to use Windows' older, plain switcher. That one gives way to ours,
    // and still works in games and when the dock isn't running. Explorer reads this when it starts, so after switching it
    // on for the first time ours takes over at the next sign-in.
    public static void TellExplorer(bool ours)
    {
        try
        {
            using (RegistryKey k = Registry.CurrentUser.CreateSubKey(@"Software\Microsoft\Windows\CurrentVersion\Explorer"))
                if (ours) k.SetValue("AltTabSettings", 1, RegistryValueKind.DWord); else k.DeleteValue("AltTabSettings", false);
        }
        catch (Exception e) { DockApp.Log(e.Message); }
    }
}

// Explorer stays the shell that games expect, but its folder windows only open with one shortcut. A folder window that
// another program opens goes to the Files app instead. Left alone: open and save dialogs (they aren't Explorer windows),
// Control Panel and other places Files can't show, windows that were open before, and everything when the Files app isn't
// installed, when the shortcut couldn't be registered (there would be no way in), or when this program isn't running.
sealed class ExplorerDoor
{
    readonly HashSet<IntPtr> allowed = new HashSet<IntPtr>();
    readonly HashSet<IntPtr> busy = new HashSet<IntPtr>();
    DateTime openUntil;

    static List<IntPtr> Folders()
    {
        List<IntPtr> r = new List<IntPtr>();
        IntPtr h = IntPtr.Zero;
        while ((h = Native.FindWindowEx(IntPtr.Zero, h, "CabinetWClass", null)) != IntPtr.Zero && r.Count < 200) if (Native.IsWindowVisible(h)) r.Add(h);
        return r;
    }

    public void AllowOpenOnes() { lock (allowed) foreach (IntPtr h in Folders()) allowed.Add(h); }

    public void Open()
    {
        openUntil = DateTime.UtcNow.AddSeconds(10);
        Run(delegate
        {
            Native.AllowSetForegroundWindow(-1);
            // Explorer now and then refuses the first request
            for (int i = 0; i < 2; i++) { if (NewWindow()) return; Thread.Sleep(200); }
            // This always opens Explorer itself, with the user's folder selected
            using (Process p = Process.Start("explorer.exe", "/select,\"" + Environment.GetFolderPath(Environment.SpecialFolder.UserProfile) + "\"")) { }
        });
    }

    // Not "explorer.exe <folder>": folders are set to open in the Files app, and that covers it too
    bool NewWindow()
    {
        dynamic w = null;
        try
        {
            w = Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("C08AFD90-F2A1-11D1-8455-00A0C91F3880")));
            w.Navigate(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile));
            w.Visible = true;
            IntPtr h = new IntPtr(Convert.ToInt64(w.HWND));
            lock (allowed) allowed.Add(h);
            Native.SetForegroundWindow(h);
            return true;
        }
        catch (COMException) { return false; }
        finally { if (w != null) Marshal.ReleaseComObject(w); }
    }

    static void Run(Action work)
    {
        Thread t = new Thread((ThreadStart)delegate { try { work(); } catch (Exception e) { DockApp.Log("Explorer: " + e.Message); } });
        t.SetApartmentState(ApartmentState.STA); t.IsBackground = true;
        t.Start();
    }

    public void Check()
    {
        List<IntPtr> open = Folders();
        lock (allowed)
        {
            allowed.RemoveWhere(delegate(IntPtr h) { return !Native.IsWindow(h); });
            busy.RemoveWhere(delegate(IntPtr h) { return !Native.IsWindow(h); });
            foreach (IntPtr h in open)
            {
                if (allowed.Contains(h) || busy.Contains(h)) continue;
                if (DateTime.UtcNow < openUntil || !File.Exists(AppRef.FilesExe)) { allowed.Add(h); continue; }
                busy.Add(h);
                IntPtr folder = h;
                Native.ShowWindowAsync(h, 0);
                Run(delegate { SendToFiles(folder); });
            }
        }
    }

    void SendToFiles(IntPtr h)
    {
        string path = null;
        try
        {
            for (int i = 0; i < 25 && path == null; i++) { path = PathOf(h); if (path == null) Thread.Sleep(100); }
            // Home and This PC are Files' own start page
            bool home = path != null && (path.StartsWith("::{20D04FE0", StringComparison.OrdinalIgnoreCase) || path.StartsWith("::{F874310E", StringComparison.OrdinalIgnoreCase)) && path.IndexOf('\\') < 0;
            if (home || (path != null && Directory.Exists(path)))
            {
                string arg = home ? "" : "\"" + (path.EndsWith("\\") ? path + "." : path) + "\"";
                using (Process p = Process.Start(new ProcessStartInfo(AppRef.FilesExe, arg) { UseShellExecute = true })) { }
                Native.PostMessage(h, 0x10, IntPtr.Zero, IntPtr.Zero);
                return;
            }
        }
        catch (Exception e) { DockApp.Log("Explorer to Files: " + e.Message); }
        lock (allowed) allowed.Add(h);
        Native.ShowWindowAsync(h, 5);
        Native.SetForegroundWindow(h);
    }

    static string PathOf(IntPtr h)
    {
        dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("Shell.Application"));
        try
        {
            dynamic windows = shell.Windows();
            for (int i = 0; i < windows.Count; i++)
                try { dynamic w = windows.Item(i); if (w != null && Convert.ToInt64(w.HWND) == h.ToInt64()) return w.Document.Folder.Self.Path; }
                catch (Exception) { }    // still opening, or just closed
            return null;
        }
        finally { Marshal.ReleaseComObject(shell); }
    }
}

sealed class DockController : ApplicationContext
{
    static readonly string[] VideoApps = { "chrome", "msedge", "firefox", "brave", "zen", "vivaldi", "opera", "vlc", "mpv", "mpc-hc64", "spotify" };
    readonly EventWaitHandle reloadEv, quitEv;
    readonly System.Windows.Forms.Timer timer = new System.Windows.Forms.Timer();
    readonly List<DockForm> docks = new List<DockForm>();
    readonly string scriptsDir = Path.GetDirectoryName(Application.ExecutablePath);
    readonly SwitcherForm switcher;
    readonly HotkeyWindow hotkeys, explorerKey;
    readonly ExplorerDoor door = new ExplorerDoor();
    WidgetsForm widgets;
    List<AppRef> pins;
    volatile bool displayChanged;
    string themeStamp = "";
    int tick;
    bool quiet;

    public DockSettings Settings;
    public DockTheme Theme;
    public int ThemeVersion;
    public readonly WindowList List = new WindowList();
    public readonly NowPlaying Media = new NowPlaying();
    public List<DockItem> Items = new List<DockItem>();

    public DockController(DockSettings settings, EventWaitHandle reload, EventWaitHandle quit)
    {
        Settings = settings; reloadEv = reload; quitEv = quit;
        pins = Pins.Load();
        CheckTheme();
        switcher = new SwitcherForm(this);
        hotkeys = new HotkeyWindow(delegate(int i) { switcher.Step(i == 1); }, HotKey.Parse("alt+tab"), HotKey.Parse("alt+shift+tab"));
        explorerKey = new HotkeyWindow(delegate { door.Open(); }, HotKey.Parse(settings.ExplorerKey));
        door.AllowOpenOnes();
        SystemEvents.DisplaySettingsChanged += OnDisplay;
        Apply();
        timer.Interval = 80;
        timer.Tick += delegate { Tick(); };
        timer.Start();
    }

    void OnDisplay(object s, EventArgs e) { displayChanged = true; }

    void Tick()
    {
        tick++;
        if (quitEv.WaitOne(0)) { ExitThread(); return; }
        if (reloadEv.WaitOne(0)) { Settings = DockSettings.Load(); pins = Pins.Load(); Apply(); }
        if (displayChanged) { displayChanged = false; Apply(); }

        // While a game has the screen: look once in a while whether it is over, and do nothing else
        if (tick % (quiet ? 12 : 4) == 0)
        {
            List.Refresh();
            SetQuiet(IsGameTime());
            if (!quiet) UpdateItems();
        }
        if (quiet) return;
        if (tick % 60 == 0) TakeKeys();
        if (explorerKey.On) door.Check(); else if (tick % 12 == 0) door.AllowOpenOnes();
        if (tick % 12 == 0 && CheckTheme()) foreach (DockForm d in docks) d.Redraw();
        if (tick % 36 == 0 && widgets != null) widgets.Refresh(false);
        Point mouse = Cursor.Position;
        bool button = Native.Down(1) || Native.Down(2);
        foreach (DockForm d in docks) d.Check(mouse, button);
    }

    // A game, not a full-screen video: something is full screen and it isn't a browser or player
    bool IsGameTime()
    {
        if (List.Shield || List.SetupRunning) return true;
        int s;
        bool busy = Native.SHQueryUserNotificationState(out s) == 0 && (s == 2 || s == 3);
        IntPtr fg = Native.GetForegroundWindow();
        AppWindow w = List.Windows.Find(delegate(AppWindow x) { return x.Handle == fg; });
        // Windows doesn't always notice a borderless game, so also look at the window in front
        if (!busy && (w == null || !w.FullScreen)) return false;
        return w == null || Array.IndexOf(VideoApps, Path.GetFileNameWithoutExtension(w.App.Key)) < 0;
    }

    void SetQuiet(bool on)
    {
        if (on == quiet) return;
        quiet = on;
        TakeKeys();
        if (on)
        {
            switcher.Finish(false);
            foreach (DockForm d in docks) d.HideNow();
            if (widgets != null) widgets.Hide();
        }
        else if (widgets != null) widgets.Refresh(true);
    }

    void Apply()
    {
        foreach (DockForm d in docks) d.Dispose();
        docks.Clear();
        if (widgets != null) { widgets.Dispose(); widgets = null; }
        if (Settings.AllOff) { HotkeyWindow.TellExplorer(false); ExitThread(); return; }
        List.Refresh();
        if (Settings.Dock) foreach (Screen s in Screen.AllScreens) docks.Add(new DockForm(this, s));
        UpdateItems();
        if (Settings.Widgets) { widgets = new WidgetsForm(this); if (!quiet) widgets.Refresh(true); }
        HotkeyWindow.TellExplorer(Settings.Switcher);
        explorerKey.Change(HotKey.Parse(Settings.ExplorerKey));
        TakeKeys();
    }

    // Again every few seconds, for a key that another program held or that Explorer took when it restarted
    void TakeKeys()
    {
        hotkeys.Set(!quiet && Settings.Switcher);
        explorerKey.Set(!quiet && Settings.Explorer);
    }

    bool CheckTheme()
    {
        string st = "";
        foreach (string f in new string[] { "palette.json", "current-theme" }) st += File.GetLastWriteTimeUtc(Path.Combine(DockApp.StateDir, f)).Ticks + "|";
        if (st == themeStamp) return false;
        themeStamp = st;
        Theme = DockTheme.Load(scriptsDir);
        ThemeVersion++;
        return true;
    }

    void UpdateItems()
    {
        List<DockItem> items = new List<DockItem>();
        foreach (AppRef p in pins) { DockItem i = new DockItem(); i.App = p; i.Pinned = true; items.Add(i); }
        // Open apps keep their place instead of moving with the window order
        foreach (DockItem old in Items)
            if (!old.Pinned && !items.Exists(delegate(DockItem x) { return x.App.Key == old.App.Key; })) { DockItem i = new DockItem(); i.App = old.App; items.Add(i); }
        foreach (AppWindow w in List.Windows)
        {
            DockItem i = items.Find(delegate(DockItem x) { return x.App.Key == w.App.Key; });
            if (i == null) { i = new DockItem(); i.App = w.App; items.Add(i); }
            i.Windows.Add(w);
        }
        items.RemoveAll(delegate(DockItem i) { return !i.Pinned && i.Windows.Count == 0; });
        foreach (DockItem i in items) i.Windows.Sort(delegate(AppWindow a, AppWindow b) { return a.Handle.ToInt64().CompareTo(b.Handle.ToInt64()); });
        Items = items;
        Media.Update(List.Windows);
        foreach (DockForm d in docks) d.Redraw();
    }

    public bool IsFocused(AppWindow w) { return w.Handle == Native.GetForegroundWindow(); }

    public void TogglePin(AppRef a)
    {
        if (pins.RemoveAll(delegate(AppRef p) { return p.Key == a.Key; }) == 0) pins.Add(a);
        Pins.Save(pins);
        UpdateItems();
    }

    public void SettingsChanged()
    {
        Settings.Save();
        // After the menu has closed: this rebuilds the dock it belongs to
        reloadEv.Set();
    }

    public void Key(byte vk) { Native.keybd_event(vk, 0, 1, UIntPtr.Zero); Native.keybd_event(vk, 0, 3, UIntPtr.Zero); }

    public void RunTool(string name, string args)
    {
        string exe = Path.Combine(scriptsDir, "Win11 Magic Install " + name + ".exe");
        try { using (Process p = Process.Start(new ProcessStartInfo(exe, args) { UseShellExecute = false })) { } }
        catch (Exception e) { DockApp.Log("Could not start " + exe + ": " + e.Message); }
    }

    public void Focus(AppWindow w)
    {
        Native.AllowSetForegroundWindow(-1);
        if (w.OtherWorkspace)    // only the window manager can bring its workspace back
        {
            string command = "focus-window " + w.Handle.ToInt64();
            ThreadPool.QueueUserWorkItem(delegate { Send(command); });
            return;
        }
        if (Native.IsIconic(w.Handle)) Native.ShowWindowAsync(w.Handle, 9);
        if (!Native.SetForegroundWindow(w.Handle)) Native.SwitchToThisWindow(w.Handle, true);
    }

    static void Send(string command)
    {
        try
        {
            using (NamedPipeClientStream p = new NamedPipeClientStream(".", "Win11MagicWM", PipeDirection.InOut))
            {
                p.Connect(500);
                byte[] b = Encoding.UTF8.GetBytes(command);
                p.Write(b, 0, b.Length);
                p.Flush();
                p.Read(new byte[256], 0, 256);
            }
        }
        catch (Exception e) { DockApp.Log(command + ": " + e.Message); }
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing)
        {
            SystemEvents.DisplaySettingsChanged -= OnDisplay;
            timer.Dispose(); hotkeys.Dispose(); explorerKey.Dispose(); switcher.Dispose();
            foreach (DockForm d in docks) d.Dispose();
            docks.Clear();
            if (widgets != null) { widgets.Dispose(); widgets = null; }
        }
        base.Dispose(disposing);
    }
}
