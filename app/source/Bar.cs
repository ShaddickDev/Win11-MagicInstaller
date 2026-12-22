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
    public Color Accent = Color.FromArgb(136, 192, 208);
    public Color Border = Color.FromArgb(67, 76, 94);
    public Color Hover = Color.FromArgb(76, 86, 106);

    static Color Hex(string h)
    {
        return Color.FromArgb(Convert.ToInt32(h, 16) | unchecked((int)0xFF000000));
    }

    static Color Mix(Color a, Color b, double f)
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
        return t;
    }
}

sealed class KomorebiSnapshot
{
    public bool Online;
    public int ActiveWorkspace;
    public bool[] Populated = new bool[10];
    public string LayoutName = "BSP";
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
        CaptureThemeStamps();
        ReadBell(true);
        UpdateNetwork();
        UpdateActiveWindow();
        UpdateSysStats();
        UpdateMedia();
        TriggerWeatherFetch(true);

        if (!BarHidden) RebuildBars();

        komoTimer = new System.Threading.Timer(PollKomorebiCallback, null, 0, 150);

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

        if (edgeDirty)
        {
            edgeDirty = false;
            displayDirty = false;
            if (!BarHidden) { RebuildBars(); RunKomorebic("retile"); }
        }
        if (displayDirty)
        {
            displayDirty = false;
            if (!BarHidden) RefreshBars();
        }

