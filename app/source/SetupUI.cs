// SetupUI.cs - the "Win11 Magic Install" setup window on the installed PC.
// firstlogon.ps1 compiles this with the .NET Framework's own csc.exe (built into Windows) to
// C:\Windows\Setup\Scripts\Win11 Magic Install Setup.exe and starts it. Setup itself runs hidden; this window
// only draws what firstlogon.ps1 writes to progress.json. It covers every monitor so the desktop is only
// seen once it's ready, then fades out by itself. Closing it (or Esc) never stops setup.
// The answer file opens it before firstlogon.ps1 has even loaded, so the bare desktop doesn't show first.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Forms;

static class SetupUI
{
    [DllImport("user32.dll")] static extern bool SetProcessDPIAware();

    static bool IsAdmin()
    {
        try { using (var id = WindowsIdentity.GetCurrent()) return new WindowsPrincipal(id).IsInRole(WindowsBuiltInRole.Administrator); }
        catch { return true; }
    }

    [STAThread]
    static void Main(string[] args)
    {
        // Setting the password needs administrator rights. Admin prompts are answered automatically during setup.
        if (args.Length == 0 && !IsAdmin())
        {
            try { Process.Start(new ProcessStartInfo(Application.ExecutablePath) { Verb = "runas", UseShellExecute = true }); return; }
            catch { }
        }
        bool fresh;
        using (var m = new Mutex(true, "Local\\Win11CustomSetupUI", out fresh))
        {
            if (!fresh) return;
            try { SetProcessDPIAware(); } catch { }
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            string file = args.Length > 0 ? args[0] : @"C:\Windows\Setup\Scripts\progress.json";
            Application.Run(new SetupForm(file));
        }
    }
}

class Progress
{
    public DateTime Started = DateTime.Now;
    public List<string> Steps = new List<string>();
    public string Detail = "";
    public int Total = 22;
    public int Problems;
    public double Sub;
    public double From, To = -1, Secs = 5;     // the part of the bar this step has, and about how long it takes
    public string State = "running";

    static string Str(string json, string key)
    {
        var m = Regex.Match(json, "\"" + key + "\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"");
        return m.Success ? Unescape(m.Groups[1].Value) : null;
    }
    static double Num(string json, string key, double def)
    {
        var m = Regex.Match(json, "\"" + key + "\"\\s*:\\s*(-?[0-9.]+)");
        double v;
        return m.Success && double.TryParse(m.Groups[1].Value, System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out v) ? v : def;
    }
    static string Unescape(string s) { try { return Regex.Unescape(s); } catch { return s; } }

    public static Progress Read(string path)
    {
        string json;
        try
        {
            using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
            using (var sr = new StreamReader(fs, true)) json = sr.ReadToEnd();
        }
        catch { return null; }
        var p = new Progress();
        DateTime d;
        var st = Str(json, "started");
        if (st != null && DateTime.TryParse(st, out d)) p.Started = d;
        p.Detail = Str(json, "detail") ?? "";
        p.State = Str(json, "state") ?? "running";
        p.Total = Math.Max(1, (int)Num(json, "total", 22));
        p.Problems = (int)Num(json, "problems", 0);
        p.From = Num(json, "from", 0); p.To = Num(json, "to", -1); p.Secs = Math.Max(1, Num(json, "secs", 5));
        p.Sub = Math.Max(0, Math.Min(1, Num(json, "sub", 0)));
        var arr = Regex.Match(json, "\"steps\"\\s*:\\s*(\\[[^\\]]*\\]|\"(?:[^\"\\\\]|\\\\.)*\")", RegexOptions.Singleline);
        if (arr.Success)
            foreach (Match s in Regex.Matches(arr.Groups[1].Value, "\"((?:[^\"\\\\]|\\\\.)*)\""))
                p.Steps.Add(Unescape(s.Groups[1].Value));
        return p;
    }
}

// Wi-Fi through Windows' own WLAN API (wlanapi.dll): the networks in range, and joining one. It works in any
// display language, which parsing netsh's output wouldn't.
static class Wlan
{
    [DllImport("wlanapi.dll")] static extern int WlanOpenHandle(uint ver, IntPtr res, out uint neg, out IntPtr h);
    [DllImport("wlanapi.dll")] static extern int WlanCloseHandle(IntPtr h, IntPtr res);
    [DllImport("wlanapi.dll")] static extern int WlanEnumInterfaces(IntPtr h, IntPtr res, out IntPtr list);
    [DllImport("wlanapi.dll")] static extern int WlanScan(IntPtr h, ref Guid g, IntPtr ssid, IntPtr ie, IntPtr res);
    [DllImport("wlanapi.dll")] static extern int WlanGetAvailableNetworkList(IntPtr h, ref Guid g, uint flags, IntPtr res, out IntPtr list);
    [DllImport("wlanapi.dll", CharSet = CharSet.Unicode)] static extern int WlanSetProfile(IntPtr h, ref Guid g, uint flags, string xml, string sec, bool overwrite, IntPtr res, out uint reason);
    [DllImport("wlanapi.dll")] static extern int WlanConnect(IntPtr h, ref Guid g, ref ConnParams p, IntPtr res);
    [DllImport("wlanapi.dll")] static extern void WlanFreeMemory(IntPtr p);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct ConnParams { public int Mode; [MarshalAs(UnmanagedType.LPWStr)] public string Profile; public IntPtr Ssid, Bssids; public int BssType; public uint Flags; }

    public class Net { public string Ssid, Profile; public int Signal, Auth, Cipher; public bool Secure; }

    static Guid FirstInterface(IntPtr h)
    {
        IntPtr list;
        if (WlanEnumInterfaces(h, IntPtr.Zero, out list) != 0) throw new Exception("no Wi-Fi");
        try
        {
            if (Marshal.ReadInt32(list) < 1) throw new Exception("no Wi-Fi");
            var b = new byte[16]; Marshal.Copy(new IntPtr(list.ToInt64() + 8), b, 0, 16);
            return new Guid(b);
        }
        finally { WlanFreeMemory(list); }
    }

    static IntPtr Open() { uint v; IntPtr h; if (WlanOpenHandle(2, IntPtr.Zero, out v, out h) != 0) throw new Exception("no Wi-Fi"); return h; }

    public static void Scan()
    {
        IntPtr h = Open();
        try { Guid g = FirstInterface(h); WlanScan(h, ref g, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero); }
        finally { WlanCloseHandle(h, IntPtr.Zero); }
    }

