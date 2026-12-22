// Bar.cs - lightweight native Win32/WinForms multi-edge AppBar for Win11 Magic Install.
// Supports --edge top|bottom|left|right (defaults to ~/.config/desktop-theme/bar-layout if native-*, else top).
// Registers a real Windows AppBar (SHAppBarMessage) per monitor so WorkingArea and komorebi tile around it.
// Built on the PC by Build-Tools.ps1 into "Win11 Magic Install Bar.exe".
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.IO.Pipes;
using System.Net;
using System.Net.NetworkInformation;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32;

enum BarEdge
{
    Left = 0,
    Top = 1,
    Right = 2,
    Bottom = 3
}

static class BarApp
{
    [DllImport("user32.dll")] static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr ctx);

    public const string MutexName = "Local\\Win11MagicBar";
    public const string ReloadEventName = "Local\\Win11MagicBarReload";
    public const string QuitEventName = "Local\\Win11MagicBarQuit";

    [STAThread]
    static void Main(string[] args)
    {
        bool fresh;
        using (Mutex m = new Mutex(true, MutexName, out fresh))
        {
            if (!fresh)
            {
                // Already running: signal reload so edge/theme changes take effect immediately
                SignalEvent(ReloadEventName);
                return;
            }

            try { SetProcessDpiAwarenessContext((IntPtr)(-4)); }
            catch { try { SetProcessDPIAware(); } catch { } }

            // One bad repaint or timer tick must not take the bar down: log it and carry on
            Application.SetUnhandledExceptionMode(UnhandledExceptionMode.CatchException);
            Application.ThreadException += delegate(object s, ThreadExceptionEventArgs te) { Log(te.Exception); };
            AppDomain.CurrentDomain.UnhandledException += delegate(object s, UnhandledExceptionEventArgs ue) { Log(ue.ExceptionObject); };

            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);

            string cliEdge = null;
            for (int i = 0; i < args.Length; i++)
            {
                string a = args[i].Trim().ToLowerInvariant();
                if (a == "--edge" && i + 1 < args.Length) { cliEdge = args[++i].Trim().ToLowerInvariant(); }
                else if (a.StartsWith("--edge=")) { cliEdge = a.Substring(7).Trim().ToLowerInvariant(); }
                else if (a == "top" || a == "bottom" || a == "left" || a == "right") { cliEdge = a; }
            }

            string dir = Path.GetDirectoryName(Application.ExecutablePath);
            using (EventWaitHandle reloadEv = new EventWaitHandle(false, EventResetMode.AutoReset, ReloadEventName))
            using (EventWaitHandle quitEv = new EventWaitHandle(false, EventResetMode.AutoReset, QuitEventName))
            using (BarController controller = new BarController(dir, cliEdge, reloadEv, quitEv))
            {
                controller.Start();
                Application.Run(controller);
            }
        }
    }

    public static void Log(object what)
    {
        try
        {
            string f = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".config\\desktop-theme\\bar.log");
            if (File.Exists(f) && new FileInfo(f).Length > 200000) File.Delete(f);
            File.AppendAllText(f, DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + "  " + what + Environment.NewLine);
        }
        catch { }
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

sealed class BarTheme
{
    public Color Bg = Color.FromArgb(46, 52, 64);
    public Color Bg2 = Color.FromArgb(59, 66, 82);
    public Color Fg = Color.FromArgb(216, 222, 233);
    public Color Sub = Color.FromArgb(165, 171, 182);
    public Color Faint = Color.FromArgb(119, 126, 141);
    public Color Accent = Color.FromArgb(136, 192, 208);
    public Color Border = Color.FromArgb(67, 76, 94);
    public Color Hover = Color.FromArgb(76, 86, 106);

    static Color Hex(string h)
    {
        return Color.FromArgb(Convert.ToInt32(h, 16) | unchecked((int)0xFF000000));
    }

    public static Color Mix(Color a, Color b, double f)
    {
        return Color.FromArgb(
            (int)(a.R + (b.R - a.R) * f),
            (int)(a.G + (b.G - a.G) * f),
            (int)(a.B + (b.B - a.B) * f));
    }

    static Color? PickHex(string text, string key)
    {
        Match m = Regex.Match(text, "\"" + key + "\"\\s*:\\s*\"#([0-9a-fA-F]{6})\"");
        if (!m.Success) return null;
        return Hex(m.Groups[1].Value);
    }

    public static BarTheme Load(string stateDir, string scriptsDir)
    {
        BarTheme t = new BarTheme();
        string cur = "nord";
        try
        {
            string cf = Path.Combine(stateDir, "current-theme");
            if (File.Exists(cf)) cur = File.ReadAllText(cf).Trim();
        }
        catch { }

        try
        {
            string tf = Path.Combine(scriptsDir, "themes.json");
            if (!File.Exists(tf)) tf = @"C:\Windows\Setup\Scripts\themes.json";
            if (File.Exists(tf))
            {
                string json = File.ReadAllText(tf);
                Match block = Regex.Match(json, "\"" + Regex.Escape(cur) + "\"\\s*:\\s*\\{([^}]*)\\}");
                if (block.Success)
                {
                    t.Bg = PickHex(block.Groups[1].Value, "background") ?? t.Bg;
                    t.Fg = PickHex(block.Groups[1].Value, "foreground") ?? t.Fg;
                    t.Accent = PickHex(block.Groups[1].Value, "accent") ?? t.Accent;
                }
            }
        }
        catch { }

        try
        {
            string pj = Path.Combine(stateDir, "palette.json");
            if (File.Exists(pj))
            {
                string pjson = File.ReadAllText(pj);
                Match tm = Regex.Match(pjson, "\"theme\"\\s*:\\s*\"([^\"]*)\"");
                Color? pb = PickHex(pjson, "background");
                Color? pf = PickHex(pjson, "foreground");
                Color? pa = PickHex(pjson, "accent");
                if (tm.Success && tm.Groups[1].Value == cur && pb.HasValue && pf.HasValue && pa.HasValue)
                {
                    t.Bg = pb.Value;
                    t.Fg = pf.Value;
                    t.Accent = pa.Value;
                }
            }
        }
        catch { }

        t.Bg2 = Mix(t.Bg, t.Fg, 0.08);
        t.Border = Mix(t.Bg, t.Fg, 0.16);
        t.Hover = Mix(t.Bg, t.Fg, 0.22);
        t.Sub = Mix(t.Bg, t.Fg, 0.58);
        t.Faint = Mix(t.Bg, t.Fg, 0.42);
        return t;
    }
}

// The workspaces of one monitor
sealed class MonitorSpaces
{
    public Rectangle Bounds;
    public int ActiveWorkspace;
    public bool[] Populated = new bool[10];
    public string LayoutName = "BSP";
}

sealed class KomorebiSnapshot
{
    public bool Online;
    public bool Komorebi;          // asked komorebi rather than the built-in window manager
    public int FocusedIndex;
    public List<MonitorSpaces> Monitors = new List<MonitorSpaces>();
    static readonly MonitorSpaces Nothing = new MonitorSpaces();

    // The monitor a bar is on. An older window manager only reports the focused one, which then stands for all.
    public int IndexFor(Rectangle screen)
    {
        Point mid = new Point(screen.X + screen.Width / 2, screen.Y + screen.Height / 2);
        for (int i = 0; i < Monitors.Count; i++)
            if (Monitors[i].Bounds.Contains(mid)) return i;
        return Monitors.Count == 0 ? -1 : Math.Min(Math.Max(0, FocusedIndex), Monitors.Count - 1);
    }

    public MonitorSpaces For(Rectangle screen)
    {
        int i = IndexFor(screen);
        return i < 0 ? Nothing : Monitors[i];
    }

    public string Signature()
    {
        StringBuilder sb = new StringBuilder(Online ? "1" : "0");
        sb.Append(FocusedIndex);
        foreach (MonitorSpaces m in Monitors)
        {
            sb.Append('|').Append(m.Bounds).Append(m.ActiveWorkspace).Append(m.LayoutName);
            foreach (bool b in m.Populated) sb.Append(b ? '1' : '0');
        }
        return sb.ToString();
    }
}

// Tiny strict C# 5 JSON parser for komorebic state output
sealed class MiniJson
{
    const int MaxDepth = 64;
    readonly string s;
    int pos;
    int depth;

    MiniJson(string text) { s = text ?? ""; }

    public static object Parse(string text)
    {
        MiniJson p = new MiniJson(text);
        p.SkipWs();
        if (p.pos >= p.s.Length) return null;
        return p.ReadValue();
    }

    void SkipWs()
    {
        while (pos < s.Length)
        {
            char c = s[pos];
            if (c == ' ' || c == '\t' || c == '\r' || c == '\n') pos++;
            else break;
        }
    }

    object ReadValue()
    {
        if (depth > MaxDepth) return null;
        SkipWs();
        if (pos >= s.Length) return null;
        char c = s[pos];
        if (c == '{') return ReadObject();
        if (c == '[') return ReadArray();
        if (c == '"') return ReadString();
        if (c == 't' && pos + 3 < s.Length && s.Substring(pos, 4) == "true") { pos += 4; return true; }
        if (c == 'f' && pos + 4 < s.Length && s.Substring(pos, 5) == "false") { pos += 5; return false; }
        if (c == 'n' && pos + 3 < s.Length && s.Substring(pos, 4) == "null") { pos += 4; return null; }
        return ReadNumber();
    }

    Dictionary<string, object> ReadObject()
    {
        Dictionary<string, object> dict = new Dictionary<string, object>(StringComparer.Ordinal);
        depth++;
        pos++; // {
        SkipWs();
        if (pos < s.Length && s[pos] == '}') { pos++; depth--; return dict; }
        while (pos < s.Length)
        {
            SkipWs();
            if (pos >= s.Length || s[pos] != '"') break;
            string key = ReadString();
            SkipWs();
            if (pos < s.Length && s[pos] == ':') pos++;
            object val = ReadValue();
            dict[key] = val;
            SkipWs();
            if (pos < s.Length && s[pos] == ',') { pos++; continue; }
            if (pos < s.Length && s[pos] == '}') { pos++; break; }
            break;
        }
        depth--;
        return dict;
    }

    List<object> ReadArray()
    {
        List<object> list = new List<object>();
        depth++;
        pos++; // [
        SkipWs();
        if (pos < s.Length && s[pos] == ']') { pos++; depth--; return list; }
        while (pos < s.Length)
        {
            list.Add(ReadValue());
            SkipWs();
            if (pos < s.Length && s[pos] == ',') { pos++; continue; }
            if (pos < s.Length && s[pos] == ']') { pos++; break; }
            break;
        }
        depth--;
        return list;
    }

    string ReadString()
    {
        StringBuilder sb = new StringBuilder();
        pos++; // opening quote
        while (pos < s.Length)
        {
            char c = s[pos++];
            if (c == '"') break;
            if (c == '\\' && pos < s.Length)
            {
                char e = s[pos++];
                if (e == '"' || e == '\\' || e == '/') sb.Append(e);
                else if (e == 'b') sb.Append('\b');
                else if (e == 'f') sb.Append('\f');
                else if (e == 'n') sb.Append('\n');
                else if (e == 'r') sb.Append('\r');
                else if (e == 't') sb.Append('\t');
                else if (e == 'u' && pos + 4 <= s.Length)
                {
                    int code;
                    if (int.TryParse(s.Substring(pos, 4), System.Globalization.NumberStyles.HexNumber, null, out code))
                        sb.Append((char)code);
                    pos += 4;
                }
            }
            else
            {
                sb.Append(c);
            }
        }
        return sb.ToString();
    }