        // Watch bar-hidden flag (Game Mode / Super+Shift+Space)
        bool nowHidden = File.Exists(HiddenFlag);
        if (nowHidden != BarHidden)
        {
            BarHidden = nowHidden;
            if (BarHidden) { ClosePopup(); DestroyBars(); }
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

        // Watch theme/palette/layout changes roughly every ~600ms
        if ((uiTickCount % 5) == 0)
        {
            DateTime ps = GetStamp(Path.Combine(StateDir, "palette.json"));
            DateTime cs = GetStamp(Path.Combine(StateDir, "current-theme"));
            if (ps != lastThemeStamp || cs != lastCurrentStamp)
            {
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
            UpdateActiveWindow();
            if (ActiveTitle != prevTitle) dirty = true;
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
            bool prevNet = NetworkUp;
            UpdateNetwork();
            if (NetworkUp != prevNet) dirty = true;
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

    void ReloadAll()
    {
        cliEdge = null;
        Theme = BarTheme.Load(StateDir, ScriptsDir);
        CaptureThemeStamps();
        BarEdge nextEdge = ResolveEdge();
        bool moved = nextEdge != Edge;
        Edge = nextEdge;
        BarHidden = File.Exists(HiddenFlag);
        ReadBell(true);
        UpdateNetwork();
        UpdateSysStats();
        UpdateMedia();
        TriggerWeatherFetch(false);
        if (BarHidden) { ClosePopup(); DestroyBars(); }
        else if (moved) { RebuildBars(); RunKomorebic("retile"); }
        else RefreshBars();
    }

    // Recolour and reposition the bars that are there. They are only rebuilt when the screens changed: taking a bar
    // away gives its space back for a moment, which made every window jump on each theme or wallpaper change.
    void RefreshBars()
    {
        Screen[] screens = Screen.AllScreens;
        bool same = screens.Length == bars.Count;
        for (int i = 0; same && i < screens.Length; i++) same = !bars[i].IsDisposed && bars[i].IsOn(screens[i]);
        if (!same) { RebuildBars(); return; }
        foreach (BarForm f in bars) f.Reposition();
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
            if (h == IntPtr.Zero) { ActiveTitle = ""; return; }
            uint pid;
            GetWindowThreadProcessId(h, out pid);
            if (pid == ownPid) return;    // the bar or one of its pop-ups: keep the title of the window behind it
            StringBuilder sb = new StringBuilder(256);
            int len = GetWindowText(h, sb, sb.Capacity);
            string title = len > 0 ? sb.ToString().Trim() : "";
            if (title == "Program Manager" || title == "Win11MagicBar" || title == "Win11MagicShellCanvas") title = "";
            ActiveTitle = title;
        }
        catch { }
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
            bool up = false;
            foreach (NetworkInterface ni in NetworkInterface.GetAllNetworkInterfaces())
            {
                if (ni.OperationalStatus == OperationalStatus.Up &&
                    ni.NetworkInterfaceType != NetworkInterfaceType.Loopback &&
                    ni.NetworkInterfaceType != NetworkInterfaceType.Tunnel)
                {
                    up = true;
                    break;
                }
            }
            NetworkUp = up;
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
            try { scannedMedia = ScanMedia(); }
            catch { }
            finally { Interlocked.Exchange(ref scanningMedia, 0); }
        });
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
            bool changed = snap.Online != Komo.Online
                || snap.ActiveWorkspace != Komo.ActiveWorkspace
                || snap.LayoutName != Komo.LayoutName;
            if (!changed)
            {
                for (int i = 0; i < 10; i++)
                {
                    if (snap.Populated[i] != Komo.Populated[i]) { changed = true; break; }
                }
            }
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
                        snap.ActiveWorkspace = GetInt(root, "active_workspace", 0);
                        if (snap.ActiveWorkspace < 0 || snap.ActiveWorkspace >= 10) snap.ActiveWorkspace = 0;
                        object lo;
                        if (root.TryGetValue("layout", out lo) && lo != null)
                            snap.LayoutName = lo.ToString();
                        List<object> pops = GetList(root, "populated");
                        if (pops != null)
                        {
                            int cnt = Math.Min(10, pops.Count);
                            for (int i = 0; i < cnt; i++)
                                snap.Populated[i] = pops[i] is bool && (bool)pops[i];
                        }
                        lastWmStamp = stamp;
                        return snap;
                    }
                }
                return null;
            }
        }
        catch { return null; }    // being written right now: next time

        if (!IsRunning("komorebi")) return snap;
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
                int monIdx = GetInt(monitors, "focused", 0);
                if (monIdx < 0 || monIdx >= monElems.Count) monIdx = 0;

                Dictionary<string, object> mon = monElems[monIdx] as Dictionary<string, object>;
                if (mon == null) return snap;
                object wsRootObj;
                if (!mon.TryGetValue("workspaces", out wsRootObj)) return snap;
                Dictionary<string, object> wsRoot = wsRootObj as Dictionary<string, object>;
                if (wsRoot == null) return snap;

                List<object> wsElems = GetList(wsRoot, "elements");
                if (wsElems == null || wsElems.Count == 0) return snap;

                snap.Online = true;
                snap.ActiveWorkspace = GetInt(wsRoot, "focused", 0);
                if (snap.ActiveWorkspace < 0 || snap.ActiveWorkspace >= 10) snap.ActiveWorkspace = 0;

                int count = Math.Min(10, wsElems.Count);
                for (int i = 0; i < count; i++)
                {
                    Dictionary<string, object> ws = wsElems[i] as Dictionary<string, object>;
                    if (ws == null) continue;
                    object contObj;
                    if (ws.TryGetValue("containers", out contObj))
                    {
                        Dictionary<string, object> cont = contObj as Dictionary<string, object>;
                        List<object> ce = GetList(cont, "elements");
                        snap.Populated[i] = ce != null && ce.Count > 0;
                    }
                    if (!snap.Populated[i])
                    {
                        object flObj;
                        if (ws.TryGetValue("floating_windows", out flObj))
                        {
                            Dictionary<string, object> fl = flObj as Dictionary<string, object>;
                            List<object> fe = GetList(fl, "elements");
                            snap.Populated[i] = fe != null && fe.Count > 0;
                        }
                    }
                    if (i == snap.ActiveWorkspace)
                    {
                        snap.LayoutName = ExtractLayout(ws);
                    }
                }
            }
        }
        catch { }
        return snap;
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
        if (File.Exists(path)) RunExe(path, args, false);
    }

    public void RunScript(string scriptName, string args)
    {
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
    const byte VK_VOLUME_MUTE = 0xAD;
    const byte VK_VOLUME_DOWN = 0xAE;
    const byte VK_VOLUME_UP = 0xAF;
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
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindow(string cls, string title);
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
    bool draggingBar;
    Point dragStartScreen;
    bool registered;
    bool usedSpiWorkArea;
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
            iconFamily = FontOr("JetBrainsMono Nerd Font", FontOr("JetBrainsMono NFP", "Segoe UI Symbol"));
        }
        DisposeFonts();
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
        int thick = IsVertical ? S(42) : S(32);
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
        if (!IsDisposed && registered && usedSpiWorkArea && HasExplorerShell()) PositionAppBar();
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
        if (cls == "Progman" || cls == "WorkerW") return true;
        sb.Length = 0;
        GetWindowText(h, sb, sb.Capacity);
        return sb.ToString() == "Win11MagicShellCanvas";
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
        return FindWindow("Shell_TrayWnd", null) != IntPtr.Zero;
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
            SHAppBarMessage(ABM_NEW, ref abd);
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
        int thick = IsVertical ? S(42) : S(32);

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

        if (ctrl.Edge == BarEdge.Top)
        {
            abd.rc.bottom = abd.rc.top + thick;
        }
        else if (ctrl.Edge == BarEdge.Bottom)
        {
            abd.rc.top = abd.rc.bottom - thick;
        }
        else if (ctrl.Edge == BarEdge.Left)
        {
            abd.rc.right = abd.rc.left + thick;
        }
        else
        {
            abd.rc.left = abd.rc.right - thick;
        }

        SHAppBarMessage(ABM_SETPOS, ref abd);
        Rectangle nextBounds = new Rectangle(abd.rc.left, abd.rc.top, Math.Max(1, abd.rc.right - abd.rc.left), Math.Max(1, abd.rc.bottom - abd.rc.top));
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
        Cursor = z != null ? Cursors.Hand : Cursors.Default;
        if (id != hoveredId)
        {
            hoveredId = id;
            Invalidate();
        }
    }

    void OnMouseUpBar(object sender, MouseEventArgs e)
    {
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
        if (z != null && z.Id == "volume")
        {
            ctrl.VolumeKey(e.Delta > 0 ? VK_VOLUME_UP : VK_VOLUME_DOWN);
            return;
        }
        if (z != null && z.Id.StartsWith("ws:"))
        {
            ctrl.RunKomorebic(e.Delta < 0 ? "cycle-workspace next" : "cycle-workspace previous");
            return;
        }
        // Anywhere else on bar cycles workspace gently
        ctrl.RunKomorebic(e.Delta < 0 ? "cycle-workspace next" : "cycle-workspace previous");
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

        if (z.Id == "menu")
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
            if (e.Button == MouseButtons.Left) ctrl.RunKomorebic("focus-workspace " + z.WorkspaceIdx);
        }
        else if (z.Id == "layout")
        {
            if (e.Button == MouseButtons.Right) ctrl.RunKomorebic("cycle-layout previous");
            else ctrl.RunKomorebic("cycle-layout next");
        }
        else if (z.Id == "media_prev")
        {
            if (e.Button == MouseButtons.Left) ctrl.VolumeKey(VK_MEDIA_PREV);
        }
        else if (z.Id == "media_play" || z.Id == "media_title")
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
            if (e.Button == MouseButtons.Right) ctrl.VolumeKey(VK_VOLUME_MUTE);
            else if (e.Button == MouseButtons.Left) ctrl.RunTool("Win11 Magic Install QuickSettings.exe", "");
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

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        BarTheme t = ctrl.Theme;
        zones.Clear();

        using (SolidBrush bg = new SolidBrush(t.Bg))
            g.FillRectangle(bg, ClientRectangle);

        // Edge border line separating bar from workspace
        using (Pen p = new Pen(t.Border, 1))
        {
            if (ctrl.Edge == BarEdge.Top) g.DrawLine(p, 0, Height - 1, Width, Height - 1);
            else if (ctrl.Edge == BarEdge.Bottom) g.DrawLine(p, 0, 0, Width, 0);
            else if (ctrl.Edge == BarEdge.Left) g.DrawLine(p, Width - 1, 0, Width - 1, Height);
            else g.DrawLine(p, 0, 0, 0, Height);
        }

        if (IsVertical) PaintVertical(g, t);
        else PaintHorizontal(g, t);
    }

    void DrawZone(Graphics g, BarTheme t, Rectangle r, string id, string text, Font font, Color fg, bool active, bool accentText, int wsIdx)
    {
        zones.Add(new HitZone { Rect = r, Id = id, WorkspaceIdx = wsIdx });
        bool hover = hoveredId == id;
        if (active)
        {
            using (SolidBrush br = new SolidBrush(t.Accent))
                g.FillRectangle(br, r.X + 2, r.Y + 3, Math.Max(1, r.Width - 4), Math.Max(1, r.Height - 6));
        }
        else if (hover)
        {
            using (SolidBrush br = new SolidBrush(t.Hover))
                g.FillRectangle(br, r.X + 1, r.Y + 2, Math.Max(1, r.Width - 2), Math.Max(1, r.Height - 4));
        }
        Color drawFg = active ? t.Bg : (accentText || hover ? t.Accent : fg);
        TextRenderer.DrawText(g, text, font, r, drawFg,
            TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix | TextFormatFlags.EndEllipsis);
    }

    void PaintHorizontal(Graphics g, BarTheme t)
    {
        int H = Height;
        int W = Width;
        int lx = S(6);

        // Omarchy menu button
        int menuW = S(30);
        DrawZone(g, t, new Rectangle(lx, 0, menuW, H), "menu", "\U000F035C", fIcon, t.Accent, false, true, -1);
        lx += menuW + S(2);

        // Quick folders / Home menu (matches YASB home widget)
        int homeW = S(26);
        DrawZone(g, t, new Rectangle(lx, 0, homeW, H), "home", "\U000F02DC", fIcon, t.Sub, false, false, -1);
        lx += homeW + S(2);

        // Active layout badge
        int layW = S(42);
        DrawZone(g, t, new Rectangle(lx, 0, layW, H), "layout", ctrl.Komo.LayoutName, fSmall, t.Sub, false, false, -1);
        lx += layW + S(4);

        // Separator
        using (Pen sep = new Pen(t.Border, 1)) g.DrawLine(sep, lx, S(7), lx, H - S(7));
        lx += S(6);

        // Komorebi workspaces 1..10
        int wsW = S(24);
        for (int i = 0; i < 10; i++)
        {
            bool isActive = ctrl.Komo.Online && ctrl.Komo.ActiveWorkspace == i;
            bool isPop = ctrl.Komo.Online && ctrl.Komo.Populated[i];
            if (isActive || isPop || i < 5)
            {
                Color c = isPop ? t.Fg : t.Sub;
                string label = (i == 9) ? "0" : (i + 1).ToString();
                DrawZone(g, t, new Rectangle(lx, 0, wsW, H), "ws:" + i, label, isActive ? fBold : fText, c, isActive, false, i);
                lx += wsW + S(1);
            }
        }

        // Right-side controls (laid out from right edge leftwards)
        int rx = W - S(6);

        int pwrW = S(28); rx -= pwrW;
        DrawZone(g, t, new Rectangle(rx, 0, pwrW, H), "power", "\U000F0425", fIcon, t.Sub, false, false, -1);
        rx -= S(2);

        int kbW = S(24); rx -= kbW;
        DrawZone(g, t, new Rectangle(rx, 0, kbW, H), "keybinds", "?", fBold, t.Sub, false, false, -1);
        rx -= S(2);

        int thW = S(26); rx -= thW;
        DrawZone(g, t, new Rectangle(rx, 0, thW, H), "theme", "\U000F03D8", fIcon, t.Fg, false, false, -1);
        rx -= S(2);

        int wpW = S(26); rx -= wpW;
        DrawZone(g, t, new Rectangle(rx, 0, wpW, H), "wallpaper", "\U000F0E09", fIcon, t.Fg, false, false, -1);
        rx -= S(2);

        int bellW = S(28); rx -= bellW;
        DrawZone(g, t, new Rectangle(rx, 0, bellW, H), "bell", ctrl.BellGlyph, fIcon, t.Fg, false, false, -1);
        rx -= S(2);

        int btW = S(24); rx -= btW;
        DrawZone(g, t, new Rectangle(rx, 0, btW, H), "bluetooth", "\U000F00AF", fIcon, t.Fg, false, false, -1);
        rx -= S(2);

        int netW = S(26); rx -= netW;
        DrawZone(g, t, new Rectangle(rx, 0, netW, H), "network", ctrl.NetworkUp ? "\U000F0928" : "\U000F092E", fIcon, ctrl.NetworkUp ? t.Fg : t.Sub, false, false, -1);
        rx -= S(2);

        int volW = S(26); rx -= volW;
        DrawZone(g, t, new Rectangle(rx, 0, volW, H), "volume", "\uf028", fIcon, t.Fg, false, false, -1);
        rx -= S(6);

        // Separator
        using (Pen sep = new Pen(t.Border, 1)) g.DrawLine(sep, rx, S(7), rx, H - S(7));
        rx -= S(6);

        // Clock (left-click: inline Calendar popup, right-click: Windows Clock)
        string clk = DateTime.Now.ToString("ddd d MMM HH:mm");
        int clkW = TextRenderer.MeasureText(g, clk, fBold).Width + S(14);
        rx -= clkW;
        DrawZone(g, t, new Rectangle(rx, 0, clkW, H), "clock", clk, fBold, t.Fg, false, false, -1);
        rx -= S(4);

        // Weather readout (shares YASB_WEATHER_API_KEY / Set-Weather.ps1; hidden if no key set)
        if (ctrl.WeatherEnabled && !string.IsNullOrEmpty(ctrl.WeatherTemp))
        {
            int icoW = S(18);
            int tmpW = TextRenderer.MeasureText(g, ctrl.WeatherTemp, fText).Width + S(4);
            int wtW = icoW + tmpW + S(10);
            rx -= wtW;
            Rectangle wr = new Rectangle(rx, 0, wtW, H);
            zones.Add(new HitZone { Rect = wr, Id = "weather", WorkspaceIdx = -1 });
            if (hoveredId == "weather")
            {
                using (SolidBrush br = new SolidBrush(t.Hover))
                    g.FillRectangle(br, wr.X + 1, wr.Y + 2, Math.Max(1, wr.Width - 2), Math.Max(1, wr.Height - 4));
            }
            TextRenderer.DrawText(g, ctrl.WeatherIcon, fIcon, new Rectangle(wr.X + S(4), wr.Y, icoW, wr.Height), t.Accent,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix);
            TextRenderer.DrawText(g, ctrl.WeatherTemp, fText, new Rectangle(wr.X + S(4) + icoW, wr.Y, tmpW, wr.Height), t.Accent,
                TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix);
            rx -= S(4);
        }

        // Live CPU / RAM / Battery stats pill
        string statTxt = "CPU " + ctrl.CpuPct + "%  RAM " + ctrl.RamPct + "%"
            + (ctrl.HasBattery ? ("  " + (ctrl.BatteryCharging ? "\u26A1" : "") + ctrl.BatteryPct + "%") : "");
        int statW = TextRenderer.MeasureText(g, statTxt, fSmall).Width + S(12);
        if (rx - statW > lx + S(80))
        {
            rx -= statW;
            DrawZone(g, t, new Rectangle(rx, 0, statW, H), "sysstats", statTxt, fSmall, t.Sub, false, false, -1);
            rx -= S(6);
        }

        // Now Playing / Media pill when media player is active
        if (!string.IsNullOrEmpty(ctrl.MediaTitle) && rx > lx + S(180))
        {
            int nextW = S(20); rx -= nextW;
            DrawZone(g, t, new Rectangle(rx, 0, nextW, H), "media_next", "\U000F04AD", fIcon, t.Sub, false, false, -1);
            int playW = S(20); rx -= playW;
            DrawZone(g, t, new Rectangle(rx, 0, playW, H), "media_play", "\U000F040E", fIcon, t.Accent, false, false, -1);
            int prevW = S(20); rx -= prevW;
            DrawZone(g, t, new Rectangle(rx, 0, prevW, H), "media_prev", "\U000F04AE", fIcon, t.Sub, false, false, -1);
            string mt = "\u266A " + ctrl.MediaTitle;
            int mtW = Math.Min(S(210), TextRenderer.MeasureText(g, mt, fSmall).Width + S(10));
            if (rx - mtW > lx + S(40))
            {
                rx -= mtW;
                DrawZone(g, t, new Rectangle(rx, 0, mtW, H), "media_title", mt, fSmall, t.Fg, false, false, -1);
            }
            rx -= S(6);
        }

        // Active window title in remaining middle space (horizontal only)
        if (rx > lx + S(60) && !string.IsNullOrEmpty(ctrl.ActiveTitle))
        {
            Rectangle tr = new Rectangle(lx + S(8), 0, rx - lx - S(16), H);
            TextRenderer.DrawText(g, ctrl.ActiveTitle, fText, tr, t.Sub,
                TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
        }
    }

    void PaintVertical(Graphics g, BarTheme t)
    {
        int W = Width;
        int H = Height;
        int ty = S(6);

        // Omarchy menu button at top
        int itemH = S(32);
        DrawZone(g, t, new Rectangle(0, ty, W, itemH), "menu", "\U000F035C", fIcon, t.Accent, false, true, -1);
        ty += itemH + S(2);

        // Quick folders / Home button
        int homeH = S(24);
        DrawZone(g, t, new Rectangle(0, ty, W, homeH), "home", "\U000F02DC", fIcon, t.Sub, false, false, -1);
        ty += homeH + S(2);

        // Active layout badge
        int layH = S(24);
        DrawZone(g, t, new Rectangle(0, ty, W, layH), "layout", ctrl.Komo.LayoutName, fSmall, t.Sub, false, false, -1);
        ty += layH + S(4);

        using (Pen sep = new Pen(t.Border, 1)) g.DrawLine(sep, S(8), ty, W - S(8), ty);
        ty += S(6);

        // Workspaces 1..10 stacked
        int wsH = S(24);
        for (int i = 0; i < 10; i++)
        {
            bool isActive = ctrl.Komo.Online && ctrl.Komo.ActiveWorkspace == i;
            bool isPop = ctrl.Komo.Online && ctrl.Komo.Populated[i];
            if (isActive || isPop || i < 5)
            {
                Color c = isPop ? t.Fg : t.Sub;
                string label = (i == 9) ? "0" : (i + 1).ToString();
                DrawZone(g, t, new Rectangle(0, ty, W, wsH), "ws:" + i, label, isActive ? fBold : fText, c, isActive, false, i);
                ty += wsH + S(1);
            }
        }

        // Bottom controls stacked upward
        int by = H - S(6);

        int pwrH = S(28); by -= pwrH;
        DrawZone(g, t, new Rectangle(0, by, W, pwrH), "power", "\U000F0425", fIcon, t.Sub, false, false, -1);
        by -= S(2);

        int kbH = S(24); by -= kbH;
        DrawZone(g, t, new Rectangle(0, by, W, kbH), "keybinds", "?", fBold, t.Sub, false, false, -1);
        by -= S(2);

        int thH = S(26); by -= thH;
        DrawZone(g, t, new Rectangle(0, by, W, thH), "theme", "\U000F03D8", fIcon, t.Fg, false, false, -1);
        by -= S(2);

        int wpH = S(26); by -= wpH;
        DrawZone(g, t, new Rectangle(0, by, W, wpH), "wallpaper", "\U000F0E09", fIcon, t.Fg, false, false, -1);
        by -= S(2);

        int bellH = S(26); by -= bellH;
        DrawZone(g, t, new Rectangle(0, by, W, bellH), "bell", ctrl.BellGlyph, fIcon, t.Fg, false, false, -1);
        by -= S(2);

        int btH = S(24); by -= btH;
        DrawZone(g, t, new Rectangle(0, by, W, btH), "bluetooth", "\U000F00AF", fIcon, t.Fg, false, false, -1);
        by -= S(2);

        int netH = S(26); by -= netH;
        DrawZone(g, t, new Rectangle(0, by, W, netH), "network", ctrl.NetworkUp ? "\U000F0928" : "\U000F092E", fIcon, ctrl.NetworkUp ? t.Fg : t.Sub, false, false, -1);
        by -= S(2);

        int volH = S(26); by -= volH;
        DrawZone(g, t, new Rectangle(0, by, W, volH), "volume", "\uf028", fIcon, t.Fg, false, false, -1);
        by -= S(6);

        using (Pen sep = new Pen(t.Border, 1)) g.DrawLine(sep, S(8), by, W - S(8), by);
        by -= S(6);

        // Weather readout (vertical compact)
        if (ctrl.WeatherEnabled && !string.IsNullOrEmpty(ctrl.WeatherTemp))
        {
            int wtH = S(22);
            by -= wtH;
            if (by > ty + S(40))
                DrawZone(g, t, new Rectangle(0, by, W, wtH), "weather", ctrl.WeatherTemp, fSmall, t.Accent, false, false, -1);
            by -= S(2);
        }

        // Compact CPU/RAM readout (vertical)
        int stH = S(28);
        by -= stH;
        if (by > ty + S(44))
        {
            Rectangle sr = new Rectangle(0, by, W, stH);
            zones.Add(new HitZone { Rect = sr, Id = "sysstats", WorkspaceIdx = -1 });
            if (hoveredId == "sysstats")
            {
                using (SolidBrush br = new SolidBrush(t.Hover))
                    g.FillRectangle(br, sr.X + 2, sr.Y + 1, sr.Width - 4, sr.Height - 2);
            }
            TextRenderer.DrawText(g, "C" + ctrl.CpuPct, fSmall, new Rectangle(0, by + S(1), W, S(13)), t.Sub,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix);
            TextRenderer.DrawText(g, "R" + ctrl.RamPct, fSmall, new Rectangle(0, by + S(14), W, S(13)), t.Sub,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix);
        }
        by -= S(2);

        // Stacked HH / mm clock
        DateTime now = DateTime.Now;
        int clkH = S(36);
        by -= clkH;
        if (by <= ty + S(4)) return;
        Rectangle cr = new Rectangle(0, by, W, clkH);
        zones.Add(new HitZone { Rect = cr, Id = "clock", WorkspaceIdx = -1 });
        if (hoveredId == "clock")
        {
            using (SolidBrush br = new SolidBrush(t.Hover))
                g.FillRectangle(br, cr.X + 2, cr.Y + 1, cr.Width - 4, cr.Height - 2);
        }
        TextRenderer.DrawText(g, now.ToString("HH"), fBold, new Rectangle(0, by + S(2), W, S(16)), t.Fg,
            TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix);
        TextRenderer.DrawText(g, now.ToString("mm"), fBold, new Rectangle(0, by + S(18), W, S(16)), t.Accent,
            TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix);
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing)
        {
            UnregisterAppBar();
            DisposeFonts();
        }
        base.Dispose(disposing);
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