    // Networks in range, strongest first, one row per name. Throws when this PC has no Wi-Fi.
    public static List<Net> List()
    {
        var by = new Dictionary<string, Net>();
        IntPtr h = Open();
        try
        {
            Guid g = FirstInterface(h);
            IntPtr list;
            if (WlanGetAvailableNetworkList(h, ref g, 0, IntPtr.Zero, out list) != 0) throw new Exception("no list");
            try
            {
                int n = Marshal.ReadInt32(list);
                for (int i = 0; i < n; i++)
                {
                    long b = list.ToInt64() + 8 + i * 628L;     // WLAN_AVAILABLE_NETWORK is 628 bytes
                    int len = Marshal.ReadInt32(new IntPtr(b + 512));
                    if (len <= 0 || len > 32) continue;          // hidden networks have no name
                    var raw = new byte[len]; Marshal.Copy(new IntPtr(b + 516), raw, 0, len);
                    var net = new Net
                    {
                        Ssid = System.Text.Encoding.UTF8.GetString(raw),
                        Profile = Marshal.PtrToStringUni(new IntPtr(b)),
                        Signal = Marshal.ReadInt32(new IntPtr(b + 604)),
                        Secure = Marshal.ReadInt32(new IntPtr(b + 608)) != 0,
                        Auth = Marshal.ReadInt32(new IntPtr(b + 612)),
                        Cipher = Marshal.ReadInt32(new IntPtr(b + 616)),
                    };
                    Net had;
                    if (!by.TryGetValue(net.Ssid, out had) || (string.IsNullOrEmpty(had.Profile) && !string.IsNullOrEmpty(net.Profile)) || (had.Profile == net.Profile && net.Signal > had.Signal))
                        by[net.Ssid] = net;
                }
            }
            finally { WlanFreeMemory(list); }
        }
        finally { WlanCloseHandle(h, IntPtr.Zero); }
        var all = new List<Net>(by.Values);
        all.Sort(delegate(Net a, Net c) { return c.Signal.CompareTo(a.Signal); });
        return all;
    }

    public static bool NeedsPassword(Net n) { return n.Secure && string.IsNullOrEmpty(n.Profile); }
    // WPA2/WPA3-Enterprise want a user name and certificates: not offered here
    public static bool Enterprise(Net n) { return n.Auth == 3 || n.Auth == 6 || n.Auth == 8 || n.Auth == 11; }

    // Saves a profile for the network (all users) and connects. Returns null, or why it couldn't.
    public static string Join(Net n, string password)
    {
        IntPtr h = Open();
        try
        {
            Guid g = FirstInterface(h);
            string profile = n.Profile;
            if (string.IsNullOrEmpty(profile) || !string.IsNullOrEmpty(password))
            {
                string auth, enc;
                if (!n.Secure) { auth = "open"; enc = "none"; }
                else if (n.Auth == 9) { auth = "WPA3SAE"; enc = "AES"; }
                else if (n.Auth == 4) { auth = "WPAPSK"; enc = n.Cipher == 2 ? "TKIP" : "AES"; }
                else if (n.Auth == 1 || n.Auth == 2) { auth = n.Auth == 1 ? "open" : "shared"; enc = "WEP"; }
                else { auth = "WPA2PSK"; enc = n.Cipher == 2 ? "TKIP" : "AES"; }
                var hex = new System.Text.StringBuilder();
                foreach (byte x in System.Text.Encoding.UTF8.GetBytes(n.Ssid)) hex.Append(x.ToString("X2"));
                string esc = System.Security.SecurityElement.Escape(n.Ssid);
                string key = n.Secure ? "<sharedKey><keyType>" + (enc == "WEP" ? "networkKey" : "passPhrase") + "</keyType><protected>false</protected><keyMaterial>" +
                    System.Security.SecurityElement.Escape(password ?? "") + "</keyMaterial></sharedKey>" : "";
                string xml = "<?xml version=\"1.0\"?><WLANProfile xmlns=\"http://www.microsoft.com/networking/WLAN/profile/v1\"><name>" + esc +
                    "</name><SSIDConfig><SSID><hex>" + hex + "</hex><name>" + esc + "</name></SSID></SSIDConfig><connectionType>ESS</connectionType>" +
                    "<connectionMode>auto</connectionMode><MSM><security><authEncryption><authentication>" + auth + "</authentication><encryption>" + enc +
                    "</encryption><useOneX>false</useOneX></authEncryption>" + key + "</security></MSM></WLANProfile>";
                uint why;
                int r = WlanSetProfile(h, ref g, 0, xml, null, true, IntPtr.Zero, out why);
                if (r != 0) r = WlanSetProfile(h, ref g, 2, xml, null, true, IntPtr.Zero, out why);   // just this user, if all-users isn't allowed
                if (r != 0) return "Windows didn't accept the network's settings (error " + r + ").";
                profile = n.Ssid;
            }
            var p = new ConnParams { Mode = 0, Profile = profile, BssType = 1 };
            int c = WlanConnect(h, ref g, ref p, IntPtr.Zero);
            return c == 0 ? null : "Couldn't start connecting (error " + c + ").";
        }
        catch (Exception e) { return e.Message; }
        finally { WlanCloseHandle(h, IntPtr.Zero); }
    }
}

class SetupForm : Form
{
    // Live theme colours (Nord defaults for first-logon before theme files exist)
    static Color Bg = Color.FromArgb(46, 52, 64), Band = Color.FromArgb(59, 66, 82), Track = Color.FromArgb(67, 76, 94),
        Fg = Color.FromArgb(216, 222, 233), Hi = Color.FromArgb(236, 239, 244), Dim = Color.FromArgb(118, 130, 152),
        Mut = Color.FromArgb(148, 166, 190), Acc = Color.FromArgb(136, 192, 208), Ok = Color.FromArgb(163, 190, 140),
        Warn = Color.FromArgb(235, 203, 139), Border = Color.FromArgb(76, 86, 106), AccDark = Color.FromArgb(100, 154, 174);

    static Color Mix(Color a, Color b, double f)
    {
        return Color.FromArgb(
            Math.Max(0, Math.Min(255, (int)Math.Round(a.R + (b.R - a.R) * f))),
            Math.Max(0, Math.Min(255, (int)Math.Round(a.G + (b.G - a.G) * f))),
            Math.Max(0, Math.Min(255, (int)Math.Round(a.B + (b.B - a.B) * f))));
    }

    static bool TryParseHex(string s, out Color c)
    {
        c = Color.Empty;
        if (string.IsNullOrEmpty(s)) return false;
        s = s.Trim().TrimStart('#');
        if (s.Length != 6) return false;
        int val;
        if (!int.TryParse(s, System.Globalization.NumberStyles.HexNumber, System.Globalization.CultureInfo.InvariantCulture, out val)) return false;
        c = Color.FromArgb((val >> 16) & 255, (val >> 8) & 255, val & 255);
        return true;
    }

    static string JsonStr(string json, string key)
    {
        var m = Regex.Match(json, "\"" + Regex.Escape(key) + "\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)\"");
        if (!m.Success) return null;
        try { return Regex.Unescape(m.Groups[1].Value); } catch { return m.Groups[1].Value; }
    }

