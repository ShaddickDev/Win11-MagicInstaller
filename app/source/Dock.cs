// Dock.cs - the floating dock, the Alt+Tab switcher and the desktop widgets.
// The dock shows your pinned and open apps and what is playing. It slides away when a window covers it and comes back
// when the mouse rests on the bottom edge. Explorer stays the real shell underneath: while a game is full screen (or the
// window manager's anti-cheat shield is up) everything here is hidden and Alt+Tab goes back to Windows' own switcher.
// No keyboard or mouse hooks: RegisterHotKey for Alt+Tab, and polling for the rest.
// Built on the PC by Build-Tools.ps1 into "Win11 Magic Install Dock.exe" (strict C# 5).
//   --settings                       the settings window (SettingsForm)
//   --set size=52                    change one setting; DockSettings lists them all
//   --toggle dock|widgets|switcher|explorer   turn one part on or off
//   --hide smart|always|never, --explorer-key win+s   the same as --set hide=... and --set explorer-key=...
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
    public const string SettingsEventName = "Local\\Win11MagicDockSettings";
    public static readonly string StateDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".config\\desktop-theme");

    [STAThread]
    static void Main(string[] args)
    {
        DockSettings settings = DockSettings.Load();
        bool open = Array.IndexOf(args, "--settings") >= 0, change = false;
        for (int i = 0; i + 1 < args.Length; i++)
        {
            string a = args[i].ToLowerInvariant(), v = args[i + 1].ToLowerInvariant();
            int eq = v.IndexOf('=');
            if (a == "--toggle") { settings.Toggle(v); change = true; }
            else if (a == "--set" && eq > 0) change |= settings.Set(v.Substring(0, eq), v.Substring(eq + 1));
            else if (a == "--hide" || a == "--explorer-key") change |= settings.Set(a.Substring(2), v);
        }
        if (change) settings.Save();

        bool fresh;
        using (Mutex m = new Mutex(true, "Local\\Win11MagicDock", out fresh))
        {
            if (!fresh)
            {
                Native.AllowSetForegroundWindow(-1);
                try { using (EventWaitHandle ev = EventWaitHandle.OpenExisting(open ? SettingsEventName : ReloadEventName)) ev.Set(); } catch { }
                return;
            }
            if (settings.AllOff && !open) return;
            try { Native.SetProcessDpiAwarenessContext((IntPtr)(-4)); } catch { }
            Application.SetUnhandledExceptionMode(UnhandledExceptionMode.CatchException);
            Application.ThreadException += delegate(object s, ThreadExceptionEventArgs te) { Log(te.Exception); };
            AppDomain.CurrentDomain.UnhandledException += delegate(object s, UnhandledExceptionEventArgs ue) { Log(ue.ExceptionObject); };
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            using (EventWaitHandle reload = new EventWaitHandle(false, EventResetMode.AutoReset, ReloadEventName))
            using (EventWaitHandle quit = new EventWaitHandle(false, EventResetMode.AutoReset, QuitEventName))
            using (EventWaitHandle window = new EventWaitHandle(open, EventResetMode.AutoReset, SettingsEventName))
            using (DockController c = new DockController(settings, reload, quit, window))
                Application.Run(c);
        }
    }

    // Never half a file, also when the PC stops at that moment
    public static void WriteLines(string file, List<string> lines)
    {
        Directory.CreateDirectory(StateDir);
        File.WriteAllLines(file + ".new", lines.ToArray());
        // Another program may have the old one open for a moment
        for (int i = 0; !Native.MoveFileEx(file + ".new", file, 9 /* replace, write through */); i++)
        {
            if (i == 10) throw new IOException("Could not save " + file, new System.ComponentModel.Win32Exception());
            Thread.Sleep(30);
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
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)] public static extern bool MoveFileEx(string from, string to, int flags);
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

// What can be set, and what it is until you change it. The settings window (SettingsForm) shows these; "--set key=value" sets one.
sealed class DockSettings
{
    // The key, what it may be, the standard value. "10-20" is a number; "colour" is "theme" or #rrggbb; "screen" is "all", "main" or a number.
    static readonly string[,] Known =
    {
        { "dock", "on|off", "on" }, { "widgets", "on|off", "on" }, { "switcher", "on|off", "on" },
        { "explorer", "on|off", "on" }, { "explorer-key", "key", "win+s" },    // Explorer: only through its shortcut
        // Look
        { "size", "24-80", "44" }, { "gap", "2-24", "8" }, { "padding", "8-24", "12" }, { "corner", "0-40", "18" }, { "opacity", "20-100", "91" }, { "zoom", "0-60", "0" },
        { "stretch", "on|off", "off" }, { "names", "on|off", "on" }, { "lines", "on|off", "on" }, { "border", "on|off", "on" }, { "dots", "on|off", "on" },
        { "background", "colour", "theme" }, { "accent", "colour", "theme" }, { "text", "colour", "theme" },
        // Place
        { "edge", "bottom|top|left|right", "bottom" }, { "align", "start|center|end", "center" }, { "margin", "0-60", "12" }, { "screen", "screen", "all" },
        // What it shows
        { "launcher", "on|off", "on" }, { "open-apps", "on|off", "on" }, { "this-screen", "on|off", "off" }, { "clock", "on|off", "off" }, { "music", "on|off", "on" },
        // Behaviour
        { "hide", "smart|always|never", "smart" }, { "delay", "0-1000", "160" }, { "speed", "off|slow|normal|fast", "normal" }, { "middle", "new|close", "new" },
        // Widgets
        { "widget-clock", "on|off", "on" }, { "widget-system", "on|off", "on" }, { "widget-corner", "top-left|top-right|bottom-left|bottom-right", "top-left" }, { "widget-size", "60-200", "100" },
        { "hours", "windows|12|24", "windows" }
    };
    readonly Dictionary<string, string> values = new Dictionary<string, string>();
    readonly List<string> others = new List<string>();    // from a newer version: kept
    static string FilePath { get { return Path.Combine(DockApp.StateDir, "dock.txt"); } }

    static int Find(string key) { for (int i = 0; i < Known.GetLength(0); i++) if (Known[i, 0] == key) return i; return -1; }
    public static void Range(string key, out int min, out int max)
    {
        string[] p = Known[Find(key), 1].Split('-');
        min = int.Parse(p[0]); max = int.Parse(p[1]);
    }

    public string Get(string key) { string v; return values.TryGetValue(key, out v) ? v : Known[Find(key), 2]; }
    public bool On(string key) { return Get(key) == "on"; }
    public int Num(string key) { return int.Parse(Get(key)); }
    public Color Colour(string key, Color theme) { string v = Get(key); return v == "theme" ? theme : Color.FromArgb(Convert.ToInt32(v.Substring(1), 16) | unchecked((int)0xFF000000)); }

    // False when it can't be that
    public bool Set(string key, string value)
    {
        int i = Find(key), n;
        if (i < 0) return false;
        string kind = Known[i, 1];
        if (kind == "key") { if (HotKey.Parse(value) == null) return false; }
        else if (kind == "colour") { if (value != "theme" && !Regex.IsMatch(value, "^#[0-9a-f]{6}$")) return false; }
        else if (kind == "screen") { if (!Regex.IsMatch(value, "^(all|main|[1-9][0-9]?)$")) return false; }
        else if (char.IsDigit(kind[0]))
        {
            if (!int.TryParse(value, out n)) return false;
            int min, max;
            Range(key, out min, out max);
            value = Math.Max(min, Math.Min(max, n)).ToString();
        }
        else if (Array.IndexOf(kind.Split('|'), value) < 0) return false;
        values[key] = value;
        return true;
    }
    public void Toggle(string key) { if (Find(key) >= 0 && Known[Find(key), 1] == "on|off") Set(key, On(key) ? "off" : "on"); }

    public bool AllOff { get { return !On("dock") && !On("widgets") && !On("switcher") && !On("explorer"); } }

    public Dictionary<string, string> Copy() { return new Dictionary<string, string>(values); }
    public void Replace(Dictionary<string, string> with) { values.Clear(); foreach (KeyValuePair<string, string> v in with) values[v.Key] = v.Value; }

    public static DockSettings Load()
    {
        DockSettings s = new DockSettings();
        try
        {
            foreach (string line in File.ReadAllLines(FilePath))
            {
                int eq = line.IndexOf('=');
                if (eq <= 0) continue;
                string key = line.Substring(0, eq).Trim().ToLowerInvariant();
                if (Find(key) < 0) s.others.Add(line); else s.Set(key, line.Substring(eq + 1).Trim().ToLowerInvariant());
            }
        }
        catch (IOException) { }
        return s;
    }

    public void Save()
    {
        List<string> lines = new List<string>();
        for (int i = 0; i < Known.GetLength(0); i++) if (values.ContainsKey(Known[i, 0])) lines.Add(Known[i, 0] + "=" + values[Known[i, 0]]);
        lines.AddRange(others);
        DockApp.WriteLines(FilePath, lines);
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

    public static DockTheme Load(string scriptsDir, DockSettings own)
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
        t.Bg = own.Colour("background", t.Bg); t.Accent = own.Colour("accent", t.Accent); t.Fg = own.Colour("text", t.Fg);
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
        float d = Math.Max(.1f, Math.Min(rad * 2, Math.Min(r.Width, r.Height)));    // 0 isn't allowed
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
        if (Regex.IsMatch(path, @"\.(png|jpe?g|bmp)$", RegexOptions.IgnoreCase) && File.Exists(path))    // the picture itself, not the icon of its file type
            using (Image i = Image.FromStream(new MemoryStream(File.ReadAllBytes(path))))
            {
                Bitmap p = new Bitmap(128, 128, PixelFormat.Format32bppPArgb);
                float f128 = Math.Min(128f / i.Width, 128f / i.Height);
                using (Graphics g = Graphics.FromImage(p)) { Draw.Prepare(g); g.DrawImage(i, (128 - i.Width * f128) / 2, (128 - i.Height * f128) / 2, i.Width * f128, i.Height * f128); }
                return p;
            }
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
        Bitmap b = (app.Icon == null ? null : Get(app.Icon)) ?? Get(app.IconPath);
        if (b != null) { g.DrawImage(b, r); return; }
        Draw.Fill(g, r, r.Width * .27f, t.Hover);
        using (Font f = Draw.Ui(r.Width * .5f, true)) Draw.Text(g, app.Name.Length > 0 ? app.Name.Substring(0, 1).ToUpperInvariant() : "?", f, t.Fg, r, StringAlignment.Center);
    }
}

