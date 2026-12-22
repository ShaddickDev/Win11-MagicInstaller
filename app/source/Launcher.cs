// Launcher.cs - Omarchy Walker-style application launcher on Super+Space (and Super tap)
// and clipboard history on Super+Ctrl+V (--clipboard).
// Built on the PC by Build-Tools.ps1 with Windows' own .NET Framework C# 5 compiler into
// "Win11 Magic Install Launcher.exe". Starts in ~15 ms with live wallpaper-synced colours.
// Modes & prefixes:
//   (plain text)   fuzzy search installed apps, UWP apps, system tools and recent picks
//   = or math      live calculator (Enter copies result)
//   w <query>      switch to an open window
//   / or f <query> instant file search (Everything es.exe or user folders)
//   > <command>    run command in Windows Terminal / PowerShell
//   ? <query>      web search (or type a URL like github.com)
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Forms;

[ComImport, Guid("2E941141-7F97-4756-BA1D-9DECDE894A3D"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IApplicationActivationManager
{
    void ActivateApplication([In, MarshalAs(UnmanagedType.LPWStr)] string appUserModelId,
        [In, MarshalAs(UnmanagedType.LPWStr)] string arguments, [In] uint options, [Out] out uint processId);
}

[ComImport, Guid("45BA127D-10A8-46EA-8AB7-56EA9078943C")]
class ApplicationActivationManager { }

static class LauncherApp
{
    [DllImport("user32.dll")] static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);

    [STAThread]
    static void Main(string[] args)
    {
        bool clipMode = args.Length > 0 && (args[0] == "--clipboard" || args[0] == "-c");
        string mutexName = "Local\\Win11MagicLauncher";
        string closeName = "Local\\Win11MagicLauncherClose";
        bool fresh;
        using (Mutex m = new Mutex(true, mutexName, out fresh))
        {
            if (!fresh)
            {
                try
                {
                    EventWaitHandle ev = EventWaitHandle.OpenExisting(closeName);
                    ev.Set();
                    ev.Dispose();
                }
                catch { }
                return;
            }
            IntPtr prevWindow = GetForegroundWindow();
            try { SetProcessDPIAware(); } catch { }
            Application.EnableVisualStyles();
            try { Application.SetCompatibleTextRenderingDefault(false); } catch (InvalidOperationException) { }    // already set: running inside Ready.cs
            string dir = Path.GetDirectoryName(Application.ExecutablePath);
            using (EventWaitHandle closeEv = new EventWaitHandle(false, EventResetMode.AutoReset, closeName))
            {
                Application.Run(new LauncherForm(dir, clipMode, prevWindow, closeEv));
            }
        }
    }

    public static void PasteTo(IntPtr target, string text)
    {
        try { Clipboard.SetText(text); } catch { return; }
        if (target != IntPtr.Zero)
        {
            try { SetForegroundWindow(target); } catch { }
        }
        Thread.Sleep(60);
        const uint Up = 2;
        keybd_event(0x11, 0, 0, UIntPtr.Zero);
        keybd_event(0x56, 0, 0, UIntPtr.Zero);
        keybd_event(0x56, 0, Up, UIntPtr.Zero);
        keybd_event(0x11, 0, Up, UIntPtr.Zero);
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

class LaunchEntry
{
    public string Kind;     // app, uwp, action, win, file, calc, cmd, web, clip
    public string Glyph;
    public string Title;
    public string Sub;
    public string Target;
    public string Args;
    public IntPtr Hwnd;
    public int Score;
    public int Boost;
}

static class MathEval
{
    // Clean C# 5 recursive-descent calculator: +, -, *, /, %, ^, parentheses, pi, sqrt/sin/cos/tan/abs/round
    public static bool TryEval(string expr, out string formatted)
    {
        formatted = null;
        if (string.IsNullOrEmpty(expr)) return false;
        string s = expr.Trim();
        bool forced = false;
        if (s.StartsWith("=")) { forced = true; s = s.Substring(1).Trim(); }
        if (s.Length == 0) return false;
        if (!forced)
        {
            bool hasOp = false, hasDigit = false;
            for (int i = 0; i < s.Length; i++)
            {
                char c = s[i];
                if (c >= '0' && c <= '9') hasDigit = true;
                else if (c == '+' || c == '-' || c == '*' || c == '/' || c == '%' || c == '^') hasOp = true;
            }
            if (!hasDigit || !hasOp) return false;
            // Don't treat plain dates or hyphenated app names like "7-zip" or "win-11" as math unless spaces/parens/other ops
            if (Regex.IsMatch(s, "^[a-zA-Z0-9]+-[a-zA-Z0-9]+$")) return false;
        }
        try
        {
            int pos = 0;
            double v = ParseAdd(s, ref pos);
            SkipWs(s, ref pos);
            if (pos != s.Length || double.IsNaN(v) || double.IsInfinity(v)) return false;
            formatted = Math.Abs(v - Math.Round(v)) < 1e-11
                ? Math.Round(v).ToString("0", CultureInfo.InvariantCulture)
                : v.ToString("G12", CultureInfo.InvariantCulture);
            return true;
        }
        catch { return false; }
    }

    static void SkipWs(string s, ref int p) { while (p < s.Length && char.IsWhiteSpace(s[p])) p++; }

    static double ParseAdd(string s, ref int p)
    {
        double v = ParseMul(s, ref p);
        while (true)
        {
            SkipWs(s, ref p);
            if (p < s.Length && s[p] == '+') { p++; v += ParseMul(s, ref p); }
            else if (p < s.Length && s[p] == '-') { p++; v -= ParseMul(s, ref p); }
            else return v;
        }
    }

    static double ParseMul(string s, ref int p)
    {
        double v = ParsePow(s, ref p);
        while (true)
        {
            SkipWs(s, ref p);
            if (p < s.Length && s[p] == '*') { p++; v *= ParsePow(s, ref p); }
            else if (p < s.Length && s[p] == '/') { p++; double r = ParsePow(s, ref p); if (r == 0) throw new DivideByZeroException(); v /= r; }
            else if (p < s.Length && s[p] == '%') { p++; double r = ParsePow(s, ref p); if (r == 0) throw new DivideByZeroException(); v %= r; }
            else return v;
        }
    }

    static double ParsePow(string s, ref int p)
    {
        double v = ParseUnary(s, ref p);
        SkipWs(s, ref p);
        if (p < s.Length && s[p] == '^') { p++; v = Math.Pow(v, ParsePow(s, ref p)); }
        return v;
    }

    static double ParseUnary(string s, ref int p)
    {
        SkipWs(s, ref p);
        if (p < s.Length && s[p] == '+') { p++; return ParseUnary(s, ref p); }
        if (p < s.Length && s[p] == '-') { p++; return -ParseUnary(s, ref p); }
        return ParseAtom(s, ref p);
    }

    static double ParseAtom(string s, ref int p)
    {
        SkipWs(s, ref p);
        if (p >= s.Length) throw new FormatException();
        if (s[p] == '(')
        {
            p++;
            double v = ParseAdd(s, ref p);
            SkipWs(s, ref p);
            if (p >= s.Length || s[p] != ')') throw new FormatException();
            p++;
            return v;
        }
        if (p + 2 < s.Length && s[p] == '0' && (s[p + 1] == 'x' || s[p + 1] == 'X'))
        {
            p += 2;
            int st = p;
            while (p < s.Length && Uri.IsHexDigit(s[p])) p++;
            if (p == st) throw new FormatException();
            return Convert.ToInt64(s.Substring(st, p - st), 16);
        }
        if (char.IsLetter(s[p]))
        {
            int st = p;
            while (p < s.Length && char.IsLetter(s[p])) p++;
            string id = s.Substring(st, p - st).ToLowerInvariant();
            if (id == "pi") return Math.PI;
            if (id == "e") return Math.E;
            SkipWs(s, ref p);
            if (p >= s.Length || s[p] != '(') throw new FormatException();
            p++;
            double a = ParseAdd(s, ref p);
            SkipWs(s, ref p);
            if (p >= s.Length || s[p] != ')') throw new FormatException();
            p++;
            if (id == "sqrt") return Math.Sqrt(a);
            if (id == "abs") return Math.Abs(a);
            if (id == "round") return Math.Round(a);
            if (id == "floor") return Math.Floor(a);
            if (id == "ceil") return Math.Ceiling(a);
            if (id == "sin") return Math.Sin(a);
            if (id == "cos") return Math.Cos(a);
            if (id == "tan") return Math.Tan(a);
            if (id == "log" || id == "ln") return Math.Log(a);
            throw new FormatException();
        }
        int numStart = p;
        while (p < s.Length && (char.IsDigit(s[p]) || s[p] == '.' || s[p] == '_')) p++;
        if (p < s.Length && (s[p] == 'e' || s[p] == 'E'))
        {
            p++;
            if (p < s.Length && (s[p] == '+' || s[p] == '-')) p++;
            while (p < s.Length && char.IsDigit(s[p])) p++;
        }
        if (p == numStart) throw new FormatException();
        string raw = s.Substring(numStart, p - numStart).Replace("_", "");
        return double.Parse(raw, CultureInfo.InvariantCulture);
    }
}

class LauncherForm : Form
{
    delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc fn, IntPtr l);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder sb, int max);
    [DllImport("user32.dll")] static extern int GetWindowTextLength(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint cmd);
    [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int idx);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int cmd);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr h, int attr, out int v, int size);
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SHGetFileInfo(string path, uint attr, ref SHFILEINFO sfi, uint cb, uint flags);
    [DllImport("user32.dll")] static extern bool DestroyIcon(IntPtr h);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct SHFILEINFO
    {
        public IntPtr hIcon;
        public int iIcon;
        public uint dwAttributes;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string szDisplayName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 80)] public string szTypeName;
    }

    Color bg = Color.FromArgb(46, 52, 64), fg = Color.FromArgb(216, 222, 233), ac = Color.FromArgb(136, 192, 208);
    Color sel, muted, lineCol;
    readonly string scriptsDir;
    readonly string dataDir;
    readonly string mruFile;
    readonly string clipFile;
    readonly string uwpFile;
    readonly bool clipMode;
    readonly IntPtr prevWindow;
    readonly List<LaunchEntry> catalog = new List<LaunchEntry>();
    readonly List<string> clips = new List<string>();
    readonly Dictionary<string, int> mru = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
    // Kept for the next time it opens (Ready.cs)
    static readonly Dictionary<string, Bitmap> iconCache = new Dictionary<string, Bitmap>(StringComparer.OrdinalIgnoreCase);
    static readonly List<string> iconQueue = new List<string>();
    static volatile LauncherForm current;
    List<LaunchEntry> shown = new List<LaunchEntry>();
    int index, top;
    const int Rows = 8;
    readonly TextBox box = new TextBox();
    Font fText, fSub, fIcon, fBox;
    float s;
    System.Windows.Forms.Timer closeWatch;

    public LauncherForm(string dir, bool clipboardMode, IntPtr prev, EventWaitHandle closeEv)
    {
        current = this;
        scriptsDir = dir;
        clipMode = clipboardMode;
        prevWindow = prev;
        dataDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "CustomDesktop");
        try { Directory.CreateDirectory(dataDir); } catch { }
        mruFile = Path.Combine(dataDir, "launcher-mru.tsv");
        clipFile = Path.Combine(dataDir, "clipboard.tsv");
        uwpFile = Path.Combine(dataDir, "uwp-apps.tsv");

        LoadTheme(Path.Combine(dir, "themes.json"));
        sel = Mix(bg, fg, 0.08);
        muted = Mix(bg, fg, 0.45);
        lineCol = Mix(bg, fg, 0.14);

        if (clipMode) LoadClips();
        else
        {
            LoadMru();
            LoadCatalog();
        }

        using (Graphics g = CreateGraphics()) s = g.DpiX / 96f;
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        TopMost = true;
        StartPosition = FormStartPosition.Manual;
        BackColor = bg;
        Opacity = 0.98;
        KeyPreview = true;
        DoubleBuffered = true;

        string mono = FontOr("JetBrainsMono Nerd Font", FontOr("JetBrainsMono NFP", "Consolas"));
        fText = new Font(mono, 12.5f);
        fSub = new Font(FontOr("Segoe UI", mono), 9f);
        fIcon = new Font(FontOr("JetBrainsMono Nerd Font", FontOr("JetBrainsMono NFP", "Segoe UI Symbol")), 13.5f);

        int w = (int)(644 * s);
        ClientSize = new Size(w, ListTop + RowH * Rows + (int)(12 * s));
        Rectangle scr = Screen.FromPoint(Cursor.Position).WorkingArea;
        Location = new Point(scr.Left + (scr.Width - Width) / 2, scr.Top + (int)(scr.Height * 0.22));

        box.BorderStyle = BorderStyle.None;
        box.BackColor = bg;
        box.ForeColor = fg;
        fBox = new Font(fText.FontFamily, 14.5f);
        box.Font = fBox;
        box.SetBounds((int)(52 * s), (int)(18 * s), w - (int)(74 * s), (int)(30 * s));
        box.TextChanged += delegate { Filter(); };
        Controls.Add(box);

        Filter();

        KeyDown += OnKey;
        Deactivate += delegate { if (Environment.GetEnvironmentVariable("MENU_PREVIEW") == null) Close(); };
        MouseMove += delegate(object o, MouseEventArgs e)
        {
            int r = (e.Y - ListTop) / RowH;
            if (e.Y >= ListTop && r >= 0 && r < Rows && top + r < shown.Count && top + r != index)
            {
                index = top + r;
                Invalidate();
            }
        };
        MouseClick += OnClick;
        MouseWheel += delegate(object o, MouseEventArgs e) { MoveSel(e.Delta > 0 ? -1 : 1); };
        Shown += delegate
        {
            Activate();
            try { LauncherApp.SetForegroundWindow(Handle); } catch { }
            box.Focus();
        };

        closeWatch = new System.Windows.Forms.Timer();
        closeWatch.Interval = 40;
        closeWatch.Tick += delegate { try { if (closeEv.WaitOne(0)) Close(); } catch { } };
        closeWatch.Start();
        FormClosed += delegate
        {
            closeWatch.Stop();
            closeWatch.Dispose();
            if (fText != null) { fText.Dispose(); fText = null; }
            if (fSub != null) { fSub.Dispose(); fSub = null; }
            if (fIcon != null) { fIcon.Dispose(); fIcon = null; }
            if (fBox != null) { fBox.Dispose(); fBox = null; }    // not box.Font: closing twice would dispose the font all windows share
        };
    }

    int ListTop { get { return (int)(62 * s); } }
    int RowH { get { return (int)(44 * s); } }

    static string FontOr(string want, string fallback)
    {
        // Asking for the font by name is quick; going through every installed one is not. Windows gives another when it's missing.
        try { using (Font f = new Font(want, 9f)) if (string.Equals(f.Name, want, StringComparison.OrdinalIgnoreCase)) return f.Name; }
        catch { }
        return fallback;
    }

    static Color Hex(string h)
    {
        return Color.FromArgb(Convert.ToInt32(h, 16) | unchecked((int)0xFF000000));
    }

    static Color Mix(Color a, Color b, double f)
    {
        return Color.FromArgb((int)(a.R + (b.R - a.R) * f), (int)(a.G + (b.G - a.G) * f), (int)(a.B + (b.B - a.B) * f));
    }

    void LoadTheme(string themesFile)
    {
        string stateDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".config\\desktop-theme");
        string cur = "nord";
        try
        {
            string cf = Path.Combine(stateDir, "current-theme");
            if (File.Exists(cf)) cur = File.ReadAllText(cf).Trim();
            if (!File.Exists(themesFile)) themesFile = @"C:\Windows\Setup\Scripts\themes.json";
            if (File.Exists(themesFile))
            {
                string json = File.ReadAllText(themesFile);
                Match block = Regex.Match(json, "\"" + Regex.Escape(cur) + "\"\\s*:\\s*\\{([^}]*)\\}");
                if (block.Success)
                {
                    bg = PickHex(block.Groups[1].Value, "background") ?? bg;
                    fg = PickHex(block.Groups[1].Value, "foreground") ?? fg;
                    ac = PickHex(block.Groups[1].Value, "accent") ?? ac;
                }
            }
        }
        catch { }
        // Live wallpaper-synced palette (palette.json written by Set-Theme.ps1)
        try
        {
            string pj = Path.Combine(stateDir, "palette.json");
            if (File.Exists(pj))
            {
                string pjson = File.ReadAllText(pj);
                Match tm = Regex.Match(pjson, "\"theme\"\\s*:\\s*\"([^\"]*)\"");
                Color? pb = PickHex(pjson, "background"), pf = PickHex(pjson, "foreground"), pa = PickHex(pjson, "accent");
                if (tm.Success && tm.Groups[1].Value == cur && pb.HasValue && pf.HasValue && pa.HasValue)
                {
                    bg = pb.Value; fg = pf.Value; ac = pa.Value;
                }
            }
        }
        catch { }
    }

    static Color? PickHex(string text, string key)
    {
        Match m = Regex.Match(text, "\"" + key + "\"\\s*:\\s*\"#([0-9a-fA-F]{6})\"");
        if (!m.Success) return null;
        return Hex(m.Groups[1].Value);
    }

    void LoadMru()
    {
        try
        {
            if (!File.Exists(mruFile)) return;
            foreach (string line in File.ReadAllLines(mruFile))
            {
                string[] p = line.Split('\t');
                int n;
                if (p.Length >= 2 && int.TryParse(p[1], out n)) mru[p[0]] = n;
            }
        }
        catch { }
    }

    void BumpMru(string title)
    {
        if (string.IsNullOrEmpty(title)) return;
        int cur;
        mru[title] = (mru.TryGetValue(title, out cur) ? cur : 0) + 1;
        try
        {
            List<KeyValuePair<string, int>> pairs = new List<KeyValuePair<string, int>>(mru);
            pairs.Sort(delegate(KeyValuePair<string, int> a, KeyValuePair<string, int> b) { return b.Value.CompareTo(a.Value); });
            StringBuilder sb = new StringBuilder();
            for (int i = 0; i < Math.Min(100, pairs.Count); i++)
                sb.Append(pairs[i].Key.Replace("\t", " ")).Append('\t').Append(pairs[i].Value).Append("\r\n");
            File.WriteAllText(mruFile, sb.ToString(), Encoding.UTF8);
        }
        catch { }
    }

    void LoadClips()
    {
        bool dirty = false;
        string firstFileClip = null;
        try
        {
            if (Clipboard.ContainsText())
            {
                string cur = Clipboard.GetText();
                if (!string.IsNullOrEmpty(cur) && cur.Trim().Length > 0)
                {
                    clips.Add(cur);
                    dirty = true;
                }
            }
        }
        catch { }
        try
        {
            if (File.Exists(clipFile))
            {
                int fileCount = 0;
                foreach (string line in File.ReadAllLines(clipFile, Encoding.UTF8))
                {
                    if (line.Length == 0) continue;
                    fileCount++;
                    string decoded = DecodeClip(line);
                    if (firstFileClip == null) firstFileClip = decoded;
                    if (decoded.Trim().Length > 0 && !clips.Contains(decoded)) clips.Add(decoded);
                    else dirty = true;
                }
                if (fileCount == clips.Count && clips.Count > 0 && firstFileClip == clips[0])
                    dirty = false;
            }
        }
        catch { }
        if (dirty) SaveClips();
    }

    static string EncodeClip(string s) { return Convert.ToBase64String(Encoding.UTF8.GetBytes(s)); }
    static string DecodeClip(string b64)
    {
        try { return Encoding.UTF8.GetString(Convert.FromBase64String(b64)); }
        catch { return b64; }
    }

    void SaveClips()
    {
        try
        {
            StringBuilder sb = new StringBuilder();
            for (int i = 0; i < Math.Min(60, clips.Count); i++)
                sb.Append(EncodeClip(clips[i])).Append("\r\n");
            File.WriteAllText(clipFile, sb.ToString(), Encoding.UTF8);
        }
        catch { }
    }

    void LoadCatalog()
    {
        HashSet<string> seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        string[] roots = new string[]
        {
            Environment.GetFolderPath(Environment.SpecialFolder.Programs),
            Environment.GetFolderPath(Environment.SpecialFolder.CommonPrograms),
            Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory)
        };
        foreach (string r in roots)
        {
            if (string.IsNullOrEmpty(r) || !Directory.Exists(r)) continue;
            ScanShortcuts(r, seen);
        }

        // Cached UWP / packaged apps (Settings, Terminal, Files, Calculator, Store apps)
        bool refreshUwp = true;
        try
        {
            if (File.Exists(uwpFile))
            {
                refreshUwp = (DateTime.UtcNow - File.GetLastWriteTimeUtc(uwpFile)).TotalMinutes > 15;
                foreach (string line in File.ReadAllLines(uwpFile, Encoding.UTF8))
                {
                    string[] p = line.Split('\t');
                    if (p.Length < 2) continue;
                    string name = p[0].Trim(), appId = p[1].Trim();
                    if (name.Length == 0 || appId.Length == 0 || IsNoiseShortcut(name) || !seen.Add(name)) continue;
                    AddEntry(new LaunchEntry { Kind = "uwp", Glyph = "\U000F003B", Title = name, Sub = "App", Target = appId, Args = "" });
                }
            }
        }
        catch { }
        if (refreshUwp) ThreadPool.QueueUserWorkItem(delegate { RefreshUwpCache(); });

        // Core system & Windows tools always reachable even before Start indexing finishes
        AddBuiltin(seen, "\U000F018D", "Terminal", "wt.exe", "");
        AddBuiltin(seen, "\U000F024B", "Files", ExpandOr("%LOCALAPPDATA%\\Files\\Files.App.Launcher.exe", "wt.exe"), "");
        AddBuiltin(seen, "\U000F03D8", "Themes", Path.Combine(scriptsDir, "Win11 Magic Install Themes.exe"), "--center");
        AddBuiltin(seen, "\U000F035C", "System Menu", Path.Combine(scriptsDir, "Win11 Magic Install Menu.exe"), "");
        AddBuiltin(seen, "\U000F0928", "Quick Settings (Wi-Fi / BT / Notifications)", Path.Combine(scriptsDir, "Win11 Magic Install QuickSettings.exe"), "");
        AddBuiltin(seen, "\U000F0E09", "Bar Layout & Edge", Path.Combine(scriptsDir, "Win11 Magic Install Menu.exe"), "bar");
        AddBuiltin(seen, "\U000F030C", "Keybindings", Path.Combine(scriptsDir, "Win11 Magic Install Keybinds.exe"), "");
        AddBuiltin(seen, "\U000F0E09", "Next Wallpaper", "conhost.exe", "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File \"" + Path.Combine(scriptsDir, "Next-Wallpaper.ps1") + "\"");
        AddBuiltin(seen, "\U000F0493", "Windows Settings", "ms-settings:", "");
        AddBuiltin(seen, "\U000F04D9", "Activity / Task Manager", "taskmgr.exe", "");
        AddBuiltin(seen, "\U000F0425", "System Power Menu", Path.Combine(scriptsDir, "Win11 Magic Install Menu.exe"), "system");

        catalog.Sort(delegate(LaunchEntry a, LaunchEntry b)
        {
            if (b.Boost != a.Boost) return b.Boost.CompareTo(a.Boost);
            return string.Compare(a.Title, b.Title, StringComparison.OrdinalIgnoreCase);
        });
    }

    static string ExpandOr(string candidate, string fallback)
    {
        string p = Environment.ExpandEnvironmentVariables(candidate);
        return File.Exists(p) ? p : fallback;
    }

    void AddBuiltin(HashSet<string> seen, string glyph, string title, string target, string args)
    {
        if (!seen.Add(title)) return;
        AddEntry(new LaunchEntry { Kind = "action", Glyph = glyph, Title = title, Sub = "System", Target = target, Args = args });
    }

    void AddEntry(LaunchEntry e)
    {
        int b;
        e.Boost = mru.TryGetValue(e.Title, out b) ? b : 0;
        catalog.Add(e);
    }

    static bool IsNoiseShortcut(string name)
    {
        string l = name.ToLowerInvariant();
        return l.StartsWith("uninstall ") || l.Contains("unins000") || l == "readme" || l == "website" || l == "help" || l == "license";
    }

    void ScanShortcuts(string dir, HashSet<string> seen)
    {
        try
        {
            foreach (string f in Directory.GetFiles(dir))
            {
                string ext = Path.GetExtension(f);
                if (!ext.Equals(".lnk", StringComparison.OrdinalIgnoreCase) && !ext.Equals(".url", StringComparison.OrdinalIgnoreCase)) continue;
                string name = Path.GetFileNameWithoutExtension(f);
                if (string.IsNullOrEmpty(name) || IsNoiseShortcut(name) || !seen.Add(name)) continue;
                AddEntry(new LaunchEntry { Kind = "app", Glyph = "\U000F003B", Title = name, Sub = Path.GetFileName(dir), Target = f, Args = "" });
            }
            foreach (string sub in Directory.GetDirectories(dir))
            {
                string dn = Path.GetFileName(sub);
                if (dn.Equals("Startup", StringComparison.OrdinalIgnoreCase) || dn.Equals("Administrative Tools", StringComparison.OrdinalIgnoreCase)) continue;
                ScanShortcuts(sub, seen);
            }
        }
        catch { }
    }

    void RefreshUwpCache()
    {
        try
        {
            string tmp = uwpFile + ".tmp";
            string script = "Get-StartApps | ForEach-Object { $_.Name + [char]9 + $_.AppID } | Out-File -FilePath '" + tmp.Replace("'", "''") + "' -Encoding utf8; if (Test-Path -LiteralPath '" + tmp.Replace("'", "''") + "') { Move-Item -LiteralPath '" + tmp.Replace("'", "''") + "' -Destination '" + uwpFile.Replace("'", "''") + "' -Force }";
            string enc = Convert.ToBase64String(Encoding.Unicode.GetBytes(script));
            ProcessStartInfo psi = new ProcessStartInfo("powershell.exe", "-NoProfile -WindowStyle Hidden -EncodedCommand " + enc);
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.WindowStyle = ProcessWindowStyle.Hidden;
            using (Process p = Process.Start(psi))
            {
                if (p != null) p.WaitForExit(10000);
            }
        }
        catch { }
    }

    // The icon, or null while a thread of its own looks it up: Windows can take long over one, and the list shouldn't wait
    Bitmap GetAppIcon(LaunchEntry e)
    {
        if (e.Kind != "app" || string.IsNullOrEmpty(e.Target)) return null;
        lock (iconCache)
        {
            Bitmap cached;
            if (iconCache.TryGetValue(e.Target, out cached)) return cached;
            if (iconQueue.Contains(e.Target)) return null;
            iconQueue.Add(e.Target);
            if (iconQueue.Count > 1) return null;    // the thread is already on it
        }
        Thread t = new Thread(LoadIcons);
        t.SetApartmentState(ApartmentState.STA);
        t.IsBackground = true;
        t.Start();
        return null;
    }

    static void LoadIcons()
    {
        while (true)
        {
            string file;
            lock (iconCache) { if (iconQueue.Count == 0) break; file = iconQueue[0]; }
            Bitmap bmp = ReadIcon(file);
            lock (iconCache) { iconCache[file] = bmp; iconQueue.RemoveAt(0); }
            LauncherForm f = current;
            try { f.BeginInvoke((MethodInvoker)f.Invalidate); } catch (InvalidOperationException) { }    // closed meanwhile
        }
    }

    static Bitmap ReadIcon(string file)
    {
        try
        {
            SHFILEINFO sfi = new SHFILEINFO();
            IntPtr r = SHGetFileInfo(file, 0, ref sfi, (uint)Marshal.SizeOf(sfi), 0x100 | 0x0);
            if (r != IntPtr.Zero && sfi.hIcon != IntPtr.Zero)
            {
                try
                {
                    using (Icon ic = Icon.FromHandle(sfi.hIcon)) return ic.ToBitmap();
                }
                finally { DestroyIcon(sfi.hIcon); }
            }
        }
        catch { }
        return null;
    }

    static int FuzzyScore(string text, string query)
    {
        if (query.Length == 0) return 1;
        string t = text.ToLowerInvariant();
        if (t == query) return 1000;
        if (t.StartsWith(query)) return 850 - Math.Min(100, t.Length - query.Length);
        // Word boundary prefix match (e.g. "term" -> "Windows Terminal", "wt" -> "Windows Terminal")
        int wordIdx = t.IndexOf(" " + query, StringComparison.Ordinal);
        if (wordIdx >= 0) return 750 - wordIdx;

        // Initials match (e.g. "wt" -> "Windows Terminal", "fl" -> "Flow Launcher")
        StringBuilder initials = new StringBuilder();
        bool boundary = true;
        for (int i = 0; i < t.Length; i++)
        {
            char c = t[i];
            if (char.IsLetterOrDigit(c))
            {
                if (boundary) initials.Append(c);
                boundary = false;
            }
            else boundary = true;
        }
        string init = initials.ToString();
        if (init.StartsWith(query)) return 700;
        if (init.Contains(query)) return 620;

        int sub = t.IndexOf(query, StringComparison.Ordinal);
        if (sub >= 0) return 550 - Math.Min(100, sub);

        // Subsequence fuzzy match
        int qi = 0, bonus = 0, lastMatch = -2;
        for (int i = 0; i < t.Length && qi < query.Length; i++)
        {
            if (t[i] == query[qi])
            {
                if (i == lastMatch + 1) bonus += 15;
                if (i == 0 || !char.IsLetterOrDigit(t[i - 1])) bonus += 25;
                lastMatch = i;
                qi++;
            }
        }
        if (qi == query.Length) return 200 + bonus - Math.Min(80, t.Length);
        return 0;
    }

    List<LaunchEntry> GetOpenWindows(string q)
    {
        List<LaunchEntry> list = new List<LaunchEntry>();
        IntPtr self = Handle;
        EnumWindows(delegate(IntPtr h, IntPtr l)
        {
            if (h == self || GetWindow(h, 4) != IntPtr.Zero) return true;
            int len = GetWindowTextLength(h);
            if (len <= 0) return true;
            int ex = GetWindowLong(h, -20);
            if ((ex & 0x80) != 0) return true;
            int cloaked = 0;
            DwmGetWindowAttribute(h, 14, out cloaked, 4);
            if (!IsWindowVisible(h) && cloaked == 0) return true;
            StringBuilder sb = new StringBuilder(len + 1);
            GetWindowText(h, sb, sb.Capacity);
            string title = sb.ToString().Trim();
            if (title.Length == 0 || title == "Program Manager" || title == "Windows Input Experience") return true;
            int sc = q.Length == 0 ? 100 : FuzzyScore(title, q);
            if (sc > 0)
                list.Add(new LaunchEntry { Kind = "win", Glyph = "\U000F05AF", Title = title, Sub = "Window", Hwnd = h, Score = sc });
            return true;
        }, IntPtr.Zero);
        list.Sort(delegate(LaunchEntry a, LaunchEntry b) { return b.Score.CompareTo(a.Score); });
        return list;
    }

    List<LaunchEntry> SearchFiles(string q)
    {
        List<LaunchEntry> list = new List<LaunchEntry>();
        if (q.Length == 0) return list;
        // Try Everything's CLI (es.exe) if installed, else quick scan of common user folders
        string es = ExpandOr("%ProgramFiles%\\Everything\\es.exe", "");
        if (es.Length > 0 && File.Exists(es))
        {
            try
            {
                ProcessStartInfo psi = new ProcessStartInfo(es, "-n 24 \"" + q.Replace("\"", "") + "\"");
                psi.UseShellExecute = false; psi.CreateNoWindow = true; psi.RedirectStandardOutput = true;
                using (Process p = Process.Start(psi))
                {
                    if (p == null) return list;
                    System.Threading.Tasks.Task<string> outTask = p.StandardOutput.ReadToEndAsync();
                    if (!p.WaitForExit(400)) { try { p.Kill(); } catch { } return list; }
                    string output = outTask.Wait(200) ? outTask.Result : "";
                    foreach (string line in output.Split(new char[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries))
                    {
                        list.Add(new LaunchEntry
                        {
                            Kind = "file",
                            Glyph = Directory.Exists(line) ? "\U000F024B" : "\U000F0214",
                            Title = Path.GetFileName(line),
                            Sub = Path.GetDirectoryName(line) ?? line,
                            Target = line,
                            Score = 500
                        });
                    }
                    return list;
                }
            }
            catch { }
        }
        string[] dirs = new string[]
        {
            Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory),
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "Downloads"),
            Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments),
            Environment.GetFolderPath(Environment.SpecialFolder.MyPictures)
        };
        string ql = q.ToLowerInvariant();
        foreach (string d in dirs)
        {
            if (string.IsNullOrEmpty(d) || !Directory.Exists(d)) continue;
            ScanFilesQuick(d, ql, 0, list);
            if (list.Count >= 24) break;
        }
        return list;
    }

    static void ScanFilesQuick(string dir, string ql, int depth, List<LaunchEntry> outList)
    {
        if (depth > 2 || outList.Count >= 24) return;
        try
        {
            foreach (string f in Directory.GetFileSystemEntries(dir))
            {
                string name = Path.GetFileName(f);
                if (name.StartsWith(".")) continue;
                if (name.ToLowerInvariant().Contains(ql))
                {
                    bool isDir = Directory.Exists(f);
                    outList.Add(new LaunchEntry
                    {
                        Kind = "file",
                        Glyph = isDir ? "\U000F024B" : "\U000F0214",
                        Title = name,
                        Sub = dir,
                        Target = f,
                        Score = 400
                    });
                    if (outList.Count >= 24) return;
                }
                if (depth < 2 && Directory.Exists(f)) ScanFilesQuick(f, ql, depth + 1, outList);
            }
        }
        catch { }
    }

    void Filter()
    {
        string raw = box.Text;
        string q = raw.Trim();
        string ql = q.ToLowerInvariant();
        List<LaunchEntry> next = new List<LaunchEntry>();

        if (clipMode)
        {
            for (int i = 0; i < clips.Count; i++)
            {
                string c = clips[i];
                string single = Regex.Replace(c.Trim(), "\\s+", " ");
                if (ql.Length == 0 || single.ToLowerInvariant().Contains(ql))
                {
                    next.Add(new LaunchEntry
                    {
                        Kind = "clip",
                        Glyph = "\U000F014C",
                        Title = single.Length > 72 ? single.Substring(0, 72) + "..." : single,
                        Sub = c.Contains("\n") ? "multiline" : (c.Length + " chars"),
                        Target = c
                    });
                }
            }
            shown = next; index = 0; top = 0; Invalidate();
            return;
        }

        // Prefix modes: w (windows), / or f (files), > (shell command), ? (web search)
        if (ql == "w" || ql.StartsWith("w "))
        {
            shown = GetOpenWindows(q.Length > 1 ? q.Substring(2).Trim().ToLowerInvariant() : "");
            index = 0; top = 0; Invalidate();
            return;
        }
        if (q.StartsWith("/") || ql.StartsWith("f "))
        {
            string fq = q.StartsWith("/") ? q.Substring(1).Trim() : q.Substring(2).Trim();
            shown = SearchFiles(fq);
            index = 0; top = 0; Invalidate();
            return;
        }
        if (q.StartsWith(">"))
        {
            string cmd = q.Substring(1).Trim();
            if (cmd.Length > 0)
                next.Add(new LaunchEntry { Kind = "cmd", Glyph = "\U000F018D", Title = "Run: " + cmd, Sub = "Terminal", Target = cmd });
            shown = next; index = 0; top = 0; Invalidate();
            return;
        }
        if (q.StartsWith("?"))
        {
            string wq = q.Substring(1).Trim();
            if (wq.Length > 0)
                next.Add(new LaunchEntry { Kind = "web", Glyph = "\U000F059F", Title = "Search web for \"" + wq + "\"", Sub = "Browser", Target = "https://duckduckgo.com/?q=" + Uri.EscapeDataString(wq) });
            shown = next; index = 0; top = 0; Invalidate();
            return;
        }

        // Inline math calculator
        string calcRes;
        if (MathEval.TryEval(q, out calcRes))
        {
            next.Add(new LaunchEntry { Kind = "calc", Glyph = "\U000F00EC", Title = "= " + calcRes, Sub = "Enter to copy", Target = calcRes, Score = 5000 });
        }

        // Direct URL / domain
        if (Regex.IsMatch(q, "^(https?://\\S+|[a-zA-Z0-9-]+\\.(com|org|net|io|dev|co|uk|edu|gov)(/\\S*)?)$"))
        {
            string url = q.StartsWith("http", StringComparison.OrdinalIgnoreCase) ? q : ("https://" + q);
            next.Add(new LaunchEntry { Kind = "web", Glyph = "\U000F059F", Title = "Open " + q, Sub = "URL", Target = url, Score = 1200 });
        }

        if (ql.Length == 0)
        {
            next.AddRange(catalog);
        }
        else
        {
            List<LaunchEntry> matches = new List<LaunchEntry>();
            for (int i = 0; i < catalog.Count; i++)
            {
                LaunchEntry e = catalog[i];
                int sc = FuzzyScore(e.Title, ql);
                if (sc > 0)
                {
                    e.Score = sc + Math.Min(120, e.Boost * 12);
                    matches.Add(e);
                }
            }
            matches.Sort(delegate(LaunchEntry a, LaunchEntry b)
            {
                if (b.Score != a.Score) return b.Score.CompareTo(a.Score);
                return string.Compare(a.Title, b.Title, StringComparison.OrdinalIgnoreCase);
            });
            next.AddRange(matches);

            // Also include matching open windows when typing >= 2 chars
            if (ql.Length >= 2 && next.Count < 16)
            {
                List<LaunchEntry> wins = GetOpenWindows(ql);
                for (int i = 0; i < Math.Min(4, wins.Count); i++) next.Add(wins[i]);
            }

            // Fallback web & command items at bottom
            if (q.Length >= 2)
            {
                next.Add(new LaunchEntry { Kind = "web", Glyph = "\U000F059F", Title = "Search web for \"" + q + "\"", Sub = "DuckDuckGo", Target = "https://duckduckgo.com/?q=" + Uri.EscapeDataString(q) });
                next.Add(new LaunchEntry { Kind = "cmd", Glyph = "\U000F018D", Title = "Run \"" + q + "\" in terminal", Sub = "PowerShell", Target = q });
            }
        }

        shown = next;
        index = 0;
        top = 0;
        Invalidate();
    }

    void MoveSel(int d)
    {
        if (shown.Count == 0) return;
        index = (index + d + shown.Count) % shown.Count;
        if (index < top) top = index;
        if (index >= top + Rows) top = index - Rows + 1;
        Invalidate();
    }

    void OnKey(object o, KeyEventArgs e)
    {
        if (e.KeyCode == Keys.Escape) { Close(); e.Handled = true; }
        else if (e.KeyCode == Keys.Down || (e.KeyCode == Keys.Tab && !e.Shift) || (e.Control && (e.KeyCode == Keys.J || e.KeyCode == Keys.N)))
        { MoveSel(1); e.Handled = true; e.SuppressKeyPress = true; }
        else if (e.KeyCode == Keys.Up || (e.KeyCode == Keys.Tab && e.Shift) || (e.Control && (e.KeyCode == Keys.K || e.KeyCode == Keys.P)))
        { MoveSel(-1); e.Handled = true; e.SuppressKeyPress = true; }
        else if (e.KeyCode == Keys.PageDown) { MoveSel(Rows); e.Handled = true; e.SuppressKeyPress = true; }
        else if (e.KeyCode == Keys.PageUp) { MoveSel(-Rows); e.Handled = true; e.SuppressKeyPress = true; }
        else if (clipMode && e.Control && e.KeyCode == Keys.D)
        {
            if (e.Shift) { clips.Clear(); SaveClips(); Filter(); }
            else if (index < shown.Count) { clips.Remove(shown[index].Target); SaveClips(); Filter(); }
            e.Handled = true; e.SuppressKeyPress = true;
        }
        else if (e.KeyCode == Keys.Enter)
        {
            Run(e.Control && e.Shift, e.Control && !e.Shift);
            e.Handled = true; e.SuppressKeyPress = true;
        }
    }

    void OnClick(object o, MouseEventArgs e)
    {
        int r = (e.Y - ListTop) / RowH;
        if (e.Y >= ListTop && r >= 0 && top + r < shown.Count)
        {
            index = top + r;
            Run(false, false);
        }
    }

    void Run(bool asAdmin, bool openFolder)
    {
        if (index < 0 || index >= shown.Count) return;
        LaunchEntry it = shown[index];
        Hide();
        try
        {
            if (it.Kind == "clip")
            {
                clips.Remove(it.Target);
                clips.Insert(0, it.Target);
                SaveClips();
                LauncherApp.PasteTo(prevWindow, it.Target);
            }
            else if (it.Kind == "calc")
            {
                Clipboard.SetText(it.Target);
            }
            else if (it.Kind == "win")
            {
                if (IsIconic(it.Hwnd)) ShowWindow(it.Hwnd, 9);
                else ShowWindow(it.Hwnd, 5);
                LauncherApp.SetForegroundWindow(it.Hwnd);
            }
            else if (it.Kind == "uwp")
            {
                BumpMru(it.Title);
                IApplicationActivationManager aam = null;
                try
                {
                    aam = (IApplicationActivationManager)new ApplicationActivationManager();
                    uint pid;
                    aam.ActivateApplication(it.Target, null, 0, out pid);
                }
                catch
                {
                    Process.Start(new ProcessStartInfo("explorer.exe", "shell:AppsFolder\\" + it.Target) { UseShellExecute = true });
                }
                finally
                {
                    if (aam != null) { try { Marshal.ReleaseComObject(aam); } catch { } }
                }
            }
            else if (it.Kind == "file")
            {
                string filesExe = ExpandOr("%LOCALAPPDATA%\\Files\\Files.App.Launcher.exe", "");
                if (openFolder)
                {
                    string dir = Directory.Exists(it.Target) ? it.Target : (Path.GetDirectoryName(it.Target) ?? it.Target);
                    if (filesExe.Length > 0 && File.Exists(filesExe))
                        Process.Start(new ProcessStartInfo(filesExe, "\"" + dir + "\"") { UseShellExecute = true });
                    else
                        Process.Start("explorer.exe", "/select,\"" + it.Target + "\"");
                }
                else if (Directory.Exists(it.Target) && filesExe.Length > 0 && File.Exists(filesExe))
                {
                    Process.Start(new ProcessStartInfo(filesExe, "\"" + it.Target + "\"") { UseShellExecute = true });
                }
                else
                {
                    Process.Start(new ProcessStartInfo(it.Target) { UseShellExecute = true });
                }
            }
            else if (it.Kind == "cmd")
            {
                string enc = Convert.ToBase64String(Encoding.Unicode.GetBytes(it.Target));
                string wt = ExpandOr("%LOCALAPPDATA%\\Microsoft\\WindowsApps\\wt.exe", "");
                if (wt.Length > 0 && File.Exists(wt))
                    Process.Start(new ProcessStartInfo("wt.exe", "powershell.exe -NoExit -EncodedCommand " + enc) { UseShellExecute = true });
                else
                    Process.Start(new ProcessStartInfo("powershell.exe", "-NoExit -EncodedCommand " + enc) { UseShellExecute = true });
            }
            else if (it.Kind == "web")
            {
                Process.Start(new ProcessStartInfo(it.Target) { UseShellExecute = true });
            }
            else
            {
                BumpMru(it.Title);
                if (it.Target.Equals("conhost.exe", StringComparison.OrdinalIgnoreCase) && it.Args.StartsWith("--headless"))
                {
                    Process.Start(new ProcessStartInfo(it.Target, it.Args) { UseShellExecute = false, CreateNoWindow = true });
                }
                else
                {
                    ProcessStartInfo psi = new ProcessStartInfo(it.Target, it.Args);
                    psi.UseShellExecute = true;
                    if (asAdmin) psi.Verb = "runas";
                    if (asAdmin || !Ready.Open(it.Target, it.Args)) Process.Start(psi);
                }
            }
        }
        catch (Exception ex) { MessageBox.Show(it.Title + ": " + ex.Message, "Launcher"); }
        Close();
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        int W = ClientSize.Width, H = ClientSize.Height, b = Math.Max(2, (int)(2 * s));
        using (Pen p = new Pen(ac, b)) g.DrawRectangle(p, b / 2, b / 2, W - b, H - b);
        using (Pen sep = new Pen(lineCol, 1)) g.DrawLine(sep, (int)(16 * s), ListTop - (int)(6 * s), W - (int)(16 * s), ListTop - (int)(6 * s));

        string promptGlyph = clipMode ? "\U000F014C" : "\U000F0349";
        TextRenderer.DrawText(g, promptGlyph, fIcon, new Rectangle((int)(18 * s), (int)(15 * s), (int)(30 * s), (int)(32 * s)), ac,
            TextFormatFlags.VerticalCenter | TextFormatFlags.HorizontalCenter | TextFormatFlags.NoPrefix);

        if (box.Text.Length == 0)
        {
            string hint = clipMode ? "Clipboard history..." : "Search apps, =math, /files, w windows...";
            TextRenderer.DrawText(g, hint, box.Font, new Point(box.Left - 2, box.Top), muted, TextFormatFlags.NoPrefix);
        }

        int y = ListTop;
        int maxRows = Math.Min(shown.Count, top + Rows);
        for (int i = top; i < maxRows; i++, y += RowH)
        {
            LaunchEntry it = shown[i];
            bool on = i == index;
            if (on)
            {
                using (SolidBrush br = new SolidBrush(sel))
                    g.FillRectangle(br, (int)(10 * s), y, W - (int)(20 * s), RowH);
                using (SolidBrush edge = new SolidBrush(ac))
                    g.FillRectangle(edge, (int)(10 * s), y + (int)(8 * s), Math.Max(2, (int)(3 * s)), RowH - (int)(16 * s));
            }
            Color c = on ? ac : fg;
            Bitmap bmp = GetAppIcon(it);
            if (bmp != null)
            {
                int isz = (int)(22 * s);
                g.DrawImage(bmp, new Rectangle((int)(26 * s), y + (RowH - isz) / 2, isz, isz));
            }
            else
            {
                TextRenderer.DrawText(g, it.Glyph ?? "\U000F003B", fIcon, new Rectangle((int)(20 * s), y, (int)(34 * s), RowH), c,
                    TextFormatFlags.VerticalCenter | TextFormatFlags.HorizontalCenter | TextFormatFlags.NoPrefix);
            }

            int subW = string.IsNullOrEmpty(it.Sub) ? 0 : (int)(130 * s);
            TextRenderer.DrawText(g, it.Title, fText, new Rectangle((int)(62 * s), y, W - (int)(82 * s) - subW, RowH), c,
                TextFormatFlags.VerticalCenter | TextFormatFlags.Left | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
            if (subW > 0)
            {
                TextRenderer.DrawText(g, it.Sub, fSub, new Rectangle(W - subW - (int)(18 * s), y, subW, RowH), muted,
                    TextFormatFlags.VerticalCenter | TextFormatFlags.Right | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
            }
        }
        if (shown.Count == 0)
        {
            string empty = clipMode ? "Clipboard is empty" : "No matches";
            TextRenderer.DrawText(g, empty, fText, new Rectangle((int)(62 * s), y, W - (int)(80 * s), RowH), muted,
                TextFormatFlags.VerticalCenter | TextFormatFlags.Left | TextFormatFlags.NoPrefix);
        }
    }

    protected override CreateParams CreateParams
    {
        get { CreateParams cp = base.CreateParams; cp.ExStyle |= 0x80; return cp; }   // WS_EX_TOOLWINDOW
    }
}