    static void LoadLiveTheme()
    {
        try
        {
            string home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            string state = Path.Combine(Path.Combine(home, ".config"), "desktop-theme");
            string curFile = Path.Combine(state, "current-theme");
            if (!File.Exists(curFile)) return;
            string cur = File.ReadAllText(curFile).Trim();
            if (cur.Length == 0) return;

            Color bg = Bg, fg = Fg, ac = Acc;
            bool got = false;

            string exeDir = Path.GetDirectoryName(Application.ExecutablePath);
            string[] themePaths = new string[] { Path.Combine(exeDir, "themes.json"), Path.Combine(state, "themes.json") };
            foreach (string tp in themePaths)
            {
                if (!File.Exists(tp)) continue;
                string tj = File.ReadAllText(tp);
                var m = Regex.Match(tj, "\"" + Regex.Escape(cur) + "\"\\s*:\\s*\\{([^}]*)\\}");
                if (!m.Success) continue;
                string block = m.Groups[1].Value;
                Color c;
                if (TryParseHex(JsonStr(block, "background"), out c)) { bg = c; got = true; }
                if (TryParseHex(JsonStr(block, "foreground"), out c)) { fg = c; got = true; }
                if (TryParseHex(JsonStr(block, "accent"), out c)) { ac = c; got = true; }
                if (TryParseHex(JsonStr(block, "color2"), out c)) Ok = c;
                if (TryParseHex(JsonStr(block, "color3"), out c)) Warn = c;
                break;
            }

            string palFile = Path.Combine(state, "palette.json");
            if (File.Exists(palFile))
            {
                string pj = File.ReadAllText(palFile);
                string pt = JsonStr(pj, "theme");
                if (string.Equals(pt, cur, StringComparison.OrdinalIgnoreCase))
                {
                    Color c;
                    if (TryParseHex(JsonStr(pj, "background"), out c)) { bg = c; got = true; }
                    if (TryParseHex(JsonStr(pj, "foreground"), out c)) { fg = c; got = true; }
                    if (TryParseHex(JsonStr(pj, "accent"), out c)) { ac = c; got = true; }
                }
            }

            if (got)
            {
                Bg = bg;
                Fg = fg;
                Acc = ac;
                Band = Mix(bg, fg, 0.08);
                Track = Mix(bg, fg, 0.14);
                Border = Mix(bg, fg, 0.18);
                Hi = Mix(fg, (bg.GetBrightness() > 0.5f ? Color.Black : Color.White), 0.25);
                Dim = Mix(bg, fg, 0.45);
                Mut = Mix(bg, fg, 0.65);
                AccDark = Mix(ac, bg, 0.28);
            }
        }
        catch { }
    }

    readonly string file;
    readonly System.Windows.Forms.Timer timer = new System.Windows.Forms.Timer();
    Progress prog;
    double shown;          // the bar's drawn position, eased towards the real one
    int pulse;
    Font fTitle, fBig, fStep, fBody, fSmall, fKey, fBadge;
    Size cardSize;
    Bitmap card;
    // The account password is asked right here on the card (no separate box), once.
    Panel pw; TextBox p1, p2; Label pwErr;
    readonly string pwFlag;
    // The Wi-Fi list, shown on the card while setup waits for the internet (progress.json state "offline")
    volatile Panel wf; ListBox wfList; TextBox wfPass; Button wfGo; Label wfMsg;
    List<Wlan.Net> nets = new List<Wlan.Net>();
    bool wfBusy; DateTime wfJoined = DateTime.MinValue; string wfJoinName;
    Size baseCard;

    public SetupForm(string file)
    {
        LoadLiveTheme();
        this.file = file;
        Text = "Win11 Magic Install";
        BackColor = Bg; ForeColor = Fg;
        // A full-screen cover over every monitor, so the desktop only shows once setup is done and the PC
        // has restarted. The card is drawn in the middle of the main monitor. Esc hides the cover.
        FormBorderStyle = FormBorderStyle.None; MaximizeBox = false; ShowInTaskbar = true;
        StartPosition = FormStartPosition.Manual;
        Bounds = SystemInformation.VirtualScreen;
        float s = GetDpi() / 96f;
        cardSize = baseCard = new Size((int)(680 * s), (int)(478 * s));
        DoubleBuffered = true;
        TopMost = true;
        KeyPreview = true;
        KeyDown += delegate(object o, KeyEventArgs k) { if (k.KeyCode == Keys.Escape) WindowState = FormWindowState.Minimized; };
        Resize += delegate { if (WindowState == FormWindowState.Normal) Bounds = SystemInformation.VirtualScreen; };
        Microsoft.Win32.SystemEvents.DisplaySettingsChanged += OnDisplaySettingsChanged;
        try { Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath); } catch { }
        fTitle = new Font("Segoe UI Semibold", 13f);
        fBig = new Font("Segoe UI Semibold", 30f);
        fStep = new Font("Segoe UI Semibold", 12f);
        fBody = new Font("Segoe UI", 10f);
        fSmall = new Font("Segoe UI", 8.75f);
        fKey = new Font("Consolas", 8.5f, FontStyle.Bold);
        fBadge = new Font("Segoe UI Semibold", 8f);
        timer.Interval = 50;
        timer.Tick += delegate { Tick(); };
        timer.Start();
        prog = Progress.Read(file);
        pwFlag = Path.Combine(Path.GetDirectoryName(Path.GetFullPath(file)), "password.set");
        if (!File.Exists(pwFlag)) BuildPasswordPanel(s);
        Resize += delegate { PlacePw(); PlaceWf(); };
        Shown += delegate { PlacePw(); Activate(); if (p1 != null) p1.Focus(); };
    }