// A program: what it is recognised by, and how to start it
sealed class AppRef
{
    public string Key, Name, Target, Args = "";
    public string IconPath, Icon;    // its own picture, and the one you chose instead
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

    // From a shortcut. Null when it isn't simply a program: then it has to be started the way it came.
    public static AppRef FromLink(string name, string target, string args)
    {
        if (string.IsNullOrEmpty(target) || !target.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) || !File.Exists(target)) return null;
        AppRef a = null;
        Match m = Regex.Match(args ?? "", "^--processStart \"?([^\" ]+\\.exe)\"?$");
        if (m.Success && target.EndsWith("\\Update.exe", StringComparison.OrdinalIgnoreCase))    // Discord and similar
        {
            string exe = Pins.Newest(Path.GetDirectoryName(target), m.Groups[1].Value);
            if (exe != null) a = FromExe(exe);
        }
        else if (string.IsNullOrEmpty(args)) a = FromExe(target);
        if (a != null && !string.IsNullOrEmpty(name)) a.Name = name;
        return a;
    }

    // A program, shortcut, folder, file or web address
    public static AppRef FromAnything(string path)
    {
        AppRef a = null;
        bool web = Regex.IsMatch(path, "^https?://", RegexOptions.IgnoreCase);
        if (!web && path.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)) return FromExe(path);
        if (!web && path.EndsWith(".lnk", StringComparison.OrdinalIgnoreCase))
            try
            {
                dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell")), link = shell.CreateShortcut(path);
                a = FromLink(Path.GetFileNameWithoutExtension(path), link.TargetPath as string, link.Arguments as string);
                if (a != null) return a;
            }
            catch (Exception e) { DockApp.Log(path + ": " + e.Message); }
        a = new AppRef();
        a.Key = "item:" + path.ToLowerInvariant(); a.Target = path;
        if (web)
        {
            a.Name = Regex.Replace(path, "^https?://(www\\.)?|/$", "", RegexOptions.IgnoreCase);
            a.IconPath = Pins.DefaultBrowser() ?? path;
        }
        else
        {
            a.Name = Directory.Exists(path) ? Path.GetFileName(path.TrimEnd('\\')) : Path.GetFileNameWithoutExtension(path);
            if (a.Name.Length == 0) a.Name = path;    // a drive
            a.IconPath = path;
        }
        return a;
    }

    public string ToLine() { return string.Join("\t", new string[] { Key, Name, Target, Args, IconPath, Icon ?? "" }).TrimEnd('\t'); }
    public static AppRef FromLine(string line)
    {
        string[] p = line.Split('\t');
        if (p.Length < 5) return null;
        AppRef a = new AppRef();
        a.Key = p[0]; a.Name = p[1]; a.Target = p[2]; a.Args = p[3]; a.IconPath = p[4];
        if (p.Length > 5 && p[5].Length > 0) a.Icon = p[5];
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
            // Store apps: ask Windows itself. Going through explorer.exe starts a second Explorer just to pass this on.
            if (Target == "explorer.exe" && Args.StartsWith("shell:AppsFolder\\"))
            {
                try { StoreApps.Start(Args.Substring(17)); return; }
                catch (Exception e) { DockApp.Log("Could not start " + Args + " directly: " + e.Message); }
            }
            ProcessStartInfo i = new ProcessStartInfo(Target, Args);
            i.UseShellExecute = true;
            i.WorkingDirectory = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            using (Process p = Process.Start(i)) { }
        }
        catch (Exception e) { DockApp.Log("Could not start " + Target + ": " + e.Message); }
    }
}