    double ReadNumber()
    {
        int start = pos;
        while (pos < s.Length)
        {
            char c = s[pos];
            if ((c >= '0' && c <= '9') || c == '-' || c == '+' || c == '.' || c == 'e' || c == 'E') pos++;
            else break;
        }
        if (pos == start) { pos++; return 0; }
        double d;
        if (double.TryParse(s.Substring(start, pos - start), System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out d))
            return d;
        return 0;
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

sealed class BarController : ApplicationContext
{
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr hWnd, StringBuilder text, int maxLen);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr hWnd, uint cmd);
    delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumWindowsProc cb, IntPtr lParam);
    [DllImport("user32.dll")] static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetSystemTimes(out long idle, out long kernel, out long user);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Auto)]
    struct MEMORYSTATUSEX
    {
        public uint dwLength;
        public uint dwMemoryLoad;
        public ulong ullTotalPhys;
        public ulong ullAvailPhys;
        public ulong ullTotalPageFile;
        public ulong ullAvailPageFile;
        public ulong ullTotalVirtual;
        public ulong ullAvailVirtual;
        public ulong ullAvailExtendedVirtual;
    }
    [DllImport("kernel32.dll", CharSet = CharSet.Auto, SetLastError = true)]
    static extern bool GlobalMemoryStatusEx(ref MEMORYSTATUSEX lpBuffer);

    public readonly string ScriptsDir;
    public readonly string StateDir;
    public readonly string HiddenFlag;
    public readonly string NotifyDir;
    public readonly string BellFile;
    public readonly string KomorebicPath;

    string cliEdge;
    readonly EventWaitHandle reloadEv;
    readonly EventWaitHandle quitEv;
    readonly List<BarForm> bars = new List<BarForm>();
    readonly object barsLock = new object();

    System.Windows.Forms.Timer uiTimer;
    System.Threading.Timer komoTimer;
    int pollingKomo;
    int fetchingWeather;
    int scanningMedia;
    // Filled in by background threads, picked up by the next UI tick (so it also works while the bar is hidden)
    volatile string scannedMedia;
    volatile Action weatherResult;
    readonly uint ownPid = (uint)Process.GetCurrentProcess().Id;
    volatile bool exiting;

    public BarTheme Theme = new BarTheme();
    public BarEdge Edge = BarEdge.Top;
    public bool BarHidden;
    public KomorebiSnapshot Komo = new KomorebiSnapshot();
    public string ActiveTitle = "";
    public string BellGlyph = "\U000F009A";
    public bool NetworkUp = true;
    public bool NetworkWired;
    public Bitmap ActiveIcon;
    IntPtr iconWindow = IntPtr.Zero;
    DateTime iconRead = DateTime.MinValue;
    public readonly AudioMonitor Audio = new AudioMonitor();
    System.Windows.Forms.Timer visTimer;    // only runs while there is something to draw
    int shownVolume = int.MinValue;
    public readonly TrayHost Tray = new TrayHost();
    public bool TrayOpen;                   // all tray icons, or only the first few
    public bool BluetoothOn = true;
    int nullTicks, blankTicks, komoFailures;
    DateTime themeSeen = DateTime.MinValue;

    // YASB-parity live telemetry, weather, media, and inline popups
    public int CpuPct;
    public int RamPct;
    public bool HasBattery;
    public int BatteryPct;
    public bool BatteryCharging;
    public string MediaTitle = "";
    public bool WeatherEnabled;
    public string WeatherTemp = "";
    public string WeatherIcon = "\U000F0590";
    public string WeatherLocation = "";
    public string WeatherCondition = "";
    public string WeatherFeels = "";
    public string WeatherHumidity = "";
    public string WeatherWind = "";
    public string WeatherRain = "";
    public string WeatherHiLo = "";

    long prevIdle, prevKernel, prevUser;
    bool haveCpuSample;
    DateTime lastWeatherFetch = DateTime.MinValue;
    Form activePopup;
    string activePopupKind = "";

    DateTime lastThemeStamp = DateTime.MinValue;
    DateTime lastCurrentStamp = DateTime.MinValue;
    DateTime lastLayoutStamp = DateTime.MinValue;
    DateTime lastBellStamp = DateTime.MinValue;
    int uiTickCount;
    int lastMinute = -1;
    string lastWeatherQuery = "";
    volatile bool displayDirty;
    bool edgeDirty;

    public BarController(string scriptsDir, string cliEdgeArg, EventWaitHandle reload, EventWaitHandle quit)
    {
        ScriptsDir = scriptsDir;
        cliEdge = cliEdgeArg;
        reloadEv = reload;
        quitEv = quit;

        StateDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".config\\desktop-theme");
        string local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        HiddenFlag = Path.Combine(local, "CustomDesktop\\bar-hidden");
        NotifyDir = Path.Combine(local, "BarNotify");
        BellFile = Path.Combine(NotifyDir, "bell.txt");

        string kp = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), @"komorebi\bin\komorebic.exe");
        KomorebicPath = File.Exists(kp) ? kp : "komorebic.exe";

        SystemEvents.DisplaySettingsChanged += OnDisplaySettingsChanged;
    }

    public void Start()
    {
        Edge = ResolveEdge();
        Theme = BarTheme.Load(StateDir, ScriptsDir);
        BarHidden = File.Exists(HiddenFlag);
        Audio.Paused = BarHidden;
        CaptureThemeStamps();
        ReadBell(true);
        UpdateNetwork();
        UpdateActiveWindow();
        UpdateSysStats();
        UpdateMedia();
        TriggerWeatherFetch(true);

        Tray.Changed = RedrawAll;
        Tray.Locate = delegate(TrayItem t)
        {
            foreach (BarForm f in bars) { Rectangle r = f.TrayRect(t); if (!r.IsEmpty) return r; }
            return Rectangle.Empty;
        };
        Tray.Start();
        if (!BarHidden) RebuildBars();

        komoTimer = new System.Threading.Timer(PollKomorebiCallback, null, 0, 150);

        visTimer = new System.Windows.Forms.Timer();
        visTimer.Interval = 33;
        visTimer.Tick += delegate
        {
            bool playing = Audio.Active;
            foreach (BarForm f in bars) if (!f.IsDisposed) f.InvalidateVisualiser();
            if (!playing) visTimer.Stop();
        };
        Audio.Start();

        uiTimer = new System.Windows.Forms.Timer();
        uiTimer.Interval = 120;
        uiTimer.Tick += OnUiTick;
        uiTimer.Start();
    }

    void OnDisplaySettingsChanged(object sender, EventArgs e)
    {
        displayDirty = true;
    }

    // A saved native-* layout always wins, so a bar dragged to another edge stays there after a restart even when
    // its sign-in shortcut still says --edge top. --edge is for standing in for YASB (and for starting by hand).
    BarEdge ResolveEdge()
    {
        string saved = "";
        try
        {
            string lf = Path.Combine(StateDir, "bar-layout");
            if (File.Exists(lf)) saved = File.ReadAllText(lf).Trim().ToLowerInvariant();
        }
        catch { return Edge; }    // being written right now: keep the edge we have
        string raw = !saved.StartsWith("native-") && !string.IsNullOrEmpty(cliEdge) ? cliEdge : saved;
        if (raw == "bottom" || raw.EndsWith("-bottom")) return BarEdge.Bottom;
        if (raw == "left" || raw.EndsWith("-left")) return BarEdge.Left;
        if (raw == "right" || raw.EndsWith("-right")) return BarEdge.Right;
        return BarEdge.Top;
    }

    void CaptureThemeStamps()
    {
        lastThemeStamp = GetStamp(Path.Combine(StateDir, "palette.json"));
        lastCurrentStamp = GetStamp(Path.Combine(StateDir, "current-theme"));
        lastLayoutStamp = GetStamp(Path.Combine(StateDir, "bar-layout"));
    }

    static DateTime GetStamp(string path)
    {
        try { return File.Exists(path) ? File.GetLastWriteTimeUtc(path) : DateTime.MinValue; }
        catch { return DateTime.MinValue; }
    }

    void OnUiTick(object sender, EventArgs e)
    {
        if (exiting) return;

        try
        {
            if (quitEv.WaitOne(0))
            {
                Shutdown();
                return;
            }
            if (reloadEv.WaitOne(0))
            {
                ReloadAll();
                return;
            }
        }
        catch { }

        Tray.StayFirst();
        if (rustWmSeen) TrayHost.HideExplorerTaskbar();     // the window manager looks for it by class and finds ours

        if (edgeDirty)
        {
            edgeDirty = false;
            displayDirty = false;
            if (!BarHidden) { RebuildBars(); RunKomorebic("retile"); }
        }
        if (displayDirty)
        {
            displayDirty = false;
            if (!BarHidden) RefreshBars(true);
        }

        // Watch bar-hidden flag (Game Mode / Super+Shift+Space)
        bool nowHidden = File.Exists(HiddenFlag);
        if (nowHidden != BarHidden)
        {
            BarHidden = nowHidden;
            Audio.Paused = BarHidden;
            if (BarHidden) { visTimer.Stop(); ClosePopup(); DestroyBars(); }
            else RebuildBars();
            return;
        }
        if (BarHidden) return;    // nothing to draw: stay out of the way of the game

        uiTickCount++;
        bool dirty = false;

        Action weather = weatherResult;
        if (weather != null) { weatherResult = null; weather(); dirty = true; }
        string media = scannedMedia;
        if (media != null && media != MediaTitle) { MediaTitle = media; dirty = true; }

        CheckFullscreen();

        // Nobody can see the visualiser when every bar is under a full-screen window
        bool covered = bars.Count > 0;
        foreach (BarForm f in bars) if (!f.UnderFullscreen) covered = false;
        Audio.Paused = covered;
        if (Audio.Active && !visTimer.Enabled) visTimer.Start();
        int vol = Audio.VolumePct * 2 + (Audio.Muted ? 1 : 0);
        if (vol != shownVolume) { shownVolume = vol; dirty = true; }

        // Watch theme/palette/layout changes roughly every ~600ms
        if ((uiTickCount % 5) == 0)
        {
            DateTime ps = GetStamp(Path.Combine(StateDir, "palette.json"));
            DateTime cs = GetStamp(Path.Combine(StateDir, "current-theme"));
            if (ps == lastThemeStamp && cs == lastCurrentStamp) themeSeen = DateTime.MinValue;
            else if (themeSeen == DateTime.MinValue) themeSeen = DateTime.UtcNow;
            // The two files are written one after the other. Reading in between showed the wrong colours for a moment.
            if (themeSeen != DateTime.MinValue && (PaletteMatches() || (DateTime.UtcNow - themeSeen).TotalSeconds > 1.5))
            {
                themeSeen = DateTime.MinValue;
                lastThemeStamp = ps;
                lastCurrentStamp = cs;
                Theme = BarTheme.Load(StateDir, ScriptsDir);
                dirty = true;
            }
            DateTime ls = GetStamp(Path.Combine(StateDir, "bar-layout"));
            if (ls != lastLayoutStamp)
            {
                lastLayoutStamp = ls;
                BarEdge nextEdge = ResolveEdge();
                if (nextEdge != Edge)
                {
                    Edge = nextEdge;
                    edgeDirty = true;
                    return;
                }
            }
        }

        // Update active window title every ~240ms
        if ((uiTickCount % 2) == 0)
        {
            string prevTitle = ActiveTitle;
            Bitmap prevIcon = ActiveIcon;
            UpdateActiveWindow();
            if (ActiveTitle != prevTitle || ActiveIcon != prevIcon) dirty = true;
        }

        // Notifications bell every ~360ms
        if ((uiTickCount % 3) == 0)
        {
            if (ReadBell(false)) dirty = true;
        }

        // System stats (CPU/RAM/Battery) & Media every ~2s
        if ((uiTickCount % 17) == 0)
        {
            if (UpdateSysStats()) dirty = true;
            UpdateMedia();
        }

        // Network state every ~5s
        if ((uiTickCount % 42) == 0)
        {
            bool prevNet = NetworkUp, prevWired = NetworkWired;
            UpdateNetwork();
            Tray.DropDead();
            if (NetworkUp != prevNet || NetworkWired != prevWired) dirty = true;
            // Explorer came up after the bar did: move over to a real AppBar
            foreach (BarForm f in bars) f.CheckRegistration();
        }

        // Weather refresh every 15 minutes
        if ((uiTickCount % 250) == 0)
        {
            TriggerWeatherFetch(false);
        }

        int minute = DateTime.Now.Minute;
        if (minute != lastMinute) { lastMinute = minute; dirty = true; }

        if (dirty && !BarHidden) RedrawAll();
    }

    bool PaletteMatches()
    {
        try
        {
            string cur = File.ReadAllText(Path.Combine(StateDir, "current-theme")).Trim();
            Match m = Regex.Match(File.ReadAllText(Path.Combine(StateDir, "palette.json")), "\"theme\"\\s*:\\s*\"([^\"]*)\"");
            return m.Success && m.Groups[1].Value == cur;
        }
        catch { return false; }
    }

    void ReloadAll()
    {
        cliEdge = null;
        Theme = BarTheme.Load(StateDir, ScriptsDir);
        CaptureThemeStamps();
        BarEdge nextEdge = ResolveEdge();
        bool moved = nextEdge != Edge;
        Edge = nextEdge;
        BarHidden = File.Exists(HiddenFlag);
        Audio.Paused = BarHidden;
        ReadBell(true);
        UpdateNetwork();
        UpdateSysStats();
        UpdateMedia();
        TriggerWeatherFetch(false);
        if (BarHidden) { ClosePopup(); DestroyBars(); }
        else if (moved) { RebuildBars(); RunKomorebic("retile"); }
        else RefreshBars(false);
    }

    // Recolour and reposition the bars that are there. They are only rebuilt when the screens changed: taking a bar
    // away gives its space back for a moment, which made every window jump on each theme or wallpaper change.
    void RefreshBars(bool place)
    {
        Screen[] screens = Screen.AllScreens;
        bool same = screens.Length == bars.Count;
        for (int i = 0; same && i < screens.Length; i++) same = !bars[i].IsDisposed && bars[i].IsOn(screens[i]);
        if (!same) { RebuildBars(); return; }
        if (place) foreach (BarForm f in bars) f.Reposition();
        RedrawAll();
    }

    // Keep out of the way of full-screen video and games, per monitor
    void CheckFullscreen()
    {
        IntPtr fg = GetForegroundWindow();
        foreach (BarForm f in bars) if (!f.IsDisposed) f.CheckFullscreen(fg);
    }

    void RebuildBars()
    {
        ClosePopup();
        DestroyBars();
        Screen[] screens = Screen.AllScreens;
        lock (barsLock)
        {
            for (int i = 0; i < screens.Length; i++)
            {
                BarForm f = new BarForm(this, screens[i]);
                bars.Add(f);
                f.ShowAndRegister();
            }
        }
    }

    void DestroyBars()
    {
        List<BarForm> copy;
        lock (barsLock)
        {
            copy = new List<BarForm>(bars);
            bars.Clear();
        }
        foreach (BarForm f in copy)
        {
            try { f.UnregisterAndClose(); } catch { }
            try { f.Dispose(); } catch { }
        }
    }

    public void RedrawAll()
    {
        foreach (BarForm f in bars)
        {
            if (!f.IsDisposed) f.Invalidate();
        }
    }

    void UpdateActiveWindow()
    {
        try
        {
            IntPtr h = GetForegroundWindow();
            // No window is active for a moment while Windows moves the focus: don't blank the title for that
            if (h == IntPtr.Zero && ++nullTicks < 3) return;
            if (h == IntPtr.Zero) { ActiveTitle = ""; SetIcon(null); iconWindow = h; return; }
            nullTicks = 0;
            uint pid;
            GetWindowThreadProcessId(h, out pid);
            if (pid == ownPid) return;    // the bar or one of its pop-ups: keep the title of the window behind it
            if (GetWindow(h, 4) != IntPtr.Zero) return;    // a dialog, menu or panel in front of its program: the same
            StringBuilder sb = new StringBuilder(256);
            int len = GetWindowText(h, sb, sb.Capacity);
            string title = len > 0 ? sb.ToString().Trim() : "";
            if (title == "Program Manager" || title == "Win11MagicBar" || title == "Win11MagicShellCanvas") title = "";
            if (title.Length == 0 && ActiveTitle.Length > 0 && ++blankTicks < 3) return;
            blankTicks = 0;
            bool retitled = title != ActiveTitle;
            ActiveTitle = title;
            if (title.Length == 0) { SetIcon(null); iconWindow = IntPtr.Zero; }
            else if (h != iconWindow || ((retitled || ActiveIcon == null) && (DateTime.UtcNow - iconRead).TotalSeconds > 1.5))
            {
                // Some windows only set their icon after a moment, or change it with the title
                iconWindow = h;
                iconRead = DateTime.UtcNow;
                SetIcon(WindowIcon(h));
            }
        }
        catch { }
    }

    void SetIcon(Bitmap next)
    {
        Bitmap old = ActiveIcon;
        ActiveIcon = next;
        if (old != null && old != next) old.Dispose();
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern IntPtr SendMessageTimeout(IntPtr h, uint msg, IntPtr w, IntPtr l, uint flags, uint ms, out IntPtr result);
    [DllImport("user32.dll")] static extern bool AllowSetForegroundWindow(int pid);
    [DllImport("user32.dll", EntryPoint = "GetClassLongPtrW")] static extern IntPtr GetClassLongPtr(IntPtr h, int index);

    static Bitmap WindowIcon(IntPtr h)
    {
        IntPtr ico = IntPtr.Zero;
        // WM_GETICON: big first, as it scales down cleanly. A window that doesn't answer must not hold up the bar.
        foreach (int kind in new int[] { 1, 2, 0 })
        {
            if (SendMessageTimeout(h, 0x7F, (IntPtr)kind, IntPtr.Zero, 2, 40, out ico) == IntPtr.Zero) { ico = IntPtr.Zero; break; }
            if (ico != IntPtr.Zero) break;
        }
        if (ico == IntPtr.Zero) ico = GetClassLongPtr(h, -14);
        if (ico == IntPtr.Zero) ico = GetClassLongPtr(h, -34);
        if (ico == IntPtr.Zero) return null;
        try { using (Icon i = Icon.FromHandle(ico)) return i.ToBitmap(); }
        catch { return null; }
    }

    bool ReadBell(bool force)
    {
        try
        {
            DateTime st = GetStamp(BellFile);
            if (!force && st == lastBellStamp) return false;
            lastBellStamp = st;
            if (File.Exists(BellFile))
            {
                string val = File.ReadAllText(BellFile, Encoding.UTF8).Trim();
                if (val.Length > 0 && val != BellGlyph) { BellGlyph = val; return true; }
            }
        }
        catch { }
        return false;
    }

    void UpdateNetwork()
    {
        try
        {
            bool up = false, wired = false;
            foreach (NetworkInterface ni in NetworkInterface.GetAllNetworkInterfaces())
            {
                if (ni.OperationalStatus == OperationalStatus.Up &&
                    ni.NetworkInterfaceType != NetworkInterfaceType.Loopback &&
                    ni.NetworkInterfaceType != NetworkInterfaceType.Tunnel)
                {
                    up = true;
                    if (ni.NetworkInterfaceType == NetworkInterfaceType.Ethernet && ni.GetIPProperties().GatewayAddresses.Count > 0) wired = true;
                }
            }
            NetworkUp = up;
            NetworkWired = wired;
        }
        catch { }
    }

    bool UpdateSysStats()
    {
        bool changed = false;
        try
        {
            long idle, kernel, user;
            if (GetSystemTimes(out idle, out kernel, out user))
            {
                if (haveCpuSample)
                {
                    long di = idle - prevIdle;
                    long dk = kernel - prevKernel;
                    long du = user - prevUser;
                    long tot = dk + du;
                    if (tot > 0)
                    {
                        int pct = (int)Math.Round(100.0 * (tot - di) / tot);
                        if (pct < 0) pct = 0;
                        if (pct > 100) pct = 100;
                        if (pct != CpuPct) { CpuPct = pct; changed = true; }
                    }
                }
                prevIdle = idle; prevKernel = kernel; prevUser = user;
                haveCpuSample = true;
            }
        }
        catch { }
        try
        {
            MEMORYSTATUSEX mem = new MEMORYSTATUSEX();
            mem.dwLength = (uint)Marshal.SizeOf(typeof(MEMORYSTATUSEX));
            if (GlobalMemoryStatusEx(ref mem))
            {
                int r = (int)mem.dwMemoryLoad;
                if (r != RamPct) { RamPct = r; changed = true; }
            }
        }
        catch { }
        try
        {
            PowerStatus ps = SystemInformation.PowerStatus;
            bool hasBat = (ps.BatteryChargeStatus & BatteryChargeStatus.NoSystemBattery) == 0
                && ps.BatteryLifePercent >= 0f && ps.BatteryLifePercent <= 1f;
            int bp = hasBat ? (int)Math.Round(ps.BatteryLifePercent * 100f) : 0;
            bool chg = hasBat && ps.PowerLineStatus == PowerLineStatus.Online;
            if (hasBat != HasBattery || bp != BatteryPct || chg != BatteryCharging)
            {
                HasBattery = hasBat; BatteryPct = bp; BatteryCharging = chg;
                changed = true;
            }
        }
        catch { }
        return changed;
    }

    static readonly string[] MediaPlayers = { "Spotify", "AppleMusic", "TIDAL", "vlc", "foobar2000", "MusicBee", "Microsoft.Media.Player" };
    static readonly string[] MediaBrowsers = { "chrome", "msedge", "firefox", "brave", "zen", "vivaldi" };
    // What players call their window while nothing is playing
    static readonly string[] MediaIdle = { "Spotify", "Spotify Free", "Spotify Premium", "Apple Music", "TIDAL", "VLC media player", "MusicBee", "Media Player" };

    // Looking through every browser process takes long enough to make the bar stutter, so it happens off the UI thread
    void UpdateMedia()
    {
        if (Interlocked.Exchange(ref scanningMedia, 1) != 0) return;
        ThreadPool.QueueUserWorkItem(delegate
        {
            try { BluetoothOn = HasBluetooth(); } catch { }
            try { scannedMedia = ScanMedia(); }
            catch { }
            finally { Interlocked.Exchange(ref scanningMedia, 0); }
        });
    }

    [DllImport("bthprops.cpl")] static extern IntPtr BluetoothFindFirstRadio(ref int prms, out IntPtr radio);
    [DllImport("bthprops.cpl")] static extern bool BluetoothFindRadioClose(IntPtr find);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);

    // Windows only lists the adapter while Bluetooth is switched on
    static bool HasBluetooth()
    {
        int size = 4;
        IntPtr radio, find = BluetoothFindFirstRadio(ref size, out radio);
        if (find == IntPtr.Zero) return false;
        CloseHandle(radio);
        BluetoothFindRadioClose(find);
        return true;
    }

    // Straight to the sound device, so Windows doesn't show its own volume pop-up. Keys only when that isn't possible.
    public void ChangeVolume(int percent)
    {
        if (Audio.VolumePct >= 0) { Audio.Nudge(percent); return; }
        VolumeKey(percent > 0 ? (byte)0xAF : (byte)0xAE);
    }

    public void ToggleMute()
    {
        if (Audio.VolumePct >= 0) Audio.ToggleMute(); else VolumeKey(0xAD);
    }

    static string ScanMedia()
    {
        Dictionary<uint, int> rank = new Dictionary<uint, int>();    // process -> preference, players before browsers
        foreach (Process p in Process.GetProcesses())
        {
            using (p)
            {
                try
                {
                    string name = p.ProcessName;
                    int r = Array.FindIndex(MediaPlayers, delegate(string x) { return string.Equals(x, name, StringComparison.OrdinalIgnoreCase); });
                    if (r < 0)
                    {
                        r = Array.FindIndex(MediaBrowsers, delegate(string x) { return string.Equals(x, name, StringComparison.OrdinalIgnoreCase); });
                        if (r >= 0) r += MediaPlayers.Length;
                    }
                    if (r >= 0) rank[(uint)p.Id] = r;
                }
                catch { }
            }
        }
        if (rank.Count == 0) return "";

        string found = "";
        int best = int.MaxValue;
        EnumWindows(delegate(IntPtr h, IntPtr l)
        {
            uint pid;
            int r;
            GetWindowThreadProcessId(h, out pid);
            if (!rank.TryGetValue(pid, out r) || r >= best || !IsWindowVisible(h) || GetWindow(h, 4) != IntPtr.Zero) return true;
            StringBuilder sb = new StringBuilder(512);
            GetWindowText(h, sb, sb.Capacity);
            string t = MediaFromTitle(sb.ToString(), r >= MediaPlayers.Length);
            if (t.Length > 0) { found = t; best = r; }
            return true;
        }, IntPtr.Zero);
        return found.Length > 34 ? found.Substring(0, 33) + "\u2026" : found;
    }

    static string MediaFromTitle(string title, bool browser)
    {
        string t = (title ?? "").Trim();
        if (!browser)
        {
            if (t.StartsWith("foobar2000", StringComparison.OrdinalIgnoreCase)) return "";
            foreach (string idle in MediaIdle) if (string.Equals(t, idle, StringComparison.OrdinalIgnoreCase)) return "";
            return t.Replace(" - VLC media player", "");
        }
        if (t.IndexOf("YouTube Music", StringComparison.OrdinalIgnoreCase) < 0
            && t.IndexOf(" - YouTube", StringComparison.OrdinalIgnoreCase) < 0
            && t.IndexOf("SoundCloud", StringComparison.OrdinalIgnoreCase) < 0) return "";
        return Regex.Replace(t, @"\s*-\s*(YouTube Music|YouTube|Google Chrome|Mozilla Firefox|Brave|Microsoft Edge).*$", "", RegexOptions.IgnoreCase).Trim();
    }

    static string GetUserOrProcessEnv(string name)
    {
        string v = Environment.GetEnvironmentVariable(name, EnvironmentVariableTarget.User);
        if (string.IsNullOrEmpty(v)) v = Environment.GetEnvironmentVariable(name);
        return (v ?? "").Trim();
    }

    public void TriggerWeatherFetch(bool force)
    {
        string key = GetUserOrProcessEnv("YASB_WEATHER_API_KEY");
        if (string.IsNullOrEmpty(key))
        {
            if (WeatherEnabled) { WeatherEnabled = false; WeatherTemp = ""; RedrawAll(); }
            return;
        }
        WeatherEnabled = true;
        string loc = GetUserOrProcessEnv("YASB_WEATHER_LOCATION");
        if (string.IsNullOrEmpty(loc)) loc = "auto:ip";
        string query = key + "|" + loc;    // a new key or town is looked up straight away
        if (!force && query == lastWeatherQuery && (DateTime.UtcNow - lastWeatherFetch).TotalMinutes < 14) return;
        if (Interlocked.Exchange(ref fetchingWeather, 1) != 0) return;
        lastWeatherQuery = query;
        lastWeatherFetch = DateTime.UtcNow.AddMinutes(-12);    // if this one fails, try again in 2 minutes

        ThreadPool.QueueUserWorkItem(delegate
        {
            try
            {
                ServicePointManager.SecurityProtocol = (SecurityProtocolType)3072 | SecurityProtocolType.Tls12;
                string url = "https://api.weatherapi.com/v1/forecast.json?key=" + Uri.EscapeDataString(key)
                    + "&q=" + Uri.EscapeDataString(loc) + "&days=1&aqi=no&alerts=no";
                HttpWebRequest req = (HttpWebRequest)WebRequest.Create(url);
                req.Timeout = 10000;
                req.ReadWriteTimeout = 10000;
                req.UserAgent = "Win11MagicBar/2.0";
                string body = "";
                using (HttpWebResponse resp = (HttpWebResponse)req.GetResponse())
                using (StreamReader sr = new StreamReader(resp.GetResponseStream(), Encoding.UTF8))
                    body = sr.ReadToEnd();

                Dictionary<string, object> root = MiniJson.Parse(body) as Dictionary<string, object>;
                if (root != null)
                {
                    Dictionary<string, object> cur = root.ContainsKey("current") ? root["current"] as Dictionary<string, object> : null;
                    Dictionary<string, object> locObj = root.ContainsKey("location") ? root["location"] as Dictionary<string, object> : null;
                    if (cur != null)
                    {
                        int tempC = GetInt(cur, "temp_c", 0);
                        int feelsC = GetInt(cur, "feelslike_c", tempC);
                        int hum = GetInt(cur, "humidity", 0);
                        int wind = GetInt(cur, "wind_kph", 0);
                        int isDay = GetInt(cur, "is_day", 1);
                        string condText = "";
                        Dictionary<string, object> condObj = cur.ContainsKey("condition") ? cur["condition"] as Dictionary<string, object> : null;
                        if (condObj != null && condObj.ContainsKey("text") && condObj["text"] != null)
                            condText = condObj["text"].ToString();
                        string city = (locObj != null && locObj.ContainsKey("name") && locObj["name"] != null) ? locObj["name"].ToString() : loc;

                        string rain = "";
                        string hilo = "";
                        Dictionary<string, object> fc = root.ContainsKey("forecast") ? root["forecast"] as Dictionary<string, object> : null;
                        List<object> fdays = GetList(fc, "forecastday");
                        if (fdays != null && fdays.Count > 0)
                        {
                            Dictionary<string, object> d0 = fdays[0] as Dictionary<string, object>;
                            Dictionary<string, object> dayObj = (d0 != null && d0.ContainsKey("day")) ? d0["day"] as Dictionary<string, object> : null;
                            if (dayObj != null)
                            {
                                rain = GetInt(dayObj, "daily_chance_of_rain", 0) + "%";
                                hilo = GetInt(dayObj, "maxtemp_c", tempC) + "\u00B0 / " + GetInt(dayObj, "mintemp_c", tempC) + "\u00B0";
                            }
                        }

                        string wTemp = tempC + "\u00B0";
                        string wIcon = PickWeatherGlyph(condText, isDay != 0);
                        string wLoc = city;
                        string wCond = condText;
                        string wFeels = feelsC + "\u00B0C";
                        string wHum = hum + "%";
                        string wWind = wind + " km/h";
                        string wRain = rain;
                        string wHiLo = hilo;
                        DateTime wTime = DateTime.UtcNow;

                        weatherResult = delegate
                        {
                            WeatherTemp = wTemp;
                            WeatherIcon = wIcon;
                            WeatherLocation = wLoc;
                            WeatherCondition = wCond;
                            WeatherFeels = wFeels;
                            WeatherHumidity = wHum;
                            WeatherWind = wWind;
                            WeatherRain = wRain;
                            WeatherHiLo = wHiLo;
                            lastWeatherFetch = wTime;
                        };
                    }
                }
            }
            catch { }
            finally { Interlocked.Exchange(ref fetchingWeather, 0); }
        });
    }

    static string PickWeatherGlyph(string cond, bool isDay)
    {
        string c = (cond ?? "").ToLowerInvariant();
        if (c.Contains("thunder") || c.Contains("storm")) return "\U000F0593";
        if (c.Contains("snow") || c.Contains("blizzard") || c.Contains("sleet")) return "\U000F0598";
        if (c.Contains("rain") || c.Contains("drizzle") || c.Contains("shower")) return "\U000F0597";
        if (c.Contains("fog") || c.Contains("mist")) return "\U000F0591";
        if (c.Contains("cloud") || c.Contains("overcast")) return isDay ? "\U000F0595" : "\U000F0F31";
        return isDay ? "\U000F0599" : "\U000F0594";
    }

    public void ClosePopup()
    {
        if (activePopup != null)
        {
            try { if (!activePopup.IsDisposed) activePopup.Close(); } catch { }
            activePopup = null;
            activePopupKind = "";
        }
    }

    public void TogglePopup(string kind, BarForm ownerBar, Rectangle zoneRect)
    {
        if (activePopup != null && !activePopup.IsDisposed && activePopupKind == kind)
        {
            ClosePopup();
            return;
        }
        ClosePopup();
        Point anchor = ownerBar.PointToScreen(new Point(zoneRect.Left + zoneRect.Width / 2, zoneRect.Top + zoneRect.Height / 2));
        Screen scr = Screen.FromPoint(anchor);
        Form f = null;
        if (kind == "calendar") f = new BarCalendarForm(this, anchor, scr, ownerBar.ScaleFactor);
        else if (kind == "weather") f = new BarWeatherForm(this, anchor, scr, ownerBar.ScaleFactor);
        else if (kind == "home") f = new BarHomeForm(this, anchor, scr, ownerBar.ScaleFactor);
        if (f == null) return;
        activePopup = f;
        activePopupKind = kind;
        f.FormClosed += delegate { if (activePopup == f) { activePopup = null; activePopupKind = ""; } };
        f.Show();
        f.Activate();
    }

    void PollKomorebiCallback(object state)
    {
        if (exiting) return;
        if (BarHidden && komoPolls > 0) return;
        if (Interlocked.Exchange(ref pollingKomo, 1) != 0) return;
        try
        {
            KomorebiSnapshot snap = FetchKomorebiState();
            if (snap == null) return;    // nothing new
            // One slow answer from komorebi must not clear the buttons and draw them again a second later
            if (snap.Online) komoFailures = 0;
            else if (snap.Komorebi && Komo.Online && ++komoFailures < 4) return;
            bool changed = snap.Signature() != Komo.Signature();
            Komo = snap;
            BarForm first = null;
            lock (barsLock) { if (bars.Count > 0) first = bars[0]; }
            if (changed && !exiting && first != null && !first.IsDisposed && first.IsHandleCreated)
            {
                try { first.BeginInvoke(new MethodInvoker(delegate { RedrawAll(); })); } catch { }
            }
        }
        catch { }
        finally
        {
            Interlocked.Exchange(ref pollingKomo, 0);
        }
    }

    // Only touched by the poll, which never runs twice at once
    int komoPolls;
    bool rustWmSeen;
    DateTime lastWmStamp = DateTime.MinValue;

    static bool IsRunning(string name)
    {
        Process[] ps = Process.GetProcessesByName(name);
        foreach (Process p in ps) p.Dispose();
        return ps.Length > 0;
    }

    // Runs every 150 ms, so the workspace buttons follow at once. Reading the built-in WM's file is cheap and only done
    // when it changed; the rest (is it running, asking komorebi through its command line) stays at about once a second.
    // Returns null when there is nothing new.
    KomorebiSnapshot FetchKomorebiState()
    {
        bool slow = (komoPolls++ % 6) == 0;
        string sf = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), @"Win11MagicWM\state.json");
        if (slow)
        {
            bool up = IsRunning("Win11 Magic Install WM");
            if (up != rustWmSeen) lastWmStamp = DateTime.MinValue;
            rustWmSeen = up;
        }
        else if (!rustWmSeen) return null;
        DateTime stamp = GetStamp(sf);
        if (rustWmSeen && stamp != DateTime.MinValue && stamp == lastWmStamp) return null;

        KomorebiSnapshot snap = new KomorebiSnapshot();
        // Fast path: Rust Safe WM writes %LOCALAPPDATA%\Win11MagicWM\state.json (0.1 ms read, zero subprocess)
        try
        {
            if (rustWmSeen)
            {
                if (File.Exists(sf))
                {
                    string raw = File.ReadAllText(sf, Encoding.UTF8);
                    Dictionary<string, object> root = MiniJson.Parse(raw) as Dictionary<string, object>;
                    if (root != null)
                    {
                        snap.Online = true;
                        List<object> mons = GetList(root, "monitors");
                        if (mons != null)
                        {
                            foreach (object o in mons)
                            {
                                Dictionary<string, object> md = o as Dictionary<string, object> ?? new Dictionary<string, object>();
                                MonitorSpaces ms = ReadWmMonitor(md);
                                ms.Bounds = new Rectangle(GetInt(md, "x", 0), GetInt(md, "y", 0), GetInt(md, "w", 0), GetInt(md, "h", 0));
                                object foc;
                                if (md.TryGetValue("focused", out foc) && foc is bool && (bool)foc) snap.FocusedIndex = snap.Monitors.Count;
                                snap.Monitors.Add(ms);
                            }
                        }
                        if (snap.Monitors.Count == 0) snap.Monitors.Add(ReadWmMonitor(root));
                        lastWmStamp = stamp;
                        return snap;
                    }
                }
                return null;
            }
        }
        catch { return null; }    // being written right now: next time

        if (!IsRunning("komorebi")) return snap;
        snap.Komorebi = true;
        try
        {
            ProcessStartInfo psi = new ProcessStartInfo(KomorebicPath, "state");
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.RedirectStandardOutput = true;
            psi.RedirectStandardError = false;
            using (Process p = Process.Start(psi))
            {
                if (p == null) return snap;
                System.Threading.Tasks.Task<string> outTask = p.StandardOutput.ReadToEndAsync();
                if (!p.WaitForExit(1500)) { try { p.Kill(); } catch { } return snap; }
                string output = outTask.Wait(500) ? outTask.Result : "";
                if (p.ExitCode != 0 || string.IsNullOrEmpty(output)) return snap;

                Dictionary<string, object> root = MiniJson.Parse(output) as Dictionary<string, object>;
                if (root == null) return snap;
                object monObj;
                if (!root.TryGetValue("monitors", out monObj)) return snap;
                Dictionary<string, object> monitors = monObj as Dictionary<string, object>;
                if (monitors == null) return snap;

                List<object> monElems = GetList(monitors, "elements");
                if (monElems == null || monElems.Count == 0) return snap;
                snap.Online = true;
                snap.FocusedIndex = GetInt(monitors, "focused", 0);
                for (int m = 0; m < monElems.Count; m++)
                {
                    // Kept even when unreadable, so that the index still is komorebi's own monitor number
                    MonitorSpaces ms = new MonitorSpaces();
                    snap.Monitors.Add(ms);
                    Dictionary<string, object> mon = monElems[m] as Dictionary<string, object>;
                    if (mon == null) continue;
                    object o;
                    // komorebi's rectangles hold the width in "right" and the height in "bottom"
                    Dictionary<string, object> size = mon.TryGetValue("size", out o) ? o as Dictionary<string, object> : null;
                    if (size != null) ms.Bounds = new Rectangle(GetInt(size, "left", 0), GetInt(size, "top", 0), GetInt(size, "right", 0), GetInt(size, "bottom", 0));
                    Dictionary<string, object> wsRoot = mon.TryGetValue("workspaces", out o) ? o as Dictionary<string, object> : null;
                    List<object> wsElems = GetList(wsRoot, "elements");
                    if (wsElems == null) continue;
                    ms.ActiveWorkspace = Clamp10(GetInt(wsRoot, "focused", 0));
                    for (int i = 0; i < Math.Min(10, wsElems.Count); i++)
                    {
                        Dictionary<string, object> ws = wsElems[i] as Dictionary<string, object>;
                        if (ws == null) continue;
                        ms.Populated[i] = HasElements(ws, "containers") || HasElements(ws, "floating_windows");
                        if (i == ms.ActiveWorkspace) ms.LayoutName = ExtractLayout(ws);
                    }
                }
            }
        }
        catch { }
        return snap;
    }

    static int Clamp10(int ws) { return ws < 0 || ws >= 10 ? 0 : ws; }

    static bool HasElements(Dictionary<string, object> ws, string key)
    {
        object o;
        List<object> list = ws.TryGetValue(key, out o) ? GetList(o as Dictionary<string, object>, "elements") : null;
        return list != null && list.Count > 0;
    }

    static MonitorSpaces ReadWmMonitor(Dictionary<string, object> d)
    {
        MonitorSpaces ms = new MonitorSpaces();
        ms.ActiveWorkspace = Clamp10(GetInt(d, "active_workspace", 0));
        object lo;
        if (d.TryGetValue("layout", out lo) && lo != null) ms.LayoutName = lo.ToString();
        List<object> pops = GetList(d, "populated");
        for (int i = 0; pops != null && i < Math.Min(10, pops.Count); i++) ms.Populated[i] = pops[i] is bool && (bool)pops[i];
        return ms;
    }

    // Workspace and layout commands act on the monitor of the bar that was clicked, not on whichever has the focus
    public void WorkspaceCommand(string cmd, Rectangle screen)
    {
        // Windows only lets the program that was clicked bring a window forward: pass that on to the window manager
        try { AllowSetForegroundWindow(-1); } catch { }
        KomorebiSnapshot k = Komo;
        if (k.Komorebi)
        {
            int mon = k.IndexFor(screen);
            if (mon >= 0 && cmd.StartsWith("focus-workspace ")) RunKomorebic("focus-monitor-workspace " + mon + cmd.Substring(15));
            else if (mon >= 0 && mon != k.FocusedIndex) RunKomorebicOn(mon, cmd);
            else RunKomorebic(cmd);
            return;
        }
        RunKomorebic(cmd + " " + (screen.X + screen.Width / 2) + " " + (screen.Y + screen.Height / 2));
    }

    // The rest of komorebi's commands only work on the focused monitor, so that has to be done first
    void RunKomorebicOn(int monitor, string cmd)
    {
        ThreadPool.QueueUserWorkItem(delegate
        {
            foreach (string args in new string[] { "focus-monitor " + monitor, cmd })
            {
                try
                {
                    ProcessStartInfo psi = new ProcessStartInfo(KomorebicPath, args);
                    psi.UseShellExecute = false;
                    psi.CreateNoWindow = true;
                    using (Process p = Process.Start(psi)) p.WaitForExit(2000);
                }
                catch { }
            }
        });
    }

    static string ExtractLayout(Dictionary<string, object> ws)
    {
        try
        {
            object lo;
            if (ws.TryGetValue("layout", out lo))
            {
                Dictionary<string, object> ld = lo as Dictionary<string, object>;
                if (ld != null)
                {
                    object def;
                    if (ld.TryGetValue("Default", out def) && def != null) return ShortLayout(def.ToString());
                    foreach (KeyValuePair<string, object> kv in ld) return ShortLayout(kv.Key);
                }
                else if (lo != null)
                {
                    return ShortLayout(lo.ToString());
                }
            }
        }
        catch { }
        return "BSP";
    }

    static string ShortLayout(string name)
    {
        if (string.IsNullOrEmpty(name)) return "BSP";
        string l = name.ToLowerInvariant();
        if (l.Contains("bsp")) return "BSP";
        if (l.Contains("ultrawide")) return "UW";
        if (l.Contains("rightmain")) return "RMV";
        if (l.Contains("vertical")) return "VS";
        if (l.Contains("horizontal")) return "HS";
        if (l.Contains("column")) return "COL";
        if (l.Contains("row")) return "ROW";
        if (l.Contains("grid")) return "GRD";
        if (l.Contains("scrolling")) return "SCR";
        return name.Length > 4 ? name.Substring(0, 4).ToUpperInvariant() : name.ToUpperInvariant();
    }

    static List<object> GetList(Dictionary<string, object> d, string key)
    {
        if (d == null) return null;
        object o;
        return d.TryGetValue(key, out o) ? o as List<object> : null;
    }

    static int GetInt(Dictionary<string, object> d, string key, int fallback)
    {
        if (d == null) return fallback;
        object o;
        if (d.TryGetValue(key, out o) && o is double) return (int)(double)o;
        return fallback;
    }

    public void RunKomorebic(string args)
    {
        // Prefer Rust Safe WM Named Pipe IPC (<1 ms, zero subprocess) when running
        bool rustWmUp = false;
        try { rustWmUp = IsRunning("Win11 Magic Install WM"); }
        catch { }

        if (rustWmUp)
        {
            ThreadPool.QueueUserWorkItem(delegate
            {
                try
                {
                    using (NamedPipeClientStream pipe = new NamedPipeClientStream(".", "Win11MagicWM", PipeDirection.InOut))
                    {
                        pipe.Connect(250);
                        byte[] data = Encoding.UTF8.GetBytes(args ?? "");
                        pipe.Write(data, 0, data.Length);
                        pipe.Flush();
                        // Wait for the answer: hanging up first can lose the command
                        pipe.Read(new byte[4096], 0, 4096);
                    }
                }
                catch { }
            });
            return;
        }
        RunExe(KomorebicPath, args, true);
    }

    public void RunTool(string exeName, string args)
    {
        string path = Path.Combine(ScriptsDir, exeName);
        if (!File.Exists(path)) path = Path.Combine(@"C:\Windows\Setup\Scripts", exeName);
        if (File.Exists(path)) ThreadPool.QueueUserWorkItem(delegate { if (!Ready.Open(path, args)) RunExe(path, args, false); });
    }

    public void RunScript(string scriptName, string args)
    {
        string fast = Path.Combine(ScriptsDir, "Win11 Magic Install ThemeSwitch.exe");
        if (scriptName == "Next-Wallpaper.ps1" && File.Exists(fast)) { RunExe(fast, "-Next", true); return; }
        string path = Path.Combine(ScriptsDir, scriptName);
        if (!File.Exists(path)) path = Path.Combine(@"C:\Windows\Setup\Scripts", scriptName);
        if (!File.Exists(path)) return;
        string psArgs = "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File \"" + path + "\""
            + (string.IsNullOrEmpty(args) ? "" : (" " + args));
        RunExe("conhost.exe", psArgs, true);
    }

    public void WriteNotifySignal(string name)
    {
        try
        {
            Directory.CreateDirectory(NotifyDir);
            File.WriteAllText(Path.Combine(NotifyDir, name), "");
        }
        catch { }
    }

    public void VolumeKey(byte vk)
    {
        try
        {
            keybd_event(vk, 0, 0, UIntPtr.Zero);
            keybd_event(vk, 0, 2, UIntPtr.Zero);
        }
        catch { }
    }

    public void OpenUrl(string target)
    {
        try
        {
            ProcessStartInfo psi = new ProcessStartInfo(target);
            psi.UseShellExecute = true;
            Process.Start(psi);
        }
        catch { }
    }

    public void OpenFolder(string path)
    {
        try
        {
            string local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            string filesExe = Path.Combine(local, @"Files\Files.App.Launcher.exe");
            if (File.Exists(filesExe))
            {
                RunExe(filesExe, "\"" + path + "\"", false);
                return;
            }
            string wt = Path.Combine(local, @"Microsoft\WindowsApps\wt.exe");
            if (File.Exists(wt) && Directory.Exists(path))
            {
                RunExe(wt, "-d \"" + path + "\"", false);
                return;
            }
            OpenUrl(path);
        }
        catch { }
    }

    static void RunExe(string exe, string args, bool hidden)
    {
        ThreadPool.QueueUserWorkItem(delegate
        {
            try
            {
                ProcessStartInfo psi = new ProcessStartInfo(exe, args ?? "");
                psi.UseShellExecute = !hidden;
                psi.CreateNoWindow = hidden;
                if (hidden) psi.WindowStyle = ProcessWindowStyle.Hidden;
                Process.Start(psi);
            }
            catch { }
        });
    }

    public void SetEdgeAndPersist(BarEdge nextEdge)
    {
        if (nextEdge == Edge) return;
        Edge = nextEdge;
        string name = "native-top";
        if (nextEdge == BarEdge.Bottom) name = "native-bottom";
        else if (nextEdge == BarEdge.Left) name = "native-left";
        else if (nextEdge == BarEdge.Right) name = "native-right";
        try
        {
            Directory.CreateDirectory(StateDir);
            File.WriteAllText(Path.Combine(StateDir, "bar-layout"), name, new UTF8Encoding(false));
            lastLayoutStamp = GetStamp(Path.Combine(StateDir, "bar-layout"));
        }
        catch { }
        cliEdge = null;
        edgeDirty = true;    // rebuilt on the next tick: the bar that was dragged is still handling its mouse event
    }

    public void Shutdown()
    {
        if (exiting) return;
        exiting = true;
        ClosePopup();
        try { SystemEvents.DisplaySettingsChanged -= OnDisplaySettingsChanged; } catch { }
        if (uiTimer != null) { uiTimer.Stop(); uiTimer.Dispose(); uiTimer = null; }
        if (visTimer != null) { visTimer.Stop(); visTimer.Dispose(); visTimer = null; }
        Audio.Stop();
        Tray.Dispose();
        if (komoTimer != null) { komoTimer.Dispose(); komoTimer = null; }
        DestroyBars();
        ExitThread();
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing) Shutdown();
        base.Dispose(disposing);
    }
}

