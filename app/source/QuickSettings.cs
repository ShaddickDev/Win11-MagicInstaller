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
            else if (a == "wifi" || a == "bluetooth" || a == "notifications" || a == "noti") startTab = a;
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
    [DllImport("user32.dll")] static extern void keybd_event(byte bVk, byte bScan, uint dwFlags, UIntPtr dwExtraInfo);
    const byte VK_VOLUME_MUTE = 0xAD;
    const byte VK_VOLUME_DOWN = 0xAE;
    const byte VK_VOLUME_UP = 0xAF;
    const uint KEYEVENTF_KEYUP = 0x0002;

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

        using (Graphics g = CreateGraphics()) k = Math.Max(1f, g.DpiX / 96f);

        string ui = FontOr("Segoe UI Variable Text", FontOr("Segoe UI", "Arial"));
        string ico = FontOr("JetBrainsMono Nerd Font", FontOr("Segoe MDL2 Assets", "Segoe UI Symbol"));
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
        int h = S(548);
        ClientSize = new Size(w, h);
        PositionOnScreen(w, h);
        BuildPasswordBar(w, h);

        ReadLocalStates();
        LoadNotifications();
        StartBackgroundScans();

        MouseMove += OnMouseMoveHit;
        MouseLeave += delegate { if (hoveredAction.Length > 0) { hoveredAction = ""; hoveredArg = ""; Invalidate(); } };
        MouseDown += OnMouseDownHit;
        KeyDown += OnKeyDownForm;
        Deactivate += delegate { if (!suppressDeactivate) CloseWithStamp(); };
        Shown += delegate { QuickSettingsApp.SetForegroundWindow(Handle); Activate(); };
        closeWatch = new System.Windows.Forms.Timer();
        closeWatch.Interval = 50;
        closeWatch.Tick += delegate { if (closeEv != null && closeEv.WaitOne(0)) CloseWithStamp(); };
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

    void ReadLocalStates()
    {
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
        bool on = false;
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
            wifiOn = on;
            currentSsid = cur;
            wifiList = found;
            wifiLoading = false;
            airplaneOn = !wifiOn && !btOn;
            Invalidate();
        });
    }

    void ScanBluetooth()
    {
        List<BtDevice> devs = new List<BtDevice>();
        bool radioOn = false;
        int connCount = 0;
        try
        {
            string ps = "$ErrorActionPreference='SilentlyContinue'; " +
                        "$all = @(Get-PnpDevice -Class Bluetooth); " +
                        "$rOn = [bool]($all | Where-Object { $_.Status -eq 'OK' -and $_.FriendlyName -match 'Adapter|Radio|Bluetooth|Intel|Realtek|MediaTek|Qualcomm' }); " +
                        "Write-Output ('RADIO|' + ([int]$rOn)); " +
                        "$d = $all | Where-Object { $_.FriendlyName -and $_.FriendlyName -notmatch 'Adapter|Enumerator|RFCOMM|Protocol|Radio|Transport|Generic Bluetooth' }; " +
                        "foreach ($x in $d) { $ok = ($x.Status -eq 'OK'); Write-Output (([int]$ok).ToString() + '|' + $x.FriendlyName) }";
            string enc = Convert.ToBase64String(Encoding.Unicode.GetBytes(ps));
            string res = RunCapture("powershell.exe", "-NoProfile -EncodedCommand " + enc, 5000);
            HashSet<string> seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (string line in res.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries))
            {
                int sep = line.IndexOf('|');
                if (sep <= 0) continue;
                string head = line.Substring(0, sep).Trim();
                string tail = line.Substring(sep + 1).Trim();
                if (head == "RADIO") { radioOn = (tail == "1"); continue; }
                bool ok = head == "1";
                if (tail.Length == 0 || !seen.Add(tail)) continue;
                if (ok) { connCount++; radioOn = true; }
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

    void SendVolKey(byte vk)
    {
        keybd_event(vk, 0, 0, UIntPtr.Zero);
        keybd_event(vk, 0, KEYEVENTF_KEYUP, UIntPtr.Zero);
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
            if (saved || isOpen)
            {
                if (!saved && isOpen) AddOpenWifiProfile(net.Ssid);
                RunCapture("netsh.exe", "wlan connect name=\"" + net.Ssid.Replace("\"", "") + "\"", 4000);
                Thread.Sleep(1500);
                ScanWifi();
                SafeUi(delegate { statusMsg = ""; Invalidate(); });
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
                string xml = "<?xml version=\"1.0\"?><WLANProfile xmlns=\"http://www.microsoft.com/networking/WLAN/profile/v1\">" +
                    "<name>" + escSsid + "</name><SSIDConfig><SSID><name>" + escSsid + "</name></SSID></SSIDConfig>" +
                    "<connectionType>ESS</connectionType><connectionMode>auto</connectionMode><MSM><security>" +
                    "<authEncryption><authentication>WPA2PSK</authentication><encryption>AES</encryption><useOneX>false</useOneX></authEncryption>" +
                    "<sharedKey><keyType>passPhrase</keyType><protected>false</protected><keyMaterial>" + escPw + "</keyMaterial></sharedKey>" +
                    "</security></MSM></WLANProfile>";
                File.WriteAllText(tmp, xml, Encoding.UTF8);
                RunCapture("netsh.exe", "wlan add profile filename=\"" + tmp + "\" user=current", 3000);
                RunCapture("netsh.exe", "wlan connect name=\"" + ssid.Replace("\"", "") + "\"", 4000);
                Thread.Sleep(1800);
            }
            catch { }
            finally { try { if (File.Exists(tmp)) File.Delete(tmp); } catch { } }
            ScanWifi();
            SafeUi(delegate { statusMsg = ""; Invalidate(); });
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
                if (e.Button == MouseButtons.Right) { activeTab = "wifi"; Invalidate(); break; }
                wifiOn = !wifiOn;
                RunHiddenPs("Radios.ps1", "wifi " + (wifiOn ? "on" : "off"));
                statusMsg = wifiOn ? "Turning Wi-Fi on..." : "Wi-Fi turned off";
                Invalidate();
                ThreadPool.QueueUserWorkItem(delegate { Thread.Sleep(1200); ScanWifi(); SafeUi(delegate { statusMsg = ""; Invalidate(); }); });
                break;
            case "toggle-bt":
                if (e.Button == MouseButtons.Right) { activeTab = "bluetooth"; Invalidate(); break; }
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
                SendVolKey(VK_VOLUME_MUTE);
                break;
            case "vol-down":
                SendVolKey(VK_VOLUME_DOWN);
                break;
            case "vol-up":
                SendVolKey(VK_VOLUME_UP);
                break;
            case "vol-mixer":
                OpenUri("ms-settings:sound");
                CloseWithStamp();
                break;
            case "brightness":
                string bLnk = @"C:\ProgramData\CustomDesktop\Brightness.lnk";
                if (File.Exists(bLnk)) OpenUri(bLnk);
                else OpenUri("ms-settings:display");
                CloseWithStamp();
                break;
            case "tab":
                activeTab = h.Arg;
                pwPanel.Visible = false;
                if (activeTab == "notifications") LoadNotifications();
                Invalidate();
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
                if (int.TryParse(h.Arg, out wi) && wi >= 0 && wi < wifiList.Count) ConnectWifi(wifiList[wi]);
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
        Rectangle strip = new Rectangle(pad, y, W - pad * 2, S(40));
        FillRounded(g, strip, S(8), th.Card, null);
        int sx = strip.X + S(8);
        int cy = strip.Y + S(6);
        int bh = S(28);
        DrawIconChip(g, new Rectangle(sx, cy, S(34), bh), "vol-mute", "\uf028", ""); sx += S(38);
        DrawChip(g, new Rectangle(sx, cy, S(30), bh), "vol-down", "-", false); sx += S(34);
        DrawChip(g, new Rectangle(sx, cy, S(30), bh), "vol-up", "+", false); sx += S(36);
        DrawChip(g, new Rectangle(sx, cy, S(78), bh), "vol-mixer", "Audio", false); sx += S(84);
        DrawIconChip(g, new Rectangle(sx, cy, strip.Right - sx - S(8), bh), "brightness", "\U000F00E0", "Brightness");
        y += strip.Height + S(12);

        // ---- 4. Integrated Drawer Tabs: Wi-Fi | Bluetooth | Notifications
        int tabW = (W - pad * 2 - gap * 2) / 3;
        int tabH = S(30);
        string notiLabel = noteList.Count > 0 ? "Alerts (" + noteList.Count + ")" : "Notifications";
        DrawTab(g, new Rectangle(pad, y, tabW, tabH), "wifi", "Wi-Fi");
        DrawTab(g, new Rectangle(pad + tabW + gap, y, tabW, tabH), "bluetooth", "Bluetooth");
        DrawTab(g, new Rectangle(pad + (tabW + gap) * 2, y, tabW, tabH), "notifications", notiLabel);
        y += tabH + S(8);

        // ---- 5. Drawer Content Area
        int bottomReserve = string.IsNullOrEmpty(statusMsg) ? S(14) : S(32);
        Rectangle box = new Rectangle(pad, y, W - pad * 2, H - y - bottomReserve);
        FillRounded(g, box, S(10), th.Card, th.Border);

        if (activeTab == "wifi") PaintWifiTab(g, box);
        else if (activeTab == "bluetooth") PaintBluetoothTab(g, box);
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
            string badge = n.Connected ? "Connected" : (n.Signal + "%");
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
            AddHit(rr, "bt-settings", "");
            if (IsHov("bt-settings", "")) FillRounded(g, rr, S(6), th.Hover, null);
            TextRenderer.DrawText(g, d.Name, d.Connected ? fBold : fText, new Rectangle(rr.X + S(8), rr.Y, rr.Width - S(96), rr.Height), d.Connected ? th.Fg : th.Sub,
                TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
            TextRenderer.DrawText(g, d.Connected ? "Connected" : "Paired", fSmall, new Rectangle(rr.Right - S(86), rr.Y, S(78), rr.Height), d.Connected ? th.Ok : th.Sub,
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
