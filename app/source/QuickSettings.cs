// QuickSettings.cs - unified, theme-matched Control Center popup for Win11 Magic Install.
// Integrates Wi-Fi network picker, Bluetooth devices, live Notifications feed, DND, Audio,
// Brightness, Performance mode, Theme switcher, and Power actions into one bar-anchored menu.
// Compiled on the PC by Build-Tools.ps1 into "Win11 Magic Install QuickSettings.exe" (C# 5).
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

static class QuickSettingsApp
{
    [DllImport("user32.dll")] static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    public static readonly string TabFile = Path.Combine(Path.GetTempPath(), "win11magic-qs.tab");
    public static readonly string Stamp = Path.Combine(Path.GetTempPath(), "win11magic-qs.closed");

    [STAThread]
    static void Main(string[] args)
    {
        try
        {
            if (File.Exists(Stamp) && (DateTime.UtcNow - File.GetLastWriteTimeUtc(Stamp)).TotalMilliseconds < 420)
                return;
        }
        catch { }

        string startTab = "notifications";
        for (int i = 0; i < args.Length; i++)
        {
            string a = args[i].Trim().ToLowerInvariant();
            if (a == "--tab" && i + 1 < args.Length) startTab = args[++i].Trim().ToLowerInvariant();
            else if (a.StartsWith("--tab=")) startTab = a.Substring(6).Trim().ToLowerInvariant();
            else if (a == "wifi" || a == "bluetooth" || a == "sound" || a == "notifications" || a == "noti") startTab = a;
        }
        if (startTab == "noti") startTab = "notifications";

        string closeName = "Local\\Win11MagicQuickSettingsClose";
        bool fresh;
        using (Mutex m = new Mutex(true, "Local\\Win11MagicQuickSettings", out fresh))
        {
            if (!fresh)
            {
                try
                {
                    // Clicked another icon on the bar while the panel is open: switch to that page. The same one closes it.
                    string open = "";
                    try { open = File.ReadAllText(TabFile).Trim(); } catch { }
                    File.WriteAllText(TabFile, open == startTab ? "close" : startTab);
                    EventWaitHandle ev = EventWaitHandle.OpenExisting(closeName);
                    ev.Set();
                    ev.Dispose();
                }
                catch { }
                return;
            }
            try { SetProcessDPIAware(); } catch { }
            Application.EnableVisualStyles();
            try { Application.SetCompatibleTextRenderingDefault(false); } catch (InvalidOperationException) { }    // already set: running inside Ready.cs
            string dir = Path.GetDirectoryName(Application.ExecutablePath);
            using (EventWaitHandle closeEv = new EventWaitHandle(false, EventResetMode.AutoReset, closeName))
            {
                Application.Run(new QuickSettingsForm(dir, startTab, closeEv));
            }
        }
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

sealed class QsTheme
{
    public Color Bg = Color.FromArgb(46, 52, 64);
    public Color Card = Color.FromArgb(59, 66, 82);
    public Color Hover = Color.FromArgb(67, 76, 94);
    public Color Border = Color.FromArgb(76, 86, 106);
    public Color Fg = Color.FromArgb(236, 239, 244);
    public Color Sub = Color.FromArgb(148, 163, 184);
    public Color Accent = Color.FromArgb(136, 192, 208);
    public Color Danger = Color.FromArgb(191, 97, 106);
    public Color Ok = Color.FromArgb(163, 190, 140);
    public string BarLayout = "islands-top";

    static Color Hex(string h) { return Color.FromArgb(Convert.ToInt32(h, 16) | unchecked((int)0xFF000000)); }
    static Color Mix(Color a, Color b, double f)
    {
        return Color.FromArgb(
            (int)(a.R + (b.R - a.R) * f),
            (int)(a.G + (b.G - a.G) * f),
            (int)(a.B + (b.B - a.B) * f));
    }
    static Color? PickHex(string txt, string key)
    {
        Match m = Regex.Match(txt, "\"" + key + "\"\\s*:\\s*\"#([0-9a-fA-F]{6})\"");
        return m.Success ? Hex(m.Groups[1].Value) : (Color?)null;
    }

    public static QsTheme Load(string stateDir, string scriptsDir)
    {
        QsTheme t = new QsTheme();
        string cur = "nord";
        try
        {
            string cf = Path.Combine(stateDir, "current-theme");
            if (File.Exists(cf)) cur = File.ReadAllText(cf).Trim();
            string bf = Path.Combine(stateDir, "bar-layout");
            if (File.Exists(bf)) t.BarLayout = File.ReadAllText(bf).Trim().ToLowerInvariant();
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
                    t.Danger = PickHex(block.Groups[1].Value, "color1") ?? t.Danger;
                    t.Ok = PickHex(block.Groups[1].Value, "color2") ?? t.Ok;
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
                    t.Bg = pb.Value; t.Fg = pf.Value; t.Accent = pa.Value;
                }
            }
        }
        catch { }

        t.Card = Mix(t.Bg, t.Fg, 0.09);
        t.Hover = Mix(t.Bg, t.Fg, 0.16);
        t.Border = Mix(t.Bg, t.Fg, 0.22);
        t.Sub = Mix(t.Bg, t.Fg, 0.56);
        return t;
    }
}

sealed class WifiNet
{
    public string Ssid;
    public int Signal;
    public string Auth;
    public bool Connected;
}

sealed class BtDevice
{
    public string Name;
    public bool Connected;
}

sealed class NoteItem
{
    public string Id;
    public string App;
    public string Title;
    public string Body;
    public string When;
}

sealed class HitBox
{
    public Rectangle Rect;
    public string Action;
    public string Arg;
}

sealed class QuickSettingsForm : Form
{

    readonly string scriptsDir;
    readonly string stateDir;
    readonly string notifyDir;
    readonly QsTheme th;
    readonly List<HitBox> hits = new List<HitBox>();
    readonly float k;

    Font fTitle, fBold, fText, fSmall, fIcon;
    string activeTab;
    string hoveredAction = "";
    string hoveredArg = "";
    string statusMsg = "";

    // Live state
    bool wifiOn = true;
    string currentSsid = "";
    bool btOn = true;
    bool dndOn;
    bool perfOn;
    bool airplaneOn;
    int btConnectedCount;

    List<WifiNet> wifiList = new List<WifiNet>();
    List<BtDevice> btList = new List<BtDevice>();
    List<NoteItem> noteList = new List<NoteItem>();
    int volume = -1;
    bool muted;
    int brightness = -1;
    readonly Point openedAt = Cursor.Position;
    string dragging = "";           // the slider being dragged, and where it is
    Rectangle dragRect;
    DateTime lastSent = DateTime.MinValue;
    List<SoundOutput> outputs = new List<SoundOutput>();
    List<AppSound> apps = new List<AppSound>();
    bool wifiBlocked;               // Windows only lists networks while its Location setting is on
    bool wifiLoading = true;
    bool btLoading = true;

    // Inline Wi-Fi password bar
    Panel pwPanel;
    Label pwLabel;
    TextBox pwInput;
    Button pwConnectBtn;
    string pendingSsid = "";
    bool suppressDeactivate;
    System.Windows.Forms.Timer closeWatch;