sealed class HitZone
{
    public Rectangle Rect;
    public string Id;
    public int WorkspaceIdx;
    public TrayItem Tray;
}

// ---- Tray icons
sealed class TrayItem
{
    public IntPtr Window;
    public uint Id;
    public Guid Guid;
    public uint Callback;
    public uint Version;
    public Bitmap Icon;
    public string Tip = "";
    public bool Hidden;
    public string Key { get { return Guid != Guid.Empty ? Guid.ToString() : Window + ":" + Id; } }
}

// Programs hand their tray icon to the window of class Shell_TrayWnd, which is Explorer's taskbar. This is an invisible
// window of the same class kept above it: it notes the icons for the bar and passes every message on, so Explorer
// still knows them too and takes over when the bar closes. Without Explorer it is the only tray there is.
sealed class TrayHost : IDisposable
{
    delegate IntPtr WndProcDelegate(IntPtr h, uint msg, IntPtr w, IntPtr l);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct WNDCLASSEX
    {
        public int cbSize; public uint style; public WndProcDelegate proc; public int clsExtra, wndExtra;
        public IntPtr instance, icon, cursor, background;
        public string menu, name;
        public IntPtr iconSm;
    }
    [StructLayout(LayoutKind.Sequential)] struct COPYDATASTRUCT { public IntPtr dwData; public int cbData; public IntPtr lpData; }
    [StructLayout(LayoutKind.Sequential)] struct CHANGEFILTERSTRUCT { public int cbSize; public uint status; }

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern ushort RegisterClassEx(ref WNDCLASSEX c);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool UnregisterClass(string name, IntPtr instance);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern IntPtr CreateWindowEx(int ex, string cls, string title, uint style, int x, int y, int w, int h, IntPtr parent, IntPtr menu, IntPtr instance, IntPtr param);
    [DllImport("user32.dll")] static extern bool DestroyWindow(IntPtr h);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr DefWindowProc(IntPtr h, uint msg, IntPtr w, IntPtr l);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern IntPtr GetModuleHandle(string name);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindow(string cls, string title);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string cls, string title);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int hh, uint flags);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int cmd);
    [DllImport("user32.dll")] static extern bool IsWindow(IntPtr h);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SendMessageTimeout(IntPtr h, uint msg, IntPtr w, IntPtr l, uint flags, uint ms, out IntPtr result);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool SendNotifyMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool PostMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern uint RegisterWindowMessage(string s);
    [DllImport("user32.dll")] static extern bool ChangeWindowMessageFilterEx(IntPtr h, uint msg, uint action, ref CHANGEFILTERSTRUCT s);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] static extern bool AllowSetForegroundWindow(uint pid);

    const string Class = "Shell_TrayWnd";
    public const string Title = "Win11MagicTray";    // the window manager skips it by this name
    const uint WM_COPYDATA = 0x4A, WM_COMMAND = 0x111, WM_USER = 0x400;
    const int Signature = 0x34753423;

    static IntPtr handle = IntPtr.Zero;
    readonly WndProcDelegate proc;       // kept, or it would be collected while Windows still calls it
    public readonly List<TrayItem> Items = new List<TrayItem>();
    public Action Changed;
    public Func<TrayItem, Rectangle> Locate;

    public TrayHost() { proc = OnMessage; }

    // Explorer's own taskbar, never the stand-in
    public static IntPtr RealTaskbar()
    {
        IntPtr h = IntPtr.Zero;
        while ((h = FindWindowEx(IntPtr.Zero, h, Class, null)) != IntPtr.Zero)
            if (h != handle) return h;
        return IntPtr.Zero;
    }

    public void Start()
    {
        WNDCLASSEX c = new WNDCLASSEX();
        c.cbSize = Marshal.SizeOf(typeof(WNDCLASSEX));
        c.proc = proc;
        c.instance = GetModuleHandle(null);
        c.name = Class;
        RegisterClassEx(ref c);
        // Tool window, topmost, never active; popup without WS_VISIBLE
        handle = CreateWindowEx(0x80 | 0x8 | 0x08000000, Class, Title, 0x80000000, 0, 0, 0, 0, IntPtr.Zero, IntPtr.Zero, c.instance, IntPtr.Zero);
        if (handle == IntPtr.Zero) { BarApp.Log("Tray icons: no window, error " + Marshal.GetLastWin32Error()); return; }
        CHANGEFILTERSTRUCT f = new CHANGEFILTERSTRUCT();
        f.cbSize = Marshal.SizeOf(typeof(CHANGEFILTERSTRUCT));
        ChangeWindowMessageFilterEx(handle, WM_COPYDATA, 1, ref f);
        StayFirst();
        // Programs that are already running add their icons again when they hear this
        SendNotifyMessage((IntPtr)0xFFFF, RegisterWindowMessage("TaskbarCreated"), IntPtr.Zero, IntPtr.Zero);
    }

    // Programs look the tray up by class and get the topmost match, and Explorer raises its own now and then
    public void StayFirst()
    {
        if (handle != IntPtr.Zero && FindWindow(Class, null) != handle) SetWindowPos(handle, (IntPtr)(-1), 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0010);
    }

    public static void HideExplorerTaskbar()
    {
        IntPtr h = RealTaskbar();
        if (h != IntPtr.Zero && IsWindowVisible(h)) ShowWindow(h, 0);
        h = IntPtr.Zero;
        while ((h = FindWindowEx(IntPtr.Zero, h, "Shell_SecondaryTrayWnd", null)) != IntPtr.Zero)
            if (IsWindowVisible(h)) ShowWindow(h, 0);
    }

    // Programs that crashed never take their icon away
    public void DropDead()
    {
        int n = 0;
        for (int i = Items.Count - 1; i >= 0; i--)
            if (!IsWindow(Items[i].Window)) { Remove(Items[i]); n++; }
        if (n > 0 && Changed != null) Changed();
    }

    void Remove(TrayItem t)
    {
        Items.Remove(t);
        if (t.Icon != null) { t.Icon.Dispose(); t.Icon = null; }
    }

    static IntPtr Forward(uint msg, IntPtr w, IntPtr l)
    {
        IntPtr real = RealTaskbar(), result;
        if (real == IntPtr.Zero) return IntPtr.Zero;
        return SendMessageTimeout(real, msg, w, l, 2, 2000, out result) == IntPtr.Zero ? IntPtr.Zero : result;
    }

    IntPtr OnMessage(IntPtr h, uint msg, IntPtr w, IntPtr l)
    {
        try
        {
            if (msg == WM_COPYDATA)
            {
                COPYDATASTRUCT cd = (COPYDATASTRUCT)Marshal.PtrToStructure(l, typeof(COPYDATASTRUCT));
                long kind = cd.dwData.ToInt64();
                if (kind == 0) return OnAppBar(cd);
                if (kind == 3)
                {
                    IntPtr where;
                    if (FindIconRect(cd, out where)) return where;
                }
                IntPtr answer = Forward(msg, w, l);
                if (kind == 1 && OnIcon(cd)) return (IntPtr)1;
                return answer;
            }
            if (msg == WM_COMMAND || (msg >= WM_USER && msg < 0xC000)) return Forward(msg, w, l);
        }
        catch (Exception ex) { BarApp.Log(ex); }
        return DefWindowProc(h, msg, w, l);
    }

    [StructLayout(LayoutKind.Sequential)]
    struct APPBARDATA { public int cbSize; public IntPtr hWnd; public uint callback, edge; public int left, top, right, bottom; public IntPtr lParam; }
    [DllImport("shell32.dll")] static extern UIntPtr SHAppBarMessage(uint msg, ref APPBARDATA d);
    [DllImport("shlwapi.dll", EntryPoint = "#8")] static extern IntPtr SHLockShared(IntPtr h, uint pid);
    [DllImport("shlwapi.dll", EntryPoint = "#9")] static extern bool SHUnlockShared(IntPtr p);

    // Somebody's SHAppBarMessage. It can't simply be passed on: the answer goes into shared memory that was made for the
    // process owning the tray window, which is this one. So the question is asked again, with this window out of the way.
    static IntPtr OnAppBar(COPYDATASTRUCT cd)
    {
        if (cd.cbData < 0x34 || RealTaskbar() == IntPtr.Zero) return IntPtr.Zero;
        IntPtr p = cd.lpData;
        APPBARDATA d = new APPBARDATA();
        d.cbSize = Marshal.SizeOf(typeof(APPBARDATA));
        d.hWnd = Handle32(p, 4);
        d.callback = (uint)Marshal.ReadInt32(p, 8);
        d.edge = (uint)Marshal.ReadInt32(p, 12);
        d.left = Marshal.ReadInt32(p, 16);
        d.top = Marshal.ReadInt32(p, 20);
        d.right = Marshal.ReadInt32(p, 24);
        d.bottom = Marshal.ReadInt32(p, 28);
        d.lParam = (IntPtr)Marshal.ReadInt64(p, 32);
        uint msg = (uint)Marshal.ReadInt32(p, 40);
        IntPtr shared = Handle32(p, 44);
        const uint Quiet = 0x0001 | 0x0002 | 0x0010;
        UIntPtr result;
        SetWindowPos(handle, (IntPtr)1, 0, 0, 0, 0, Quiet);
        try
        {
            if (FindWindow(Class, null) == handle) return IntPtr.Zero;      // still first: asking would only come back here
            result = SHAppBarMessage(msg, ref d);
        }
        finally { SetWindowPos(handle, (IntPtr)(-1), 0, 0, 0, 0, Quiet); }
        if (shared != IntPtr.Zero)
        {
            IntPtr to = SHLockShared(shared, (uint)Process.GetCurrentProcess().Id);
            if (to == IntPtr.Zero) to = SHLockShared(shared, (uint)Marshal.ReadInt32(p, 48));
            if (to != IntPtr.Zero)
            {
                Marshal.WriteInt32(to, 12, (int)d.edge);
                Marshal.WriteInt32(to, 16, d.left);
                Marshal.WriteInt32(to, 20, d.top);
                Marshal.WriteInt32(to, 24, d.right);
                Marshal.WriteInt32(to, 28, d.bottom);
                Marshal.WriteInt64(to, 32, d.lParam.ToInt64());
                SHUnlockShared(to);
            }
        }
        return (IntPtr)(long)result.ToUInt64();
    }

    static IntPtr Handle32(IntPtr p, int at) { return (IntPtr)Marshal.ReadInt32(p, at); }
    static string Text(IntPtr p, int at, int max)
    {
        string s = Marshal.PtrToStringUni(IntPtr.Add(p, at), max);
        int end = s.IndexOf('\0');
        return end < 0 ? s : s.Substring(0, end);
    }

    TrayItem Find(IntPtr window, uint id, Guid guid)
    {
        foreach (TrayItem t in Items)
            if (guid != Guid.Empty ? t.Guid == guid : t.Guid == Guid.Empty && t.Window == window && t.Id == id) return t;
        return null;
    }

    // Shell_NotifyIcon's message: a signature, NIM_*, then NOTIFYICONDATAW with 32-bit handles
    bool OnIcon(COPYDATASTRUCT cd)
    {
        IntPtr p = cd.lpData;
        if (cd.cbData < 8 + 280 || Marshal.ReadInt32(p) != Signature) return false;
        int what = Marshal.ReadInt32(p, 4);
        IntPtr d = IntPtr.Add(p, 8);
        int size = cd.cbData - 8;
        IntPtr window = Handle32(d, 4);
        uint id = (uint)Marshal.ReadInt32(d, 8), flags = (uint)Marshal.ReadInt32(d, 12);
        Guid guid = Guid.Empty;
        if ((flags & 0x20) != 0 && size >= 952) guid = (Guid)Marshal.PtrToStructure(IntPtr.Add(d, 936), typeof(Guid));
        // Windows' own volume, network, battery and action centre icons: the bar has better ones
        if (guid.ToString().StartsWith("7820ae7")) return false;

        TrayItem t = Find(window, id, guid);
        if (what == 2)                                              // NIM_DELETE
        {
            if (t == null) return false;
            Remove(t);
            if (Changed != null) Changed();
            return true;
        }
        if (what == 4)                                              // NIM_SETVERSION
        {
            if (t == null || size < 804) return false;
            t.Version = (uint)Marshal.ReadInt32(d, 800);
            return true;
        }
        if (what != 0 && what != 1) return false;
        bool fresh = t == null;
        if (fresh)
        {
            if ((flags & 2) == 0 || !IsWindow(window)) return false;    // a change to an icon we never saw
            t = new TrayItem();
            t.Guid = guid;
        }
        t.Window = window;
        t.Id = id;
        if ((flags & 1) != 0) t.Callback = (uint)Marshal.ReadInt32(d, 16);
        bool changed = fresh;
        if ((flags & 2) != 0)
        {
            Bitmap next = null;
            IntPtr ico = Handle32(d, 20);
            // Copied straight away: the program may destroy its icon as soon as we answer
            if (ico != IntPtr.Zero) try { using (Icon i = Icon.FromHandle(ico)) next = i.ToBitmap(); } catch { }
            Bitmap old = t.Icon;
            t.Icon = next;
            if (old != null) old.Dispose();
            changed = true;
        }
        if ((flags & 4) != 0) t.Tip = Text(d, 24, 128);
        if ((flags & 8) != 0 && size >= 288 && (Marshal.ReadInt32(d, 284) & 1) != 0)
        {
            bool hide = (Marshal.ReadInt32(d, 280) & 1) != 0;
            if (hide != t.Hidden) { t.Hidden = hide; changed = true; }
        }
        if (fresh) Items.Add(t);
        if (changed && Changed != null) Changed();
        return true;
    }

    // Shell_NotifyIconGetRect asks twice: for the top left corner, then for the bottom right one
    bool FindIconRect(COPYDATASTRUCT cd, out IntPtr answer)
    {
        answer = IntPtr.Zero;
        if (cd.cbData < 40 || Locate == null) return false;
        IntPtr p = cd.lpData;
        int part = Marshal.ReadInt32(p, 4);
        TrayItem t = Find(Handle32(p, 16), (uint)Marshal.ReadInt32(p, 20), (Guid)Marshal.PtrToStructure(IntPtr.Add(p, 24), typeof(Guid)));
        if (t == null) return false;
        Rectangle r = Locate(t);
        if (r.IsEmpty) return false;
        answer = part == 1 ? Pack(r.Left, r.Top) : Pack(r.Right, r.Bottom);
        return true;
    }

    static IntPtr Pack(int lo, int hi) { return (IntPtr)(((hi & 0xFFFF) << 16) | (lo & 0xFFFF)); }

    // Tells the program about the mouse in the way it asked for
    public void Send(TrayItem t, params uint[] mouse)
    {
        if (!IsWindow(t.Window)) { DropDead(); return; }
        uint pid;
        GetWindowThreadProcessId(t.Window, out pid);
        AllowSetForegroundWindow(pid);          // so that its menu can come to the front, and close again
        Point at = Cursor.Position;
        foreach (uint m in mouse)
        {
            if (t.Version >= 4) PostMessage(t.Window, t.Callback, Pack(at.X, at.Y), Pack((int)m, (int)t.Id));
            else if (m == 0x7B || m == WM_USER) { if (t.Version == 3) PostMessage(t.Window, t.Callback, (IntPtr)(int)t.Id, (IntPtr)(int)m); }
            else PostMessage(t.Window, t.Callback, (IntPtr)(int)t.Id, (IntPtr)(int)m);
        }
    }

    public void Dispose()
    {
        if (handle != IntPtr.Zero) { DestroyWindow(handle); handle = IntPtr.Zero; UnregisterClass(Class, GetModuleHandle(null)); }
        while (Items.Count > 0) Remove(Items[0]);
    }
}