static class StoreApps
{
    [ComImport, Guid("2e941141-7f97-4756-ba1d-9decde894a3d"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IApplicationActivationManager
    {
        void ActivateApplication([MarshalAs(UnmanagedType.LPWStr)] string id, [MarshalAs(UnmanagedType.LPWStr)] string args, uint options, out uint pid);
    }
    [ComImport, Guid("45BA127D-10A8-46EA-8AB7-56EA9078943C")] class ApplicationActivationManager { }

    public static void Start(string id)
    {
        IApplicationActivationManager m = (IApplicationActivationManager)new ApplicationActivationManager();
        uint pid;
        try { m.ActivateApplication(id, null, 0, out pid); }
        finally { Marshal.ReleaseComObject(m); }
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

    public static string Newest(string dir, string exe)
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

    public static string DefaultBrowser()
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
        DockApp.WriteLines(FilePath, pins.ConvertAll<string>(delegate(AppRef a) { return a.ToLine(); }));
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
    sealed class Cell { public object What; public int Length; public bool Split; }

    readonly DockController c;
    public readonly Screen Screen;
    readonly float k;
    readonly List<KeyValuePair<Rectangle, object>> zones = new List<KeyValuePair<Rectangle, object>>();
    readonly System.Windows.Forms.Timer slide = new System.Windows.Forms.Timer();
    object hover;
    string drawn = "";
    Rectangle body;      // the visible dock, on the screen
    Rectangle bd;        // the same inside the window
    Point home;          // where the window sits when the dock is out
    string edge;         // the side of the screen it is on
    bool upright;        // on the left or right: everything runs downwards
    float shown;         // 0 = away, 1 = out
    bool wanted;
    int edgeTicks, awayTicks;
    Point pressed;
    string dragged;      // the pinned app under the pressed mouse button
    bool dragging;
    public bool MenuOpen;

    public DockForm(DockController controller, Screen screen) : base("Win11MagicDock", false)
    {
        c = controller; Screen = screen; k = Draw.Scale(screen); TopMost = true;
        slide.Interval = 10;
        slide.Tick += delegate { Step(); };
        MouseDown += delegate(object s, MouseEventArgs e)
        {
            DockItem it = At(e.Location) as DockItem;
            pressed = e.Location; dragging = false;
            dragged = e.Button == MouseButtons.Left && it != null && it.Pinned ? it.App.Key : null;
        };
        MouseMove += OnMove;
        MouseLeave += delegate { SetHover(null); };
        MouseUp += OnClick;
        MouseWheel += delegate(object s, MouseEventArgs e) { if ((At(e.Location) as string ?? "").StartsWith("media")) c.Key(e.Delta > 0 ? (byte)0xAF : (byte)0xAE); };
        AllowDrop = true;
        DragEnter += delegate(object s, DragEventArgs e) { e.Effect = Dropped(e.Data).Count > 0 ? (e.AllowedEffect & DragDropEffects.Link) != 0 ? DragDropEffects.Link : e.AllowedEffect & DragDropEffects.Copy : DragDropEffects.None; };
        DragDrop += delegate(object s, DragEventArgs e) { foreach (string path in Dropped(e.Data)) c.AddPin(AppRef.FromAnything(path)); };
    }

    static List<string> Dropped(IDataObject d)
    {
        List<string> r = new List<string>();
        string[] files = d.GetData(DataFormats.FileDrop) as string[];
        string text = d.GetData(DataFormats.UnicodeText) as string;
        if (files != null) r.AddRange(files);
        else if (text != null && Regex.IsMatch(text.Trim(), "^https?://\\S+$")) r.Add(text.Trim());
        return r;
    }

    int S(float v) { return (int)Math.Round(v * k); }
    object At(Point p) { foreach (KeyValuePair<Rectangle, object> z in zones) if (z.Key.Contains(p)) return z.Value; return null; }
    static string Id(object o) { DockItem i = o as DockItem; return i != null ? i.App.Key : o == null ? "" : o.ToString(); }
    void SetHover(object o) { if (Id(o) != Id(hover)) { hover = o; Redraw(); } }
    public void Restyle() { drawn = ""; Redraw(); }

    // Drag a pinned app along the dock to give it another place
    void OnMove(object sender, MouseEventArgs e)
    {
        if (dragged != null && !dragging && Math.Abs(e.X - pressed.X) + Math.Abs(e.Y - pressed.Y) > S(8)) dragging = true;
        if (!dragging) { SetHover(At(e.Location)); return; }
        // Anywhere beside the dock counts too, as long as it is at the height of another pinned app
        DockItem over = At(upright ? new Point(bd.X + bd.Width / 2, e.Y) : new Point(e.X, bd.Y + bd.Height / 2)) as DockItem;
        if (over != null && over.Pinned && over.App.Key != dragged) c.MovePin(dragged, over.App.Key);
    }

    // What this dock shows: on request without the apps that aren't pinned, or without the windows of other screens
    List<DockItem> View()
    {
        bool open = c.Settings.On("open-apps"), here = c.Settings.On("this-screen");
        List<DockItem> r = new List<DockItem>();
        foreach (DockItem i in c.Items)
        {
            DockItem n = new DockItem();
            n.App = i.App; n.Pinned = i.Pinned;
            foreach (AppWindow w in i.Windows) if (!here || w.Minimised || Screen.FromRectangle(w.Rect).Equals(Screen)) n.Windows.Add(w);
            if (n.Pinned || (open && n.Windows.Count > 0)) r.Add(n);
        }
        return r;
    }

    public void Redraw()
    {
        List<DockItem> items = View();
        StringBuilder sig = new StringBuilder(Id(hover)).Append('|').Append(c.ThemeVersion).Append('|').Append(Screen.WorkingArea);
        foreach (DockItem i in items) sig.Append('|').Append(i.App.Key).Append(i.App.Name).Append(i.App.Icon).Append(i.Pinned).Append(i.Windows.Count).Append(i.Windows.Exists(c.IsFocused));
        if (c.Settings.On("music")) sig.Append('|').Append(c.Media.Title).Append(c.Media.Artist).Append(c.Media.Playing);
        if (c.Settings.On("clock")) sig.Append('|').Append(DateTime.Now.ToString("yyyyMMddHHmm"));
        if (sig.ToString() == drawn) return;
        drawn = sig.ToString();
        Render(items);
        if (shown > 0) Place();
    }

    // From a place along the dock and one across it to a rectangle in the window
    Rectangle Box(int along, int across, int length, int thickness)
    {
        return upright ? new Rectangle(bd.X + across, bd.Y + along, thickness, length) : new Rectangle(bd.X + along, bd.Y + across, length, thickness);
    }

    void Render(List<DockItem> items)
    {
        DockTheme t = c.Theme;
        DockSettings s = c.Settings;
        edge = s.Get("edge");
        upright = edge == "left" || edge == "right";
        bool far = edge == "bottom" || edge == "right";    // the edge of the screen is on the far side of "across"
        int gap = S(s.Num("gap")), pad = S(s.Num("padding")), sep = s.On("lines") ? S(9) + gap : 0, margin = S(s.Num("margin"));
        int icon = S(s.Num("size"));

        List<Cell> cells = new List<Cell>();
        int pinned = items.FindAll(delegate(DockItem i) { return i.Pinned; }).Count;
        if (s.On("launcher") || (items.Count == 0 && !s.On("clock"))) Add(cells, "start", 0, false);
        for (int i = 0; i < items.Count; i++) Add(cells, items[i], 0, i == 0 || i == pinned);
        if (s.On("clock")) Add(cells, "clock", upright ? S(40) : S(78), true);
        if (s.On("music") && c.Media.App != null) Add(cells, "media", upright ? S(126) : S(236), true);
        int fix = pad * 2 - gap, icons = 0;
        foreach (Cell cell in cells) { if (cell.Length == 0) icons++; else fix += cell.Length + gap; if (cell.Split) fix += sep; }
        Rectangle wa = Screen.WorkingArea;
        int side = upright ? wa.Height : wa.Width, room = (int)(side * .94) - fix;
        if (icons > 0 && (icon + gap) * icons > room) icon = Math.Max(S(20), room / icons - gap);    // many apps: smaller icons
        int length = fix + (icon + gap) * icons, thick = icon + pad * 2, grow = icon * s.Num("zoom") / 100;
        int whole = s.On("stretch") ? Math.Max(length, side - margin * 2) : length;

        // The window is larger than the dock, for the names and for icons that grow
        int beside = (upright ? S(250) : S(38)) + Math.Max(0, grow - pad), ends = upright ? S(20) : S(90);
        bd = upright ? new Rectangle(far ? beside : 0, ends, thick, whole) : new Rectangle(ends, far ? beside : 0, whole, thick);
        Bitmap b = new Bitmap(upright ? thick + beside : whole + ends * 2, upright ? whole + ends * 2 : thick + beside, PixelFormat.Format32bppPArgb);
        zones.Clear();
        using (Graphics g = Graphics.FromImage(b))
        using (Font glyph = Draw.Icon(icon * .5f)) using (Font small = Draw.Ui(S(11.5f), false))
        {
            Draw.Prepare(g);
            RectangleF line = new RectangleF(bd.X + .5f, bd.Y + .5f, bd.Width - 1, bd.Height - 1);
            Draw.Fill(g, line, S(s.Num("corner")), Color.FromArgb(255 * s.Num("opacity") / 100, t.Bg));
            if (s.On("border")) Draw.Line(g, line, S(s.Num("corner")), t.Border, 1);
            string align = s.Get("align");
            int at = pad + (align == "start" ? 0 : align == "end" ? whole - length : (whole - length) / 2), mid = (thick - icon) / 2;
            DockItem hot = null;
            int hotAt = 0;
            foreach (Cell cell in cells)
            {
                int size = cell.Length == 0 ? icon : cell.Length;
                if (cell.Split && sep > 0)
                {
                    using (SolidBrush brush = new SolidBrush(t.Hover)) g.FillRectangle(brush, Box(at + (sep - gap) / 2, thick / 4, Math.Max(1, S(1)), thick / 2));
                    at += sep;
                }
                DockItem it = cell.What as DockItem;
                if (it != null)
                {
                    if (Id(hover) == it.App.Key) { hot = it; hotAt = at; }    // last, over its neighbours
                    else PaintItem(g, t, it, at, mid, icon, thick, far, 0, 0);
                }
                else if ((string)cell.What == "start")
                {
                    Rectangle r = Box(at, mid, icon, icon);
                    Draw.Fill(g, r, S(12), Id(hover) == "start" ? t.Hover : t.Bg2);
                    Draw.Text(g, "\U000F003B", glyph, t.Accent, r, StringAlignment.Center);
                }
                else if ((string)cell.What == "clock") PaintClock(g, t, Box(at, 0, size, thick), icon);
                else PaintMedia(g, t, at, size, thick);
                zones.Add(new KeyValuePair<Rectangle, object>(Box(at - gap / 2, 0, size + gap, thick), cell.What));
                at += size + gap;
            }
            if (hot != null)
            {
                PaintItem(g, t, hot, hotAt, mid, icon, thick, far, grow, grow > 0 ? 0 : S(3));
                if (s.On("names") && !dragging) Label(g, t, small, hot.App.Name, Box(hotAt, 0, icon, thick), Math.Max(0, grow - pad), b.Size);
            }
            zones.Add(new KeyValuePair<Rectangle, object>(bd, "body"));
        }
        int from = Start(s.Get("align"), side, whole, margin);
        body = upright ? new Rectangle(far ? wa.Right - margin - thick : wa.X + margin, wa.Y + from, thick, whole)
                       : new Rectangle(wa.X + from, far ? wa.Bottom - margin - thick : wa.Y + margin, whole, thick);
        home = new Point(body.X - bd.X, body.Y - bd.Y);
        Bitmap before = picture;
        picture = b;
        if (before != null) before.Dispose();
    }
    static int Start(string align, int side, int whole, int margin) { return align == "start" ? margin : align == "end" ? side - whole - margin : (side - whole) / 2; }
    static void Add(List<Cell> cells, object what, int length, bool split)
    {
        Cell n = new Cell();
        n.What = what; n.Length = length; n.Split = split && cells.Count > 0;
        cells.Add(n);
    }

    void PaintItem(Graphics g, DockTheme t, DockItem it, int at, int mid, int icon, int thick, bool far, int grow, int lift)
    {
        bool hot = grow > 0 || lift > 0, focus = it.Windows.Exists(c.IsFocused);
        Rectangle r = Box(at - grow / 2, far ? mid - grow - lift : mid + lift, icon + grow, icon + grow);
        if (hot || focus) Draw.Fill(g, RectangleF.Inflate(r, S(3), S(3)), S(12), Color.FromArgb(hot ? 150 : 90, t.Hover));
        AppIcons.Paint(g, it.App, r, t);
        if (!c.Settings.On("dots")) return;
        int dots = Math.Min(3, it.Windows.Count), y = far ? thick - S(8) : S(4), middle = at + icon / 2;
        if (focus) Draw.Fill(g, Box(middle - S(9), y, S(18), S(4)), S(2), t.Accent);
        else for (int d = 0; d < dots; d++) Draw.Fill(g, Box((int)(middle - S(2) - (dots - 1) * S(3.5f) + d * S(7)), y, S(4), S(4)), S(2), t.Sub);
    }

    void PaintClock(Graphics g, DockTheme t, Rectangle r, int icon)
    {
        DateTime now = DateTime.Now;
        string time = c.Time(now);
        float half = Math.Min(S(20), r.Height / 2f), y = r.Y + r.Height / 2f - half;
        using (Font big = Draw.Ui(upright ? Math.Min(S(17), r.Width * .3f) : Math.Min(S(17), half * .9f), true)) using (Font small = Draw.Ui(Math.Min(S(11.5f), half * .62f), false))
        {
            if (upright)    // hours over minutes
            {
                Match m = Regex.Match(time, "^(\\d+)\\D(\\d+)");
                Draw.Text(g, m.Groups[1].Value, big, t.Fg, new RectangleF(r.X, y, r.Width, half), StringAlignment.Center);
                Draw.Text(g, m.Groups[2].Value, big, t.Accent, new RectangleF(r.X, y + half, r.Width, half), StringAlignment.Center);
                return;
            }
            Draw.Text(g, time, big, t.Fg, new RectangleF(r.X, y, r.Width, half), StringAlignment.Center);
            Draw.Text(g, now.ToString("ddd d MMM"), small, t.Sub, new RectangleF(r.X, y + half, r.Width, half), StringAlignment.Center);
        }
    }

    void PaintMedia(Graphics g, DockTheme t, int at, int length, int thick)
    {
        string[] ids = { "media-prev", "media-play", "media-next" }, glyphs = { "\U000F04AE", c.Media.Playing ? "\U000F03E4" : "\U000F040A", "\U000F04AD" };
        int high = Math.Min(S(48), thick - S(8)), off = (thick - high) / 2, art = Math.Min(S(32), high - S(8)), button = Math.Min(S(26), high);
        Rectangle box = Box(at, off, length, high);
        Draw.Fill(g, box, Math.Min(S(12), high / 3), t.Bg2);
        AppIcons.Paint(g, c.Media.App, Box(at + S(7), off + (high - art) / 2, art, art), t);
        if (!upright)
        {
            float line = Math.Min(S(18), high / 2f - 2);
            RectangleF words = new RectangleF(box.X + art + S(14), box.Y + high / 2f - line, length - art - S(14) - S(84), line);
            bool artist = c.Media.Artist.Length > 0;
            if (!artist) words.Y += line / 2;
            using (Font bold = Draw.Ui(Math.Min(S(13), line * .75f), true)) using (Font small = Draw.Ui(Math.Min(S(11.5f), line * .66f), false))
            {
                Draw.Text(g, c.Media.Title, bold, t.Fg, words, StringAlignment.Near);
                if (artist) Draw.Text(g, c.Media.Artist, small, t.Sub, new RectangleF(words.X, words.Bottom, words.Width, line), StringAlignment.Near);
            }
        }
        using (Font ctl = Draw.Icon(button * .62f))
            for (int i = 0; i < 3; i++)
            {
                Rectangle r = Box(at + length - S(82) + i * S(26), off + (high - button) / 2, S(26), button);
                if (Id(hover) == ids[i]) Draw.Fill(g, r, S(7), t.Hover);
                Draw.Text(g, glyphs[i], ctl, t.Fg, r, StringAlignment.Center);
                zones.Add(new KeyValuePair<Rectangle, object>(r, ids[i]));
            }
    }

    void Label(Graphics g, DockTheme t, Font f, string text, Rectangle of, int past, Size room)
    {
        float w = Math.Min(S(240), g.MeasureString(text, f).Width + S(18)), h = S(26), x = of.X + of.Width / 2f - w / 2, y = of.Y + of.Height / 2f - h / 2;
        if (edge == "bottom") y = bd.Y - past - S(9) - h;
        else if (edge == "top") y = bd.Bottom + past + S(9);
        else if (edge == "left") x = bd.Right + past + S(8);
        else x = bd.X - past - S(8) - w;
        RectangleF r = new RectangleF(Math.Max(0, Math.Min(room.Width - w - 1, x)), Math.Max(0, Math.Min(room.Height - h - 1, y)), w, h);
        Draw.Fill(g, r, S(8), t.Bg); Draw.Line(g, r, S(8), t.Border, 1);
        Draw.Text(g, text, f, t.Fg, r, StringAlignment.Center);
    }

    // Is the mouse resting on the edge of the screen, or on the line where the bar ends?
    bool AtEdge(Point m)
    {
        Rectangle b = Screen.Bounds, wa = Screen.WorkingArea;
        if (!b.Contains(m) || (upright ? m.Y < body.Y || m.Y > body.Bottom : m.X < body.X || m.X > body.Right)) return false;
        if (edge == "bottom") return m.Y >= wa.Bottom - 2;
        if (edge == "top") return wa.Y == b.Y ? m.Y <= b.Y + 1 : Math.Abs(m.Y - wa.Y) <= 3;
        if (edge == "left") return wa.X == b.X ? m.X <= b.X + 1 : Math.Abs(m.X - wa.X) <= 3;
        return wa.Right == b.Right ? m.X >= b.Right - 2 : Math.Abs(m.X - wa.Right) <= 3;
    }

    // Called about 12 times a second: should the dock be out?
    public void Check(Point mouse, bool button)
    {
        if (picture == null) return;
        Rectangle b = Screen.Bounds, reach = Rectangle.Inflate(body, S(10), S(12));
        // Up to the edge of the screen
        if (edge == "bottom") reach.Height = b.Bottom - reach.Y;
        else if (edge == "top") reach = Rectangle.FromLTRB(reach.X, b.Y, reach.Right, reach.Bottom);
        else if (edge == "left") reach = Rectangle.FromLTRB(b.X, reach.Y, reach.Right, reach.Bottom);
        else reach.Width = b.Right - reach.X;
        bool covered = false, full = false;
        foreach (AppWindow w in c.List.Windows)
        {
            if (w.Minimised || w.OtherWorkspace) continue;
            if (w.Rect.IntersectsWith(body)) covered = true;
            if (w.FullScreen && w.Rect.Contains(b)) full = true;
        }
        string hide = c.Settings.Get("hide");
        bool over = shown > 0 && reach.Contains(mouse);
        edgeTicks = !button && !full && AtEdge(mouse) ? edgeTicks + 1 : 0;
        bool free = hide == "never" ? !full : hide == "smart" && !covered;
        bool want = free || MenuOpen || c.SettingsOpen || dragging || (over && !full) || edgeTicks > c.Settings.Num("delay") / 81;
        awayTicks = want ? 0 : awayTicks + 1;
        if (want && !wanted) { wanted = true; slide.Start(); }
        else if (!want && wanted && awayTicks >= 4) { wanted = false; slide.Start(); }
    }

    public void HideNow() { slide.Stop(); wanted = false; shown = 0; hover = null; dragged = null; dragging = false; if (Visible) Hide(); }

    void Step()
    {
        string speed = c.Settings.Get("speed");
        float step = speed == "off" ? 1 : speed == "fast" ? .25f : speed == "slow" ? .06f : .12f;
        shown = Math.Max(0, Math.Min(1, shown + (wanted ? step : -step)));
        if (shown > 0 && !Visible) { Place(); Show(); Native.SetWindowPos(Handle, (IntPtr)(-1), 0, 0, 0, 0, 0x13); }
        Place();
        if (shown <= 0) { slide.Stop(); SetHover(null); Hide(); }
        else if (shown >= 1) slide.Stop();
    }
    void Place()
    {
        float e = 1 - (1 - shown) * (1 - shown);
        int off = (int)((1 - e) * S(28));
        if (edge == "top" || edge == "left") off = -off;
        Present(upright ? new Point(home.X + off, home.Y) : new Point(home.X, home.Y + off), (byte)(255 * e));
    }

    void OnClick(object sender, MouseEventArgs e)
    {
        bool moved = dragging;
        dragged = null; dragging = false;
        if (moved) { c.SavePins(); Restyle(); return; }
        object what = At(e.Location);
        DockItem it = what as DockItem;
        if (e.Button == MouseButtons.Right) { ShowMenu(it); return; }
        if (it != null)
        {
            if (e.Button == MouseButtons.Middle && it.Windows.Count > 0 && c.Settings.Get("middle") == "close") { CloseAll(it); return; }
            if (e.Button == MouseButtons.Middle || it.Windows.Count == 0) { it.App.Start(); return; }
            int at = it.Windows.FindIndex(c.IsFocused);
            if (at >= 0 && it.Windows.Count == 1) { Native.ShowWindowAsync(it.Windows[0].Handle, 6); return; }
            c.Focus(it.Windows[(at + 1) % it.Windows.Count]);
            return;
        }
        string id = what as string;
        if (id == "start") c.RunTool("Launcher", "");
        else if (id == "clock") c.RunTool("QuickSettings", "");
        else if (id == "media-prev") c.Key(0xB1);
        else if (id == "media-play") c.Key(0xB3);
        else if (id == "media-next") c.Key(0xB0);
        else if (id == "media" && c.Media.App != null)
        {
            AppWindow w = c.List.Windows.Find(delegate(AppWindow x) { return x.App.Key == c.Media.App.Key; });
            if (w != null) c.Focus(w);
        }
    }
    static void CloseAll(DockItem it) { foreach (AppWindow w in it.Windows) Native.PostMessage(w.Handle, 0x10, IntPtr.Zero, IntPtr.Zero); }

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
            if (it.Pinned) Add(m, "Name, icon and order\u2026", false, delegate { c.OpenSettings("Apps"); });
            if (it.Windows.Count > 0) Add(m, it.Windows.Count > 1 ? "Close all windows" : "Close", false, delegate { CloseAll(it); });
        }
        else
        {
            Add(m, "Dock settings\u2026", false, delegate { c.OpenSettings(null); });
            Add(m, "Add an app\u2026", false, delegate { c.OpenSettings("Add"); });
            m.Items.Add(new ToolStripSeparator());
            string hide = c.Settings.Get("hide");
            Add(m, "Hide when a window covers it", hide == "smart", delegate { c.Change("hide", "smart"); });
            Add(m, "Always hide", hide == "always", delegate { c.Change("hide", "always"); });
            Add(m, "Never hide", hide == "never", delegate { c.Change("hide", "never"); });
            m.Items.Add(new ToolStripSeparator());
            Add(m, "Themes", false, delegate { c.RunTool("Themes", ""); });
            Add(m, "System menu", false, delegate { c.RunTool("Menu", ""); });
        }
        MenuOpen = true;
        m.Closed += delegate { MenuOpen = false; BeginInvoke((MethodInvoker)delegate { m.Dispose(); }); };
        Native.SetForegroundWindow(Handle);    // so a click elsewhere closes the menu
        Point p = Cursor.Position;
        if (edge == "bottom") m.Show(new Point(p.X, body.Y - S(6)), ToolStripDropDownDirection.AboveRight);
        else if (edge == "top") m.Show(new Point(p.X, body.Bottom + S(6)), ToolStripDropDownDirection.BelowRight);
        else if (edge == "left") m.Show(new Point(body.Right + S(6), p.Y), ToolStripDropDownDirection.BelowRight);
        else m.Show(new Point(body.X - S(6), p.Y), ToolStripDropDownDirection.BelowLeft);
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

// The settings window: everything in DockSettings and the pinned apps, applied to the dock while you change it.
// Mouse, or keyboard: up and down choose a row, left and right change it, Enter opens it, Ctrl+Tab goes to the next page.
sealed class SettingsForm : Form
{
    sealed class Row { public string Kind, Key, Label, Hint = "", Unit = ""; public string[] Values, Names; public Action[] Clicks; public AppRef App; }
    sealed class Hit { public Rectangle Area; public string Id; public Action Click; public Row Slider; }

    static readonly string[] Pages = { "Apps", "Look", "Place", "Contents", "Behaviour", "Widgets", "More" };
    static readonly string[] Glyphs = { "\U000F003B", "\U000F03D8", "\U000F0379", "\U000F0279", "\U000F0493", "\U000F0954", "\U000F01D8" };
    readonly DockController c;
    readonly float k;
    readonly List<Hit> hits = new List<Hit>();
    List<Row> rows = new List<Row>();
    string page = "Apps", hover = "";
    int chosen = -1, scroll, tall;
    Row sliding;
    string dragged;     // key of the pin that is being moved
    Dictionary<string, string> undo;

    public SettingsForm(DockController controller)
    {
        c = controller;
        Screen s = Screen.FromPoint(Cursor.Position);
        k = Draw.Scale(s);
        Text = "Dock settings";
        AutoScaleMode = AutoScaleMode.None; DoubleBuffered = true; KeyPreview = true; StartPosition = FormStartPosition.Manual;
        FormBorderStyle = FormBorderStyle.FixedSingle; MaximizeBox = false;
        ClientSize = new Size(S(820), Math.Min(S(640), s.WorkingArea.Height - S(80)));
        Location = new Point(s.WorkingArea.X + (s.WorkingArea.Width - Width) / 2, s.WorkingArea.Y + (s.WorkingArea.Height - Height) / 2);
        try { Icon = System.Drawing.Icon.ExtractAssociatedIcon(Application.ExecutablePath); } catch { }
        Build();
    }
    int S(float v) { return (int)Math.Round(v * k); }

    protected override void OnHandleCreated(EventArgs e) { base.OnHandleCreated(e); DarkTitle(this, c.Theme); }
    public static void DarkTitle(Form f, DockTheme t)
    {
        int dark = t.Bg.GetBrightness() < .5f ? 1 : 0, colour = ColorTranslator.ToWin32(t.Bg);
        Native.DwmSetWindowAttribute(f.Handle, 20, ref dark, 4);
        Native.DwmSetWindowAttribute(f.Handle, 35, ref colour, 4);    // the title bar like the rest of the window
    }

    public void Go(string to)
    {
        if (to == "Add") { Go("Apps"); BeginInvoke((MethodInvoker)AddApp); return; }
        if (to != null) page = to;
        chosen = -1; scroll = 0;
        Build();
    }

    // The dock or the theme changed
    public void Sync() { Build(); DarkTitle(this, c.Theme); }

    // ---- What is on each page
    Row Add(string kind, string key, string label, string hint) { Row r = new Row(); r.Kind = kind; r.Key = key; r.Label = label; r.Hint = hint; rows.Add(r); return r; }
    void Switch(string key, string label, string hint) { Add("switch", key, label, hint); }
    void Slider(string key, string label, string hint, string unit) { Add("slider", key, label, hint).Unit = unit; }
    void Choice(string key, string label, string hint, string values, string names) { Row r = Add("choice", key, label, hint); r.Values = values.Split('|'); r.Names = names.Split('|'); }
    void Buttons(string label, string hint, string names, params Action[] clicks) { Row r = Add("buttons", label, label, hint); r.Names = names.Split('|'); r.Clicks = clicks; }

    void Build()
    {
        rows = new List<Row>();
        if (page == "Apps")
        {
            Buttons("Add to the dock", "Or drop files, folders and links on the dock itself", "App|File|Folder|Website", AddApp, AddFile, AddFolder, AddSite);
            foreach (AppRef a in c.Pinned) Add("pin", a.Key, a.Name, "").App = a;
        }
        else if (page == "Look")
        {
            Slider("size", "Icon size", "", " px");
            Slider("gap", "Space between icons", "", " px");
            Slider("padding", "Space around icons", "", " px");
            Slider("corner", "Round corners", "", " px");
            Slider("opacity", "Opacity", "", " %");
            Slider("zoom", "Grow under the mouse", "", " %");
            Switch("stretch", "Fill the whole edge", "A bar instead of a floating dock");
            Switch("border", "Border", "");
            Switch("lines", "Lines between groups", "");
            Switch("dots", "Dots under open apps", "");
            Switch("names", "Names under the mouse", "");
            Add("colour", "background", "Background", "Follows your theme unless you pick one");
            Add("colour", "accent", "Accent", "");
            Add("colour", "text", "Text", "");
        }
        else if (page == "Place")
        {
            Choice("edge", "Side of the screen", "", "bottom|top|left|right", "Bottom|Top|Left|Right");
            Choice("align", "Position on that side", "", "start|center|end", c.Settings.Get("edge") == "left" || c.Settings.Get("edge") == "right" ? "Top|Centre|Bottom" : "Left|Centre|Right");
            Slider("margin", "Distance from the edge", "", " px");
            string values = "all|main", names = "Every|Main", hint = "";
            foreach (Screen s in Screen.AllScreens)
            {
                string n = DockController.Number(s);
                values += "|" + n; names += "|" + n;
                hint += (hint.Length > 0 ? ", " : "") + n + ": " + s.Bounds.Width + "\u00D7" + s.Bounds.Height + (s.Primary ? " (main)" : "");
            }
            Choice("screen", "Screen", hint, values, names);
        }
        else if (page == "Contents")
        {
            Switch("launcher", "Launcher button", "");
            Switch("open-apps", "Open apps that aren't pinned", "");
            Switch("this-screen", "Only windows on the same screen", "Each dock shows what is open on its own screen");
            Switch("clock", "Clock", "");
            Switch("music", "Music controls", "While something is playing");
            Choice("hours", "Time", "Also for the desktop clock", "windows|12|24", "As in Windows|12 hours|24 hours");
        }
        else if (page == "Behaviour")
        {
            Choice("hide", "Hide the dock", "The mouse on the edge of the screen brings it back", "smart|always|never", "When covered|Always|Never");
            Slider("delay", "Wait before it comes out", "", " ms");
            Choice("speed", "Animation", "", "off|slow|normal|fast", "Off|Slow|Normal|Fast");
            Choice("middle", "Middle click on an app", "", "new|close", "New window|Close");
        }
        else if (page == "Widgets")
        {
            Switch("widgets", "Desktop widgets", "");
            Switch("widget-clock", "Clock and date", "");
            Switch("widget-system", "Processor and memory", "");
            Choice("widget-corner", "Corner", "", "top-left|top-right|bottom-left|bottom-right", "Top left|Top right|Bottom left|Bottom right");
            Slider("widget-size", "Size", "", " %");
        }
        else
        {
            Switch("dock", "Dock", "");
            Switch("switcher", "Our Alt+Tab", "");
            Switch("explorer", "Explorer only with its shortcut", "Folders from other programs open in the Files app");
            Buttons("Shortcut for Explorer", "Now " + c.Settings.Get("explorer-key"), "Change", ChangeKey);
            Buttons("Standard settings", "Keeps your pinned apps", undo == null ? "Reset" : "Undo reset", Reset);
        }
        Invalidate();
    }

    void Set(string key, string value)
    {
        if (c.Settings.Get(key) == value) return;
        c.Change(key, value);
        Build();
    }
    void Reset()
    {
        Dictionary<string, string> before = c.Settings.Copy();
        c.Settings.Replace(undo ?? new Dictionary<string, string>());
        undo = undo == null ? before : null;
        c.Changed(true);
        Build();
    }
    void ChangeKey()
    {
        string v = Prompt.Ask(this, c.Theme, k, "Shortcut for Explorer", "For example win+s or ctrl+alt+e", c.Settings.Get("explorer-key"));
        if (v == null) return;
        v = v.Replace(" ", "").ToLowerInvariant();
        if (HotKey.Parse(v) != null) Set("explorer-key", v);
        else MessageBox.Show(this, "That can't be a shortcut. It needs Win, Ctrl or Alt and one more key.", Text);
    }

    void AddApp() { using (AppPicker p = new AppPicker(c.Theme, k)) if (p.ShowDialog(this) == DialogResult.OK && p.Picked != null) { c.AddPin(p.Picked); Build(); } }
    void AddFile() { using (OpenFileDialog d = new OpenFileDialog()) { d.Title = "Add to the dock"; d.DereferenceLinks = false; if (d.ShowDialog(this) == DialogResult.OK) { c.AddPin(AppRef.FromAnything(d.FileName)); Build(); } } }
    void AddFolder() { using (FolderBrowserDialog d = new FolderBrowserDialog()) if (d.ShowDialog(this) == DialogResult.OK) { c.AddPin(AppRef.FromAnything(d.SelectedPath)); Build(); } }
    void AddSite()
    {
        string v = Prompt.Ask(this, c.Theme, k, "Add a website", "Its address", "https://");
        if (v == null || v.Trim().Length < 4 || v.Trim() == "https://") return;
        v = v.Trim();
        c.AddPin(AppRef.FromAnything(Regex.IsMatch(v, "^https?://", RegexOptions.IgnoreCase) ? v : "https://" + v));
        Build();
    }
    void Rename(AppRef a)
    {
        string v = Prompt.Ask(this, c.Theme, k, "Name in the dock", "", a.Name);
        if (v == null || v.Trim().Length == 0) return;
        a.Name = v.Trim().Replace("\t", " ");
        c.SavePins(); Build();
    }
    void PickIcon(AppRef a)
    {
        if (a.Icon != null) { a.Icon = null; c.SavePins(); Build(); return; }    // back to its own
        using (OpenFileDialog d = new OpenFileDialog())
        {
            d.Title = "Picture for " + a.Name;
            d.Filter = "Pictures and programs|*.png;*.ico;*.jpg;*.jpeg;*.bmp;*.exe|All files|*.*";
            if (d.ShowDialog(this) != DialogResult.OK) return;
            a.Icon = d.FileName;
            c.SavePins(); Build();
        }
    }
    void PickColour(string key, Color now)
    {
        using (ColorDialog d = new ColorDialog())
        {
            d.FullOpen = true; d.Color = now;
            if (d.ShowDialog(this) == DialogResult.OK) Set(key, "#" + (d.Color.ToArgb() & 0xFFFFFF).ToString("x6"));
        }
    }

    // ---- Drawing
    int Left0 { get { return S(204); } }
    int RowHeight { get { return S(52); } }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        DockTheme t = c.Theme;
        hits.Clear();
        g.Clear(t.Bg);
        Draw.Prepare(g);
        using (Font text = Draw.Ui(S(14), false)) using (Font bold = Draw.Ui(S(14), true)) using (Font small = Draw.Ui(S(12), false)) using (Font title = Draw.Ui(S(22), true)) using (Font icon = Draw.Icon(S(17)))
        {
            // The rows first; the title and the pages at the side cover what has scrolled away
            int top = S(72), right = ClientSize.Width - S(26), y = top - scroll;
            for (int i = 0; i < rows.Count; i++, y += RowHeight)
            {
                if (y > ClientSize.Height || y + RowHeight < top) continue;
                Rectangle r = new Rectangle(Left0, y, right - Left0, RowHeight - S(6));
                if (i == chosen || rows[i].Key == dragged) Draw.Line(g, r, S(10), t.Accent, S(1.5f));
                PaintRow(g, t, rows[i], r, text, small, icon);
            }
            tall = Math.Max(0, rows.Count * RowHeight + top + S(10) - ClientSize.Height);
            using (SolidBrush b = new SolidBrush(t.Bg)) g.FillRectangle(b, Left0 - S(4), 0, ClientSize.Width, top - S(4));
            Draw.Text(g, page, title, t.Fg, new RectangleF(Left0, S(20), S(400), S(36)), StringAlignment.Near);
            hits.RemoveAll(delegate(Hit h) { return h.Area.Bottom <= top; });
            if (tall > 0)
            {
                float area = ClientSize.Height - top - S(10), bar = area * area / (area + tall);
                Draw.Fill(g, new RectangleF(ClientSize.Width - S(12), top + (area - bar) * scroll / tall, S(4), bar), S(2), t.Hover);
            }
            using (SolidBrush b = new SolidBrush(t.Bg2)) g.FillRectangle(b, 0, 0, S(184), ClientSize.Height);
            for (int i = 0; i < Pages.Length; i++)
            {
                string p = Pages[i];
                Rectangle r = new Rectangle(S(12), S(20) + i * S(44), S(160), S(38));
                if (p == page || hover == "page-" + p) Draw.Fill(g, r, S(10), p == page ? t.Hover : t.Border);
                Draw.Text(g, Glyphs[i], icon, p == page ? t.Accent : t.Sub, new RectangleF(r.X + S(8), r.Y, S(26), r.Height), StringAlignment.Center);
                Draw.Text(g, p, p == page ? bold : text, t.Fg, new RectangleF(r.X + S(42), r.Y, r.Width - S(44), r.Height), StringAlignment.Near);
                Clickable(r, "page-" + p, delegate { Go(p); });
            }
        }
    }

    void Clickable(Rectangle r, string id, Action what) { Hit h = new Hit(); h.Area = r; h.Id = id; h.Click = what; hits.Add(h); }

    void PaintRow(Graphics g, DockTheme t, Row r, Rectangle at, Font text, Font small, Font icon)
    {
        Draw.Fill(g, at, S(10), t.Bg2);
        DockSettings s = c.Settings;
        int x = at.X + S(14), end = at.Right - S(12), mid = at.Y + at.Height / 2;
        if (r.Kind == "pin")
        {
            AppIcons.Paint(g, r.App, new RectangleF(x, mid - S(14), S(28), S(28)), t);
            AppRef a = r.App;
            string[] glyphs = { "\U000F0156", a.Icon == null ? "\U000F02E9" : "\U000F054C", "\U000F03EB", "\U000F0140", "\U000F0143" }, tips = { "remove", "icon", "rename", "down", "up" };
            Action[] clicks = { delegate { c.TogglePin(a); Build(); }, delegate { PickIcon(a); }, delegate { Rename(a); }, delegate { MoveBy(a, 1); }, delegate { MoveBy(a, -1); } };
            for (int i = 0; i < glyphs.Length; i++)
            {
                Rectangle b = new Rectangle(end - S(30) * (i + 1), mid - S(14), S(28), S(28));
                string id = tips[i] + a.Key;
                if (hover == id) Draw.Fill(g, b, S(7), t.Hover);
                Draw.Text(g, glyphs[i], icon, hover == id ? t.Fg : t.Sub, b, StringAlignment.Center);
                Clickable(b, id, clicks[i]);
            }
            string tip = "";
            if (hover.EndsWith(a.Key) && hover.Length > a.Key.Length)
            {
                string w = hover.Substring(0, hover.Length - a.Key.Length);
                tip = w == "remove" ? "Remove" : w == "rename" ? "Rename" : w == "icon" ? (a.Icon == null ? "Change icon" : "Its own icon") : w == "down" ? "Move down" : w == "up" ? "Move up" : "";
            }
            int buttons = end - S(156);
            Draw.Text(g, r.Label, text, t.Fg, new RectangleF(x + S(40), at.Y, buttons - S(100) - x - S(40), at.Height), StringAlignment.Near);
            Draw.Text(g, tip, small, t.Sub, new RectangleF(buttons - S(100), at.Y, S(96), at.Height), StringAlignment.Far);
            Clickable(at, "pin" + a.Key, null);
            return;
        }

        int from = end;    // where the control starts
        if (r.Kind == "switch")
        {
            bool on = s.On(r.Key);
            Rectangle b = new Rectangle(end - S(42), mid - S(12), S(42), S(24));
            Draw.Fill(g, b, S(12), on ? t.Accent : t.Hover);
            Draw.Fill(g, new RectangleF(on ? b.Right - S(21) : b.X + S(3), b.Y + S(3), S(18), S(18)), S(9), on ? t.Bg : t.Fg);
            from = b.X;
            Clickable(at, r.Key, delegate { Set(r.Key, on ? "off" : "on"); });
        }
        else if (r.Kind == "slider")
        {
            int min, max;
            DockSettings.Range(r.Key, out min, out max);
            Rectangle track = Track(at);
            float part = (s.Num(r.Key) - min) / (float)(max - min);
            Draw.Fill(g, new RectangleF(track.X, mid - S(2), track.Width, S(4)), S(2), t.Hover);
            if (part > 0) Draw.Fill(g, new RectangleF(track.X, mid - S(2), Math.Max(S(4), track.Width * part), S(4)), S(2), t.Accent);
            Draw.Fill(g, new RectangleF(track.X + track.Width * part - S(8), mid - S(8), S(16), S(16)), S(8), t.Fg);
            Draw.Text(g, s.Num(r.Key) + r.Unit, small, t.Sub, new RectangleF(track.Right + S(10), at.Y, end - track.Right - S(10), at.Height), StringAlignment.Far);
            from = track.X - S(12);
            Hit h = new Hit();
            h.Area = new Rectangle(track.X - S(10), at.Y, track.Width + S(20), at.Height); h.Id = r.Key; h.Slider = r;
            hits.Add(h);
        }
        else if (r.Kind == "colour")
        {
            Color now = r.Key == "background" ? t.Bg : r.Key == "accent" ? t.Accent : t.Fg;
            bool own = s.Get(r.Key) != "theme";
            string key = r.Key;
            from = Pill(g, t, small, "Own", end, mid, own, key + "own", delegate { PickColour(key, now); });
            from = Pill(g, t, small, "Theme", from - S(6), mid, !own, key + "theme", delegate { Set(key, "theme"); });
            RectangleF b = new RectangleF(from - S(36), mid - S(12), S(24), S(24));
            Draw.Fill(g, b, S(12), now); Draw.Line(g, b, S(12), t.Sub, 1);
            from -= S(40);
        }
        else
            for (int i = r.Names.Length - 1; i >= 0; i--)
            {
                bool on = r.Kind == "choice" && s.Get(r.Key) == r.Values[i];
                int one = i;
                Action click = delegate { Set(r.Key, r.Values[one]); };
                if (r.Kind != "choice") click = r.Clicks[i];
                from = Pill(g, t, small, r.Names[i], from - (i < r.Names.Length - 1 ? S(6) : 0), mid, on, r.Key + i, click);
            }

        RectangleF words = new RectangleF(x, at.Y + (r.Hint.Length > 0 ? S(4) : 0), Math.Max(10, from - x - S(10)), r.Hint.Length > 0 ? S(22) : at.Height);
        Draw.Text(g, r.Label, text, t.Fg, words, StringAlignment.Near);
        if (r.Hint.Length > 0) Draw.Text(g, r.Hint, small, t.Sub, new RectangleF(x, words.Bottom - S(2), words.Width, S(18)), StringAlignment.Near);
    }

    Rectangle Track(Rectangle row) { return new Rectangle(row.Right - S(300), row.Y, S(212), row.Height); }

    // Returns its left side
    int Pill(Graphics g, DockTheme t, Font f, string text, int right, int mid, bool on, string id, Action click)
    {
        int w = (int)g.MeasureString(text, f).Width + S(18);
        Rectangle r = new Rectangle(right - w, mid - S(14), w, S(28));
        Draw.Fill(g, r, S(8), on ? t.Accent : hover == id ? t.Hover : t.Border);
        Draw.Text(g, text, f, on ? t.Bg : t.Fg, r, StringAlignment.Center);
        Clickable(r, id, click);
        return r.X;
    }

    // ---- Mouse and keyboard
    Hit At(Point p) { return hits.Find(delegate(Hit h) { return h.Area.Contains(p); }); }

    protected override void OnMouseDown(MouseEventArgs e)
    {
        base.OnMouseDown(e);
        Hit h = At(e.Location);
        if (e.Button != MouseButtons.Left || h == null) return;
        if (h.Slider != null) { sliding = h.Slider; Slide(e.X); }
        else if (h.Click == null && h.Id.StartsWith("pin")) { dragged = h.Id.Substring(3); Invalidate(); }
    }
    protected override void OnMouseMove(MouseEventArgs e)
    {
        base.OnMouseMove(e);
        if (sliding != null) { Slide(e.X); return; }
        if (dragged != null)
        {
            Hit over = hits.Find(delegate(Hit h) { return h.Click == null && h.Id.StartsWith("pin") && e.Y >= h.Area.Y && e.Y < h.Area.Bottom; });
            if (over != null && over.Id.Substring(3) != dragged) { c.MovePin(dragged, over.Id.Substring(3)); Build(); }
            return;
        }
        Hit now = At(e.Location);
        string id = now == null ? "" : now.Id;
        Cursor = now != null && now.Click != null ? Cursors.Hand : Cursors.Default;
        if (id != hover) { hover = id; Invalidate(); }
    }
    protected override void OnMouseUp(MouseEventArgs e)
    {
        base.OnMouseUp(e);
        if (sliding != null) { sliding = null; c.Changed(true); return; }
        if (dragged != null) { dragged = null; c.SavePins(); Invalidate(); return; }
        Hit h = At(e.Location);
        if (e.Button == MouseButtons.Left && h != null && h.Click != null) h.Click();
    }
    protected override void OnMouseLeave(EventArgs e) { base.OnMouseLeave(e); hover = ""; Invalidate(); }
    protected override void OnMouseWheel(MouseEventArgs e) { base.OnMouseWheel(e); ScrollTo(scroll - Math.Sign(e.Delta) * RowHeight); }
    void ScrollTo(int to) { scroll = Math.Max(0, Math.Min(tall, to)); Invalidate(); }

    void Slide(int x)
    {
        int min, max;
        DockSettings.Range(sliding.Key, out min, out max);
        Rectangle track = Track(new Rectangle(Left0, 0, ClientSize.Width - S(26) - Left0, RowHeight));
        int v = (int)Math.Round(min + (max - min) * Math.Max(0.0, Math.Min(1.0, (x - track.X) / (double)track.Width)));
        if (max > 200) v = v / 10 * 10;
        if (v.ToString() == c.Settings.Get(sliding.Key)) return;
        c.Settings.Set(sliding.Key, v.ToString());
        c.Changed(false);    // saved when the mouse button comes up
        Invalidate();
    }

    void MoveBy(AppRef a, int by)
    {
        int i = c.Pinned.IndexOf(a);
        if (i < 0 || i + by < 0 || i + by >= c.Pinned.Count) return;
        c.MovePin(a.Key, c.Pinned[i + by].Key);
        c.SavePins();
        if (chosen > 0) chosen += by;
        Build();
    }

    protected override bool ProcessCmdKey(ref Message m, Keys key)
    {
        if (key == Keys.Escape) { Close(); return true; }
        if (key == (Keys.Control | Keys.Tab) || key == (Keys.Control | Keys.Shift | Keys.Tab))
        {
            int step = key == (Keys.Control | Keys.Tab) ? 1 : Pages.Length - 1;
            Go(Pages[(Array.IndexOf(Pages, page) + step) % Pages.Length]);
            return true;
        }
        if (key == Keys.Down || key == Keys.Tab || key == Keys.Up || key == (Keys.Shift | Keys.Tab))
        {
            if (rows.Count == 0) return true;
            bool down = key == Keys.Down || key == Keys.Tab;
            chosen = chosen < 0 ? 0 : Math.Max(0, Math.Min(rows.Count - 1, chosen + (down ? 1 : -1)));
            int y = chosen * RowHeight, room = ClientSize.Height - S(82);
            if (y < scroll) ScrollTo(y); else if (y + RowHeight > scroll + room) ScrollTo(y + RowHeight - room);
            Invalidate();
            return true;
        }
        if (chosen < 0 || chosen >= rows.Count) return base.ProcessCmdKey(ref m, key);
        Row r = rows[chosen];
        if (r.Kind == "pin")
        {
            if (key == Keys.Delete) { c.TogglePin(r.App); Build(); return true; }
            if (key == Keys.Enter || key == Keys.F2) { Rename(r.App); return true; }
            if (key == (Keys.Control | Keys.Up)) { MoveBy(r.App, -1); return true; }
            if (key == (Keys.Control | Keys.Down)) { MoveBy(r.App, 1); return true; }
        }
        bool left = key == Keys.Left, right = key == Keys.Right, go = key == Keys.Enter || key == Keys.Space;
        if (r.Kind == "switch" && (left || right || go)) { Set(r.Key, go ? (c.Settings.On(r.Key) ? "off" : "on") : right ? "on" : "off"); return true; }
        if (r.Kind == "slider" && (left || right)) { int min, max; DockSettings.Range(r.Key, out min, out max); int by = max > 200 ? 20 : 1; Set(r.Key, Math.Max(min, Math.Min(max, c.Settings.Num(r.Key) + (right ? by : -by))).ToString()); return true; }
        if (r.Kind == "choice" && (left || right)) { int i = Array.IndexOf(r.Values, c.Settings.Get(r.Key)) + (right ? 1 : -1); if (i >= 0 && i < r.Values.Length) Set(r.Key, r.Values[i]); return true; }
        if (r.Kind == "colour" && left) { Set(r.Key, "theme"); return true; }
        if (r.Kind == "colour" && go) { PickColour(r.Key, r.Key == "background" ? c.Theme.Bg : r.Key == "accent" ? c.Theme.Accent : c.Theme.Fg); return true; }
        if (r.Kind == "buttons" && go) { r.Clicks[0](); return true; }
        return base.ProcessCmdKey(ref m, key);
    }
}

// One line of text
sealed class Prompt : Form
{
    readonly TextBox box = new TextBox();

    public static string Ask(Form owner, DockTheme t, float k, string title, string hint, string value)
    {
        using (Prompt p = new Prompt(t, k, title, hint, value)) return p.ShowDialog(owner) == DialogResult.OK ? p.box.Text : null;
    }
    Prompt(DockTheme t, float k, string title, string hint, string value)
    {
        Text = title; FormBorderStyle = FormBorderStyle.FixedDialog; MinimizeBox = MaximizeBox = false; ShowInTaskbar = false;
        AutoScaleMode = AutoScaleMode.None; StartPosition = FormStartPosition.CenterParent;
        BackColor = t.Bg; ForeColor = t.Fg; Font = Draw.Ui(14 * k, false);
        ClientSize = new Size((int)(420 * k), (int)(132 * k));
        Label l = new Label();
        l.Text = hint; l.ForeColor = t.Sub; l.SetBounds((int)(18 * k), (int)(12 * k), (int)(384 * k), (int)(22 * k));
        box.Text = value; box.BorderStyle = BorderStyle.FixedSingle; box.BackColor = t.Bg2; box.ForeColor = t.Fg;
        box.SetBounds((int)(18 * k), (int)(38 * k), (int)(384 * k), (int)(28 * k));
        Button ok = Make("OK", t, k, 212), no = Make("Cancel", t, k, 310);
        ok.DialogResult = DialogResult.OK; no.DialogResult = DialogResult.Cancel;
        AcceptButton = ok; CancelButton = no;
        Controls.AddRange(new Control[] { l, box, ok, no });
        Shown += delegate { SettingsForm.DarkTitle(this, t); box.SelectAll(); box.Focus(); };
    }
    static Button Make(string text, DockTheme t, float k, int x)
    {
        Button b = new Button();
        b.Text = text; b.FlatStyle = FlatStyle.Flat; b.BackColor = t.Border; b.ForeColor = t.Fg; b.FlatAppearance.BorderSize = 0;
        b.SetBounds((int)(x * k), (int)(84 * k), (int)(92 * k), (int)(32 * k));
        return b;
    }
}

// Every installed program, as in the Start menu, with a search box
sealed class AppPicker : Form
{
    readonly TextBox find = new TextBox();
    readonly ListBox list = new ListBox();
    readonly DockTheme t;
    readonly float k;
    List<AppRef> all = new List<AppRef>();
    public AppRef Picked;

    public AppPicker(DockTheme theme, float scale)
    {
        t = theme; k = scale;
        Text = "Add an app"; FormBorderStyle = FormBorderStyle.FixedDialog; MinimizeBox = MaximizeBox = false; ShowInTaskbar = false; KeyPreview = true;
        AutoScaleMode = AutoScaleMode.None; StartPosition = FormStartPosition.CenterParent;
        BackColor = t.Bg; ForeColor = t.Fg; Font = Draw.Ui(14 * k, false);
        ClientSize = new Size((int)(440 * k), (int)(520 * k));
        find.BorderStyle = BorderStyle.FixedSingle; find.BackColor = t.Bg2; find.ForeColor = t.Fg;
        find.SetBounds((int)(16 * k), (int)(14 * k), (int)(408 * k), (int)(28 * k));
        list.BorderStyle = BorderStyle.None; list.BackColor = t.Bg; list.ForeColor = t.Fg; list.DrawMode = DrawMode.OwnerDrawFixed; list.ItemHeight = (int)(40 * k); list.IntegralHeight = false;
        list.SetBounds((int)(16 * k), (int)(54 * k), (int)(408 * k), (int)(452 * k));
        Controls.Add(find); Controls.Add(list);
        list.Items.Add("Looking for your apps\u2026");
        list.DrawItem += Item;
        list.DoubleClick += delegate { Take(); };
        find.TextChanged += delegate { Filter(); };
        KeyDown += delegate(object s, KeyEventArgs e)
        {
            if (e.KeyCode == Keys.Escape) DialogResult = DialogResult.Cancel;
            else if (e.KeyCode == Keys.Enter) Take();
            else if ((e.KeyCode == Keys.Down || e.KeyCode == Keys.Up) && list.Items.Count > 0) list.SelectedIndex = Math.Max(0, Math.Min(list.Items.Count - 1, list.SelectedIndex + (e.KeyCode == Keys.Down ? 1 : -1)));
            else return;
            e.Handled = e.SuppressKeyPress = true;
        };
        Shown += delegate
        {
            SettingsForm.DarkTitle(this, t); find.Focus();
            Thread w = new Thread((ThreadStart)delegate
            {
                List<AppRef> found = new List<AppRef>();
                try { found = Installed(); } catch (Exception e) { DockApp.Log("App list: " + e.Message); }
                try { BeginInvoke((MethodInvoker)delegate { all = found; Filter(); }); } catch (InvalidOperationException) { }    // closed already
            });
            w.SetApartmentState(ApartmentState.STA); w.IsBackground = true;
            w.Start();
        };
    }

    void Take() { AppRef a = list.SelectedItem as AppRef; if (a != null) { Picked = a; DialogResult = DialogResult.OK; } }

    void Filter()
    {
        string q = find.Text.Trim();
        list.BeginUpdate();
        list.Items.Clear();
        foreach (AppRef a in all) if (a.Name.IndexOf(q, StringComparison.CurrentCultureIgnoreCase) >= 0) list.Items.Add(a);
        if (list.Items.Count > 0) list.SelectedIndex = 0; else list.Items.Add("Nothing found");
        list.EndUpdate();
    }

    void Item(object sender, DrawItemEventArgs e)
    {
        if (e.Index < 0) return;
        using (SolidBrush b = new SolidBrush((e.State & DrawItemState.Selected) != 0 ? t.Hover : t.Bg)) e.Graphics.FillRectangle(b, e.Bounds);
        Draw.Prepare(e.Graphics);
        AppRef a = list.Items[e.Index] as AppRef;
        float side = 26 * k;
        if (a != null) AppIcons.Paint(e.Graphics, a, new RectangleF(e.Bounds.X + 8 * k, e.Bounds.Y + (e.Bounds.Height - side) / 2, side, side), t);
        Draw.Text(e.Graphics, a != null ? a.Name : list.Items[e.Index].ToString(), Font, a != null ? t.Fg : t.Sub, new RectangleF(e.Bounds.X + 44 * k, e.Bounds.Y, e.Bounds.Width - 50 * k, e.Bounds.Height), StringAlignment.Near);
    }

    static List<AppRef> Installed()
    {
        List<AppRef> r = new List<AppRef>();
        dynamic shell = Activator.CreateInstance(Type.GetTypeFromProgID("Shell.Application"));
        dynamic items = shell.NameSpace("shell:AppsFolder").Items();
        for (int i = 0; i < items.Count; i++)
        {
            dynamic item = items.Item(i);
            string name = item.Name, id = item.Path;
            string target = item.ExtendedProperty("System.Link.TargetParsingPath") as string, args = item.ExtendedProperty("System.Link.Arguments") as string;
            r.Add(AppRef.FromLink(name, target, args) ?? AppRef.FromStore(id, name));
        }
        r.Sort(delegate(AppRef a, AppRef b) { return string.Compare(a.Name, b.Name, StringComparison.CurrentCultureIgnoreCase); });
        return r;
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
        DockSettings o = c.Settings;
        bool clock = o.On("widget-clock"), system = o.On("widget-system");
        if (!clock && !system) { Hide(); return; }
        string sig = now.ToString("yyyyMMddHHmm") + cpu + "|" + ram + "|" + c.ThemeVersion + Screen.PrimaryScreen.WorkingArea;
        if (!force && sig == drawn && Visible) return;
        drawn = sig;

        Screen s = Screen.PrimaryScreen;
        float screen = Draw.Scale(s), k = screen * o.Num("widget-size") / 100;
        DockTheme t = c.Theme;
        int w = (int)(340 * k), clockH = clock ? (int)(136 * k) : 0, gap = clock && system ? (int)(16 * k) : 0, sysH = system ? (int)(116 * k) : 0, pad = (int)(22 * k);
        Bitmap b = new Bitmap(w, clockH + gap + sysH, PixelFormat.Format32bppPArgb);
        using (Graphics g = Graphics.FromImage(b))
        using (Font big = Draw.Ui(66 * k, true)) using (Font mid = Draw.Ui(16 * k, false)) using (Font bold = Draw.Ui(14 * k, true)) using (Font text = Draw.Ui(14 * k, false))
        {
            Draw.Prepare(g);
            if (clock)
            {
                Card(g, t, new RectangleF(0, 0, w, clockH), k);
                Draw.Text(g, c.Time(now), big, t.Fg, new RectangleF(pad - 6 * k, 14 * k, w - pad, 78 * k), StringAlignment.Near);
                Draw.Text(g, now.ToString("dddd, d MMMM"), mid, t.Sub, new RectangleF(pad, 92 * k, w - pad * 2, 26 * k), StringAlignment.Near);
            }
            float y = clockH + gap;
            if (system)
            {
                Card(g, t, new RectangleF(0, y, w, sysH), k);
                Draw.Text(g, "System", bold, t.Fg, new RectangleF(pad, y + 14 * k, w, 22 * k), StringAlignment.Near);
                Row(g, t, "CPU", cpu, y + 42 * k, w, pad, k, text, bold);
                Row(g, t, "RAM", ram, y + 72 * k, w, pad, k, text, bold);
            }
        }
        if (picture != null) picture.Dispose();
        picture = b;
        Rectangle wa = s.WorkingArea;
        bool first = !Visible;
        string corner = o.Get("widget-corner");
        int off = (int)(40 * screen);
        Present(new Point(corner.EndsWith("left") ? wa.X + off : wa.Right - off - b.Width, corner.StartsWith("top") ? wa.Y + off : wa.Bottom - off - b.Height), 255);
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
            // Explorer can take a while to say what the window shows. Don't keep it hidden that long: it may be Control Panel.
            Stopwatch wait = Stopwatch.StartNew();
            bool back = false;
            while ((path = PathOf(h)) == null && wait.ElapsedMilliseconds < 8000 && Native.IsWindow(h))
            {
                if (!back && wait.ElapsedMilliseconds > 1500) { back = true; Native.ShowWindowAsync(h, 5); }
                Thread.Sleep(100);
            }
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
    readonly EventWaitHandle reloadEv, quitEv, settingsEv;
    readonly System.Windows.Forms.Timer timer = new System.Windows.Forms.Timer();
    readonly List<DockForm> docks = new List<DockForm>();
    readonly string scriptsDir = Path.GetDirectoryName(Application.ExecutablePath);
    readonly SwitcherForm switcher;
    readonly HotkeyWindow hotkeys, explorerKey;
    readonly ExplorerDoor door = new ExplorerDoor();
    WidgetsForm widgets;
    SettingsForm form;
    List<AppRef> pins;
    volatile bool displayChanged;
    string themeStamp = "", explorerKeyNow;
    int tick;
    bool quiet;

    public DockSettings Settings;
    public DockTheme Theme;
    public int ThemeVersion;
    public readonly WindowList List = new WindowList();
    public readonly NowPlaying Media = new NowPlaying();
    public List<DockItem> Items = new List<DockItem>();

    public DockController(DockSettings settings, EventWaitHandle reload, EventWaitHandle quit, EventWaitHandle window)
    {
        Settings = settings; reloadEv = reload; quitEv = quit; settingsEv = window;
        pins = Pins.Load();
        CheckTheme();
        switcher = new SwitcherForm(this);
        hotkeys = new HotkeyWindow(delegate(int i) { switcher.Step(i == 1); }, HotKey.Parse("alt+tab"), HotKey.Parse("alt+shift+tab"));
        explorerKey = new HotkeyWindow(delegate { door.Open(); }, HotKey.Parse(settings.Get("explorer-key")));
        door.AllowOpenOnes();
        SystemEvents.DisplaySettingsChanged += OnDisplay;
        Apply(true);
        timer.Interval = 80;
        timer.Tick += delegate { Tick(); };
        timer.Start();
    }

    void OnDisplay(object s, EventArgs e) { displayChanged = true; }

    void Tick()
    {
        tick++;
        if (quitEv.WaitOne(0)) { ExitThread(); return; }
        if (reloadEv.WaitOne(0)) { Settings = DockSettings.Load(); pins = Pins.Load(); Apply(false); if (form != null) form.Sync(); }
        if (settingsEv.WaitOne(0)) OpenSettings(null);
        if (displayChanged) { displayChanged = false; Apply(true); }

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
        if (tick % 12 == 0 && CheckTheme()) { foreach (DockForm d in docks) d.Redraw(); if (form != null) form.Sync(); }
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

    // Changes what is there where it can, so nothing blinks while you move a slider. New windows when the screens changed.
    void Apply(bool anew)
    {
        if (Settings.AllOff && form == null) { HotkeyWindow.TellExplorer(false); ExitThread(); return; }
        themeStamp = ""; CheckTheme();
        List<Screen> screens = Settings.On("dock") ? Screens() : new List<Screen>();
        anew |= screens.Count != docks.Count;
        for (int i = 0; !anew && i < screens.Count; i++) anew = !screens[i].Equals(docks[i].Screen);
        List.Refresh();
        if (anew)
        {
            foreach (DockForm d in docks) d.Dispose();
            docks.Clear();
            foreach (Screen s in screens) docks.Add(new DockForm(this, s));
        }
        UpdateItems();
        foreach (DockForm d in docks) d.Restyle();
        if (widgets != null && (anew || !Settings.On("widgets"))) { widgets.Dispose(); widgets = null; }
        if (widgets == null && Settings.On("widgets")) widgets = new WidgetsForm(this);
        if (widgets != null && !quiet) widgets.Refresh(true);
        HotkeyWindow.TellExplorer(Settings.On("switcher"));
        string key = Settings.Get("explorer-key");
        if (key != explorerKeyNow) { explorerKey.Change(HotKey.Parse(key)); explorerKeyNow = key; }
        TakeKeys();
    }

    // "\\\\.\\DISPLAY2" is 2
    public static string Number(Screen s) { return Regex.Match(s.DeviceName, "\\d+$").Value; }
    List<Screen> Screens()
    {
        List<Screen> all = new List<Screen>(Screen.AllScreens);
        string which = Settings.Get("screen");
        if (which == "all") return all;
        List<Screen> one = all.FindAll(delegate(Screen s) { return which == "main" ? s.Primary : Number(s) == which; });
        return one.Count > 0 ? one : all.FindAll(delegate(Screen s) { return s.Primary; });    // that one isn't connected now
    }

    public bool SettingsOpen { get { return form != null; } }
    public void OpenSettings(string page)
    {
        if (form == null)
        {
            form = new SettingsForm(this);
            form.FormClosed += delegate { form = null; if (Settings.AllOff) ExitThread(); };
            form.Show();
        }
        if (form.WindowState == FormWindowState.Minimized) form.WindowState = FormWindowState.Normal;
        form.Go(page);
        form.Activate();
        Native.SetForegroundWindow(form.Handle);
    }

    public string Time(DateTime now)
    {
        string h = Settings.Get("hours");
        return h == "12" ? now.ToString("h:mm tt", System.Globalization.CultureInfo.InvariantCulture) : h == "24" ? now.ToString("HH:mm", System.Globalization.CultureInfo.InvariantCulture) : now.ToShortTimeString();
    }

    // Again every few seconds, for a key that another program held or that Explorer took when it restarted
    void TakeKeys()
    {
        hotkeys.Set(!quiet && Settings.On("switcher"));
        explorerKey.Set(!quiet && Settings.On("explorer"));
    }

    bool CheckTheme()
    {
        string st = "";
        foreach (string f in new string[] { "palette.json", "current-theme" }) st += File.GetLastWriteTimeUtc(Path.Combine(DockApp.StateDir, f)).Ticks + "|";
        if (st == themeStamp) return false;
        themeStamp = st;
        Theme = DockTheme.Load(scriptsDir, Settings);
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

    public List<AppRef> Pinned { get { return pins; } }
    public void SavePins() { Pins.Save(pins); UpdateItems(); }
    public void TogglePin(AppRef a)
    {
        if (pins.RemoveAll(delegate(AppRef p) { return p.Key == a.Key; }) == 0) pins.Add(a);
        PinsChanged();
    }
    public void AddPin(AppRef a)
    {
        if (!pins.Exists(delegate(AppRef p) { return p.Key == a.Key; })) pins.Add(a);
        PinsChanged();
    }
    void PinsChanged() { SavePins(); if (form != null) form.Sync(); }

    // To the place of another one. Not saved yet: that is for when the mouse button comes up.
    public void MovePin(string key, string to)
    {
        int from = pins.FindIndex(delegate(AppRef p) { return p.Key == key; }), at = pins.FindIndex(delegate(AppRef p) { return p.Key == to; });
        if (from < 0 || at < 0) return;
        AppRef a = pins[from];
        pins.RemoveAt(from); pins.Insert(at, a);
        UpdateItems();
    }

    public void Change(string key, string value) { if (Settings.Set(key, value)) { Changed(true); if (form != null) form.Sync(); } }
    public void Changed(bool save) { if (save) Settings.Save(); Apply(false); }

    public void Key(byte vk) { Native.keybd_event(vk, 0, 1, UIntPtr.Zero); Native.keybd_event(vk, 0, 3, UIntPtr.Zero); }

    public void RunTool(string name, string args)
    {
        string exe = Path.Combine(scriptsDir, "Win11 Magic Install " + name + ".exe");
        if (Ready.Open(exe, args)) return;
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
            if (form != null) form.Dispose();
            timer.Dispose(); hotkeys.Dispose(); explorerKey.Dispose(); switcher.Dispose();
            foreach (DockForm d in docks) d.Dispose();
            docks.Clear();
            if (widgets != null) { widgets.Dispose(); widgets = null; }
        }
        base.Dispose(disposing);
    }
}