    [DllImport("kernel32.dll")] static extern uint SetThreadExecutionState(uint flags);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);

    // The PC doesn't sleep and the screen stays on while setup runs. Start and Search open above every window, this one
    // too, and Windows likes to open Start by itself at the first sign-in: they are closed while this screen is up.
    void KeepInFront()
    {
        if (WindowState == FormWindowState.Minimized) return;
        SetThreadExecutionState(0x3);      // system and display, once: it has to be asked again and again
        try
        {
            uint pid;
            GetWindowThreadProcessId(GetForegroundWindow(), out pid);
            if (pid == 0) return;
            using (var p = System.Diagnostics.Process.GetProcessById((int)pid))
                if (p.ProcessName == "StartMenuExperienceHost" || p.ProcessName == "SearchHost") { p.Kill(); Activate(); }
        }
        catch { }
    }

    void OnDisplaySettingsChanged(object sender, EventArgs e)
    {
        try
        {
            if (IsDisposed || !IsHandleCreated) return;
            BeginInvoke((MethodInvoker)delegate { if (!IsDisposed && WindowState == FormWindowState.Normal) Bounds = SystemInformation.VirtualScreen; if (!IsDisposed) Invalidate(); });
        }
        catch { }
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing)
        {
            try { Microsoft.Win32.SystemEvents.DisplaySettingsChanged -= OnDisplaySettingsChanged; } catch { }
            try { timer.Stop(); timer.Dispose(); } catch { }
            if (card != null) { card.Dispose(); card = null; }
            Font[] fonts = new Font[] { fTitle, fBig, fStep, fBody, fSmall, fKey, fBadge };
            foreach (Font f in fonts) { if (f != null) f.Dispose(); }
            fTitle = fBig = fStep = fBody = fSmall = fKey = fBadge = null;
            if (Icon != null) { Icon.Dispose(); }
        }
        base.Dispose(disposing);
    }

    int pwTop;     // card-relative top of the password area
    void BuildPasswordPanel(float s)
    {
        pw = new Panel { BackColor = Bg };
        int w = cardSize.Width - (int)(56 * s);
        var title = new Label { Text = "Choose a sign-in password (optional)", ForeColor = Hi, BackColor = Bg, Font = fStep, AutoSize = false };
        title.SetBounds(0, 0, w, (int)(26 * s));
        p1 = new TextBox { UseSystemPasswordChar = true, BorderStyle = BorderStyle.FixedSingle, BackColor = Track, ForeColor = Hi, Font = fBody };
        p2 = new TextBox { UseSystemPasswordChar = true, BorderStyle = BorderStyle.FixedSingle, BackColor = Track, ForeColor = Hi, Font = fBody };
        int half = (w - (int)(10 * s)) / 2;
        p1.SetBounds(0, (int)(32 * s), half, (int)(28 * s));
        p2.SetBounds(half + (int)(10 * s), (int)(32 * s), half, (int)(28 * s));
        var cue1 = new Label { Text = "Password", ForeColor = Dim, BackColor = Bg, Font = fSmall, AutoSize = true };
        cue1.Location = new Point(0, (int)(64 * s));
        var cue2 = new Label { Text = "Again", ForeColor = Dim, BackColor = Bg, Font = fSmall, AutoSize = true };
        cue2.Location = new Point(half + (int)(10 * s), (int)(64 * s));
        pwErr = new Label { ForeColor = Warn, BackColor = Bg, Font = fSmall, AutoSize = false };
        pwErr.SetBounds(0, (int)(92 * s), w - (int)(230 * s), (int)(22 * s));
        var ok = new Button { Text = "Set password", FlatStyle = FlatStyle.Flat, BackColor = Acc, ForeColor = Bg, Font = fBody };
        ok.FlatAppearance.BorderSize = 0;
        ok.SetBounds(w - (int)(220 * s), (int)(88 * s), (int)(130 * s), (int)(32 * s));
        var skip = new Button { Text = "Skip", FlatStyle = FlatStyle.Flat, BackColor = Band, ForeColor = Fg, Font = fBody };
        skip.FlatAppearance.BorderSize = 0;
        skip.SetBounds(w - (int)(82 * s), (int)(88 * s), (int)(82 * s), (int)(32 * s));
        ok.Click += delegate { SetPassword(); };
        skip.Click += delegate { FinishPassword("skipped"); };
        KeyEventHandler enter = delegate(object o, KeyEventArgs k) { if (k.KeyCode == Keys.Enter) { k.SuppressKeyPress = true; SetPassword(); } };
        p1.KeyDown += enter; p2.KeyDown += enter;
        // firstlogon.ps1 waits while you type (it looks at when this file was last written)
        EventHandler typing = delegate { try { File.WriteAllText(Path.Combine(Path.GetDirectoryName(pwFlag), "password.typing"), ""); } catch { } };
        p1.TextChanged += typing; p2.TextChanged += typing;
        pw.Controls.AddRange(new Control[] { title, p1, p2, cue1, cue2, pwErr, ok, skip });
        pw.Size = new Size(w, (int)(124 * s));
        pwTop = (int)(250 * s);
        Controls.Add(pw);
    }

    void PlacePw()
    {
        if (pw == null) return;
        var r = CardRect();
        pw.Location = new Point(r.X + (int)(28 * (GetDpi() / 96f)), r.Y + pwTop);
    }

    void SetPassword()
    {
        if (p1.Text != p2.Text) { pwErr.Text = "The two passwords don't match."; return; }
        if (p1.Text.Length == 0) { FinishPassword("skipped"); return; }
        try
        {
            using (var ctx = new System.DirectoryServices.AccountManagement.PrincipalContext(System.DirectoryServices.AccountManagement.ContextType.Machine))
            using (var u = System.DirectoryServices.AccountManagement.UserPrincipal.FindByIdentity(ctx, Environment.UserName))
            {
                u.SetPassword(p1.Text);
                u.Save();
            }
            FinishPassword("yes");
        }
        catch (Exception ex) { pwErr.Text = "Couldn't set it: " + ex.Message; }
    }

    void FinishPassword(string how)
    {
        try { File.WriteAllText(pwFlag, how); } catch { }
        p1.Text = ""; p2.Text = "";
        pw.Visible = false; Controls.Remove(pw); pw.Dispose(); pw = null;
        Invalidate();
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SendMessage(IntPtr h, int msg, IntPtr w, string l);

    void BuildWifiPanel()
    {
        float s = GetDpi() / 96f;
        int w = cardSize.Width - (int)(56 * s);
        wf = new Panel { BackColor = Bg, Size = new Size(w, (int)(236 * s)) };
        var title = new Label { Text = "Connect to Wi-Fi", ForeColor = Hi, BackColor = Bg, Font = fStep, AutoSize = false };
        title.SetBounds(0, 0, w / 2, (int)(26 * s));
        var hint = new Label { Text = "or plug in an ethernet cable", ForeColor = Dim, BackColor = Bg, Font = fSmall, AutoSize = false, TextAlign = ContentAlignment.MiddleRight };
        hint.SetBounds(w / 2, 0, w - w / 2, (int)(26 * s));
        wfList = new ListBox { BorderStyle = BorderStyle.None, BackColor = Band, ForeColor = Fg, Font = fBody, DrawMode = DrawMode.OwnerDrawFixed, ItemHeight = (int)(30 * s), IntegralHeight = false };
        wfList.SetBounds(0, (int)(32 * s), w, (int)(30 * s) * 4);
        wfList.DrawItem += DrawNet;
        wfList.SelectedIndexChanged += delegate { NetChosen(); };
        wfList.DoubleClick += delegate { JoinChosen(); };
        int py = (int)(32 * s) + (int)(30 * s) * 4 + (int)(10 * s);
        wfPass = new TextBox { UseSystemPasswordChar = true, BorderStyle = BorderStyle.FixedSingle, BackColor = Track, ForeColor = Hi, Font = fBody };
        wfPass.SetBounds(0, py, w - (int)(140 * s), (int)(28 * s));
        wfPass.KeyDown += delegate(object o, KeyEventArgs k) { if (k.KeyCode == Keys.Enter) { k.SuppressKeyPress = true; JoinChosen(); } };
        wfGo = new Button { Text = "Connect", FlatStyle = FlatStyle.Flat, BackColor = Acc, ForeColor = Bg, Font = fBody };
        wfGo.FlatAppearance.BorderSize = 0;
        wfGo.SetBounds(w - (int)(130 * s), py - (int)(2 * s), (int)(130 * s), (int)(32 * s));
        wfGo.Click += delegate { JoinChosen(); };
        wfMsg = new Label { ForeColor = Mut, BackColor = Bg, Font = fSmall, AutoSize = false, Text = "Looking for networks\u2026" };
        wfMsg.SetBounds(0, py + (int)(36 * s), w, (int)(40 * s));      // two lines
        // No working Wi-Fi and no cable: the desktop is set up now, and the apps install once there is internet (firstlogon.ps1)
        var without = new Button { Text = "Set up without internet", FlatStyle = FlatStyle.Flat, BackColor = Band, ForeColor = Fg, Font = fSmall };
        without.FlatAppearance.BorderSize = 0;
        without.SetBounds(w - (int)(180 * s), py + (int)(38 * s), (int)(180 * s), (int)(26 * s));
        without.Click += delegate { try { File.WriteAllText(Path.Combine(Path.GetDirectoryName(Path.GetFullPath(file)), "offline.go"), "yes"); without.Enabled = false; } catch { } };
        wfMsg.Width = w - (int)(190 * s);
        wf.Controls.AddRange(new Control[] { title, hint, wfList, wfPass, wfGo, wfMsg, without });
        Controls.Add(wf);
        NetChosen();
        var t = new Thread(ScanLoop) { IsBackground = true };
        t.Start();
    }

    // Scans every 10 seconds while the list is up (the first answer is quick, Windows remembers its last scan)
    void ScanLoop()
    {
        bool first = true;
        while (wf != null && !IsDisposed)
        {
            List<Wlan.Net> got = null; string err = null;
            try
            {
                if (Environment.GetEnvironmentVariable("W11C_FAKE_WIFI") != null)   // screenshots only
                    got = new List<Wlan.Net> { new Wlan.Net { Ssid = "Home-5G", Signal = 92, Secure = true, Auth = 7, Cipher = 4 },
                        new Wlan.Net { Ssid = "Home", Signal = 80, Secure = true, Auth = 7, Cipher = 4, Profile = "Home" },
                        new Wlan.Net { Ssid = "Neighbour WiFi", Signal = 41, Secure = true, Auth = 9, Cipher = 4 },
                        new Wlan.Net { Ssid = "Cafe Guest", Signal = 22, Secure = false, Auth = 1 } };
                else { if (!first) { Wlan.Scan(); Thread.Sleep(4000); } got = Wlan.List(); }
            }
            catch { err = "This PC has no Wi-Fi that Windows can use yet. Plug in an ethernet cable and setup carries on by itself."; }
            if (IsDisposed || !IsHandleCreated) return;
            try { BeginInvoke((MethodInvoker)delegate { ShowNets(got, err); }); } catch { return; }
            int waitMs = first ? 1000 : 6000;
            first = false;
            Thread.Sleep(waitMs);
        }
    }

    void ShowNets(List<Wlan.Net> got, string err)
    {
        if (wf == null) return;
        if (err != null) { wfMsg.ForeColor = Warn; wfMsg.Text = err; wfList.Items.Clear(); nets.Clear(); NetChosen(); return; }
        string keep = wfList.SelectedIndex >= 0 && wfList.SelectedIndex < nets.Count ? nets[wfList.SelectedIndex].Ssid : null;
        nets = got;
        wfList.BeginUpdate();
        wfList.Items.Clear();
        foreach (var n in nets) wfList.Items.Add(n.Ssid);
        for (int i = 0; keep != null && i < nets.Count; i++) if (nets[i].Ssid == keep) wfList.SelectedIndex = i;
        wfList.EndUpdate();
        if (!wfBusy && wfJoined == DateTime.MinValue)
        {
            wfMsg.ForeColor = Mut;
            wfMsg.Text = nets.Count == 0 ? "No networks in range yet. Still looking\u2026" : "Choose your network.";
        }
        NetChosen();
    }

    void DrawNet(object o, DrawItemEventArgs e)
    {
        if (e.Index < 0 || e.Index >= nets.Count) return;
        var n = nets[e.Index];
        float s = GetDpi() / 96f;
        bool on = (e.State & DrawItemState.Selected) != 0;
        using (var b = new SolidBrush(on ? Track : Band)) e.Graphics.FillRectangle(b, e.Bounds);
        if (on) using (var b = new SolidBrush(Acc)) e.Graphics.FillRectangle(b, e.Bounds.X, e.Bounds.Y + 6 * s, 3 * s, e.Bounds.Height - 12 * s);
        // signal as four small bars
        e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
        int lit = n.Signal >= 75 ? 4 : n.Signal >= 50 ? 3 : n.Signal >= 25 ? 2 : 1;
        for (int i = 0; i < 4; i++)
        {
            float bh = (4 + i * 4) * s, bx = e.Bounds.X + (12 + i * 6) * s, by = e.Bounds.Y + e.Bounds.Height / 2f + 8 * s - bh;
            using (var b = new SolidBrush(i < lit ? (on ? Acc : Fg) : Dim)) e.Graphics.FillRectangle(b, bx, by, 4 * s, bh);
        }
        string right = Wlan.Enterprise(n) ? "needs a user name" : !string.IsNullOrEmpty(n.Profile) ? "saved" : n.Secure ? "password" : "open";
        var rs = TextRenderer.MeasureText(right, fSmall);
        TextRenderer.DrawText(e.Graphics, n.Ssid, fBody, new Rectangle(e.Bounds.X + (int)(46 * s), e.Bounds.Y, e.Bounds.Width - (int)(60 * s) - rs.Width, e.Bounds.Height), on ? Hi : Fg,
            TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix | TextFormatFlags.SingleLine);
        TextRenderer.DrawText(e.Graphics, right, fSmall, new Rectangle(e.Bounds.Right - rs.Width - (int)(12 * s), e.Bounds.Y, rs.Width + 4, e.Bounds.Height), Mut,
            TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix | TextFormatFlags.SingleLine);
    }

    Wlan.Net Chosen() { int i = wfList == null ? -1 : wfList.SelectedIndex; return i >= 0 && i < nets.Count ? nets[i] : null; }

    void NetChosen()
    {
        var n = Chosen();
        bool pass = n != null && n.Secure && !Wlan.Enterprise(n);
        wfPass.Enabled = pass;
        try { SendMessage(wfPass.Handle, 0x1501, (IntPtr)1, n == null ? "Choose a network above" : !n.Secure ? "No password needed" : Wlan.Enterprise(n) ? "Not supported here" : !string.IsNullOrEmpty(n.Profile) ? "Saved (type to change it)" : "Wi-Fi password"); } catch { }
        if (!pass) wfPass.Text = "";
        wfGo.Enabled = n != null && !Wlan.Enterprise(n) && !wfBusy;
        wfGo.BackColor = wfGo.Enabled ? Acc : Track;
        if (n != null && Wlan.Enterprise(n) && !wfBusy) { wfMsg.ForeColor = Warn; wfMsg.Text = "Work and school networks need a user name: join it from the taskbar after setup, or use another network."; }
    }

    void JoinChosen()
    {
        var n = Chosen();
        if (n == null || wfBusy || Wlan.Enterprise(n)) return;
        if (Wlan.NeedsPassword(n) && wfPass.Text.Length == 0) { wfMsg.ForeColor = Warn; wfMsg.Text = "Type the Wi-Fi password first."; wfPass.Focus(); return; }
        if (Wlan.NeedsPassword(n) && n.Auth != 1 && n.Auth != 2 && wfPass.Text.Length < 8) { wfMsg.ForeColor = Warn; wfMsg.Text = "Wi-Fi passwords are at least 8 characters."; wfPass.Focus(); return; }
        wfBusy = true; NetChosen();
        wfMsg.ForeColor = Mut; wfMsg.Text = "Connecting to " + n.Ssid + "\u2026";
        string pass = wfPass.Text;
        var t = new Thread(delegate()
        {
            string err = Wlan.Join(n, pass);
            try
            {
                BeginInvoke((MethodInvoker)delegate
                {
                    if (wf == null || IsDisposed) return;
                    wfBusy = false;
                    if (err != null) { wfMsg.ForeColor = Warn; wfMsg.Text = err; }
                    else { wfJoined = DateTime.Now; wfJoinName = n.Ssid; wfPass.Text = ""; }
                    NetChosen();
                });
            }
            catch { }
        }) { IsBackground = true };
        t.Start();
    }

    // Called on every progress read: the list shows while setup is waiting for the internet (temporarily hides password box)
    void UpdateWifi()
    {
        bool want = prog != null && prog.State == "offline";
        if (want && pw != null && pw.Visible) { pw.Visible = false; }
        else if (!want && pw != null && !pw.Visible) { pw.Visible = true; }
        if (want && wf == null)
        {
            float s = GetDpi() / 96f;
            cardSize = new Size(baseCard.Width, baseCard.Height + (int)(110 * s));
            BuildWifiPanel(); PlaceWf(); Invalidate();
            wfList.Focus();
        }
        else if (!want && wf != null)
        {
            var p = wf; wf = null; Controls.Remove(p); p.Dispose();
            cardSize = baseCard; Invalidate();
        }
        if (wf != null && wfJoined != DateTime.MinValue)
        {
            double secs = (DateTime.Now - wfJoined).TotalSeconds;
            if (secs > 25) { wfMsg.ForeColor = Warn; wfMsg.Text = "Still not online through " + wfJoinName + ". Check the password and try again."; wfJoined = DateTime.MinValue; }
            else { wfMsg.ForeColor = Mut; wfMsg.Text = "Joining " + wfJoinName + ". Setup carries on by itself once it's online\u2026"; }
        }
    }

    void PlaceWf()
    {
        if (wf == null) return;
        var r = CardRect(); float s = GetDpi() / 96f;
        wf.Location = new Point(r.X + (int)(28 * s), r.Y + (int)(250 * s));
    }

    // Console windows that installers open while setup runs (winget, Inno/NSIS helpers, cmd scripts) are
    // hidden as soon as they appear. The programs keep running; only their windows go. Windows that were
    // already open when setup started are left alone.
    delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc f, IntPtr l);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int cmd);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, System.Text.StringBuilder sb, int n);
    readonly HashSet<IntPtr> before = new HashSet<IntPtr>();
    bool beforeTaken;
    void HideConsoles()
    {
        EnumWindows(delegate(IntPtr h, IntPtr l)
        {
            if (!IsWindowVisible(h)) return true;
            var sb = new System.Text.StringBuilder(64);
            GetClassName(h, sb, 64);
            string c = sb.ToString();
            if (c != "ConsoleWindowClass" && c != "CASCADIA_HOSTING_WINDOW_CLASS") return true;
            if (!beforeTaken) { before.Add(h); return true; }
            if (!before.Contains(h)) ShowWindow(h, 0);
            return true;
        }, IntPtr.Zero);
        beforeTaken = true;
    }

    int GetDpi() { if (IsDisposed) return 96; using (var g = CreateGraphics()) return (int)g.DpiX; }

    // Windows that open on top while setup runs (the new bar, an installer) go behind the cover again
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int ht, uint flags);
    [DllImport("user32.dll")] static extern bool AnimateWindow(IntPtr h, int ms, uint flags);
    void StayOnTop()
    {
        if (WindowState == FormWindowState.Minimized) return;
        SetWindowPos(Handle, new IntPtr(-1), 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0010);     // topmost; same size and place, no focus
    }

    // Setup is done and the desktop is ready behind the cover: show 100% for a moment, then fade out and close
    DateTime doneAt = DateTime.MinValue;
    bool Leaving()
    {
        if (prog == null || prog.State != "done") { doneAt = DateTime.MinValue; return false; }
        if (doneAt == DateTime.MinValue) doneAt = DateTime.Now;
        double secs = (DateTime.Now - doneAt).TotalSeconds;
        if (secs < 1.2 || (shown < 1 && secs < 3)) return false;
        timer.Stop();
        try { if (WindowState != FormWindowState.Minimized) AnimateWindow(Handle, 350, 0x00090000); } catch { }     // AW_HIDE | AW_BLEND
        Close();
        return true;
    }

    int tickCount;
    void Tick()
    {
        if (Leaving()) return;
        if (tickCount % 2 == 0) { try { StayOnTop(); } catch { } }
        if (++tickCount % 6 == 0)    // read the file about 3 times a second
        {
            var p = Progress.Read(file);
            if (p != null) { prog = p; }
            UpdateWifi();
            if (prog == null || prog.State != "done") { try { HideConsoles(); } catch { } KeepInFront(); }
        }
        pulse++;
        double target = Fraction();
        shown += (target - shown) * 0.12;
        if (Math.Abs(target - shown) < 0.0005) shown = target;
        Invalidate(CardRect());     // only the card changes, the rest of the cover is plain
    }

    int stepSeen = -1; DateTime stepAt = DateTime.Now;
    double Fraction()
    {
        if (prog == null) return 0;
        if (prog.State == "done") return 1;
        double f;
        if (prog.To < 0) f = (Math.Max(0, prog.Steps.Count - 1) + prog.Sub) / prog.Total;     // written by an older firstlogon.ps1
        else
        {
            // Within a step the bar keeps moving, slower and slower, so a long one never looks stuck
            if (prog.Steps.Count != stepSeen || prog.State == "offline") { stepSeen = prog.Steps.Count; stepAt = DateTime.Now; }
            double creep = 0.9 * (1 - Math.Exp(-(DateTime.Now - stepAt).TotalSeconds / prog.Secs));
            f = prog.From + (prog.To - prog.From) * Math.Max(prog.Sub, creep);
        }
        return Math.Min(0.99, Math.Max(0.01, f));
    }

    static void Txt(Graphics g, string t, Font f, Color c, float x, float y, float w)
    {
        TextRenderer.DrawText(g, t, f, new Rectangle((int)x, (int)y, (int)w, f.Height + 4), c,
            TextFormatFlags.Left | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix | TextFormatFlags.SingleLine);
    }

    protected override void OnPaintBackground(PaintEventArgs e) { }

    protected override void OnPaint(PaintEventArgs e)
    {
        e.Graphics.Clear(Bg);
        if (card == null || card.Size != cardSize) { if (card != null) card.Dispose(); card = new Bitmap(cardSize.Width, cardSize.Height); }
        using (var cg = Graphics.FromImage(card)) PaintCard(cg);
        var r = CardRect();
        e.Graphics.DrawImageUnscaled(card, r.X, r.Y);
    }

    Rectangle CardRect()
    {
        var pr = Screen.PrimaryScreen.Bounds;
        return new Rectangle(pr.Left - Left + (pr.Width - cardSize.Width) / 2, pr.Top - Top + (pr.Height - cardSize.Height) / 2, cardSize.Width, cardSize.Height);
    }

    void PaintCard(Graphics g)
    {
        g.Clear(Bg);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        float s = GetDpi() / 96f;
        int W = cardSize.Width, H = cardSize.Height, pad = (int)(30 * s);
        bool done = prog != null && prog.State == "done";

        // header band + crisp top accent bar
        int bandH = (int)(56 * s);
        using (var b = new SolidBrush(Band)) g.FillRectangle(b, 0, 0, W, bandH);
        using (var lg = new LinearGradientBrush(new RectangleF(0, 0, W, 3 * s), done ? Ok : Acc, done ? Ok : AccDark, 0f))
            g.FillRectangle(lg, 0, 0, W, Math.Max(2f, 3 * s));

        // refined brand mark (layered rounded tile)
        float mx = pad, my = bandH / 2f - 9 * s, ms = 18 * s;
        using (var b = new SolidBrush(done ? Ok : Acc)) FillRoundRect(g, b, mx, my, ms, ms, 4 * s);
        using (var b = new SolidBrush(Bg))
        {
            float gap = 2 * s, q = (ms - 3 * gap) / 2f;
            g.FillRectangle(b, mx + gap + 1.5f * s, my + gap + 1.5f * s, q - 1.5f * s, q - 1.5f * s);
            g.FillRectangle(b, mx + 2 * gap + q, my + gap + 1.5f * s, q - 1.5f * s, q - 1.5f * s);
            g.FillRectangle(b, mx + gap + 1.5f * s, my + 2 * gap + q, q - 1.5f * s, q - 1.5f * s);
            g.FillRectangle(b, mx + 2 * gap + q, my + 2 * gap + q, q - 1.5f * s, q - 1.5f * s);
        }

        float tx = pad + 28 * s;
        Txt(g, "Win11", fTitle, Hi, tx, (bandH - fTitle.Height) / 2f + 1 * s, 70 * s);
        int w11 = TextRenderer.MeasureText("Win11", fTitle, Size.Empty, TextFormatFlags.NoPadding).Width;
        Txt(g, "Magic Install", fTitle, done ? Ok : Acc, tx + w11 + 6 * s, (bandH - fTitle.Height) / 2f + 1 * s, 170 * s);

        string elapsed = "";
        if (prog != null)
        {
            var t = DateTime.Now - prog.Started;
            if (t.TotalSeconds < 0) t = TimeSpan.Zero;
            elapsed = t.TotalHours >= 1 ? t.ToString(@"h\:mm\:ss") : t.ToString(@"mm\:ss");
        }
        string statusText = (done ? "Finished" : (prog != null && prog.State == "offline" ? "Waiting for network" : "Setting up")) + (elapsed != "" ? "  \u00B7  " + elapsed : "");
        var ss = TextRenderer.MeasureText(statusText, fSmall);
        float pillW = ss.Width + 18 * s, pillH = 24 * s, pillX = W - pad - pillW, pillY = (bandH - pillH) / 2f + 1 * s;
        using (var b = new SolidBrush(Track)) FillRoundRect(g, b, pillX, pillY, pillW, pillH, pillH / 2f);
        using (var b = new SolidBrush(done ? Ok : Acc)) g.FillEllipse(b, pillX + 9 * s, pillY + pillH / 2f - 3 * s, 6 * s, 6 * s);
        Txt(g, statusText, fSmall, Mut, pillX + 19 * s, pillY + (pillH - fSmall.Height) / 2f, ss.Width + 6);

        // Percentage
        float y = bandH + 22 * s;
        int pct = (int)Math.Floor(shown * 100 + 0.0001);
        Txt(g, pct + "%", fBig, done ? Ok : Hi, pad - 2 * s, y, 200 * s);
        y += fBig.Height + 6 * s;

        // Crisp progress bar with gradient fill & subtle sheen
        float bw = W - 2 * pad, bh = 10 * s;
        using (var b = new SolidBrush(Track)) FillRound(g, b, pad, y, bw, bh);
        if (shown > 0)
        {
            float fw = Math.Max(bh, (float)(bw * shown));
            using (var lg = new LinearGradientBrush(new RectangleF(pad, y, fw, bh), done ? Ok : AccDark, done ? Ok : Acc, 0f))
                FillRound(g, lg, pad, y, fw, bh);
            if (!done)
            {
                float sx = pad + ((pulse * 7 * s) % Math.Max(1f, fw + 90 * s)) - 90 * s;
                var gs = g.Save();
                using (var cp = RoundPath(pad, y, fw, bh))
                {
                    g.SetClip(cp);
                    using (var lg = new LinearGradientBrush(new RectangleF(sx, y, 90 * s, bh), Color.FromArgb(0, Hi), Color.FromArgb(0, Hi), 0f))
                    {
                        var cb = new ColorBlend(3);
                        cb.Colors = new[] { Color.FromArgb(0, Hi), Color.FromArgb(115, Hi), Color.FromArgb(0, Hi) };
                        cb.Positions = new[] { 0f, 0.5f, 1f };
                        lg.InterpolationColors = cb;
                        g.FillRectangle(lg, sx, y, 90 * s, bh);
                    }
                }
                g.Restore(gs);
            }
        }
        y += bh + 20 * s;

        // current step + detail
        string step, detail;
        if (prog == null) { step = "Starting setup"; detail = "One moment\u2026"; }
        else if (done) { step = "Everything is set up"; detail = "Opening your desktop."; }
        else { step = prog.Steps.Count > 0 ? prog.Steps[prog.Steps.Count - 1] : "Starting setup"; detail = prog.Detail; }

        // active status badge dot beside current step
        float dotY = y + fStep.Height / 2f - 4 * s;
        if (!done)
        {
            float alpha = 0.25f + 0.35f * (float)(0.5 + 0.5 * Math.Sin(pulse * 0.22));
            using (var b = new SolidBrush(Color.FromArgb((int)(alpha * 255), Acc))) g.FillEllipse(b, pad - 3 * s, dotY - 3 * s, 14 * s, 14 * s);
        }
        using (var b = new SolidBrush(done ? Ok : Acc)) g.FillEllipse(b, pad, dotY, 8 * s, 8 * s);
        Txt(g, step, fStep, done ? Ok : Hi, pad + 18 * s, y, bw - 18 * s);
        y += fStep.Height + 3 * s;
        Txt(g, detail ?? "", fBody, Mut, pad + 18 * s, y, bw - 18 * s);
        y += fBody.Height + 14 * s;

        // step status list (done / pending) when neither password nor wifi panel is active
        if (prog != null && pw == null && wf == null)
        {
            using (var p = new Pen(Band, 1f)) g.DrawLine(p, pad, y, W - pad, y);
            y += 12 * s;
            int n = prog.Steps.Count - (done ? 0 : 1), shownRows = 0;
            for (int i = n - 1; i >= 0 && shownRows < 5; i--, shownRows++)
            {
                if (prog.Steps[i] == "Finished") { shownRows--; continue; }
                float rcy = y + fSmall.Height / 2f;
                using (var b = new SolidBrush(Ok)) g.FillEllipse(b, pad + 1 * s, rcy - 3.5f * s, 7 * s, 7 * s);
                Txt(g, prog.Steps[i], fSmall, Fg, pad + 18 * s, y, bw - 74 * s);
                Txt(g, "done", fBadge, Ok, W - pad - 38 * s, y + 1 * s, 38 * s);
                y += fSmall.Height + 6 * s;
            }
            if (!done && shownRows == 0)
            {
                float rcy = y + fSmall.Height / 2f;
                using (var p = new Pen(Dim, 1.2f)) g.DrawEllipse(p, pad + 1 * s, rcy - 3.5f * s, 7 * s, 7 * s);
                Txt(g, "Preparing remaining setup steps\u2026", fSmall, Dim, pad + 18 * s, y, bw - 74 * s);
                Txt(g, "pending", fBadge, Dim, W - pad - 48 * s, y + 1 * s, 48 * s);
            }
        }

        // post-install shortcut hint strip
        float stripH = 44 * s, stripY = H - 34 * s - stripH - 10 * s;
        if (wf == null)
        {
            using (var b = new SolidBrush(Band)) FillRoundRect(g, b, pad, stripY, bw, stripH, 6 * s);
            using (var p = new Pen(done ? Ok : Border, 1f)) DrawRoundRect(g, p, pad, stripY, bw, stripH, 6 * s);
            string[][] hints = new string[][] {
                new string[] { "Super+Space", "Launcher" },
                new string[] { "Super+Alt+Space", "System Menu" },
                new string[] { "Super+A", "Quick Settings" },
                new string[] { "Super+K", "Keybindings" }
            };
            float colW = bw / hints.Length;
            for (int i = 0; i < hints.Length; i++)
            {
                float cx = pad + i * colW + 8 * s;
                if (i > 0) using (var p = new Pen(Track, 1f)) g.DrawLine(p, pad + i * colW, stripY + 9 * s, pad + i * colW, stripY + stripH - 9 * s);
                Txt(g, hints[i][0], fKey, done ? Ok : Acc, cx, stripY + 7 * s, colW - 12 * s);
                Txt(g, hints[i][1], fSmall, Mut, cx, stripY + 23 * s, colW - 12 * s);
            }
        }

        // footer
        float fy = H - 30 * s;
        string foot = done ? "Done. Your desktop is ready." : "Your desktop opens by itself when this is done. Esc hides this screen.";
        Txt(g, foot, fSmall, Dim, pad, fy, bw * 0.72f);
        if (prog != null && prog.Problems > 0)
        {
            string pr = prog.Problems + (prog.Problems == 1 ? " item" : " items") + " to review";
            var ps = TextRenderer.MeasureText(pr, fSmall);
            Txt(g, pr, fSmall, Warn, W - pad - ps.Width, fy, ps.Width + 8);
        }

        // crisp outer card border
        using (var p = new Pen(Border, 1f)) g.DrawRectangle(p, 0, 0, W - 1, H - 1);
    }

    static GraphicsPath RoundPath(float x, float y, float w, float h)
    {
        float r = Math.Min(h, w);
        var p = new GraphicsPath();
        p.AddArc(x, y, r, r, 90, 180);
        p.AddArc(x + w - r, y, r, r, 270, 180);
        p.CloseFigure();
        return p;
    }

    static void FillRound(Graphics g, Brush b, float x, float y, float w, float h)
    {
        using (var p = RoundPath(x, y, w, h)) g.FillPath(b, p);
    }

    static void FillRoundRect(Graphics g, Brush b, float x, float y, float w, float h, float r)
    {
        float d = Math.Min(r * 2f, Math.Min(w, h));
        using (var p = new GraphicsPath())
        {
            p.AddArc(x, y, d, d, 180, 90);
            p.AddArc(x + w - d, y, d, d, 270, 90);
            p.AddArc(x + w - d, y + h - d, d, d, 0, 90);
            p.AddArc(x, y + h - d, d, d, 90, 90);
            p.CloseFigure();
            g.FillPath(b, p);
        }
    }

    static void DrawRoundRect(Graphics g, Pen pen, float x, float y, float w, float h, float r)
    {
        float d = Math.Min(r * 2f, Math.Min(w, h));
        using (var p = new GraphicsPath())
        {
            p.AddArc(x, y, d, d, 180, 90);
            p.AddArc(x + w - d, y, d, d, 270, 90);
            p.AddArc(x + w - d, y + h - d, d, d, 0, 90);
            p.AddArc(x, y + h - d, d, d, 90, 90);
            p.CloseFigure();
            g.DrawPath(pen, p);
        }
    }
}