sealed class BarForm : Form
{
    const uint ABM_NEW = 0;
    const uint ABM_REMOVE = 1;
    const uint ABM_QUERYPOS = 2;
    const uint ABM_SETPOS = 3;
    const int ABN_POSCHANGED = 1;
    const uint SPI_SETWORKAREA = 0x002F;
    const uint SPIF_SENDCHANGE = 0x0002;
    const int WS_EX_TOOLWINDOW = 0x00000080;
    const int WS_EX_NOACTIVATE = 0x08000000;
    const int WM_USER = 0x0400;
    const int CALLBACK_MSG = WM_USER + 101;
    const byte VK_MEDIA_NEXT = 0xB0;
    const byte VK_MEDIA_PREV = 0xB1;
    const byte VK_MEDIA_PLAY_PAUSE = 0xB3;

    [StructLayout(LayoutKind.Sequential)]
    struct RECT { public int left, top, right, bottom; }

    [StructLayout(LayoutKind.Sequential)]
    struct APPBARDATA
    {
        public int cbSize;
        public IntPtr hWnd;
        public uint uCallbackMessage;
        public uint uEdge;
        public RECT rc;
        public IntPtr lParam;
    }

    [DllImport("shell32.dll")] static extern UIntPtr SHAppBarMessage(uint dwMessage, ref APPBARDATA pData);
    [DllImport("user32.dll")] static extern uint GetDpiForWindow(IntPtr hWnd);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern uint RegisterWindowMessage(string lpString);
    [DllImport("user32.dll", SetLastError = true)] static extern bool SystemParametersInfo(uint uiAction, uint uiParam, ref RECT pvParam, uint fWinIni);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr hWnd, out RECT rc);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr hWnd);
    [DllImport("user32.dll", EntryPoint = "GetWindowLongW")] static extern int GetWindowLong(IntPtr hWnd, int index);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr hWnd, StringBuilder name, int max);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr hWnd, StringBuilder text, int max);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr hWnd, IntPtr after, int x, int y, int w, int h, uint flags);
    const int WM_DPICHANGED = 0x02E0;
    static readonly int WM_TASKBARCREATED = (int)RegisterWindowMessage("TaskbarCreated");

    readonly BarController ctrl;
    readonly Screen screen;
    readonly List<HitZone> zones = new List<HitZone>();
    string hoveredId = "";
    Rectangle visRect;
    int coveredTicks;
    TrayItem pressedTray;
    readonly ToolTip tip = new ToolTip();
    string tipText = "";
    bool draggingBar;
    Point dragStartScreen;
    bool registered;
    bool usedSpiWorkArea;
    IntPtr taskbar;    // the taskbar this bar is registered with
    IntPtr fullscreenWnd = IntPtr.Zero;    // the full-screen window this bar is keeping under
    float scale = 1f;
    Font fText, fBold, fIcon, fSmall;

    public BarForm(BarController controller, Screen targetScreen)
    {
        ctrl = controller;
        screen = targetScreen;

        Text = "Win11MagicBar";
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        StartPosition = FormStartPosition.Manual;
        TopMost = true;
        DoubleBuffered = true;
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint | ControlStyles.OptimizedDoubleBuffer, true);
        Cursor = Cursors.Default;

        using (Graphics g = CreateGraphics()) scale = Math.Max(1f, g.DpiX / 96f);
        UpdateFonts();    // done again if this bar's monitor turns out to have another scale

        tip.ShowAlways = true;      // the bar never is the active window
        tip.InitialDelay = 600;
        tip.OwnerDraw = true;
        tip.Draw += delegate(object o, DrawToolTipEventArgs te)
        {
            using (SolidBrush b = new SolidBrush(ctrl.Theme.Bg2)) te.Graphics.FillRectangle(b, te.Bounds);
            using (Pen pen = new Pen(ctrl.Theme.Hover)) te.Graphics.DrawRectangle(pen, 0, 0, te.Bounds.Width - 1, te.Bounds.Height - 1);
            TextRenderer.DrawText(te.Graphics, te.ToolTipText, te.Font, te.Bounds, ctrl.Theme.Fg, TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix);
        };

        MouseMove += OnMouseMoveZone;
        MouseLeave += delegate { if (!draggingBar && hoveredId.Length > 0) { hoveredId = ""; Invalidate(); } };
        MouseDown += OnMouseDownZone;
        MouseUp += OnMouseUpBar;
        MouseWheel += OnMouseWheelBar;
    }

    public float ScaleFactor { get { return scale; } }

    void SetScale(uint dpi)
    {
        float next = Math.Max(1f, dpi / 96f);
        if (dpi == 0 || next == scale) return;
        scale = next;
        UpdateFonts();
    }

    // Sized in pixels from the bar's own monitor: point sizes follow the main monitor's scale, so text on a second
    // monitor with another scale came out too big or too small for the bar
    public static Font ScaledFont(string family, float points, FontStyle style, float scale)
    {
        return new Font(family, points * 96f / 72f * scale, style, GraphicsUnit.Pixel);
    }

    static string uiFamily, iconFamily;

    void UpdateFonts()
    {
        if (uiFamily == null)
        {
            uiFamily = FontOr("Segoe UI Variable Text", FontOr("Segoe UI", "Arial"));
            iconFamily = FontOr("JetBrainsMono Nerd Font", FontOr("JetBrainsMono NF", FontOr("JetBrainsMono NFP", "Segoe UI Symbol")));
        }
        DisposeFonts();
        inkShift.Clear();
        fText = ScaledFont(uiFamily, 9.2f, FontStyle.Regular, scale);
        fBold = ScaledFont(uiFamily, 9.2f, FontStyle.Bold, scale);
        fSmall = ScaledFont(uiFamily, 8.0f, FontStyle.Bold, scale);
        fIcon = ScaledFont(iconFamily, 10.8f, FontStyle.Regular, scale);
    }

    void DisposeFonts()
    {
        if (fText != null) { fText.Dispose(); fText = null; }
        if (fBold != null) { fBold.Dispose(); fBold = null; }
        if (fSmall != null) { fSmall.Dispose(); fSmall = null; }
        if (fIcon != null) { fIcon.Dispose(); fIcon = null; }
    }

    static string FontOr(string want, string fallback)
    {
        foreach (FontFamily ff in FontFamily.Families)
            if (string.Equals(ff.Name, want, StringComparison.OrdinalIgnoreCase)) return ff.Name;
        return fallback;
    }

    int S(int px) { return (int)Math.Round(px * scale); }

    int Thickness { get { return IsVertical ? S(44) : S(34); } }

    public bool UnderFullscreen { get { return fullscreenWnd != IntPtr.Zero; } }

    public void InvalidateVisualiser() { if (visRect.Width > 0) Invalidate(visRect); }

    bool IsVertical { get { return ctrl.Edge == BarEdge.Left || ctrl.Edge == BarEdge.Right; } }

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

    public void ShowAndRegister()
    {
        // Initial placement before creating handle
        Rectangle b = screen.Bounds;
        int thick = Thickness;
        Bounds = ComputeBounds(b, thick);
        Show();
        try
        {
            SetScale(GetDpiForWindow(Handle));
        }
        catch { }
        RegisterAppBar();
        PositionAppBar();
    }

    public bool IsOn(Screen s) { return s.DeviceName == screen.DeviceName && s.Bounds == screen.Bounds; }

    public void Reposition() { PositionAppBar(); }

    // Started before Explorer (or its "taskbar created" message was missed): swap the reserved strip for a real AppBar
    public void CheckRegistration()
    {
        if (IsDisposed || !IsHandleCreated || !HasExplorerShell()) return;
        if (registered && usedSpiWorkArea) { PositionAppBar(); return; }
        // Explorer refused the bar, or has restarted without it noticing
        if (registered && TrayHost.RealTaskbar() == taskbar) return;
        registered = false;
        RegisterAppBar();
        PositionAppBar();
    }

    bool Covers(IntPtr h)
    {
        RECT r;
        if (h == IntPtr.Zero || !IsWindowVisible(h) || IsIconic(h) || !GetWindowRect(h, out r)) return false;
        Rectangle b = screen.Bounds;
        return r.left <= b.Left && r.top <= b.Top && r.right >= b.Right && r.bottom >= b.Bottom;
    }

    static bool IsDesktopOrTool(IntPtr h)
    {
        if ((GetWindowLong(h, -20) & WS_EX_TOOLWINDOW) != 0) return true;
        StringBuilder sb = new StringBuilder(64);
        GetClassName(h, sb, sb.Capacity);
        string cls = sb.ToString();
        // The desktop, and what Windows lays over the whole screen for a moment: Alt+Tab, Task View, Start, search
        if (cls == "Progman" || cls == "WorkerW" || cls == "XamlExplorerHostIslandWindow" || cls == "MultitaskingViewFrame"
            || cls == "ForegroundStaging" || cls == "Windows.UI.Core.CoreWindow" || cls == "Shell_TrayWnd") return true;
        sb.Length = 0;
        GetWindowText(h, sb, sb.Capacity);
        return sb.ToString().StartsWith("Win11Magic");
    }

    // Called every tick with the active window. A video left playing full screen here keeps the bar down while
    // you work on another monitor; another window coming to the front on this one brings it back.
    public void CheckFullscreen(IntPtr foreground)
    {
        if (foreground == IntPtr.Zero || !IsHandleCreated || foreground == Handle) return;
        IntPtr next = IntPtr.Zero;
        if (Covers(foreground) && !IsDesktopOrTool(foreground)) next = foreground;
        else if (fullscreenWnd != IntPtr.Zero && Covers(fullscreenWnd)
            && Screen.FromHandle(foreground).DeviceName != screen.DeviceName) next = fullscreenWnd;
        // A window that only covers the screen for an instant must not make the bar blink
        if (next != IntPtr.Zero && fullscreenWnd == IntPtr.Zero && ++coveredTicks < 2) return;
        coveredTicks = 0;
        if ((next != IntPtr.Zero) != (fullscreenWnd != IntPtr.Zero))
        {
            // HWND_BOTTOM under a full-screen window, HWND_TOPMOST otherwise; never moves, resizes or activates
            SetWindowPos(Handle, next != IntPtr.Zero ? (IntPtr)1 : (IntPtr)(-1), 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0010);
        }
        fullscreenWnd = next;
    }

    Rectangle ComputeBounds(Rectangle b, int thick)
    {
        if (ctrl.Edge == BarEdge.Bottom) return new Rectangle(b.Left, b.Bottom - thick, b.Width, thick);
        if (ctrl.Edge == BarEdge.Left) return new Rectangle(b.Left, b.Top, thick, b.Height);
        if (ctrl.Edge == BarEdge.Right) return new Rectangle(b.Right - thick, b.Top, thick, b.Height);
        return new Rectangle(b.Left, b.Top, b.Width, thick);
    }

    static bool HasExplorerShell()
    {
        return TrayHost.RealTaskbar() != IntPtr.Zero;
    }

    void RegisterAppBar()
    {
        if (registered || !IsHandleCreated) return;
        if (HasExplorerShell())
        {
            APPBARDATA abd = new APPBARDATA();
            abd.cbSize = Marshal.SizeOf(typeof(APPBARDATA));
            abd.hWnd = Handle;
            abd.uCallbackMessage = CALLBACK_MSG;
            SHAppBarMessage(ABM_REMOVE, ref abd);    // refused if Explorer still knows this window from before
            if (SHAppBarMessage(ABM_NEW, ref abd) == UIntPtr.Zero) return;    // CheckRegistration tries again
            taskbar = TrayHost.RealTaskbar();
            usedSpiWorkArea = false;
        }
        else
        {
            usedSpiWorkArea = true;
        }
        registered = true;
    }

    void PositionAppBar()
    {
        if (!registered || !IsHandleCreated) return;
        Rectangle b = screen.Bounds;
        int thick = Thickness;

        if (!HasExplorerShell())
        {
            // Custom Shell mode (no explorer.exe): reserve screen edge directly via SPI_SETWORKAREA
            usedSpiWorkArea = true;
            Rectangle nextB = ComputeBounds(b, thick);
            if (Bounds != nextB) Bounds = nextB;
            RECT wa = new RECT { left = b.Left, top = b.Top, right = b.Right, bottom = b.Bottom };
            if (ctrl.Edge == BarEdge.Top) wa.top += thick;
            else if (ctrl.Edge == BarEdge.Bottom) wa.bottom -= thick;
            else if (ctrl.Edge == BarEdge.Left) wa.left += thick;
            else wa.right -= thick;
            SystemParametersInfo(SPI_SETWORKAREA, 0, ref wa, SPIF_SENDCHANGE);
            return;
        }

        if (usedSpiWorkArea)
        {
            // Explorer wasn't up when this bar registered, so Windows doesn't know it yet
            UnregisterAppBar();
            RegisterAppBar();
        }

        APPBARDATA abd = new APPBARDATA();
        abd.cbSize = Marshal.SizeOf(typeof(APPBARDATA));
        abd.hWnd = Handle;
        abd.uEdge = (uint)ctrl.Edge;
        abd.rc.left = b.Left;
        abd.rc.top = b.Top;
        abd.rc.right = b.Right;
        abd.rc.bottom = b.Bottom;

        SHAppBarMessage(ABM_QUERYPOS, ref abd);

        // Always right at the edge of the monitor. Explorer moves a bar inwards while it still counts the strip of one
        // that was just closed, and that left an empty gap above the bar.
        Rectangle nextBounds = ComputeBounds(b, thick);
        abd.rc.left = nextBounds.Left;
        abd.rc.top = nextBounds.Top;
        abd.rc.right = nextBounds.Right;
        abd.rc.bottom = nextBounds.Bottom;
        SHAppBarMessage(ABM_SETPOS, ref abd);
        if (Bounds != nextBounds) Bounds = nextBounds;
    }

    void UnregisterAppBar()
    {
        if (registered && IsHandleCreated)
        {
            if (usedSpiWorkArea)
            {
                Rectangle b = screen.Bounds;
                RECT full = new RECT { left = b.Left, top = b.Top, right = b.Right, bottom = b.Bottom };
                SystemParametersInfo(SPI_SETWORKAREA, 0, ref full, SPIF_SENDCHANGE);
            }
            else
            {
                APPBARDATA abd = new APPBARDATA();
                abd.cbSize = Marshal.SizeOf(typeof(APPBARDATA));
                abd.hWnd = Handle;
                SHAppBarMessage(ABM_REMOVE, ref abd);
            }
            registered = false;
            usedSpiWorkArea = false;
        }
    }

    public void UnregisterAndClose()
    {
        UnregisterAppBar();
        if (!IsDisposed) Close();
    }

    protected override void OnFormClosing(FormClosingEventArgs e)
    {
        UnregisterAppBar();
        base.OnFormClosing(e);
    }

    protected override void WndProc(ref Message m)
    {
        if (WM_TASKBARCREATED != 0 && m.Msg == WM_TASKBARCREATED)
        {
            registered = false;
            usedSpiWorkArea = false;
            RegisterAppBar();
            PositionAppBar();
            return;
        }
        if (m.Msg == CALLBACK_MSG && m.WParam.ToInt32() == ABN_POSCHANGED)
        {
            PositionAppBar();
            return;
        }
        base.WndProc(ref m);
        // The monitor's scale was changed in Settings (while a bar is being created, ShowAndRegister sets it)
        if (m.Msg == WM_DPICHANGED && registered)
        {
            SetScale((uint)(m.WParam.ToInt64() & 0xFFFF));
            PositionAppBar();
            Invalidate();
        }
    }

    HitZone FindZone(Point pt)
    {
        for (int i = 0; i < zones.Count; i++)
            if (zones[i].Rect.Contains(pt)) return zones[i];
        return null;
    }

    void OnMouseMoveZone(object sender, MouseEventArgs e)
    {
        if (draggingBar)
        {
            Cursor = Cursors.SizeAll;
            return;
        }
        HitZone z = FindZone(e.Location);
        string id = z != null ? z.Id : "";
        SetTip(z);
        if (z != null && z.Tray != null) ctrl.Tray.Send(z.Tray, 0x200);
        Cursor = z != null ? Cursors.Hand : Cursors.Default;
        if (id != hoveredId)
        {
            hoveredId = id;
            Invalidate();
        }
    }

    void SetTip(HitZone z)
    {
        string text = z == null ? "" : z.Tray != null ? z.Tray.Tip : TipFor(z);
        if (text == tipText) return;
        tipText = text;
        tip.SetToolTip(this, text);
    }

    string TipFor(HitZone z)
    {
        int vol = ctrl.Audio.VolumePct;
        if (z.Id.StartsWith("ws:")) return "Workspace " + (z.WorkspaceIdx + 1);
        switch (z.Id)
        {
            case "menu": return "System menu";
            case "home": return "Folders";
            case "layout": return "Tiling layout (click for the next one)";
            case "visualiser": return "Play or pause (scroll for volume)";
            case "media_title": return ctrl.MediaTitle;
            case "volume": return vol < 0 ? "Sound" : (ctrl.Audio.Muted ? "Muted" : "Volume " + vol + "%") + " (scroll to change, right-click to mute)";
            case "network": return !ctrl.NetworkUp ? "Not connected" : ctrl.NetworkWired ? "Connected by cable" : "Wi-Fi";
            case "bluetooth": return ctrl.BluetoothOn ? "Bluetooth" : "Bluetooth is off";
            case "bell": return "Notifications (right-click to clear, middle-click for Do Not Disturb)";
            case "wallpaper": return "Next wallpaper";
            case "theme": return "Themes";
            case "keybinds": return "Keyboard shortcuts";
            case "power": return "Lock, sleep, restart or shut down";
            case "sysstats": return "Processor " + ctrl.CpuPct + "%, memory " + ctrl.RamPct + "%" + (ctrl.HasBattery ? ", battery " + ctrl.BatteryPct + "%" : "") + " (click for Task Manager)";
            case "clock": return DateTime.Now.ToString("dddd d MMMM yyyy");
            case "weather": return ctrl.WeatherCondition;
            case "tray_more": return ctrl.TrayOpen ? "Show fewer icons" : "Show all icons";
        }
        return "";
    }

    void OnMouseUpBar(object sender, MouseEventArgs e)
    {
        if (pressedTray != null)
        {
            TrayItem t = pressedTray;
            pressedTray = null;
            if (e.Button == MouseButtons.Left) ctrl.Tray.Send(t, 0x202, 0x400);         // up, NIN_SELECT
            else if (e.Button == MouseButtons.Right) ctrl.Tray.Send(t, 0x205, 0x7B);    // up, WM_CONTEXTMENU
            else if (e.Button == MouseButtons.Middle) ctrl.Tray.Send(t, 0x208);
            return;
        }
        if (!draggingBar) return;
        draggingBar = false;
        Capture = false;
        Cursor = Cursors.Default;
        Point cur = Cursor.Position;
        int dx = cur.X - dragStartScreen.X;
        int dy = cur.Y - dragStartScreen.Y;
        if (dx * dx + dy * dy < S(24) * S(24)) return;

        Rectangle b = Screen.FromPoint(cur).Bounds;
        int dTop = Math.Abs(cur.Y - b.Top);
        int dBot = Math.Abs(b.Bottom - cur.Y);
        int dLeft = Math.Abs(cur.X - b.Left);
        int dRight = Math.Abs(b.Right - cur.X);
        int min = Math.Min(Math.Min(dTop, dBot), Math.Min(dLeft, dRight));
        BarEdge target = BarEdge.Top;
        if (min == dBot) target = BarEdge.Bottom;
        else if (min == dLeft) target = BarEdge.Left;
        else if (min == dRight) target = BarEdge.Right;
        ctrl.SetEdgeAndPersist(target);
    }

    void OnMouseWheelBar(object sender, MouseEventArgs e)
    {
        HitZone z = FindZone(e.Location);
        if (z != null && (z.Id == "volume" || z.Id == "visualiser"))
        {
            ctrl.ChangeVolume(e.Delta > 0 ? 2 : -2);
            return;
        }
        // Anywhere else on the bar steps through this monitor's workspaces
        ctrl.WorkspaceCommand(e.Delta < 0 ? "cycle-workspace next" : "cycle-workspace previous", screen.Bounds);
    }

    void OnMouseDownZone(object sender, MouseEventArgs e)
    {
        HitZone z = FindZone(e.Location);
        if (z == null)
        {
            if (e.Button == MouseButtons.Left)
            {
                draggingBar = true;
                dragStartScreen = Cursor.Position;
                Capture = true;
                Cursor = Cursors.SizeAll;
            }
            return;
        }

        if (z.Tray != null)
        {
            pressedTray = z.Tray;
            bool twice = e.Clicks == 2;
            if (e.Button == MouseButtons.Left) ctrl.Tray.Send(z.Tray, twice ? 0x203u : 0x201u);
            else if (e.Button == MouseButtons.Right) ctrl.Tray.Send(z.Tray, twice ? 0x206u : 0x204u);
            else if (e.Button == MouseButtons.Middle) ctrl.Tray.Send(z.Tray, 0x207);
        }
        else if (z.Id == "tray_more")
        {
            ctrl.TrayOpen = !ctrl.TrayOpen;
            ctrl.RedrawAll();
        }
        else if (z.Id == "menu")
        {
            if (e.Button == MouseButtons.Right) ctrl.RunTool("Win11 Magic Install Menu.exe", "bar");
            else if (e.Button == MouseButtons.Left) ctrl.RunTool("Win11 Magic Install Menu.exe", "");
        }
        else if (z.Id == "home")
        {
            if (e.Button == MouseButtons.Left) ctrl.TogglePopup("home", this, z.Rect);
        }
        else if (z.Id.StartsWith("ws:"))
        {
            if (e.Button == MouseButtons.Left) ctrl.WorkspaceCommand("focus-workspace " + z.WorkspaceIdx, screen.Bounds);
        }
        else if (z.Id == "layout")
        {
            if (e.Button == MouseButtons.Right) ctrl.WorkspaceCommand("cycle-layout previous", screen.Bounds);
            else ctrl.WorkspaceCommand("cycle-layout next", screen.Bounds);
        }
        else if (z.Id == "media_prev")
        {
            if (e.Button == MouseButtons.Left) ctrl.VolumeKey(VK_MEDIA_PREV);
        }
        else if (z.Id == "media_play" || z.Id == "media_title" || z.Id == "visualiser")
        {
            if (e.Button == MouseButtons.Right) ctrl.VolumeKey(VK_MEDIA_NEXT);
            else if (e.Button == MouseButtons.Left) ctrl.VolumeKey(VK_MEDIA_PLAY_PAUSE);
        }
        else if (z.Id == "media_next")
        {
            if (e.Button == MouseButtons.Left) ctrl.VolumeKey(VK_MEDIA_NEXT);
        }
        else if (z.Id == "sysstats")
        {
            if (e.Button == MouseButtons.Right) ctrl.RunScript("Performance-Mode.ps1", "");
            else if (e.Button == MouseButtons.Left) ctrl.OpenUrl("taskmgr.exe");
        }
        else if (z.Id == "weather")
        {
            if (e.Button == MouseButtons.Right) ctrl.TriggerWeatherFetch(true);
            else if (e.Button == MouseButtons.Left) ctrl.TogglePopup("weather", this, z.Rect);
        }
        else if (z.Id == "volume")
        {
            if (e.Button == MouseButtons.Right) ctrl.ToggleMute();
            else if (e.Button == MouseButtons.Left) ctrl.RunTool("Win11 Magic Install QuickSettings.exe", "--tab sound");
        }
        else if (z.Id == "network")
        {
            if (e.Button == MouseButtons.Middle) ctrl.RunScript("Radios.ps1", "wifi");
            else if (e.Button == MouseButtons.Left) ctrl.RunTool("Win11 Magic Install QuickSettings.exe", "--tab wifi");
        }
        else if (z.Id == "bluetooth")
        {
            if (e.Button == MouseButtons.Middle) ctrl.RunScript("Radios.ps1", "bluetooth");
            else if (e.Button == MouseButtons.Left) ctrl.RunTool("Win11 Magic Install QuickSettings.exe", "--tab bluetooth");
        }
        else if (z.Id == "bell")
        {
            if (e.Button == MouseButtons.Left) ctrl.RunTool("Win11 Magic Install QuickSettings.exe", "--tab notifications");
            else if (e.Button == MouseButtons.Right) ctrl.WriteNotifySignal("clear");
            else if (e.Button == MouseButtons.Middle) ctrl.WriteNotifySignal("dnd");
        }
        else if (z.Id == "wallpaper")
        {
            if (e.Button == MouseButtons.Left) ctrl.RunScript("Next-Wallpaper.ps1", "");
        }
        else if (z.Id == "theme")
        {
            if (e.Button == MouseButtons.Left) ctrl.RunTool("Win11 Magic Install Themes.exe", "");
        }
        else if (z.Id == "keybinds")
        {
            if (e.Button == MouseButtons.Left) ctrl.RunTool("Win11 Magic Install Keybinds.exe", "");
        }
        else if (z.Id == "power")
        {
            if (e.Button == MouseButtons.Left) ctrl.RunTool("Win11 Magic Install Menu.exe", "system");
        }
        else if (z.Id == "clock")
        {
            if (e.Button == MouseButtons.Right) ctrl.OpenUrl("ms-clock:");
            else if (e.Button == MouseButtons.Left) ctrl.TogglePopup("calendar", this, z.Rect);
        }
    }

    const TextFormatFlags Plain = TextFormatFlags.NoPrefix | TextFormatFlags.NoPadding | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine;
    const TextFormatFlags Centred = Plain | TextFormatFlags.HorizontalCenter;

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        BarTheme t = ctrl.Theme;
        // Filled before smoothing is on: a smoothed fill leaves a pale line along its top and left edge
        using (SolidBrush bg = new SolidBrush(t.Bg)) g.FillRectangle(bg, e.ClipRectangle);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.PixelOffsetMode = PixelOffsetMode.Half;

        // The visualiser redraws 30 times a second: leave the rest of the bar alone then
        if (visRect.Width > 0 && visRect.Contains(e.ClipRectangle)) { PaintVisualiser(g, t); return; }

        zones.Clear();
        visRect = Rectangle.Empty;
        if (IsVertical) PaintVertical(g, t);
        else PaintHorizontal(g, t);
    }

    static void FillRound(Graphics g, Color c, Rectangle r, int radius)
    {
        if (r.Width <= 0 || r.Height <= 0) return;
        int d = Math.Min(radius * 2, Math.Min(r.Width, r.Height));
        using (SolidBrush br = new SolidBrush(c))
        {
            if (d < 2) { g.FillRectangle(br, r); return; }
            using (GraphicsPath p = new GraphicsPath())
            {
                p.AddArc(r.X, r.Y, d, d, 180, 90);
                p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
                p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
                p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
                p.CloseFigure();
                g.FillPath(br, p);
            }
        }
    }

    static double Luminance(Color c) { return (0.299 * c.R + 0.587 * c.G + 0.114 * c.B) / 255.0; }

    // Whichever of the theme's two text colours is easier to read on the accent
    static Color OnAccent(BarTheme t)
    {
        double a = Luminance(t.Accent);
        return Math.Abs(a - Luminance(t.Bg)) >= Math.Abs(a - Luminance(t.Fg)) ? t.Bg : t.Fg;
    }

    static int TextWidth(Graphics g, string text, Font f)
    {
        return TextRenderer.MeasureText(g, text, f, new Size(int.MaxValue, int.MaxValue), TextFormatFlags.NoPrefix | TextFormatFlags.NoPadding | TextFormatFlags.SingleLine).Width;
    }

    // Makes an area clickable, and marks it while the mouse is on it
    bool AddZone(Graphics g, BarTheme t, Rectangle r, string id, int wsIdx)
    {
        zones.Add(new HitZone { Rect = r, Id = id, WorkspaceIdx = wsIdx });
        if (hoveredId != id) return false;
        Rectangle mark = IsVertical ? Rectangle.Inflate(r, -S(6), 0) : Rectangle.Inflate(r, 0, -S(5));
        FillRound(g, t.Hover, mark, S(6));
        return true;
    }

    // Fonts leave uneven room above and below, so centring the line of text leaves what you see a pixel or two off, and
    // every icon off by its own amount. Each is drawn once out of sight to find where its pixels are, then shifted.
    readonly Dictionary<string, Point> inkShift = new Dictionary<string, Point>();

    void DrawInk(Graphics g, string text, Font font, Rectangle r, Color c, TextFormatFlags flags)
    {
        if (string.IsNullOrEmpty(text) || r.Width <= 0 || r.Height <= 0) return;
        bool icon = font == fIcon;
        Point p = InkShift(icon ? text : "0", font, icon ? r.Width : S(24), r.Height);
        r.Offset(icon ? p.X : 0, p.Y);
        TextRenderer.DrawText(g, text, font, r, c, flags);
    }

    Point InkShift(string text, Font font, int w, int h)
    {
        string key = text + "|" + font.Size + font.Style + "|" + w + "|" + h;
        Point p;
        if (inkShift.TryGetValue(key, out p)) return p;
        using (Bitmap b = new Bitmap(w, h))
        {
            using (Graphics g = Graphics.FromImage(b))
            {
                g.Clear(Color.Black);
                TextRenderer.DrawText(g, text, font, new Rectangle(0, 0, w, h), Color.White, Color.Black, Centred);
            }
            int x0 = w, x1 = -1, y0 = h, y1 = -1;
            for (int y = 0; y < h; y++)
                for (int x = 0; x < w; x++)
                    if (b.GetPixel(x, y).G > 90)
                    {
                        if (x < x0) x0 = x;
                        if (x > x1) x1 = x;
                        if (y < y0) y0 = y;
                        if (y > y1) y1 = y;
                    }
            if (x1 >= 0) p = new Point((int)Math.Floor((w - 1 - x0 - x1) / 2.0), (int)Math.Floor((h - 1 - y0 - y1) / 2.0));
        }
        inkShift[key] = p;
        return p;
    }

    void Button(Graphics g, BarTheme t, Rectangle r, string id, string text, Font font, Color fg)
    {
        bool hover = AddZone(g, t, r, id, -1);
        DrawInk(g, text, font, r, hover ? t.Accent : fg, Centred | TextFormatFlags.EndEllipsis);
    }

    // Empty workspaces are faint, ones with windows are bright, and the one on this screen is a filled pill.
    // 1 to 5 are always there; higher ones appear when they are used. Returns where the group ends.
    int PaintWorkspaces(Graphics g, BarTheme t, int start)
    {
        KomorebiSnapshot k = ctrl.Komo;
        MonitorSpaces m = k.For(screen.Bounds);
        int cell = S(24), wide = S(34), pad = S(3), total = pad * 2;
        for (int i = 0; i < 10; i++)
            if (i < 5 || (k.Online && (m.Populated[i] || m.ActiveWorkspace == i))) total += k.Online && m.ActiveWorkspace == i ? wide : cell;

        bool v = IsVertical;
        int inset = v ? S(7) : S(4);
        FillRound(g, t.Bg2, v ? new Rectangle(inset, start, Width - inset * 2, total) : new Rectangle(start, inset, total, Height - inset * 2), S(9));
        int at = start + pad;
        for (int i = 0; i < 10; i++)
        {
            bool active = k.Online && m.ActiveWorkspace == i;
            bool used = k.Online && m.Populated[i];
            if (i >= 5 && !active && !used) continue;
            int len = active ? wide : cell;
            Rectangle zone = v ? new Rectangle(0, at, Width, len) : new Rectangle(at, 0, len, Height);
            Rectangle pill = v ? new Rectangle(inset + pad, at, Width - (inset + pad) * 2, len) : new Rectangle(at, inset + pad, len, Height - (inset + pad) * 2);
            string id = "ws:" + i;
            zones.Add(new HitZone { Rect = zone, Id = id, WorkspaceIdx = i });
            Color fg = used ? t.Fg : t.Faint;
            if (active) { FillRound(g, t.Accent, pill, S(7)); fg = OnAccent(t); }
            else if (hoveredId == id) { FillRound(g, t.Hover, pill, S(7)); fg = t.Fg; }
            DrawInk(g, i == 9 ? "0" : (i + 1).ToString(), active || used ? fBold : fText, pill, fg, Centred);
            at += len;
        }
        return start + total;
    }

    static int VisualiserWidth(float scale) { return AudioMonitor.Bands * (int)Math.Round(5 * scale); }

    // Drawn on its own 30 times a second, so nothing else may be painted inside visRect
    void PaintVisualiser(Graphics g, BarTheme t)
    {
        if (hoveredId == "visualiser") FillRound(g, t.Bg2, visRect, S(6));
        float[] levels = ctrl.Audio.Levels;
        if (IsVertical)
        {
            // A side bar is too narrow for all of them: show each pair as one
            float[] half = new float[levels.Length / 2];
            for (int i = 0; i < half.Length; i++) half[i] = Math.Max(levels[i * 2], levels[i * 2 + 1]);
            levels = half;
        }
        int step = S(5), w = Math.Max(2, S(3)), x = visRect.X + (visRect.Width - (step * levels.Length - (step - w))) / 2;
        int room = visRect.Height - S(6);
        for (int i = 0; i < levels.Length; i++)
        {
            float v = Math.Max(0f, Math.Min(1f, levels[i]));
            int h = Math.Max(w, (int)Math.Round(room * v));
            Color c = BarTheme.Mix(t.Faint, t.Accent, Math.Min(1.0, v * 4));
            FillRound(g, c, new Rectangle(x + i * step, visRect.Y + (visRect.Height - h) / 2, w, h), w / 2);
        }
    }

    public Rectangle TrayRect(TrayItem t)
    {
        foreach (HitZone z in zones) if (z.Tray == t) return RectangleToScreen(z.Rect);
        return Rectangle.Empty;
    }

    // Tray icons, laid out backwards from "end" (right to left, or upwards on a side bar). Returns where they start.
    int PaintTray(Graphics g, BarTheme t, int end, int limit)
    {
        List<TrayItem> show = new List<TrayItem>();
        foreach (TrayItem i in ctrl.Tray.Items) if (!i.Hidden && i.Icon != null) show.Add(i);
        if (show.Count == 0) return end;
        int cell = S(26), room = (end - limit) / cell;
        int few = Math.Min(show.Count <= 4 || ctrl.TrayOpen ? show.Count : 3, show.Count);
        bool more = show.Count > 4;
        if (few + (more ? 1 : 0) > room) { few = Math.Max(0, room - 1); more = room > 0; }
        InterpolationMode old = g.InterpolationMode;
        g.InterpolationMode = InterpolationMode.HighQualityBicubic;
        for (int n = 0; n < few; n++)
        {
            end -= cell;
            TrayItem i = show[n];
            Rectangle r = IsVertical ? new Rectangle(0, end, Width, cell) : new Rectangle(end, 0, cell, Height);
            AddZone(g, t, r, "tray:" + i.Key, -1);
            zones[zones.Count - 1].Tray = i;
            int d = S(16);
            g.DrawImage(i.Icon, new Rectangle(r.X + (r.Width - d) / 2, r.Y + (r.Height - d) / 2, d, d));
        }
        g.InterpolationMode = old;
        if (more)
        {
            end -= cell;
            string glyph = IsVertical ? (ctrl.TrayOpen ? "\U000F0140" : "\U000F0143") : (ctrl.TrayOpen ? "\U000F0142" : "\U000F0141");
            Button(g, t, IsVertical ? new Rectangle(0, end, Width, cell) : new Rectangle(end, 0, cell, Height), "tray_more", glyph, fIcon, t.Sub);
        }
        return end;
    }

    string VolumeGlyph()
    {
        int v = ctrl.Audio.VolumePct;
        if (ctrl.Audio.Muted || v == 0) return "\U000F0581";
        return v < 0 || v > 60 ? "\U000F057E" : v > 25 ? "\U000F0580" : "\U000F057F";
    }

    string NetworkGlyph()
    {
        if (!ctrl.NetworkUp) return "\U000F092E";
        return ctrl.NetworkWired ? "\U000F0200" : "\U000F0928";
    }

    void PaintHorizontal(Graphics g, BarTheme t)
    {
        int H = Height, W = Width;

        // ---- Left: menu, folders, workspaces, layout
        int lx = S(8);
        Button(g, t, new Rectangle(lx, 0, S(30), H), "menu", "\U000F035C", fIcon, t.Accent);
        lx += S(30);
        bool narrow = W < S(900);      // a portrait or heavily scaled monitor: keep room for the clock
        if (!narrow) { Button(g, t, new Rectangle(lx, 0, S(28), H), "home", "\U000F02DC", fIcon, t.Sub); lx += S(28); }
        lx += S(6);
        lx = PaintWorkspaces(g, t, lx) + S(6);
        string layout = ctrl.Komo.For(screen.Bounds).LayoutName;
        if (!narrow)
        {
            int layW = TextWidth(g, layout, fSmall) + S(14);
            Button(g, t, new Rectangle(lx, 0, layW, H), "layout", layout, fSmall, t.Sub);
            lx += layW + S(8);
        }

        // ---- Right, from the edge inwards: power, tools, then the status pill
        int rx = W - S(8);
        rx -= S(28); Button(g, t, new Rectangle(rx, 0, S(28), H), "power", "\U000F0425", fIcon, t.Sub);
        rx -= S(26); Button(g, t, new Rectangle(rx, 0, S(26), H), "keybinds", "\U000F030C", fIcon, t.Sub);
        rx -= S(26); Button(g, t, new Rectangle(rx, 0, S(26), H), "theme", "\U000F03D8", fIcon, t.Sub);
        rx -= S(26); Button(g, t, new Rectangle(rx, 0, S(26), H), "wallpaper", "\U000F0E09", fIcon, t.Sub);
        rx -= S(8);

        int vol = ctrl.Audio.VolumePct;
        string volText = vol < 0 ? "" : vol + "%";
        int volTextW = vol < 0 ? 0 : TextWidth(g, "100%", fText) + S(4);    // room for 100, so nothing shifts
        int volW = S(28) + volTextW;
        int statusW = S(28) * 3 + volW + S(8);
        rx -= statusW;
        FillRound(g, t.Bg2, new Rectangle(rx, S(4), statusW, H - S(8)), S(9));
        int sx = rx + S(4);
        Rectangle vr = new Rectangle(sx, 0, volW, H);
        bool volHover = AddZone(g, t, vr, "volume", -1);
        DrawInk(g, VolumeGlyph(), fIcon, new Rectangle(sx, 0, S(28), H), volHover ? t.Accent : t.Fg, Centred);
        if (volTextW > 0) DrawInk(g, volText, fText, new Rectangle(sx + S(27), 0, volTextW + S(1), H), ctrl.Audio.Muted ? t.Sub : t.Fg, Plain);
        sx += volW;
        Button(g, t, new Rectangle(sx, 0, S(28), H), "network", NetworkGlyph(), fIcon, ctrl.NetworkUp ? t.Fg : t.Sub);
        Button(g, t, new Rectangle(sx + S(28), 0, S(28), H), "bluetooth", ctrl.BluetoothOn ? "\U000F00AF" : "\U000F00B2", fIcon, ctrl.BluetoothOn ? t.Fg : t.Sub);
        Button(g, t, new Rectangle(sx + S(56), 0, S(28), H), "bell", ctrl.BellGlyph, fIcon, t.Fg);
        rx -= S(6);
        // They may use half of what is left beside the clock; the rest is for the numbers and the song
        rx = PaintTray(g, t, rx, Math.Max(lx + S(200), Math.Min(rx, W / 2 + S(100)))) - S(4);

        // ---- Middle: the clock in the exact centre, the visualiser before it, the weather after it
        DateTime now = DateTime.Now;
        string date = now.ToString("ddd d MMM"), time = now.ToString("HH:mm");
        int dateW = TextWidth(g, date, fText), timeW = TextWidth(g, time, fBold);
        if (dateW + S(8) + timeW + S(20) > rx - lx) { date = ""; dateW = -S(8); }
        int clkW = dateW + S(8) + timeW + S(20);
        int cl = (W - clkW) / 2;
        if (cl + clkW > rx) cl = rx - clkW;
        if (cl < lx) cl = lx;
        int cr = cl + clkW;
        if (cr <= rx)
        {
            AddZone(g, t, new Rectangle(cl, 0, clkW, H), "clock", -1);
            if (date.Length > 0) DrawInk(g, date, fText, new Rectangle(cl + S(10), 0, dateW + S(2), H), t.Sub, Plain);
            DrawInk(g, time, fBold, new Rectangle(cl + S(18) + dateW, 0, timeW + S(2), H), t.Fg, Plain);
        }
        int visW = VisualiserWidth(scale) + S(10);
        if (cl - visW - S(4) >= lx)
        {
            cl -= visW + S(4);
            visRect = new Rectangle(cl, S(5), visW, H - S(10));
            zones.Add(new HitZone { Rect = new Rectangle(cl, 0, visW, H), Id = "visualiser", WorkspaceIdx = -1 });
            PaintVisualiser(g, t);
        }
        // Weather (shares YASB_WEATHER_API_KEY / Set-Weather.ps1; hidden if no key is set)
        if (ctrl.WeatherEnabled && !string.IsNullOrEmpty(ctrl.WeatherTemp))
        {
            int tmpW = TextWidth(g, ctrl.WeatherTemp, fText), wtW = S(26) + tmpW + S(8);
            if (cr + S(4) + wtW <= rx)
            {
                cr += S(4);
                AddZone(g, t, new Rectangle(cr, 0, wtW, H), "weather", -1);
                DrawInk(g, ctrl.WeatherIcon, fIcon, new Rectangle(cr, 0, S(26), H), t.Accent, Centred);
                DrawInk(g, ctrl.WeatherTemp, fText, new Rectangle(cr + S(26), 0, tmpW + S(2), H), t.Fg, Plain);
                cr += wtW;
            }
        }
        cr += S(16);

        // ---- Between the clock and the status pill: processor and memory, then what is playing
        int numW = TextWidth(g, "100%", fText) + S(2);
        string bat = ctrl.HasBattery ? ctrl.BatteryPct + "%" : "";
        int statW = (S(22) + numW) * (bat.Length > 0 ? 3 : 2) + S(8);
        if (rx - statW >= cr)
        {
            rx -= statW;
            AddZone(g, t, new Rectangle(rx, 0, statW, H), "sysstats", -1);
            int px = rx + S(4);
            px = PaintStat(g, t, px, numW, "\U000F0EE0", ctrl.CpuPct + "%", ctrl.CpuPct >= 85);
            px = PaintStat(g, t, px, numW, "\U000F035B", ctrl.RamPct + "%", ctrl.RamPct >= 90);
            if (bat.Length > 0) PaintStat(g, t, px, numW, ctrl.BatteryCharging ? "\U000F0084" : "\U000F0079", bat, ctrl.BatteryPct <= 15);
            rx -= S(8);
        }
        if (!string.IsNullOrEmpty(ctrl.MediaTitle) && rx - S(72) - S(60) >= cr)
        {
            rx -= S(24); Button(g, t, new Rectangle(rx, 0, S(24), H), "media_next", "\U000F04AD", fIcon, t.Sub);
            rx -= S(24); Button(g, t, new Rectangle(rx, 0, S(24), H), "media_play", "\U000F040E", fIcon, t.Accent);
            rx -= S(24); Button(g, t, new Rectangle(rx, 0, S(24), H), "media_prev", "\U000F04AE", fIcon, t.Sub);
            int mw = Math.Min(Math.Min(S(240), rx - cr), TextWidth(g, ctrl.MediaTitle, fText) + S(14));
            rx -= mw;
            Rectangle mr = new Rectangle(rx, 0, mw, H);
            AddZone(g, t, mr, "media_title", -1);
            DrawInk(g, ctrl.MediaTitle, fText, Rectangle.Inflate(mr, -S(6), 0), t.Fg, Plain | TextFormatFlags.EndEllipsis);
        }

        // ---- The active window, up to the visualiser
        int room = cl - S(16) - lx;
        if (room > S(60) && !string.IsNullOrEmpty(ctrl.ActiveTitle))
        {
            Bitmap ico = ctrl.ActiveIcon;
            if (ico != null)
            {
                int d = S(16);
                InterpolationMode old = g.InterpolationMode;
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.DrawImage(ico, new Rectangle(lx, (H - d) / 2, d, d));
                g.InterpolationMode = old;
                lx += d + S(8);
                room -= d + S(8);
            }
            DrawInk(g, ctrl.ActiveTitle, fText, new Rectangle(lx, 0, Math.Min(room, S(520)), H), t.Sub, Plain | TextFormatFlags.EndEllipsis);
        }
    }

    int PaintStat(Graphics g, BarTheme t, int x, int numW, string glyph, string text, bool high)
    {
        DrawInk(g, glyph, fIcon, new Rectangle(x, 0, S(20), Height), high ? t.Accent : t.Faint, Centred);
        DrawInk(g, text, fText, new Rectangle(x + S(21), 0, numW, Height), high ? t.Fg : t.Sub, Plain);
        return x + S(22) + numW;
    }

    void PaintVertical(Graphics g, BarTheme t)
    {
        int W = Width, H = Height;

        // ---- From the top: menu, folders, workspaces, layout
        int ty = S(8);
        Button(g, t, new Rectangle(0, ty, W, S(30)), "menu", "\U000F035C", fIcon, t.Accent);
        ty += S(30);
        Button(g, t, new Rectangle(0, ty, W, S(28)), "home", "\U000F02DC", fIcon, t.Sub);
        ty += S(28) + S(6);
        ty = PaintWorkspaces(g, t, ty) + S(6);
        Button(g, t, new Rectangle(0, ty, W, S(24)), "layout", ctrl.Komo.For(screen.Bounds).LayoutName, fSmall, t.Sub);
        ty += S(24) + S(8);

        // ---- From the bottom: power, tools, status pill, clock
        int by = H - S(8);
        by -= S(28); Button(g, t, new Rectangle(0, by, W, S(28)), "power", "\U000F0425", fIcon, t.Sub);
        by -= S(26); Button(g, t, new Rectangle(0, by, W, S(26)), "keybinds", "\U000F030C", fIcon, t.Sub);
        by -= S(26); Button(g, t, new Rectangle(0, by, W, S(26)), "theme", "\U000F03D8", fIcon, t.Sub);
        by -= S(26); Button(g, t, new Rectangle(0, by, W, S(26)), "wallpaper", "\U000F0E09", fIcon, t.Sub);
        by -= S(8);
        int cell = S(28);
        by -= cell * 4 + S(6);
        FillRound(g, t.Bg2, new Rectangle(S(7), by, W - S(14), cell * 4 + S(6)), S(9));
        int sy = by + S(3);
        Button(g, t, new Rectangle(0, sy, W, cell), "volume", VolumeGlyph(), fIcon, t.Fg);
        Button(g, t, new Rectangle(0, sy + cell, W, cell), "network", NetworkGlyph(), fIcon, ctrl.NetworkUp ? t.Fg : t.Sub);
        Button(g, t, new Rectangle(0, sy + cell * 2, W, cell), "bluetooth", ctrl.BluetoothOn ? "\U000F00AF" : "\U000F00B2", fIcon, ctrl.BluetoothOn ? t.Fg : t.Sub);
        Button(g, t, new Rectangle(0, sy + cell * 3, W, cell), "bell", ctrl.BellGlyph, fIcon, t.Fg);
        by -= S(6);
        by = PaintTray(g, t, by, ty + (by - ty) / 2) - S(2);

        DateTime now = DateTime.Now;
        if (by - S(38) < ty) return;
        by -= S(38);
        AddZone(g, t, new Rectangle(0, by, W, S(38)), "clock", -1);
        DrawInk(g, now.ToString("HH"), fBold, new Rectangle(0, by + S(2), W, S(17)), t.Fg, Centred);
        DrawInk(g, now.ToString("mm"), fBold, new Rectangle(0, by + S(19), W, S(17)), t.Accent, Centred);
        by -= S(6);

        if (ctrl.WeatherEnabled && !string.IsNullOrEmpty(ctrl.WeatherTemp) && by - S(24) >= ty)
        {
            by -= S(24);
            Button(g, t, new Rectangle(0, by, W, S(24)), "weather", ctrl.WeatherTemp, fText, t.Fg);
            by -= S(4);
        }
        if (by - S(36) >= ty)
        {
            by -= S(36);
            AddZone(g, t, new Rectangle(0, by, W, S(36)), "sysstats", -1);
            DrawInk(g, "C " + ctrl.CpuPct, fSmall, new Rectangle(0, by + S(3), W, S(15)), ctrl.CpuPct >= 85 ? t.Fg : t.Sub, Centred);
            DrawInk(g, "R " + ctrl.RamPct, fSmall, new Rectangle(0, by + S(18), W, S(15)), ctrl.RamPct >= 90 ? t.Fg : t.Sub, Centred);
            by -= S(4);
        }
        if (by - S(30) >= ty)
        {
            by -= S(30);
            visRect = new Rectangle(S(2), by, W - S(4), S(30));
            zones.Add(new HitZone { Rect = new Rectangle(0, by, W, S(30)), Id = "visualiser", WorkspaceIdx = -1 });
            PaintVisualiser(g, t);
        }
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing)
        {
            UnregisterAppBar();
            DisposeFonts();
            tip.Dispose();
        }
        base.Dispose(disposing);
    }
}