    public QuickSettingsForm(string dir, string startTab, EventWaitHandle closeEv)
    {
        scriptsDir = dir;
        stateDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), @".config\desktop-theme");
        notifyDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "BarNotify");
        th = QsTheme.Load(stateDir, scriptsDir);
        activeTab = startTab;
        NoteTab();

        using (Graphics g = CreateGraphics()) k = Math.Max(1f, g.DpiX / 96f);

        string ui = FontOr("Segoe UI Variable Text", FontOr("Segoe UI", "Arial"));
        string ico = FontOr("JetBrainsMono Nerd Font", FontOr("JetBrainsMono NF", FontOr("Segoe MDL2 Assets", "Segoe UI Symbol")));
        fTitle = new Font(ui, 10.5f, FontStyle.Bold);
        fBold = new Font(ui, 9.2f, FontStyle.Bold);
        fText = new Font(ui, 9.0f, FontStyle.Regular);
        fSmall = new Font(ui, 7.8f, FontStyle.Regular);
        fIcon = new Font(ico, 11.5f, FontStyle.Regular);

        Text = "Win11 Magic Install QuickSettings";
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        TopMost = true;
        StartPosition = FormStartPosition.Manual;
        BackColor = th.Bg;
        DoubleBuffered = true;
        KeyPreview = true;
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint | ControlStyles.OptimizedDoubleBuffer, true);

        int w = S(388);
        int h = S(650);
        ClientSize = new Size(w, h);
        PositionOnScreen(w, h);
        BuildPasswordBar(w, h);

        ReadLocalStates();
        LoadNotifications();
        StartBackgroundScans();

        MouseMove += OnMouseMoveHit;
        MouseLeave += delegate { if (hoveredAction.Length > 0) { hoveredAction = ""; hoveredArg = ""; Invalidate(); } };
        MouseDown += OnMouseDownHit;
        MouseMove += delegate(object o, MouseEventArgs e) { if (dragging.Length > 0) DragTo(e.X, false); };
        MouseUp += delegate(object o, MouseEventArgs e) { if (dragging.Length > 0) { DragTo(e.X, true); dragging = ""; } };
        MouseWheel += delegate(object o, MouseEventArgs e)
        {
            if (volume < 0) return;
            volume = Math.Max(0, Math.Min(100, volume + (e.Delta > 0 ? 2 : -2)));
            muted = false;
            Sound.SetVolume(volume, false);
            Invalidate();
        };
        KeyDown += OnKeyDownForm;
        Deactivate += delegate { if (!suppressDeactivate) CloseWithStamp(); };
        Shown += delegate { QuickSettingsApp.SetForegroundWindow(Handle); Activate(); };
        closeWatch = new System.Windows.Forms.Timer();
        closeWatch.Interval = 50;
        closeWatch.Tick += delegate
        {
            if (closeEv == null || !closeEv.WaitOne(0)) return;
            string want = "close";
            try { want = File.ReadAllText(QuickSettingsApp.TabFile).Trim(); } catch { }
            if (want == "close") CloseWithStamp();
            else { ShowTab(want); Activate(); }
        };
        closeWatch.Start();
    }

    int S(int px) { return (int)Math.Round(px * k); }

    static string FontOr(string want, string fallback)
    {
        // Asking for the font by name is quick; going through every installed one is not. Windows gives another when it's missing.
        try { using (Font f = new Font(want, 9f)) if (string.Equals(f.Name, want, StringComparison.OrdinalIgnoreCase)) return f.Name; }
        catch { }
        return fallback;
    }

    void PositionOnScreen(int w, int h)
    {
        Point cur = Cursor.Position;
        Screen scr = Screen.FromPoint(cur);
        Rectangle wa = scr.WorkingArea;
        int gap = S(8);
        int x, y;
        if (th.BarLayout.EndsWith("-bottom"))
        {
            x = wa.Right - w - gap;
            y = wa.Bottom - h - gap;
        }
        else if (th.BarLayout.EndsWith("-left"))
        {
            x = wa.Left + gap;
            y = wa.Bottom - h - gap;
        }
        else if (th.BarLayout.EndsWith("-right"))
        {
            x = wa.Right - w - gap;
            y = wa.Bottom - h - gap;
        }
        else
        {
            x = wa.Right - w - gap;
            y = wa.Top + gap;
        }
        if (x < wa.Left + gap) x = wa.Left + gap;
        if (y < wa.Top + gap) y = wa.Top + gap;
        if (x + w > wa.Right - gap) x = wa.Right - w - gap;
        if (y + h > wa.Bottom - gap) y = wa.Bottom - h - gap;
        Location = new Point(x, y);
    }

    void BuildPasswordBar(int w, int h)
    {
        pwPanel = new Panel();
        pwPanel.Visible = false;
        pwPanel.BackColor = th.Card;
        pwPanel.Bounds = new Rectangle(S(12), h - S(78), w - S(24), S(66));

        pwLabel = new Label();
        pwLabel.ForeColor = th.Fg;
        pwLabel.Font = fSmall;
        pwLabel.Bounds = new Rectangle(S(10), S(6), pwPanel.Width - S(20), S(16));

        pwInput = new TextBox();
        pwInput.UseSystemPasswordChar = true;
        pwInput.BackColor = th.Bg;
        pwInput.ForeColor = th.Fg;
        pwInput.BorderStyle = BorderStyle.FixedSingle;
        pwInput.Font = fText;
        pwInput.Bounds = new Rectangle(S(10), S(28), pwPanel.Width - S(110), S(26));
        pwInput.KeyDown += delegate(object s, KeyEventArgs e)
        {
            if (e.KeyCode == Keys.Enter) { e.SuppressKeyPress = true; ConnectPendingWifi(); }
            else if (e.KeyCode == Keys.Escape) { e.SuppressKeyPress = true; pwPanel.Visible = false; }
        };

        pwConnectBtn = new Button();
        pwConnectBtn.Text = "Join";
        pwConnectBtn.FlatStyle = FlatStyle.Flat;
        pwConnectBtn.FlatAppearance.BorderSize = 0;
        pwConnectBtn.BackColor = th.Accent;
        pwConnectBtn.ForeColor = th.Bg;
        pwConnectBtn.Font = fBold;
        pwConnectBtn.Bounds = new Rectangle(pwPanel.Width - S(92), S(27), S(82), S(28));
        pwConnectBtn.Click += delegate { ConnectPendingWifi(); };

        pwPanel.Controls.Add(pwLabel);
        pwPanel.Controls.Add(pwInput);
        pwPanel.Controls.Add(pwConnectBtn);
        Controls.Add(pwPanel);
    }

    void NoteTab() { try { File.WriteAllText(QuickSettingsApp.TabFile, activeTab); } catch { } }

    void ShowTab(string tab)
    {
        activeTab = tab;
        NoteTab();
        pwPanel.Visible = false;
        if (tab == "notifications") LoadNotifications();
        if (tab == "sound") ThreadPool.QueueUserWorkItem(delegate { ScanSound(); });
        Invalidate();
    }

    void ScanSound()
    {
        List<SoundOutput> o = Sound.Outputs();
        List<AppSound> a = Sound.Apps();
        SafeUi(delegate { outputs = o; if (!dragging.StartsWith("app:")) apps = a; Invalidate(); });
    }

    void DragTo(int x, bool last)
    {
        int v = Math.Max(0, Math.Min(100, (x - dragRect.X) * 100 / Math.Max(1, dragRect.Width)));
        // Monitors take a moment for every step, so they only get a few a second and the last one
        bool send = last || (DateTime.UtcNow - lastSent).TotalMilliseconds > (dragging == "brightness" ? 150 : 25);
        if (send) lastSent = DateTime.UtcNow;
        if (dragging == "volume")
        {
            volume = v;
            muted = false;
            if (send) Sound.SetVolume(v, false);
        }
        else if (dragging == "brightness")
        {
            brightness = v;
            if (send) ThreadPool.QueueUserWorkItem(delegate { Brightness.Use(openedAt, v); });
        }
        else if (dragging.StartsWith("app:"))
        {
            uint pid = uint.Parse(dragging.Substring(4));
            foreach (AppSound a in apps) if (a.Pid == pid) { a.Volume = v; a.Muted = false; }
            if (send) Sound.SetAppVolume(pid, v);
        }
        Invalidate();
    }

    void ReadLocalStates()
    {
        volume = Sound.GetVolume(out muted);
        dndOn = File.Exists(Path.Combine(notifyDir, "dnd-on"));
    }

    static List<string> ExtractJsonObjects(string raw)
    {
        List<string> objs = new List<string>();
        if (string.IsNullOrEmpty(raw)) return objs;
        bool inStr = false, esc = false;
        int depth = 0, start = -1;
        for (int i = 0; i < raw.Length; i++)
        {
            char c = raw[i];
            if (inStr)
            {
                if (esc) { esc = false; continue; }
                if (c == '\\') { esc = true; continue; }
                if (c == '"') inStr = false;
                continue;
            }
            if (c == '"') { inStr = true; continue; }
            if (c == '{') { if (depth == 0) start = i + 1; depth++; }
            else if (c == '}')
            {
                depth--;
                if (depth == 0 && start >= 0) { objs.Add(raw.Substring(start, i - start)); start = -1; }
                if (depth < 0) depth = 0;
            }
        }
        return objs;
    }

    void LoadNotifications()
    {
        List<NoteItem> list = new List<NoteItem>();
        try
        {
            string nf = Path.Combine(notifyDir, "notifications.json");
            if (File.Exists(nf))
            {
                string raw = File.ReadAllText(nf, Encoding.UTF8);
                List<string> objs = ExtractJsonObjects(raw);
                for (int i = 0; i < objs.Count; i++)
                {
                    string b = objs[i];
                    NoteItem it = new NoteItem
                    {
                        Id = JsonField(b, "id"),
                        App = JsonField(b, "app"),
                        Title = JsonField(b, "title"),
                        Body = JsonField(b, "body"),
                        When = JsonField(b, "when")
                    };
                    if (!string.IsNullOrEmpty(it.Title) || !string.IsNullOrEmpty(it.Body))
                        list.Add(it);
                }
            }
        }
        catch { }
        noteList = list;
    }

    static string JsonField(string obj, string key)
    {
        Match m = Regex.Match(obj, "\"" + key + "\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"");
        if (!m.Success) return "";
        try { return Regex.Unescape(m.Groups[1].Value); } catch { return m.Groups[1].Value; }
    }

    void StartBackgroundScans()
    {
        ThreadPool.QueueUserWorkItem(delegate { ScanPowerPlan(); });
        ThreadPool.QueueUserWorkItem(delegate { ScanWifi(); });
        ThreadPool.QueueUserWorkItem(delegate { ScanBluetooth(); });
        ThreadPool.QueueUserWorkItem(delegate { ScanSound(); });
        ThreadPool.QueueUserWorkItem(delegate { int b = Brightness.Use(openedAt, -1); SafeUi(delegate { if (dragging != "brightness") brightness = b; Invalidate(); }); });
    }

    void ScanPowerPlan()
    {
        bool perf = false;
        try
        {
            string outp = RunCapture("powercfg.exe", "/getactivescheme", 2500);
            perf = outp.IndexOf("Ultimate", StringComparison.OrdinalIgnoreCase) >= 0 ||
                   outp.IndexOf("High performance", StringComparison.OrdinalIgnoreCase) >= 0;
        }
        catch { }
        SafeUi(delegate { perfOn = perf; Invalidate(); });
    }

    void ScanWifi()
    {
        List<WifiNet> found = new List<WifiNet>();
        string cur = "";
        bool on = false, blocked = false;
        try
        {
            string iface = RunCapture("netsh.exe", "wlan show interfaces", 3500);
            Match sm = Regex.Match(iface, @"^\s*State\s*:\s*(.+)$", RegexOptions.Multiline);
            Match ss = Regex.Match(iface, @"^\s*SSID\s*:\s*(.+)$", RegexOptions.Multiline);
            if (sm.Success)
            {
                string st = sm.Groups[1].Value.Trim().ToLowerInvariant();
                on = st != "disconnected" || iface.IndexOf("Radio status", StringComparison.OrdinalIgnoreCase) >= 0;
                if (iface.IndexOf("Software Off", StringComparison.OrdinalIgnoreCase) >= 0) on = false;
                if (st == "connected" && ss.Success) { cur = ss.Groups[1].Value.Trim(); on = true; }
            }

            string nets = RunCapture("netsh.exe", "wlan show networks mode=bssid", 4500);
            blocked = NeedsLocation(iface) || NeedsLocation(nets);
            Dictionary<string, WifiNet> bySsid = new Dictionary<string, WifiNet>(StringComparer.OrdinalIgnoreCase);
            string curName = "", curAuth = "Open";
            foreach (string rawLine in nets.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries))
            {
                string line = rawLine.Trim();
                Match mSsid = Regex.Match(line, @"^SSID\s+\d+\s*:\s*(.*)$");
                if (mSsid.Success)
                {
                    curName = mSsid.Groups[1].Value.Trim();
                    curAuth = "Open";
                    if (curName.Length > 0 && !bySsid.ContainsKey(curName))
                        bySsid[curName] = new WifiNet { Ssid = curName, Signal = 0, Auth = "Open", Connected = string.Equals(curName, cur, StringComparison.OrdinalIgnoreCase) };
                    continue;
                }
                if (curName.Length == 0 || !bySsid.ContainsKey(curName)) continue;
                Match mAuth = Regex.Match(line, @"^Authentication\s*:\s*(.+)$");
                if (mAuth.Success) { curAuth = mAuth.Groups[1].Value.Trim(); bySsid[curName].Auth = curAuth; continue; }
                Match mSig = Regex.Match(line, @"^Signal\s*:\s*(\d+)%");
                if (mSig.Success)
                {
                    int sig;
                    if (int.TryParse(mSig.Groups[1].Value, out sig) && sig > bySsid[curName].Signal)
                        bySsid[curName].Signal = sig;
                }
            }
            found.AddRange(bySsid.Values);
            found.Sort(delegate(WifiNet a, WifiNet b)
            {
                if (a.Connected != b.Connected) return a.Connected ? -1 : 1;
                return b.Signal.CompareTo(a.Signal);
            });
            if (found.Count > 0) on = true;
        }
        catch { }

        SafeUi(delegate
        {
            wifiOn = on || blocked;
            wifiBlocked = blocked;
            currentSsid = cur;
            wifiList = found;
            wifiLoading = false;
            airplaneOn = !wifiOn && !btOn;
            Invalidate();
        });
    }

    // Since Windows 11 24H2 the list of networks, and the name of the current one, count as location data
    static bool NeedsLocation(string output)
    {
        return output.IndexOf("privacy-location", StringComparison.OrdinalIgnoreCase) >= 0
            || output.IndexOf("location permission", StringComparison.OrdinalIgnoreCase) >= 0;
    }

    void ScanBluetooth()
    {
        List<BtDevice> devs = new List<BtDevice>();
        bool radioOn = false;
        int connCount = 0;
        try
        {
            // Paired devices are BTHENUM\DEV_... (classic) and BTHLE\DEV_... (low energy). Their status is OK as soon as
            // they are paired; whether they are connected right now is a property of its own.
            string ps = "$ErrorActionPreference='SilentlyContinue'; " +
                        "$all = @(Get-PnpDevice -Class Bluetooth -PresentOnly); " +
                        "$rOn = [bool]($all | Where-Object { $_.Status -eq 'OK' -and $_.InstanceId -notmatch '^BTH' }); " +
                        "Write-Output ('RADIO|' + ([int]$rOn)); " +
                        "foreach ($x in $all | Where-Object { $_.FriendlyName -and $_.InstanceId -match '^BTH(ENUM|LE)\\\\DEV_' }) { " +
                        "$c = (Get-PnpDeviceProperty -InstanceId $x.InstanceId -KeyName '{83DA6326-97A6-4088-9453-A1923F573B29} 15').Data; " +
                        "Write-Output (([int][bool]$c).ToString() + '|' + $x.FriendlyName) }";
            string enc = Convert.ToBase64String(Encoding.Unicode.GetBytes(ps));
            string res = RunCapture("powershell.exe", "-NoProfile -EncodedCommand " + enc, 9000);
            HashSet<string> seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (string line in res.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries))
            {
                int sep = line.IndexOf('|');
                if (sep <= 0) continue;
                string head = line.Substring(0, sep).Trim();
                string tail = line.Substring(sep + 1).Trim();
                if (head == "RADIO") { radioOn = (tail == "1"); continue; }
                bool ok = head == "1";
                if (tail.Length == 0) continue;
                if (!seen.Add(tail))
                {
                    // Listed twice, as classic and as low energy: connected if either is
                    if (ok) foreach (BtDevice d in devs) if (!d.Connected && string.Equals(d.Name, tail, StringComparison.OrdinalIgnoreCase)) { d.Connected = true; connCount++; }
                    continue;
                }
                if (ok) connCount++;
                devs.Add(new BtDevice { Name = tail, Connected = ok });
            }
            devs.Sort(delegate(BtDevice a, BtDevice b)
            {
                if (a.Connected != b.Connected) return a.Connected ? -1 : 1;
                return string.Compare(a.Name, b.Name, StringComparison.OrdinalIgnoreCase);
            });
        }
        catch { }

        SafeUi(delegate
        {
            btOn = radioOn;
            btConnectedCount = connCount;
            btList = devs;
            btLoading = false;
            airplaneOn = !wifiOn && !btOn;
            Invalidate();
        });
    }

    void SafeUi(Action a)
    {
        try
        {
            if (IsDisposed || !IsHandleCreated) return;
            BeginInvoke(a);
        }
        catch { }
    }

    static string RunCapture(string exe, string args, int timeoutMs)
    {
        ProcessStartInfo psi = new ProcessStartInfo(exe, args);
        psi.UseShellExecute = false;
        psi.CreateNoWindow = true;
        psi.RedirectStandardOutput = true;
        psi.RedirectStandardError = false;
        using (Process p = Process.Start(psi))
        {
            if (p == null) return "";
            System.Threading.Tasks.Task<string> t = p.StandardOutput.ReadToEndAsync();
            if (!p.WaitForExit(timeoutMs))
            {
                try { p.Kill(); } catch { }
                return "";
            }
            return t.Wait(1000) ? (t.Result ?? "") : "";
        }
    }

    void RunHiddenPs(string scriptName, string args)
    {
        string path = Path.Combine(scriptsDir, scriptName);
        if (!File.Exists(path)) path = Path.Combine(@"C:\Windows\Setup\Scripts", scriptName);
        if (!File.Exists(path)) return;
        try
        {
            ProcessStartInfo psi = new ProcessStartInfo("conhost.exe",
                "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File \"" + path + "\" " + (args ?? ""));
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            Process.Start(psi);
        }
        catch { }
    }

    void RunTool(string exeName, string args)
    {
        string path = Path.Combine(scriptsDir, exeName);
        if (!File.Exists(path)) path = Path.Combine(@"C:\Windows\Setup\Scripts", exeName);
        if (!File.Exists(path)) return;
        if (Ready.Open(path, args)) return;
        try { Process.Start(new ProcessStartInfo(path, args ?? "") { UseShellExecute = true }); } catch { }
    }

    void OpenUri(string uri)
    {
        try { Process.Start(new ProcessStartInfo(uri) { UseShellExecute = true }); } catch { }
    }

    void WriteNotifyFlag(string name)
    {
        try
        {
            Directory.CreateDirectory(notifyDir);
            File.WriteAllText(Path.Combine(notifyDir, name), "");
        }
        catch { }
    }

    void ConnectWifi(WifiNet net)
    {
        if (net == null || string.IsNullOrEmpty(net.Ssid)) return;
        statusMsg = "Connecting to " + net.Ssid + "...";
        Invalidate();
        ThreadPool.QueueUserWorkItem(delegate
        {
            string profiles = RunCapture("netsh.exe", "wlan show profiles", 3000);
            bool saved = Regex.IsMatch(profiles, @":\s*" + Regex.Escape(net.Ssid) + @"\s*$", RegexOptions.Multiline | RegexOptions.IgnoreCase);
            bool isOpen = (net.Auth ?? "").IndexOf("Open", StringComparison.OrdinalIgnoreCase) >= 0;
            if (!saved && (net.Auth ?? "").IndexOf("Enterprise", StringComparison.OrdinalIgnoreCase) >= 0)
            {
                SafeUi(delegate { statusMsg = net.Ssid + " needs a work or school sign-in."; OpenUri("ms-settings:network-wifi"); Invalidate(); });
                return;
            }
            if (saved || isOpen)
            {
                if (!saved && isOpen) AddOpenWifiProfile(net.Ssid);
                RunCapture("netsh.exe", "wlan connect name=\"" + net.Ssid.Replace("\"", "") + "\"", 4000);
                Joined(net.Ssid, false);
            }
            else
            {
                SafeUi(delegate
                {
                    pendingSsid = net.Ssid;
                    pwLabel.Text = "Password for " + net.Ssid + " (Enter to join, Esc to cancel):";
                    pwInput.Text = "";
                    pwPanel.Visible = true;
                    pwPanel.BringToFront();
                    pwInput.Focus();
                    statusMsg = "";
                    Invalidate();
                });
            }
        });
    }

    void ConnectPendingWifi()
    {
        string ssid = pendingSsid;
        string pw = pwInput.Text;
        pwPanel.Visible = false;
        if (string.IsNullOrEmpty(ssid) || string.IsNullOrEmpty(pw)) return;
        statusMsg = "Joining " + ssid + "...";
        Invalidate();
        ThreadPool.QueueUserWorkItem(delegate
        {
            string tmp = Path.Combine(Path.GetTempPath(), "w11m-wifi-" + Guid.NewGuid().ToString("N") + ".xml");
            try
            {
                string escSsid = XmlEsc(ssid);
                string escPw = XmlEsc(pw);
                string auth = "WPA2PSK";
                foreach (WifiNet n in wifiList) if (n.Ssid == ssid && (n.Auth ?? "").IndexOf("WPA3", StringComparison.OrdinalIgnoreCase) >= 0) auth = "WPA3SAE";
                string xml = "<?xml version=\"1.0\"?><WLANProfile xmlns=\"http://www.microsoft.com/networking/WLAN/profile/v1\">" +
                    "<name>" + escSsid + "</name><SSIDConfig><SSID><name>" + escSsid + "</name></SSID></SSIDConfig>" +
                    "<connectionType>ESS</connectionType><connectionMode>auto</connectionMode><MSM><security>" +
                    "<authEncryption><authentication>" + auth + "</authentication><encryption>AES</encryption><useOneX>false</useOneX></authEncryption>" +
                    "<sharedKey><keyType>passPhrase</keyType><protected>false</protected><keyMaterial>" + escPw + "</keyMaterial></sharedKey>" +
                    "</security></MSM></WLANProfile>";
                File.WriteAllText(tmp, xml, Encoding.UTF8);
                RunCapture("netsh.exe", "wlan add profile filename=\"" + tmp + "\" user=current", 3000);
                RunCapture("netsh.exe", "wlan connect name=\"" + ssid.Replace("\"", "") + "\"", 4000);
            }
            catch { }
            finally { try { if (File.Exists(tmp)) File.Delete(tmp); } catch { } }
            Joined(ssid, true);
        });
    }

    // Waits for the connection and says so when it doesn't come. A new network with a wrong password is forgotten again,
    // or the next click would try the same one without asking.
    void Joined(string ssid, bool isNew)
    {
        bool ok = false;
        for (int i = 0; i < 12 && !ok; i++)
        {
            Thread.Sleep(1000);
            string now = RunCapture("netsh.exe", "wlan show interfaces", 3000);
            Match name = Regex.Match(now, @"^\s*SSID\s*:\s*(.+)$", RegexOptions.Multiline);
            ok = NeedsLocation(now) || (Regex.IsMatch(now, @"^\s*State\s*:\s*connected", RegexOptions.Multiline) && name.Success && name.Groups[1].Value.Trim() == ssid);
        }
        if (!ok && isNew) RunCapture("netsh.exe", "wlan delete profile name=\"" + ssid.Replace("\"", "") + "\"", 3000);
        ScanWifi();
        SafeUi(delegate { statusMsg = ok ? "" : "Couldn't join " + ssid + (isNew ? ". Check the password." : "."); Invalidate(); });
    }

    void DisconnectWifi()
    {
        statusMsg = "Disconnecting...";
        Invalidate();
        ThreadPool.QueueUserWorkItem(delegate
        {
            RunCapture("netsh.exe", "wlan disconnect", 4000);
            Thread.Sleep(800);
            ScanWifi();
            SafeUi(delegate { statusMsg = ""; Invalidate(); });
        });
    }

    void ToggleBluetoothDevice(BtDevice d)
    {
        bool connect = !d.Connected;
        statusMsg = (connect ? "Connecting to " : "Disconnecting ") + d.Name + "...";
        Invalidate();
        ThreadPool.QueueUserWorkItem(delegate
        {
            bool asked = Sound.ConnectBluetooth(d.Name, connect);
            if (asked) { Thread.Sleep(3500); ScanBluetooth(); ScanSound(); }
            SafeUi(delegate { statusMsg = asked ? "" : d.Name + " connects by itself when it is switched on."; Invalidate(); });
        });
    }

    static void AddOpenWifiProfile(string ssid)
    {
        string tmp = Path.Combine(Path.GetTempPath(), "w11m-wifi-open-" + Guid.NewGuid().ToString("N") + ".xml");
        try
        {
            string escSsid = XmlEsc(ssid);
            string xml = "<?xml version=\"1.0\"?><WLANProfile xmlns=\"http://www.microsoft.com/networking/WLAN/profile/v1\">" +
                "<name>" + escSsid + "</name><SSIDConfig><SSID><name>" + escSsid + "</name></SSID></SSIDConfig>" +
                "<connectionType>ESS</connectionType><connectionMode>manual</connectionMode><MSM><security>" +
                "<authEncryption><authentication>open</authentication><encryption>none</encryption><useOneX>false</useOneX></authEncryption>" +
                "</security></MSM></WLANProfile>";
            File.WriteAllText(tmp, xml, Encoding.UTF8);
            RunCapture("netsh.exe", "wlan add profile filename=\"" + tmp + "\" user=current", 3000);
        }
        catch { }
        finally { try { if (File.Exists(tmp)) File.Delete(tmp); } catch { } }
    }

    static string XmlEsc(string s)
    {
        return (s ?? "").Replace("&", "&amp;").Replace("<", "&lt;").Replace(">", "&gt;").Replace("\"", "&quot;").Replace("'", "&apos;");
    }

    void CloseWithStamp()
    {
        try { File.WriteAllText(QuickSettingsApp.Stamp, ""); } catch { }
        Close();
    }

    void OnKeyDownForm(object sender, KeyEventArgs e)
    {
        if (e.KeyCode == Keys.Escape)
        {
            if (pwPanel.Visible) { pwPanel.Visible = false; return; }
            CloseWithStamp();
        }
    }

    HitBox HitAt(Point pt)
    {
        for (int i = hits.Count - 1; i >= 0; i--)
            if (hits[i].Rect.Contains(pt)) return hits[i];
        return null;
    }

    void OnMouseMoveHit(object sender, MouseEventArgs e)
    {
        HitBox h = HitAt(e.Location);
        string a = h != null ? h.Action : "";
        string g = h != null ? (h.Arg ?? "") : "";
        Cursor = h != null ? Cursors.Hand : Cursors.Default;
        if (a != hoveredAction || g != hoveredArg)
        {
            hoveredAction = a;
            hoveredArg = g;
            Invalidate();
        }
    }

    void OnMouseDownHit(object sender, MouseEventArgs e)
    {
        HitBox h = HitAt(e.Location);
        if (h == null) return;

        switch (h.Action)
        {
            case "settings":
                OpenUri("ms-settings:");
                CloseWithStamp();
                break;
            case "lock":
                try { Process.Start("rundll32.exe", "user32.dll,LockWorkStation"); } catch { }
                CloseWithStamp();
                break;
            case "power":
                RunTool("Win11 Magic Install Menu.exe", "system");
                CloseWithStamp();
                break;
            case "toggle-wifi":
                if (e.Button == MouseButtons.Right) { ShowTab("wifi"); break; }
                wifiOn = !wifiOn;
                RunHiddenPs("Radios.ps1", "wifi " + (wifiOn ? "on" : "off"));
                statusMsg = wifiOn ? "Turning Wi-Fi on..." : "Wi-Fi turned off";
                Invalidate();
                ThreadPool.QueueUserWorkItem(delegate { Thread.Sleep(1200); ScanWifi(); SafeUi(delegate { statusMsg = ""; Invalidate(); }); });
                break;
            case "toggle-bt":
                if (e.Button == MouseButtons.Right) { ShowTab("bluetooth"); break; }
                btOn = !btOn;
                RunHiddenPs("Radios.ps1", "bluetooth " + (btOn ? "on" : "off"));
                statusMsg = btOn ? "Turning Bluetooth on..." : "Bluetooth turned off";
                Invalidate();
                ThreadPool.QueueUserWorkItem(delegate { Thread.Sleep(1200); ScanBluetooth(); SafeUi(delegate { statusMsg = ""; Invalidate(); }); });
                break;
            case "toggle-dnd":
                dndOn = !dndOn;
                WriteNotifyFlag("dnd");
                Invalidate();
                break;
            case "toggle-perf":
                perfOn = !perfOn;
                RunHiddenPs("Performance-Mode.ps1", perfOn ? "on" : "off");
                Invalidate();
                break;
            case "open-theme":
                RunTool("Win11 Magic Install Themes.exe", "");
                CloseWithStamp();
                break;
            case "toggle-airplane":
                airplaneOn = !airplaneOn;
                RunHiddenPs("Radios.ps1", "airplane " + (airplaneOn ? "off" : "on"));
                wifiOn = !airplaneOn; btOn = !airplaneOn;
                Invalidate();
                break;
            case "vol-mute":
                if (volume >= 0) { muted = !muted; Sound.SetVolume(volume, muted); }
                Invalidate();
                break;
            case "slide":
                if (e.Button != MouseButtons.Left) break;
                dragging = h.Arg;
                dragRect = Rectangle.Inflate(h.Rect, -S(6), 0);
                DragTo(e.X, false);
                break;
            case "output":
                int oi;
                if (int.TryParse(h.Arg, out oi) && oi < outputs.Count)
                {
                    if (!Sound.SetOutput(outputs[oi].Id)) statusMsg = "Windows didn't switch to " + outputs[oi].Name + ".";
                    volume = Sound.GetVolume(out muted);
                    ThreadPool.QueueUserWorkItem(delegate { ScanSound(); });
                    Invalidate();
                }
                break;
            case "bt-device":
                int di;
                if (int.TryParse(h.Arg, out di) && di < btList.Count) ToggleBluetoothDevice(btList[di]);
                break;
            case "location":
                OpenUri("ms-settings:privacy-location");
                CloseWithStamp();
                break;
            case "brightness":
                string bLnk = @"C:\ProgramData\CustomDesktop\Brightness.lnk";
                if (File.Exists(bLnk)) OpenUri(bLnk);
                else OpenUri("ms-settings:display");
                CloseWithStamp();
                break;
            case "tab":
                ShowTab(h.Arg);
                break;
            case "refresh-wifi":
                wifiLoading = true; Invalidate();
                ThreadPool.QueueUserWorkItem(delegate { ScanWifi(); });
                break;
            case "refresh-bt":
                btLoading = true; Invalidate();
                ThreadPool.QueueUserWorkItem(delegate { ScanBluetooth(); });
                break;
            case "wifi-join":
                int wi;
                if (int.TryParse(h.Arg, out wi) && wi >= 0 && wi < wifiList.Count) { if (wifiList[wi].Connected) DisconnectWifi(); else ConnectWifi(wifiList[wi]); }
                break;
            case "bt-settings":
                OpenUri("ms-settings:bluetooth");
                CloseWithStamp();
                break;
            case "noti-clear":
                WriteNotifyFlag("clear");
                noteList.Clear();
                Invalidate();
                break;
            case "noti-dismiss":
                if (!string.IsNullOrEmpty(h.Arg))
                {
                    WriteNotifyFlag("dismiss." + h.Arg);
                    noteList.RemoveAll(delegate(NoteItem n) { return n.Id == h.Arg; });
                    Invalidate();
                }
                break;
        }
    }

    static GraphicsPath RoundRect(Rectangle r, int rad)
    {
        GraphicsPath p = new GraphicsPath();
        int d = Math.Max(2, rad * 2);
        p.AddArc(r.X, r.Y, d, d, 180, 90);
        p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
        p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
        p.CloseFigure();
        return p;
    }

    void FillRounded(Graphics g, Rectangle r, int rad, Color fill, Color? stroke)
    {
        using (GraphicsPath p = RoundRect(r, rad))
        {
            using (SolidBrush br = new SolidBrush(fill)) g.FillPath(br, p);
            if (stroke.HasValue) using (Pen pn = new Pen(stroke.Value, 1)) g.DrawPath(pn, p);
        }
    }

    void AddHit(Rectangle r, string action, string arg)
    {
        hits.Add(new HitBox { Rect = r, Action = action, Arg = arg ?? "" });
    }

    bool IsHov(string action, string arg)
    {
        return hoveredAction == action && hoveredArg == (arg ?? "");
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        hits.Clear();

        int W = ClientSize.Width;
        int H = ClientSize.Height;
        int pad = S(14);

        using (SolidBrush bg = new SolidBrush(th.Bg)) g.FillRectangle(bg, ClientRectangle);
        using (Pen border = new Pen(th.Border, 1)) g.DrawRectangle(border, 0, 0, W - 1, H - 1);

        int y = pad;

        // ---- 1. Header: User @ PC + quick action icons
        string who = Environment.UserName + "  \u00B7  " + Environment.MachineName;
        TextRenderer.DrawText(g, who, fTitle, new Rectangle(pad, y, W - S(128), S(24)), th.Fg,
            TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);

        int btnSz = S(28);
        int bx = W - pad - btnSz;
        DrawIconBtn(g, new Rectangle(bx, y - S(2), btnSz, btnSz), "power", "\U000F0425", th.Danger);
        bx -= btnSz + S(6);
        DrawIconBtn(g, new Rectangle(bx, y - S(2), btnSz, btnSz), "lock", "\U000F0341", th.Sub);
        bx -= btnSz + S(6);
        DrawIconBtn(g, new Rectangle(bx, y - S(2), btnSz, btnSz), "settings", "\U000F0493", th.Sub);

        y += S(34);

        // ---- 2. Quick Toggle Grid (2 columns x 3 rows)
        int gap = S(8);
        int tileW = (W - pad * 2 - gap) / 2;
        int tileH = S(50);

        string wifiSub = !wifiOn ? "Off" : (string.IsNullOrEmpty(currentSsid) ? "On \u00B7 Not connected" : currentSsid);
        string btSub = !btOn ? "Off" : (btConnectedCount > 0 ? btConnectedCount + " connected" : "On \u00B7 Ready");

        DrawTile(g, new Rectangle(pad, y, tileW, tileH), "toggle-wifi", "\U000F0928", "Wi-Fi", wifiSub, wifiOn);
        DrawTile(g, new Rectangle(pad + tileW + gap, y, tileW, tileH), "toggle-bt", "\U000F00AF", "Bluetooth", btSub, btOn);
        y += tileH + gap;

        DrawTile(g, new Rectangle(pad, y, tileW, tileH), "toggle-dnd", dndOn ? "\U000F009B" : "\U000F009A", "Do Not Disturb", dndOn ? "Silenced" : "Off", dndOn);
        DrawTile(g, new Rectangle(pad + tileW + gap, y, tileW, tileH), "toggle-perf", "\U000F04C5", "Performance", perfOn ? "Ultimate" : "Balanced", perfOn);
        y += tileH + gap;

        DrawTile(g, new Rectangle(pad, y, tileW, tileH), "open-theme", "\U000F03D8", "Theme & Bar", "Pick palette", false);
        DrawTile(g, new Rectangle(pad + tileW + gap, y, tileW, tileH), "toggle-airplane", "\U000F001D", "Airplane", airplaneOn ? "Radios off" : "Off", airplaneOn);
        y += tileH + S(12);

        // ---- 3. Audio & Brightness Control Bar
        Rectangle strip = new Rectangle(pad, y, W - pad * 2, S(80));
        FillRounded(g, strip, S(10), th.Card, null);
        DrawSlider(g, new Rectangle(strip.X, strip.Y + S(4), strip.Width, S(36)), "volume", "vol-mute", muted || volume == 0 ? "\U000F0581" : "\U000F057E", volume, muted, "No sound device");
        DrawSlider(g, new Rectangle(strip.X, strip.Y + S(40), strip.Width, S(36)), "brightness", "brightness", "\U000F00E0", brightness, false, "Brightness: click to open");
        y += strip.Height + S(12);

        // ---- 4. Integrated Drawer Tabs: Wi-Fi | Bluetooth | Sound | Notifications
        int tabW = (W - pad * 2 - gap * 3) / 4;
        int tabH = S(30);
        string notiLabel = noteList.Count > 0 ? "Alerts (" + noteList.Count + ")" : "Alerts";
        DrawTab(g, new Rectangle(pad, y, tabW, tabH), "wifi", "Wi-Fi");
        DrawTab(g, new Rectangle(pad + tabW + gap, y, tabW, tabH), "bluetooth", "Bluetooth");
        DrawTab(g, new Rectangle(pad + (tabW + gap) * 2, y, tabW, tabH), "sound", "Sound");
        DrawTab(g, new Rectangle(pad + (tabW + gap) * 3, y, tabW, tabH), "notifications", notiLabel);
        y += tabH + S(8);

        // ---- 5. Drawer Content Area
        int bottomReserve = string.IsNullOrEmpty(statusMsg) ? S(14) : S(32);
        Rectangle box = new Rectangle(pad, y, W - pad * 2, H - y - bottomReserve);
        FillRounded(g, box, S(10), th.Card, th.Border);

        if (activeTab == "wifi") PaintWifiTab(g, box);
        else if (activeTab == "bluetooth") PaintBluetoothTab(g, box);
        else if (activeTab == "sound") PaintSoundTab(g, box);
        else PaintNotificationsTab(g, box);

        if (!string.IsNullOrEmpty(statusMsg))
        {
            TextRenderer.DrawText(g, statusMsg, fSmall, new Rectangle(pad, H - S(26), W - pad * 2, S(18)), th.Accent,
                TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
        }
    }

    void DrawIconBtn(Graphics g, Rectangle r, string act, string glyph, Color col)
    {
        AddHit(r, act, "");
        FillRounded(g, r, S(6), IsHov(act, "") ? th.Hover : th.Card, null);
        TextRenderer.DrawText(g, glyph, fIcon, r, IsHov(act, "") ? th.Accent : col,
            TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix);
    }

    void DrawTile(Graphics g, Rectangle r, string act, string glyph, string title, string sub, bool active)
    {
        AddHit(r, act, "");
        bool hov = IsHov(act, "");
        Color fill = active ? th.Accent : (hov ? th.Hover : th.Card);
        Color fgMain = active ? th.Bg : th.Fg;
        Color fgSub = active ? Color.FromArgb(220, th.Bg) : th.Sub;
        FillRounded(g, r, S(10), fill, active ? (Color?)null : th.Border);

        TextRenderer.DrawText(g, glyph, fIcon, new Rectangle(r.X + S(10), r.Y, S(28), r.Height), fgMain,
            TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix);
        TextRenderer.DrawText(g, title, fBold, new Rectangle(r.X + S(42), r.Y + S(8), r.Width - S(48), S(18)), fgMain,
            TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
        TextRenderer.DrawText(g, sub, fSmall, new Rectangle(r.X + S(42), r.Y + S(26), r.Width - S(48), S(16)), fgSub,
            TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
    }

    void DrawIconChip(Graphics g, Rectangle r, string act, string glyph, string label)
    {
        AddHit(r, act, "");
        bool hov = IsHov(act, "");
        Color fg = hov ? th.Accent : th.Fg;
        FillRounded(g, r, S(6), hov ? th.Hover : th.Bg, null);
        if (string.IsNullOrEmpty(label))
        {
            TextRenderer.DrawText(g, glyph, fIcon, r, fg,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix);
        }
        else
        {
            int iw = S(20);
            int tw = TextRenderer.MeasureText(g, label, fSmall).Width;
            int sx = r.X + Math.Max(S(4), (r.Width - iw - tw) / 2);
            TextRenderer.DrawText(g, glyph, fIcon, new Rectangle(sx, r.Y, iw, r.Height), fg,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix);
            TextRenderer.DrawText(g, label, fSmall, new Rectangle(sx + iw, r.Y, r.Right - (sx + iw) - S(4), r.Height), fg,
                TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
        }
    }

    void DrawSlider(Graphics g, Rectangle r, string key, string iconAction, string glyph, int value, bool dim, string none)
    {
        Rectangle ir = new Rectangle(r.X + S(8), r.Y + (r.Height - S(28)) / 2, S(32), S(28));
        DrawIconChip(g, ir, iconAction, glyph, "");
        if (value < 0)
        {
            Rectangle tr = new Rectangle(ir.Right + S(10), r.Y, r.Right - ir.Right - S(18), r.Height);
            if (iconAction == "brightness") AddHit(tr, iconAction, "");
            TextRenderer.DrawText(g, none, fText, tr, th.Sub, TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix);
            return;
        }
        Rectangle bar = new Rectangle(ir.Right + S(6), r.Y, r.Right - ir.Right - S(60), r.Height);
        AddHit(bar, "slide", key);
        DrawTrack(g, Rectangle.Inflate(bar, -S(6), 0), value, dim, IsHov("slide", key) || dragging == key);
        TextRenderer.DrawText(g, value + "%", fText, new Rectangle(r.Right - S(52), r.Y, S(44), r.Height), dim ? th.Sub : th.Fg,
            TextFormatFlags.Right | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix);
    }

    void DrawTrack(Graphics g, Rectangle r, int value, bool dim, bool hot)
    {
        int h = S(6), mid = r.Y + r.Height / 2, x = r.X + r.Width * value / 100, knob = hot ? S(16) : S(12);
        FillRounded(g, new Rectangle(r.X, mid - h / 2, r.Width, h), h / 2, th.Hover, null);
        Color c = dim ? th.Sub : th.Accent;
        if (x - r.X >= h) FillRounded(g, new Rectangle(r.X, mid - h / 2, x - r.X, h), h / 2, c, null);
        using (SolidBrush b = new SolidBrush(c)) g.FillEllipse(b, x - knob / 2, mid - knob / 2, knob, knob);
    }

    void PaintSoundTab(Graphics g, Rectangle box)
    {
        TextFormatFlags left = TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix;
        int p = S(10), y = box.Y + p, rowH = S(30);
        TextRenderer.DrawText(g, "Play sound through", fBold, new Rectangle(box.X + p, y, box.Width - p * 2, S(20)), th.Sub, left);
        y += S(24);
        if (outputs.Count == 0)
        {
            TextRenderer.DrawText(g, "No speakers or headphones found.", fText, new Rectangle(box.X + p, y, box.Width - p * 2, rowH), th.Sub, left);
            y += rowH;
        }
        for (int i = 0; i < Math.Min(4, outputs.Count); i++)
        {
            Rectangle rr = new Rectangle(box.X + S(6), y, box.Width - S(12), rowH - S(2));
            AddHit(rr, "output", i.ToString());
            if (IsHov("output", i.ToString())) FillRounded(g, rr, S(6), th.Hover, null);
            int d = S(8);
            if (outputs[i].IsDefault) using (SolidBrush b = new SolidBrush(th.Accent)) g.FillEllipse(b, rr.X + S(8), rr.Y + (rr.Height - d) / 2, d, d);
            TextRenderer.DrawText(g, outputs[i].Name, outputs[i].IsDefault ? fBold : fText, new Rectangle(rr.X + S(24), rr.Y, rr.Width - S(32), rr.Height), th.Fg, left);
            y += rowH;
        }
        y += S(6);
        if (apps.Count == 0 || y + S(24) + rowH > box.Bottom) return;
        TextRenderer.DrawText(g, "Programs", fBold, new Rectangle(box.X + p, y, box.Width - p * 2, S(20)), th.Sub, left);
        y += S(24);
        foreach (AppSound a in apps)
        {
            if (y + rowH > box.Bottom - S(4)) break;
            int nameW = S(130);
            TextRenderer.DrawText(g, a.Name, fText, new Rectangle(box.X + p + S(4), y, nameW, rowH), th.Fg, left);
            Rectangle bar = new Rectangle(box.X + p + nameW + S(8), y, box.Width - p * 2 - nameW - S(52), rowH);
            string key = "app:" + a.Pid;
            AddHit(bar, "slide", key);
            DrawTrack(g, Rectangle.Inflate(bar, -S(6), 0), a.Volume, a.Muted, IsHov("slide", key) || dragging == key);
            TextRenderer.DrawText(g, a.Volume + "%", fSmall, new Rectangle(box.Right - p - S(40), y, S(40), rowH), th.Sub,
                TextFormatFlags.Right | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix);
            y += rowH;
        }
    }

    void DrawChip(Graphics g, Rectangle r, string act, string label, bool accent)
    {
        AddHit(r, act, "");
        bool hov = IsHov(act, "");
        FillRounded(g, r, S(6), accent ? th.Accent : (hov ? th.Hover : th.Bg), null);
        TextRenderer.DrawText(g, label, fSmall, r, accent ? th.Bg : (hov ? th.Accent : th.Fg),
            TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix);
    }

    void DrawTab(Graphics g, Rectangle r, string key, string label)
    {
        AddHit(r, "tab", key);
        bool on = activeTab == key;
        bool hov = IsHov("tab", key);
        FillRounded(g, r, S(7), on ? th.Accent : (hov ? th.Hover : th.Card), null);
        TextRenderer.DrawText(g, label, fBold, r, on ? th.Bg : th.Fg,
            TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix);
    }

    void PaintWifiTab(Graphics g, Rectangle box)
    {
        int p = S(10);
        int y = box.Y + p;
        TextRenderer.DrawText(g, "Nearby Wi-Fi Networks", fBold, new Rectangle(box.X + p, y, box.Width - S(90), S(20)), th.Sub,
            TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix);
        DrawChip(g, new Rectangle(box.Right - p - S(68), y - S(2), S(68), S(22)), "refresh-wifi", "Rescan", false);
        y += S(28);

        if (wifiLoading)
        {
            TextRenderer.DrawText(g, "Scanning networks...", fText, new Rectangle(box.X + p, y + S(12), box.Width - p * 2, S(24)), th.Sub,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix);
            return;
        }
        if (wifiBlocked)
        {
            TextRenderer.DrawText(g, "Windows only shows Wi-Fi networks while its Location setting is on.", fText,
                new Rectangle(box.X + p, y + S(8), box.Width - p * 2, S(40)), th.Sub,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.WordBreak | TextFormatFlags.NoPrefix);
            DrawChip(g, new Rectangle(box.X + (box.Width - S(150)) / 2, y + S(54), S(150), S(28)), "location", "Open that setting", true);
            return;
        }
        if (wifiList.Count == 0)
        {
            TextRenderer.DrawText(g, wifiOn ? "No Wi-Fi networks in range (Ethernet may be active)." : "Wi-Fi is turned off.", fText,
                new Rectangle(box.X + p, y + S(12), box.Width - p * 2, S(38)), th.Sub,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.WordBreak | TextFormatFlags.NoPrefix);
            return;
        }

        int rowH = S(34);
        int maxRows = Math.Max(1, (box.Bottom - y - p) / rowH);
        for (int i = 0; i < Math.Min(wifiList.Count, maxRows); i++)
        {
            WifiNet n = wifiList[i];
            Rectangle rr = new Rectangle(box.X + S(6), y, box.Width - S(12), rowH - S(3));
            AddHit(rr, "wifi-join", i.ToString());
            if (IsHov("wifi-join", i.ToString())) FillRounded(g, rr, S(6), th.Hover, null);
            Color fg = n.Connected ? th.Accent : th.Fg;
            string badge = n.Connected ? (IsHov("wifi-join", i.ToString()) ? "Disconnect" : "Connected") : (n.Signal + "%");
            TextRenderer.DrawText(g, n.Ssid, n.Connected ? fBold : fText, new Rectangle(rr.X + S(8), rr.Y, rr.Width - S(96), rr.Height), fg,
                TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
            TextRenderer.DrawText(g, badge, fSmall, new Rectangle(rr.Right - S(86), rr.Y, S(78), rr.Height), n.Connected ? th.Ok : th.Sub,
                TextFormatFlags.Right | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix);
            y += rowH;
        }
    }

    void PaintBluetoothTab(Graphics g, Rectangle box)
    {
        int p = S(10);
        int y = box.Y + p;
        TextRenderer.DrawText(g, "Bluetooth Devices", fBold, new Rectangle(box.X + p, y, box.Width - S(150), S(20)), th.Sub,
            TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix);
        DrawChip(g, new Rectangle(box.Right - p - S(132), y - S(2), S(62), S(22)), "refresh-bt", "Refresh", false);
        DrawChip(g, new Rectangle(box.Right - p - S(64), y - S(2), S(64), S(22)), "bt-settings", "Pair...", true);
        y += S(28);

        if (btLoading)
        {
            TextRenderer.DrawText(g, "Checking Bluetooth devices...", fText, new Rectangle(box.X + p, y + S(12), box.Width - p * 2, S(24)), th.Sub,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix);
            return;
        }
        if (btList.Count == 0)
        {
            TextRenderer.DrawText(g, btOn ? "No paired Bluetooth devices found." : "Bluetooth is turned off.", fText,
                new Rectangle(box.X + p, y + S(12), box.Width - p * 2, S(38)), th.Sub,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.WordBreak | TextFormatFlags.NoPrefix);
            return;
        }

        int rowH = S(34);
        int maxRows = Math.Max(1, (box.Bottom - y - p) / rowH);
        for (int i = 0; i < Math.Min(btList.Count, maxRows); i++)
        {
            BtDevice d = btList[i];
            Rectangle rr = new Rectangle(box.X + S(6), y, box.Width - S(12), rowH - S(3));
            AddHit(rr, "bt-device", i.ToString());
            bool over = IsHov("bt-device", i.ToString());
            if (over) FillRounded(g, rr, S(6), th.Hover, null);
            TextRenderer.DrawText(g, d.Name, d.Connected ? fBold : fText, new Rectangle(rr.X + S(8), rr.Y, rr.Width - S(96), rr.Height), d.Connected ? th.Fg : th.Sub,
                TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
            TextRenderer.DrawText(g, d.Connected ? (over ? "Disconnect" : "Connected") : (over ? "Connect" : "Paired"), fSmall, new Rectangle(rr.Right - S(86), rr.Y, S(78), rr.Height), d.Connected ? th.Ok : th.Sub,
                TextFormatFlags.Right | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix);
            y += rowH;
        }
    }

    void PaintNotificationsTab(Graphics g, Rectangle box)
    {
        int p = S(10);
        int y = box.Y + p;
        TextRenderer.DrawText(g, dndOn ? "Notifications (Do Not Disturb)" : "Notifications", fBold,
            new Rectangle(box.X + p, y, box.Width - S(90), S(20)), th.Sub,
            TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix);
        if (noteList.Count > 0)
            DrawChip(g, new Rectangle(box.Right - p - S(68), y - S(2), S(68), S(22)), "noti-clear", "Clear all", false);
        y += S(28);

        if (noteList.Count == 0)
        {
            TextRenderer.DrawText(g, "No new notifications.", fText, new Rectangle(box.X + p, y + S(16), box.Width - p * 2, S(28)), th.Sub,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix);
            return;
        }

        int rowH = S(50);
        int maxRows = Math.Max(1, (box.Bottom - y - p) / rowH);
        for (int i = 0; i < Math.Min(noteList.Count, maxRows); i++)
        {
            NoteItem n = noteList[i];
            Rectangle rr = new Rectangle(box.X + S(6), y, box.Width - S(12), rowH - S(4));
            FillRounded(g, rr, S(7), th.Bg, null);
            TextRenderer.DrawText(g, (n.App ?? "App") + (string.IsNullOrEmpty(n.When) ? "" : "  \u00B7  " + n.When), fSmall,
                new Rectangle(rr.X + S(8), rr.Y + S(3), rr.Width - S(34), S(14)), th.Accent,
                TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
            string summary = string.IsNullOrEmpty(n.Body) ? n.Title : (n.Title + " — " + n.Body.Replace("\r", " ").Replace("\n", " "));
            TextRenderer.DrawText(g, summary, fText,
                new Rectangle(rr.X + S(8), rr.Y + S(19), rr.Width - S(34), S(22)), th.Fg,
                TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);

            Rectangle xr = new Rectangle(rr.Right - S(24), rr.Y + S(8), S(20), S(20));
            AddHit(xr, "noti-dismiss", n.Id);
            TextRenderer.DrawText(g, "\u00D7", fBold, xr, IsHov("noti-dismiss", n.Id) ? th.Danger : th.Sub,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix);
            y += rowH;
        }
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing)
        {
            if (closeWatch != null) { closeWatch.Stop(); closeWatch.Dispose(); closeWatch = null; }
            if (fTitle != null) fTitle.Dispose();
            if (fBold != null) fBold.Dispose();
            if (fText != null) fText.Dispose();
            if (fSmall != null) fSmall.Dispose();
            if (fIcon != null) fIcon.Dispose();
        }
        base.Dispose(disposing);
    }
}

sealed class SoundOutput { public string Id; public string Name; public bool IsDefault; }
sealed class AppSound { public uint Pid; public string Name; public int Volume; public bool Muted; }

// ---- Windows' sound interfaces (Core Audio). Methods that aren't used are only there to keep the order.
[ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class DeviceEnumeratorCom { }
[ComImport, Guid("870AF99C-171D-4F9E-AF0D-E63DF40C2BC9")] class PolicyConfigCom { }

[ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IDeviceEnumerator
{
    [PreserveSig] int EnumAudioEndpoints(int flow, int mask, out IDeviceCollection devices);
    [PreserveSig] int GetDefaultAudioEndpoint(int flow, int role, out IDevice device);
    [PreserveSig] int GetDevice([MarshalAs(UnmanagedType.LPWStr)] string id, out IDevice device);
}
[ComImport, Guid("0BD7A1BE-7A1A-44DB-8397-CC5392387B5E"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IDeviceCollection
{
    [PreserveSig] int GetCount(out uint n);
    [PreserveSig] int Item(uint i, out IDevice device);
}
[ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IDevice
{
    [PreserveSig] int Activate(ref Guid iid, int clsCtx, IntPtr prms, [MarshalAs(UnmanagedType.IUnknown)] out object o);
    [PreserveSig] int OpenPropertyStore(int access, out IPropertyStore store);
    [PreserveSig] int GetId([MarshalAs(UnmanagedType.LPWStr)] out string id);
}
[StructLayout(LayoutKind.Sequential)] struct PropKey { public Guid Fmt; public int Pid; }
[StructLayout(LayoutKind.Sequential)] struct PropVariant { public ushort Vt, R1, R2, R3; public IntPtr P, P2; }
[ComImport, Guid("886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IPropertyStore
{
    [PreserveSig] int GetCount(out int n);
    [PreserveSig] int GetAt(int i, out PropKey key);
    [PreserveSig] int GetValue(ref PropKey key, out PropVariant v);
}
[ComImport, Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IEndpointVolume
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
[ComImport, Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface ISessionManager2
{
    [PreserveSig] int GetAudioSessionControl(IntPtr id, int flags, out IntPtr control);
    [PreserveSig] int GetSimpleAudioVolume(IntPtr id, int flags, out IntPtr volume);
    [PreserveSig] int GetSessionEnumerator(out ISessionEnumerator e);
}
[ComImport, Guid("E2F5BB11-0570-40CA-ACDD-3AA01277DEE8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface ISessionEnumerator
{
    [PreserveSig] int GetCount(out int n);
    [PreserveSig] int GetSession(int i, [MarshalAs(UnmanagedType.IUnknown)] out object session);
}
[ComImport, Guid("BFB7FF88-7239-4FC9-8FA2-07C950BE9C6D"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface ISessionControl2
{
    [PreserveSig] int GetState(out int state);
    [PreserveSig] int GetDisplayName(out IntPtr name);
    [PreserveSig] int SetDisplayName(IntPtr name, IntPtr ctx);
    [PreserveSig] int GetIconPath(out IntPtr path);
    [PreserveSig] int SetIconPath(IntPtr path, IntPtr ctx);
    [PreserveSig] int GetGroupingParam(out Guid g);
    [PreserveSig] int SetGroupingParam(ref Guid g, IntPtr ctx);
    [PreserveSig] int RegisterAudioSessionNotification(IntPtr n);
    [PreserveSig] int UnregisterAudioSessionNotification(IntPtr n);
    [PreserveSig] int GetSessionIdentifier(out IntPtr id);
    [PreserveSig] int GetSessionInstanceIdentifier(out IntPtr id);
    [PreserveSig] int GetProcessId(out uint pid);
    [PreserveSig] int IsSystemSoundsSession();
}
[ComImport, Guid("87CE5498-68D6-44E5-9215-6DA47EF883D8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface ISimpleVolume
{
    [PreserveSig] int SetMasterVolume(float v, IntPtr ctx);
    [PreserveSig] int GetMasterVolume(out float v);
    [PreserveSig] int SetMute(int mute, IntPtr ctx);
    [PreserveSig] int GetMute(out int mute);
}
// Not documented by Microsoft, but what every sound switcher uses; the same since Windows 7
[ComImport, Guid("F8679F50-850A-41CF-9C72-430F290290C8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IPolicyConfig
{
    [PreserveSig] int GetMixFormat(IntPtr a, IntPtr b);
    [PreserveSig] int GetDeviceFormat(IntPtr a, int b, IntPtr c);
    [PreserveSig] int ResetDeviceFormat(IntPtr a);
    [PreserveSig] int SetDeviceFormat(IntPtr a, IntPtr b, IntPtr c);
    [PreserveSig] int GetProcessingPeriod(IntPtr a, int b, IntPtr c, IntPtr d);
    [PreserveSig] int SetProcessingPeriod(IntPtr a, IntPtr b);
    [PreserveSig] int GetShareMode(IntPtr a, IntPtr b);
    [PreserveSig] int SetShareMode(IntPtr a, IntPtr b);
    [PreserveSig] int GetPropertyValue(IntPtr a, int b, IntPtr c, IntPtr d);
    [PreserveSig] int SetPropertyValue(IntPtr a, int b, IntPtr c, IntPtr d);
    [PreserveSig] int SetDefaultEndpoint([MarshalAs(UnmanagedType.LPWStr)] string id, int role);
}
[ComImport, Guid("2A07407E-6497-4A18-9787-32F79BD0D98F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IDeviceTopology
{
    [PreserveSig] int GetConnectorCount(out uint n);
    [PreserveSig] int GetConnector(uint i, out IConnector c);
}
[ComImport, Guid("9C2C4058-23F5-41DE-877A-DF3AF236A09E"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IConnector
{
    [PreserveSig] int GetType(out int type);
    [PreserveSig] int GetDataFlow(out int flow);
    [PreserveSig] int ConnectTo(IntPtr c);
    [PreserveSig] int Disconnect();
    [PreserveSig] int IsConnected(out int yes);
    [PreserveSig] int GetConnectedTo(out IntPtr c);
    [PreserveSig] int GetConnectorIdConnectedTo([MarshalAs(UnmanagedType.LPWStr)] out string id);
    [PreserveSig] int GetDeviceIdConnectedTo([MarshalAs(UnmanagedType.LPWStr)] out string id);
}
[StructLayout(LayoutKind.Sequential)] struct KsProperty { public Guid Set; public int Id, Flags; }
[ComImport, Guid("28F54685-06FD-11D2-B27A-00A0C9223196"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IKsControl
{
    [PreserveSig] int KsProperty(ref KsProperty p, int size, IntPtr data, int dataSize, out int returned);
}

static class Sound
{
    [DllImport("ole32.dll")] static extern int PropVariantClear(ref PropVariant v);

    static IDeviceEnumerator All() { return (IDeviceEnumerator)new DeviceEnumeratorCom(); }

    static T Open<T>(IDevice d) where T : class
    {
        Guid iid = typeof(T).GUID;
        object o;
        return d != null && d.Activate(ref iid, 23, IntPtr.Zero, out o) == 0 ? o as T : null;
    }

    static IDevice Default()
    {
        IDevice d;
        return All().GetDefaultAudioEndpoint(0, 0, out d) == 0 ? d : null;
    }

    static string NameOf(IDevice d)
    {
        IPropertyStore ps;
        if (d.OpenPropertyStore(0, out ps) != 0) return "";
        PropKey key = new PropKey();
        key.Fmt = new Guid("A45C254E-DF1C-4EFD-8020-67D146A850E0");
        key.Pid = 14;
        PropVariant v;
        if (ps.GetValue(ref key, out v) != 0) return "";
        string s = v.Vt == 31 ? Marshal.PtrToStringUni(v.P) : "";
        PropVariantClear(ref v);
        return s ?? "";
    }

    static List<IDevice> Devices(int states)
    {
        List<IDevice> list = new List<IDevice>();
        IDeviceCollection c;
        uint n;
        if (All().EnumAudioEndpoints(0, states, out c) != 0 || c.GetCount(out n) != 0) return list;
        for (uint i = 0; i < n; i++) { IDevice d; if (c.Item(i, out d) == 0 && d != null) list.Add(d); }
        return list;
    }

    // -1 when there is no sound device
    public static int GetVolume(out bool muted)
    {
        muted = false;
        try
        {
            IEndpointVolume v = Open<IEndpointVolume>(Default());
            float f; int m;
            if (v == null || v.GetMasterVolumeLevelScalar(out f) != 0) return -1;
            if (v.GetMute(out m) == 0) muted = m != 0;
            return (int)Math.Round(f * 100);
        }
        catch { return -1; }
    }

    public static void SetVolume(int percent, bool muted)
    {
        try
        {
            IEndpointVolume v = Open<IEndpointVolume>(Default());
            if (v == null) return;
            v.SetMasterVolumeLevelScalar(percent / 100f, IntPtr.Zero);
            v.SetMute(muted ? 1 : 0, IntPtr.Zero);
        }
        catch { }
    }

    public static List<SoundOutput> Outputs()
    {
        List<SoundOutput> list = new List<SoundOutput>();
        try
        {
            IDevice def = Default();
            string defId = "";
            if (def != null) def.GetId(out defId);
            foreach (IDevice d in Devices(1))
            {
                string id;
                if (d.GetId(out id) == 0) list.Add(new SoundOutput { Id = id, Name = NameOf(d), IsDefault = id == defId });
            }
        }
        catch { }
        return list;
    }

    public static bool SetOutput(string id)
    {
        try
        {
            IPolicyConfig p = (IPolicyConfig)new PolicyConfigCom();
            bool ok = true;
            for (int role = 0; role < 3; role++) if (p.SetDefaultEndpoint(id, role) != 0) ok = false;
            return ok;
        }
        catch { return false; }
    }

    static void EachSession(Action<uint, ISimpleVolume, int> each)
    {
        ISessionManager2 m = Open<ISessionManager2>(Default());
        ISessionEnumerator e;
        int n;
        if (m == null || m.GetSessionEnumerator(out e) != 0 || e.GetCount(out n) != 0) return;
        for (int i = 0; i < n; i++)
        {
            object o;
            if (e.GetSession(i, out o) != 0) continue;
            ISessionControl2 c = o as ISessionControl2;
            ISimpleVolume v = o as ISimpleVolume;
            uint pid; int state;
            if (c == null || v == null || c.GetState(out state) != 0 || state == 2) continue;
            if (c.GetProcessId(out pid) < 0 || pid == 0) continue;
            each(pid, v, state);
        }
    }

    // Programs with several sounds, such as browsers, are one line
    public static List<AppSound> Apps()
    {
        List<AppSound> list = new List<AppSound>();
        try
        {
            EachSession(delegate(uint pid, ISimpleVolume v, int state)
            {
                string name = "";
                try
                {
                    using (Process p = Process.GetProcessById((int)pid))
                    {
                        name = p.ProcessName;
                        try { string d = p.MainModule.FileVersionInfo.FileDescription; if (!string.IsNullOrEmpty(d)) name = d; } catch { }
                    }
                }
                catch { return; }
                foreach (AppSound a in list) if (a.Name == name) return;
                float f; int m;
                if (v.GetMasterVolume(out f) != 0) return;
                v.GetMute(out m);
                list.Add(new AppSound { Pid = pid, Name = name, Volume = (int)Math.Round(f * 100), Muted = m != 0 });
            });
        }
        catch { }
        return list;
    }

    public static void SetAppVolume(uint pid, int percent)
    {
        try
        {
            string name = "";
            using (Process p = Process.GetProcessById((int)pid)) name = p.ProcessName;
            EachSession(delegate(uint other, ISimpleVolume v, int state)
            {
                bool same = other == pid;
                if (!same) try { using (Process p = Process.GetProcessById((int)other)) same = p.ProcessName == name; } catch { }
                if (!same) return;
                v.SetMasterVolume(percent / 100f, IntPtr.Zero);
                v.SetMute(0, IntPtr.Zero);
            });
        }
        catch { }
    }

    // Asks a paired headset or speaker to connect or disconnect, as Windows' own quick settings do.
    // Returns false when the device isn't a sound device.
    public static bool ConnectBluetooth(string deviceName, bool connect)
    {
        bool asked = false;
        foreach (IDevice d in Devices(0xF))
        {
            try
            {
                if (NameOf(d).IndexOf(deviceName, StringComparison.OrdinalIgnoreCase) < 0) continue;
                IDeviceTopology top = Open<IDeviceTopology>(d);
                IConnector con;
                string id;
                if (top == null || top.GetConnector(0, out con) != 0 || con.GetDeviceIdConnectedTo(out id) != 0) continue;
                IDevice driver;
                if (All().GetDevice(id, out driver) != 0) continue;
                IKsControl ks = Open<IKsControl>(driver);
                if (ks == null) continue;
                KsProperty p = new KsProperty();
                p.Set = new Guid("7FA06C40-B8F6-4C7E-8556-E8C33A12E54D");      // KSPROPSETID_BtAudio
                p.Id = connect ? 0 : 1;                                       // one-shot reconnect / disconnect
                p.Flags = 1;
                int got;
                if (ks.KsProperty(ref p, Marshal.SizeOf(typeof(KsProperty)), IntPtr.Zero, 0, out got) == 0) asked = true;
            }
            catch { }
        }
        return asked;
    }
}

// Brightness of an outside monitor over its cable (DDC/CI). Slow to answer, so only ever used off the UI thread.
static class Brightness
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct PHYSICAL_MONITOR { public IntPtr Handle; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Name; }
    [DllImport("user32.dll")] static extern IntPtr MonitorFromPoint(Point p, int flags);
    [DllImport("dxva2.dll")] static extern bool GetNumberOfPhysicalMonitorsFromHMONITOR(IntPtr m, out uint n);
    [DllImport("dxva2.dll", CharSet = CharSet.Unicode)] static extern bool GetPhysicalMonitorsFromHMONITOR(IntPtr m, uint n, [Out] PHYSICAL_MONITOR[] list);
    [DllImport("dxva2.dll")] static extern bool DestroyPhysicalMonitor(IntPtr h);
    [DllImport("dxva2.dll")] static extern bool GetMonitorBrightness(IntPtr h, out uint min, out uint now, out uint max);
    [DllImport("dxva2.dll")] static extern bool SetMonitorBrightness(IntPtr h, uint v);
    static readonly object gate = new object();

    // Reads it (set = -1) or sets it, in percent. -1: this monitor can't.
    public static int Use(Point at, int set)
    {
        lock (gate)
        {
            try
            {
                IntPtr mon = MonitorFromPoint(at, 2);
                uint n;
                if (!GetNumberOfPhysicalMonitorsFromHMONITOR(mon, out n) || n == 0) return -1;
                PHYSICAL_MONITOR[] list = new PHYSICAL_MONITOR[n];
                if (!GetPhysicalMonitorsFromHMONITOR(mon, n, list)) return -1;
                int result = -1;
                foreach (PHYSICAL_MONITOR p in list)
                {
                    uint min, now, max;
                    if (result < 0 && GetMonitorBrightness(p.Handle, out min, out now, out max) && max > min)
                    {
                        if (set >= 0 && SetMonitorBrightness(p.Handle, min + (uint)((max - min) * set / 100))) result = set;
                        else result = (int)((now - min) * 100 / (max - min));
                    }
                    DestroyPhysicalMonitor(p.Handle);
                }
                return result;
            }
            catch { return -1; }
        }
    }
}