// ---- Sound: the volume, and the levels for the visualiser
[ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
class MMDeviceEnumeratorCom { }

[ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDeviceEnumerator
{
    [PreserveSig] int EnumAudioEndpoints(int flow, int mask, out IntPtr devices);
    [PreserveSig] int GetDefaultAudioEndpoint(int flow, int role, out IMMDevice device);
}

[ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IMMDevice
{
    [PreserveSig] int Activate(ref Guid iid, int clsCtx, IntPtr prms, [MarshalAs(UnmanagedType.IUnknown)] out object o);
    [PreserveSig] int OpenPropertyStore(int access, out IntPtr store);
    [PreserveSig] int GetId([MarshalAs(UnmanagedType.LPWStr)] out string id);
}

[ComImport, Guid("C02216F6-8C67-4B5B-9D00-D008E73E0064"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioMeterInformation
{
    [PreserveSig] int GetPeakValue(out float peak);
}

[ComImport, Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioEndpointVolume
{
    [PreserveSig] int RegisterControlChangeNotify(IntPtr cb);
    [PreserveSig] int UnregisterControlChangeNotify(IntPtr cb);
    [PreserveSig] int GetChannelCount(out uint n);
    [PreserveSig] int SetMasterVolumeLevel(float db, IntPtr ctx);
    [PreserveSig] int SetMasterVolumeLevelScalar(float v, IntPtr ctx);
    [PreserveSig] int GetMasterVolumeLevel(out float db);
    [PreserveSig] int GetMasterVolumeLevelScalar(out float v);
    [PreserveSig] int SetChannelVolumeLevel(uint ch, float db, IntPtr ctx);
    [PreserveSig] int SetChannelVolumeLevelScalar(uint ch, float v, IntPtr ctx);
    [PreserveSig] int GetChannelVolumeLevel(uint ch, out float db);
    [PreserveSig] int GetChannelVolumeLevelScalar(uint ch, out float v);
    [PreserveSig] int SetMute(int mute, IntPtr ctx);
    [PreserveSig] int GetMute(out int mute);
}

[ComImport, Guid("1CB9AD4C-DBFA-4C32-B178-C2F568A703B2"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioClient
{
    [PreserveSig] int Initialize(int share, uint flags, long duration, long period, IntPtr format, IntPtr session);
    [PreserveSig] int GetBufferSize(out uint frames);
    [PreserveSig] int GetStreamLatency(out long latency);
    [PreserveSig] int GetCurrentPadding(out uint frames);
    [PreserveSig] int IsFormatSupported(int share, IntPtr format, out IntPtr closest);
    [PreserveSig] int GetMixFormat(out IntPtr format);
    [PreserveSig] int GetDevicePeriod(out long normal, out long minimum);
    [PreserveSig] int Start();
    [PreserveSig] int Stop();
    [PreserveSig] int Reset();
    [PreserveSig] int SetEventHandle(IntPtr ev);
    [PreserveSig] int GetService(ref Guid iid, [MarshalAs(UnmanagedType.IUnknown)] out object o);
}

[ComImport, Guid("C8ADBD64-E71E-48A0-A4DE-185C395CD317"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAudioCaptureClient
{
    [PreserveSig] int GetBuffer(out IntPtr data, out uint frames, out uint flags, out ulong devicePos, out ulong qpcPos);
    [PreserveSig] int ReleaseBuffer(uint frames);
    [PreserveSig] int GetNextPacketSize(out uint frames);
}

// Listens to what the PC is playing (never to the microphone) on its own thread. The sound is only turned into bar
// heights and dropped. An open stream can keep a PC from going to sleep, so one is only open while something plays:
// until then Windows' own level meter is checked a few times a second, which costs next to nothing.
sealed class AudioMonitor
{
    public const int Bands = 12;
    const int N = 2048;                     // samples per analysis, about 43 ms
    const uint LOOPBACK = 0x00020000;
    const uint SILENT = 2;
    const int CLSCTX_ALL = 23;

    public volatile bool Paused;
    public volatile bool Active;            // the bars are moving
    public volatile bool Muted;
    public volatile int VolumePct = -1;     // -1: no sound device
    public volatile float[] Levels = new float[Bands];

    volatile bool stopping;
    readonly AutoResetEvent wake = new AutoResetEvent(false);
    int nudge, muteFlips;
    Thread thread;

    IMMDeviceEnumerator devices;
    IMMDevice device;
    string deviceId = "";
    IAudioMeterInformation meter;
    IAudioEndpointVolume volume;
    IAudioClient client;
    IAudioCaptureClient capture;
    int rate, channels, bits, blockAlign;
    bool isFloat;
    int thin = 1, mixedCount;               // sound cards at 96 or 192 kHz: average this many samples into one
    float mixed;

    readonly float[] ring = new float[N];
    int ringPos;
    readonly double[] re = new double[N], im = new double[N], window = new double[N];
    readonly float[] smooth = new float[Bands];
    double loudest = 0.02;
    byte[] raw = new byte[0];

    public AudioMonitor()
    {
        for (int i = 0; i < N; i++) window[i] = 0.5 - 0.5 * Math.Cos(2 * Math.PI * i / (N - 1));
    }

    public void Start()
    {
        thread = new Thread(Run);
        thread.IsBackground = true;
        thread.Name = "audio";
        thread.SetApartmentState(ApartmentState.MTA);
        thread.Start();
    }

    public void Stop()
    {
        stopping = true;
        wake.Set();
        if (thread != null) thread.Join(500);
    }

    public void Nudge(int percent) { Interlocked.Add(ref nudge, percent); wake.Set(); }
    public void ToggleMute() { Interlocked.Increment(ref muteFlips); wake.Set(); }

    void Run()
    {
        while (!stopping)
        {
            bool switched = false;
            try { switched = Listen(); }
            catch (Exception) { }           // the device went away: start over
            CloseDevice();
            Levels = new float[Bands];
            Active = false;
            wake.WaitOne(switched ? 50 : 2000);
        }
        if (devices != null) { Marshal.ReleaseComObject(devices); devices = null; }
    }

#if BAR_TEST_AUDIO
    // scripts/test-bar-and-lights.ps1 builds with this: test machines have no sound card, so play a made-up chord
    bool Listen()
    {
        rate = 48000;
        VolumePct = 64;
        long n = 0;
        Random noise = new Random(1);
        while (!stopping)
        {
            for (int i = 0; i < 1600; i++, n++)
            {
                double s = (double)n / rate, beat = 0.55 + 0.45 * Math.Sin(s * 7);
                Push((float)(0.30 * beat * Math.Sin(6.2832 * 70 * s) + 0.16 * Math.Sin(6.2832 * 330 * s)
                    + 0.10 * beat * Math.Sin(6.2832 * 900 * s) + 0.05 * Math.Sin(6.2832 * 2600 * s) + 0.03 * Math.Sin(6.2832 * 7000 * s)
                    + 0.12 * (noise.NextDouble() - 0.5)));
            }
            Analyse();
            Active = true;
            wake.WaitOne(33);
        }
        return false;
    }
#else
    // Returns true when Windows switched to another sound device
    bool Listen()
    {
        if (!OpenDevice()) { VolumePct = -1; return false; }
        int lastSlow = Environment.TickCount - 10000, lastCheck = Environment.TickCount, lastLoud = 0, lastPacket = 0, retryAt = 0;
        bool mayRetry = true;
        while (!stopping)
        {
            int now = Environment.TickCount;
            if (now - lastSlow >= 200)
            {
                lastSlow = now;
                float v; int m;
                if (volume.GetMasterVolumeLevelScalar(out v) != 0 || volume.GetMute(out m) != 0) return false;
                VolumePct = (int)Math.Round(v * 100);
                Muted = m != 0;
            }
            if (now - lastCheck >= 2000)
            {
                lastCheck = now;
                if (DefaultDeviceId() != deviceId) return true;      // headphones plugged in: follow them
            }
            int by = Interlocked.Exchange(ref nudge, 0), flips = Interlocked.Exchange(ref muteFlips, 0);
            if (by != 0)
            {
                VolumePct = Math.Max(0, Math.Min(100, VolumePct + by));
                volume.SetMasterVolumeLevelScalar(VolumePct / 100f, IntPtr.Zero);
                if (by > 0 && Muted) { Muted = false; volume.SetMute(0, IntPtr.Zero); }
            }
            if (flips % 2 != 0)
            {
                Muted = !Muted;
                volume.SetMute(Muted ? 1 : 0, IntPtr.Zero);
            }
            float peak = 0;
            if (!Paused && meter.GetPeakValue(out peak) != 0) return false;
            if (peak > 0.0005f) lastLoud = now;

            if (capture == null)
            {
                if (!mayRetry && now - retryAt >= 0) mayRetry = true;
                if (peak > 0.0005f && !Paused && mayRetry && !OpenCapture())
                {
                    CloseCapture();         // another program has the device to itself
                    mayRetry = false;
                    retryAt = now + 5000;
                }
                lastPacket = now;
                if (capture == null) { wake.WaitOne(Paused ? 500 : 150); continue; }
            }
            if (Paused || now - lastLoud > 3000)
            {
                CloseCapture();
                Array.Clear(smooth, 0, Bands);
                Levels = new float[Bands];
                Active = false;
                continue;
            }
            if (Drain()) lastPacket = now;
            else if (now - lastPacket > 60) for (int i = 0; i < rate / 30; i++) Push(0);     // nothing arrives while nothing plays
            Analyse();
            Active = true;
            wake.WaitOne(30);
        }
        return false;
    }
#endif

    string DefaultDeviceId()
    {
        IMMDevice d;
        if (devices.GetDefaultAudioEndpoint(0, 0, out d) != 0 || d == null) return "";
        string id;
        try { return d.GetId(out id) == 0 ? id : ""; }
        finally { Marshal.ReleaseComObject(d); }
    }

    T Activate<T>() where T : class
    {
        Guid iid = typeof(T).GUID;
        object o;
        return device.Activate(ref iid, CLSCTX_ALL, IntPtr.Zero, out o) == 0 ? o as T : null;
    }

    bool OpenDevice()
    {
        if (devices == null) devices = (IMMDeviceEnumerator)new MMDeviceEnumeratorCom();
        if (devices.GetDefaultAudioEndpoint(0, 0, out device) != 0 || device == null) return false;
        if (device.GetId(out deviceId) != 0) return false;
        meter = Activate<IAudioMeterInformation>();
        volume = Activate<IAudioEndpointVolume>();
        return meter != null && volume != null;
    }

    bool OpenCapture()
    {
        client = Activate<IAudioClient>();
        IntPtr fmt = IntPtr.Zero;
        if (client == null || client.GetMixFormat(out fmt) != 0) return false;
        try
        {
            int tag = Marshal.ReadInt16(fmt, 0) & 0xFFFF;
            channels = Marshal.ReadInt16(fmt, 2);
            rate = Marshal.ReadInt32(fmt, 4);
            blockAlign = Marshal.ReadInt16(fmt, 12);
            bits = Marshal.ReadInt16(fmt, 14);
            if (tag == 0xFFFE) tag = Marshal.ReadInt16(fmt, 24) & 0xFFFF;     // WAVEFORMATEXTENSIBLE: the start of its sub-format
            isFloat = tag == 3;
            if (channels < 1 || rate < 8000 || !(isFloat && bits == 32 || tag == 1 && (bits == 16 || bits == 24 || bits == 32))) return false;
            thin = Math.Max(1, rate / 48000);
            rate /= thin;
            mixed = 0;
            mixedCount = 0;
            if (client.Initialize(0, LOOPBACK, 2000000, 0, fmt, IntPtr.Zero) != 0) return false;
        }
        finally { Marshal.FreeCoTaskMem(fmt); }
        Guid iid = typeof(IAudioCaptureClient).GUID;
        object o;
        if (client.GetService(ref iid, out o) != 0) return false;
        capture = o as IAudioCaptureClient;
        return capture != null && client.Start() == 0;
    }

    void CloseCapture()
    {
        if (client != null) { try { client.Stop(); } catch { } }
        if (capture != null) { Marshal.ReleaseComObject(capture); capture = null; }
        if (client != null) { Marshal.ReleaseComObject(client); client = null; }
    }

    void CloseDevice()
    {
        try
        {
            CloseCapture();
            if (meter != null) { Marshal.ReleaseComObject(meter); meter = null; }
            if (volume != null) { Marshal.ReleaseComObject(volume); volume = null; }
            if (device != null) { Marshal.ReleaseComObject(device); device = null; }
        }
        catch { capture = null; client = null; meter = null; volume = null; device = null; }
        deviceId = "";
    }

    bool Drain()
    {
        bool any = false;
        uint frames;
        while (true)
        {
            Check(capture.GetNextPacketSize(out frames));
            if (frames == 0) return any;
            IntPtr data; uint flags; ulong a, b;
            Check(capture.GetBuffer(out data, out frames, out flags, out a, out b));
            int size = (int)frames * blockAlign;
            bool silent = (flags & SILENT) != 0 || data == IntPtr.Zero;
            if (!silent)
            {
                if (raw.Length < size) raw = new byte[size];
                Marshal.Copy(data, raw, 0, size);
            }
            Check(capture.ReleaseBuffer(frames));
            for (int f = 0; f < frames; f++)
            {
                float sum = 0;
                if (!silent) for (int c = 0; c < channels; c++) sum += Sample(f * blockAlign + c * (bits / 8));
                mixed += sum / channels;
                if (++mixedCount < thin) continue;
                Push(mixed / thin);
                mixed = 0;
                mixedCount = 0;
            }
            any = true;
        }
    }

    static void Check(int hr) { if (hr < 0) Marshal.ThrowExceptionForHR(hr); }

    float Sample(int at)
    {
        if (isFloat) return BitConverter.ToSingle(raw, at);
        if (bits == 16) return BitConverter.ToInt16(raw, at) / 32768f;
        if (bits == 24) return ((raw[at] << 8 | raw[at + 1] << 16 | raw[at + 2] << 24) >> 8) / 8388608f;
        return BitConverter.ToInt32(raw, at) / 2147483648f;
    }

    void Push(float v)
    {
        if (float.IsNaN(v) || float.IsInfinity(v)) v = 0;
        ring[ringPos] = v;
        ringPos = (ringPos + 1) % N;
    }

    // Splits the last 43 ms into 12 bands from bass to treble, evenly spaced to the ear
    void Analyse()
    {
        for (int i = 0; i < N; i++) { re[i] = ring[(ringPos + i) % N] * window[i]; im[i] = 0; }
        Fft(re, im);
        double lo = 45, hi = Math.Min(14000, rate * 0.45), top = 0;
        double[] mags = new double[Bands];
        for (int b = 0; b < Bands; b++)
        {
            int from = Math.Max(1, (int)(lo * Math.Pow(hi / lo, (double)b / Bands) * N / rate));
            int to = Math.Max(from + 1, (int)(lo * Math.Pow(hi / lo, (double)(b + 1) / Bands) * N / rate));
            double max = 0;
            for (int i = from; i < to && i < N / 2; i++) max = Math.Max(max, Math.Sqrt(re[i] * re[i] + im[i] * im[i]) * 4 / N);
            mags[b] = max * (1 + b * 0.35);     // music has far less energy in the treble
            top = Math.Max(top, mags[b]);
        }
        // Quiet and loud music both fill the height: measured against the loudest of the last few seconds
        loudest = Math.Max(0.004, Math.Max(top, loudest * 0.992));
        float[] next = new float[Bands];
        for (int b = 0; b < Bands; b++)
        {
            double db = 20 * Math.Log10(Math.Max(1e-9, mags[b] / loudest));
            float want = (float)Math.Max(0, Math.Min(1, 1 + db / 36));
            smooth[b] = want > smooth[b] ? smooth[b] + (want - smooth[b]) * 0.65f : Math.Max(want, smooth[b] - 0.07f);
            next[b] = smooth[b];
        }
        Levels = next;
    }

    static void Fft(double[] re, double[] im)
    {
        int n = re.Length;
        for (int i = 1, j = 0; i < n; i++)
        {
            int bit = n >> 1;
            for (; (j & bit) != 0; bit >>= 1) j ^= bit;
            j ^= bit;
            if (i < j) { double x = re[i]; re[i] = re[j]; re[j] = x; x = im[i]; im[i] = im[j]; im[j] = x; }
        }
        for (int len = 2; len <= n; len <<= 1)
        {
            double ang = -2 * Math.PI / len, wr = Math.Cos(ang), wi = Math.Sin(ang);
            for (int i = 0; i < n; i += len)
            {
                double cr = 1, ci = 0;
                for (int k = i; k < i + len / 2; k++)
                {
                    int q = k + len / 2;
                    double xr = re[q] * cr - im[q] * ci, xi = re[q] * ci + im[q] * cr;
                    re[q] = re[k] - xr; im[q] = im[k] - xi;
                    re[k] += xr; im[k] += xi;
                    double nr = cr * wr - ci * wi;
                    ci = cr * wi + ci * wr;
                    cr = nr;
                }
            }
        }
    }
}


// ---- Shared helper for themed frameless bar popups anchored to any edge (Top/Bottom/Left/Right)
static class PopupPlacement
{
    public static Point Compute(BarEdge edge, Point anchor, Size popupSize, Screen scr)
    {
        Rectangle wa = scr.WorkingArea;
        int gap = 6;
        int x, y;
        if (edge == BarEdge.Top)
        {
            x = anchor.X - popupSize.Width / 2;
            y = wa.Top + gap;
        }
        else if (edge == BarEdge.Bottom)
        {
            x = anchor.X - popupSize.Width / 2;
            y = wa.Bottom - popupSize.Height - gap;
        }
        else if (edge == BarEdge.Left)
        {
            x = wa.Left + gap;
            y = anchor.Y - popupSize.Height / 2;
        }
        else
        {
            x = wa.Right - popupSize.Width - gap;
            y = anchor.Y - popupSize.Height / 2;
        }
        if (x < wa.Left + gap) x = wa.Left + gap;
        if (x + popupSize.Width > wa.Right - gap) x = wa.Right - popupSize.Width - gap;
        if (y < wa.Top + gap) y = wa.Top + gap;
        if (y + popupSize.Height > wa.Bottom - gap) y = wa.Bottom - popupSize.Height - gap;
        return new Point(x, y);
    }
}

sealed class BarCalendarForm : Form
{
    readonly BarController ctrl;
    readonly float k;
    DateTime viewMonth;
    Label monthLbl;
    Panel gridPanel;
    readonly Font fTitle, fBody, fSmall;

    int S(int px) { return (int)Math.Round(px * k); }

    public BarCalendarForm(BarController controller, Point anchor, Screen scr, float scale)
    {
        ctrl = controller;
        viewMonth = new DateTime(DateTime.Today.Year, DateTime.Today.Month, 1);
        BarTheme t = ctrl.Theme;
        k = scale;

        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        TopMost = true;
        StartPosition = FormStartPosition.Manual;
        BackColor = t.Bg;
        ForeColor = t.Fg;
        Size = new Size(S(276), S(254));
        Location = PopupPlacement.Compute(ctrl.Edge, anchor, Size, scr);
        KeyPreview = true;
        DoubleBuffered = true;

        fTitle = BarForm.ScaledFont("Segoe UI", 10f, FontStyle.Bold, k);
        fBody = BarForm.ScaledFont("Segoe UI", 8.8f, FontStyle.Regular, k);
        fSmall = BarForm.ScaledFont("Segoe UI", 7.8f, FontStyle.Bold, k);

        Paint += delegate(object s, PaintEventArgs pe)
        {
            using (Pen p = new Pen(t.Border, 1))
                pe.Graphics.DrawRectangle(p, 0, 0, Width - 1, Height - 1);
        };
        KeyDown += delegate(object s, KeyEventArgs ke) { if (ke.KeyCode == Keys.Escape) Close(); };
        Deactivate += delegate { Close(); };

        Button prevBtn = MakeNavBtn("\u25C0", new Point(S(10), S(10)), t);
        prevBtn.Click += delegate { viewMonth = viewMonth.AddMonths(-1); RebuildGrid(); };
        Controls.Add(prevBtn);

        monthLbl = new Label();
        monthLbl.Font = fTitle;
        monthLbl.ForeColor = t.Fg;
        monthLbl.BackColor = Color.Transparent;
        monthLbl.TextAlign = ContentAlignment.MiddleCenter;
        monthLbl.SetBounds(S(40), S(10), S(140), S(26));
        Controls.Add(monthLbl);

        Button nextBtn = MakeNavBtn("\u25B6", new Point(S(182), S(10)), t);
        nextBtn.Click += delegate { viewMonth = viewMonth.AddMonths(1); RebuildGrid(); };
        Controls.Add(nextBtn);

        Button todayBtn = MakeNavBtn("Today", new Point(S(214), S(10)), t);
        todayBtn.Width = S(52);
        todayBtn.Click += delegate { viewMonth = new DateTime(DateTime.Today.Year, DateTime.Today.Month, 1); RebuildGrid(); };
        Controls.Add(todayBtn);

        gridPanel = new Panel();
        gridPanel.BackColor = t.Bg;
        gridPanel.SetBounds(S(10), S(44), S(256), S(200));
        Controls.Add(gridPanel);

        RebuildGrid();
    }

    Button MakeNavBtn(string text, Point loc, BarTheme t)
    {
        Button b = new Button();
        b.Text = text;
        b.Font = fSmall;
        b.FlatStyle = FlatStyle.Flat;
        b.FlatAppearance.BorderColor = t.Border;
        b.FlatAppearance.MouseOverBackColor = t.Hover;
        b.BackColor = t.Bg2;
        b.ForeColor = t.Fg;
        b.SetBounds(loc.X, loc.Y, S(26), S(26));
        b.TabStop = false;
        return b;
    }

    void RebuildGrid()
    {
        BarTheme t = ctrl.Theme;
        monthLbl.Text = viewMonth.ToString("MMMM yyyy");
        gridPanel.SuspendLayout();
        Control[] old = new Control[gridPanel.Controls.Count];
        gridPanel.Controls.CopyTo(old, 0);
        gridPanel.Controls.Clear();
        for (int i = 0; i < old.Length; i++) old[i].Dispose();

        string[] hdr = new string[] { "Wk", "Mo", "Tu", "We", "Th", "Fr", "Sa", "Su" };
        int cellW = S(32);
        int cellH = S(26);
        for (int c = 0; c < 8; c++)
        {
            Label l = new Label();
            l.Text = hdr[c];
            l.Font = fSmall;
            l.ForeColor = (c == 0) ? t.Sub : t.Accent;
            l.TextAlign = ContentAlignment.MiddleCenter;
            l.SetBounds(c * cellW, 0, cellW, S(22));
            gridPanel.Controls.Add(l);
        }

        int offset = ((int)viewMonth.DayOfWeek + 6) % 7; // Monday = 0
        DateTime cur = viewMonth.AddDays(-offset);
        DateTime today = DateTime.Today;
        System.Globalization.Calendar cal = System.Globalization.CultureInfo.InvariantCulture.Calendar;

        for (int row = 0; row < 6; row++)
        {
            int y = S(24) + row * cellH;
            int wk = cal.GetWeekOfYear(cur.AddDays(3), System.Globalization.CalendarWeekRule.FirstFourDayWeek, DayOfWeek.Monday);
            Label wl = new Label();
            wl.Text = wk.ToString();
            wl.Font = fSmall;
            wl.ForeColor = t.Sub;
            wl.TextAlign = ContentAlignment.MiddleCenter;
            wl.SetBounds(0, y, cellW, cellH);
            gridPanel.Controls.Add(wl);

            for (int col = 0; col < 7; col++)
            {
                bool inMonth = cur.Month == viewMonth.Month;
                bool isToday = cur.Date == today;
                Label dl = new Label();
                dl.Text = cur.Day.ToString();
                dl.Font = isToday ? fSmall : fBody;
                dl.TextAlign = ContentAlignment.MiddleCenter;
                dl.BackColor = isToday ? t.Accent : t.Bg;
                dl.ForeColor = isToday ? t.Bg : (inMonth ? t.Fg : t.Sub);
                dl.SetBounds((col + 1) * cellW + S(2), y + S(1), cellW - S(4), cellH - S(2));
                gridPanel.Controls.Add(dl);
                cur = cur.AddDays(1);
            }
        }
        gridPanel.ResumeLayout();
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing) { fTitle.Dispose(); fBody.Dispose(); fSmall.Dispose(); }
        base.Dispose(disposing);
    }
}

sealed class BarWeatherForm : Form
{
    readonly Font fLoc, fBtn, fBig, fDet;

    public BarWeatherForm(BarController ctrl, Point anchor, Screen scr, float k)
    {
        BarTheme t = ctrl.Theme;
        Func<int, int> S = delegate(int px) { return (int)Math.Round(px * k); };

        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        TopMost = true;
        StartPosition = FormStartPosition.Manual;
        BackColor = t.Bg;
        ForeColor = t.Fg;
        Size = new Size(S(256), S(178));
        Location = PopupPlacement.Compute(ctrl.Edge, anchor, Size, scr);
        KeyPreview = true;

        fLoc = BarForm.ScaledFont("Segoe UI", 10.5f, FontStyle.Bold, k);
        fBtn = BarForm.ScaledFont("Segoe UI", 8f, FontStyle.Bold, k);
        fBig = BarForm.ScaledFont("Segoe UI", 12.5f, FontStyle.Bold, k);
        fDet = BarForm.ScaledFont("Segoe UI", 8.8f, FontStyle.Regular, k);

        Paint += delegate(object s, PaintEventArgs pe)
        {
            using (Pen p = new Pen(t.Border, 1))
                pe.Graphics.DrawRectangle(p, 0, 0, Width - 1, Height - 1);
        };
        KeyDown += delegate(object s, KeyEventArgs ke) { if (ke.KeyCode == Keys.Escape) Close(); };
        Deactivate += delegate { Close(); };

        Label loc = new Label();
        loc.Text = string.IsNullOrEmpty(ctrl.WeatherLocation) ? "Weather" : ctrl.WeatherLocation;
        loc.Font = fLoc;
        loc.ForeColor = t.Accent;
        loc.SetBounds(S(14), S(12), S(165), S(22));
        Controls.Add(loc);

        Button refBtn = new Button();
        refBtn.Text = "Refresh";
        refBtn.Font = fBtn;
        refBtn.FlatStyle = FlatStyle.Flat;
        refBtn.FlatAppearance.BorderColor = t.Border;
        refBtn.BackColor = t.Bg2;
        refBtn.ForeColor = t.Fg;
        refBtn.SetBounds(S(184), S(10), S(60), S(24));
        refBtn.TabStop = false;
        refBtn.Click += delegate { ctrl.TriggerWeatherFetch(true); Close(); };
        Controls.Add(refBtn);

        Label big = new Label();
        big.Text = ctrl.WeatherTemp + "  " + ctrl.WeatherCondition;
        big.Font = fBig;
        big.ForeColor = t.Fg;
        big.SetBounds(S(14), S(42), S(228), S(28));
        Controls.Add(big);

        string details = "Feels like: " + ctrl.WeatherFeels
            + "\nHigh / Low: " + ctrl.WeatherHiLo
            + "\nRain chance: " + ctrl.WeatherRain
            + "\nHumidity: " + ctrl.WeatherHumidity + "   Wind: " + ctrl.WeatherWind;
        Label det = new Label();
        det.Text = details;
        det.Font = fDet;
        det.ForeColor = t.Sub;
        det.SetBounds(S(14), S(78), S(228), S(86));
        Controls.Add(det);
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing) { fLoc.Dispose(); fBtn.Dispose(); fBig.Dispose(); fDet.Dispose(); }
        base.Dispose(disposing);
    }
}

sealed class BarHomeForm : Form
{
    readonly Font fItem;

    public BarHomeForm(BarController ctrl, Point anchor, Screen scr, float k)
    {
        BarTheme t = ctrl.Theme;
        Func<int, int> S = delegate(int px) { return (int)Math.Round(px * k); };

        string home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        string[,] items = new string[,]
        {
            { "User Home", home },
            { "Downloads", Path.Combine(home, "Downloads") },
            { "Documents", Path.Combine(home, "Documents") },
            { "Pictures", Path.Combine(home, "Pictures") },
            { "Wallpapers", Path.Combine(home, "Pictures\\Wallpapers") },
            { "Win11 Magic Install", "MENU" }
        };

        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        TopMost = true;
        StartPosition = FormStartPosition.Manual;
        BackColor = t.Bg;
        ForeColor = t.Fg;
        int rowH = S(32);
        int pad = S(6);
        Size = new Size(S(204), items.GetLength(0) * rowH + S(14));
        Location = PopupPlacement.Compute(ctrl.Edge, anchor, Size, scr);
        KeyPreview = true;
        fItem = BarForm.ScaledFont("Segoe UI", 9f, FontStyle.Regular, k);

        Paint += delegate(object s, PaintEventArgs pe)
        {
            using (Pen p = new Pen(t.Border, 1))
                pe.Graphics.DrawRectangle(p, 0, 0, Width - 1, Height - 1);
        };
        KeyDown += delegate(object s, KeyEventArgs ke) { if (ke.KeyCode == Keys.Escape) Close(); };
        Deactivate += delegate { Close(); };

        for (int i = 0; i < items.GetLength(0); i++)
        {
            string label = items[i, 0];
            string target = items[i, 1];
            Button b = new Button();
            b.Text = "  " + label;
            b.TextAlign = ContentAlignment.MiddleLeft;
            b.Font = fItem;
            b.FlatStyle = FlatStyle.Flat;
            b.FlatAppearance.BorderSize = 0;
            b.FlatAppearance.MouseOverBackColor = t.Hover;
            b.BackColor = t.Bg;
            b.ForeColor = (target == "MENU") ? t.Accent : t.Fg;
            b.SetBounds(pad, S(7) + i * rowH, Width - pad * 2, rowH);
            b.TabStop = false;
            b.Click += delegate
            {
                Close();
                if (target == "MENU") ctrl.RunTool("Win11 Magic Install Menu.exe", "");
                else ctrl.OpenFolder(target);
            };
            Controls.Add(b);
        }
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing) { fItem.Dispose(); }
        base.Dispose(disposing);
    }
}
