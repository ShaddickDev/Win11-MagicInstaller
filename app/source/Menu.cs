// Menu.cs - Omarchy-style hierarchical system menu on Super+Alt+Space (and Super+Escape -> system,
// Super+Ctrl+C -> trigger/capture, or Menu.exe bar -> bar layout switcher).
// Built on the PC by Build-Tools.ps1 with Windows' own .NET Framework C# 5 compiler into
// "Win11 Magic Install Menu.exe".
// Items come from menu.txt next to it (grouped under [section] headers), plus dynamic [theme] and [bar]
// submenus that tick the active theme and bar layout.
// Navigate submenus with Up/Down + Enter (Esc/Left/Backspace returns to parent), OR type at any menu
// to fuzzy-search every action across all submenus at once.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Forms;

static class MenuApp
{
    [DllImport("user32.dll")] static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);

    [STAThread]
    static void Main(string[] args)
    {
        string startPage = args.Length > 0 ? args[0].Trim().TrimStart('-').ToLowerInvariant() : "root";
        if (startPage == "capture") startPage = "trigger";
        if (startPage == "power") startPage = "system";
        string closeName = "Local\\Win11CustomMenuClose";
        bool fresh;
        using (Mutex m = new Mutex(true, "Local\\Win11CustomMenu", out fresh))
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
                Application.Run(new MenuForm(dir, startPage, closeEv));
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

class MenuItemRow
{
    public string Menu;
    public string MenuTitle;
    public string Icon;
    public string Label;
    public string File;
    public string Args;
    public string RightTag;
    public bool Ticked;
    public bool IsSubmenu { get { return File != null && File.StartsWith("menu:", StringComparison.OrdinalIgnoreCase); } }
    public string SubmenuTarget { get { return IsSubmenu ? File.Substring(5).Trim().ToLowerInvariant() : ""; } }
}

class MenuForm : Form
{
    Color bg = Color.FromArgb(46, 52, 64), fg = Color.FromArgb(216, 222, 233), ac = Color.FromArgb(136, 192, 208);
    Color sel, muted, lineCol;
    readonly string scriptsDir;
    readonly string stateDir;
    readonly Dictionary<string, List<MenuItemRow>> menus = new Dictionary<string, List<MenuItemRow>>(StringComparer.OrdinalIgnoreCase);
    readonly Dictionary<string, string> titles = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
    readonly List<MenuItemRow> allLeaves = new List<MenuItemRow>();
    readonly Stack<string> navStack = new Stack<string>();
    readonly Stack<int> idxStack = new Stack<int>();
    List<MenuItemRow> shown = new List<MenuItemRow>();
    string currentMenu = "root";
    string currentTheme = "nord";
    string currentBar = "shibumi-top";
    bool matchWall = true;
    int index, top;
    const int Rows = 10;
    readonly TextBox box = new TextBox();
    Font fText, fTag, fIcon, fBox;
    float s;
    bool suppressFilter;
    System.Windows.Forms.Timer closeWatch;

    public MenuForm(string dir, string startMenu, EventWaitHandle closeEv)
    {
        scriptsDir = dir;
        stateDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".config\\desktop-theme");
        LoadStateAndTheme(Path.Combine(dir, "themes.json"));
        sel = Mix(bg, fg, 0.08);
        muted = Mix(bg, fg, 0.45);
        lineCol = Mix(bg, fg, 0.14);

        LoadMenus(Path.Combine(dir, "menu.txt"), Path.Combine(dir, "themes.json"));
        if (menus.ContainsKey(startMenu)) currentMenu = startMenu;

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
        fTag = new Font(FontOr("Segoe UI", mono), 9.5f);
        fIcon = new Font(FontOr("JetBrainsMono Nerd Font", FontOr("JetBrainsMono NFP", "Segoe UI Symbol")), 13.5f);

        int w = (int)(540 * s);
        ClientSize = new Size(w, ListTop + RowH * Rows + (int)(12 * s));
        Rectangle scr = Screen.FromPoint(Cursor.Position).WorkingArea;
        Location = new Point(scr.Left + (scr.Width - Width) / 2, scr.Top + (int)(scr.Height * 0.22));

        box.BorderStyle = BorderStyle.None;
        box.BackColor = bg;
        box.ForeColor = fg;
        fBox = new Font(fText.FontFamily, 14f);
        box.Font = fBox;
        box.SetBounds((int)(50 * s), (int)(18 * s), w - (int)(72 * s), (int)(28 * s));
        box.TextChanged += delegate { if (!suppressFilter) Filter(); };
        Controls.Add(box);

        Filter();
        ResizeToFit();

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
            try { MenuApp.SetForegroundWindow(Handle); } catch { }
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
            if (fTag != null) { fTag.Dispose(); fTag = null; }
            if (fIcon != null) { fIcon.Dispose(); fIcon = null; }
            if (fBox != null) { fBox.Dispose(); fBox = null; }    // not box.Font: closing twice would dispose the font all windows share
        };
    }

    int ListTop { get { return (int)(60 * s); } }
    int RowH { get { return (int)(42 * s); } }

    void ResizeToFit()
    {
        int count = Math.Max(1, Math.Min(Rows, shown.Count));
        int h = ListTop + RowH * count + (int)(12 * s);
        if (ClientSize.Height != h) ClientSize = new Size(ClientSize.Width, h);
    }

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

    static Color? PickHex(string text, string key)
    {
        Match m = Regex.Match(text, "\"" + key + "\"\\s*:\\s*\"#([0-9a-fA-F]{6})\"");
        if (!m.Success) return null;
        return Hex(m.Groups[1].Value);
    }

    void LoadStateAndTheme(string themesFile)
    {
        try
        {
            string cf = Path.Combine(stateDir, "current-theme");
            if (File.Exists(cf)) currentTheme = File.ReadAllText(cf).Trim();
            string bf = Path.Combine(stateDir, "bar-layout");
            if (File.Exists(bf)) currentBar = File.ReadAllText(bf).Trim();
            matchWall = !File.Exists(Path.Combine(stateDir, "no-wallpaper-match"));
        }
        catch { }

        try
        {
            if (!File.Exists(themesFile)) themesFile = @"C:\Windows\Setup\Scripts\themes.json";
            if (File.Exists(themesFile))
            {
                string json = File.ReadAllText(themesFile);
                Match block = Regex.Match(json, "\"" + Regex.Escape(currentTheme) + "\"\\s*:\\s*\\{([^}]*)\\}");
                if (block.Success)
                {
                    bg = PickHex(block.Groups[1].Value, "background") ?? bg;
                    fg = PickHex(block.Groups[1].Value, "foreground") ?? fg;
                    ac = PickHex(block.Groups[1].Value, "accent") ?? ac;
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
                Color? pb = PickHex(pjson, "background"), pf = PickHex(pjson, "foreground"), pa = PickHex(pjson, "accent");
                if (tm.Success && tm.Groups[1].Value == currentTheme && pb.HasValue && pf.HasValue && pa.HasValue)
                {
                    bg = pb.Value; fg = pf.Value; ac = pa.Value;
                }
            }
        }
        catch { }
    }

    List<MenuItemRow> EnsureSection(string id, string title)
    {
        List<MenuItemRow> list;
        if (!menus.TryGetValue(id, out list))
        {
            list = new List<MenuItemRow>();
            menus[id] = list;
        }
        if (!string.IsNullOrEmpty(title)) titles[id] = title;
        else if (!titles.ContainsKey(id)) titles[id] = char.ToUpperInvariant(id[0]) + id.Substring(1);
        return list;
    }

    void LoadMenus(string menuFile, string themesFile)
    {
        EnsureSection("root", "System Menu");
        string sec = "root";
        try
        {
            if (File.Exists(menuFile))
            {
                foreach (string rawLine in File.ReadAllLines(menuFile))
                {
                    string line = rawLine.Trim();
                    if (line.Length == 0 || line.StartsWith("#")) continue;
                    if (line.StartsWith("[") && line.EndsWith("]"))
                    {
                        string inner = line.Substring(1, line.Length - 2).Trim();
                        string[] sp = inner.Split(new char[] { ':' }, 2);
                        sec = sp[0].Trim().ToLowerInvariant();
                        if (sec.Length == 0) continue;
                        EnsureSection(sec, sp.Length > 1 ? sp[1].Trim() : "");
                        continue;
                    }
                    string[] p = rawLine.Split('\t');
                    if (p.Length < 3) continue;
                    MenuItemRow row = new MenuItemRow
                    {
                        Menu = sec,
                        MenuTitle = titles[sec],
                        Icon = p[0].Trim(),
                        Label = p[1].Trim(),
                        File = ExpandVars(p[2].Trim()),
                        Args = p.Length > 3 ? ExpandVars(p[3].Trim()) : ""
                    };
                    // Mark active bar layout dynamically
                    if (sec == "bar" && row.File.StartsWith("ps:Set-Bar.ps1", StringComparison.OrdinalIgnoreCase))
                    {
                        string arg = row.Args.Trim();
                        if (arg.Equals(currentBar, StringComparison.OrdinalIgnoreCase)) row.Ticked = true;
                    }
                    if (row.File == "internal:toggle-wall-match") row.Ticked = matchWall;
                    if (row.File.Equals("ps:Sync-SignalRGB.ps1", StringComparison.OrdinalIgnoreCase))
                    {
                        // Shows whether it is on, and does what it showed even if that changed meanwhile
                        row.Ticked = File.Exists(Path.Combine(stateDir, "signalrgb-sync"));
                        row.Args = row.Ticked ? "-Disable" : "-Enable";
                    }
                    EnsureSection(sec, "").Add(row);
                    if (!row.IsSubmenu) allLeaves.Add(row);
                }
            }
        }
        catch { }

        // Dynamic [theme] submenu from themes.json so every theme is switchable right inside Menu
        List<MenuItemRow> themeSec = EnsureSection("theme", "Theme");
        if (themeSec.Count == 0)
        {
            try
            {
                if (!File.Exists(themesFile)) themesFile = @"C:\Windows\Setup\Scripts\themes.json";
                if (File.Exists(themesFile))
                {
                    string json = File.ReadAllText(themesFile);
                    foreach (Match t in Regex.Matches(json, "\"([a-z0-9-]+)\"\\s*:\\s*\\{([^}]*)\\}"))
                    {
                        string key = t.Groups[1].Value;
                        Match nm = Regex.Match(t.Groups[2].Value, "\"name\"\\s*:\\s*\"([^\"]*)\"");
                        string name = nm.Success ? nm.Groups[1].Value : key;
                        MenuItemRow tr = new MenuItemRow
                        {
                            Menu = "theme",
                            MenuTitle = "Theme",
                            Icon = "\U000F03D8",
                            Label = name,
                            File = "ps:Set-Theme.ps1",
                            Args = key,
                            Ticked = key == currentTheme
                        };
                        themeSec.Add(tr);
                        allLeaves.Add(tr);
                    }
                }
            }
            catch { }
        }
    }

    string ExpandVars(string v)
    {
        if (string.IsNullOrEmpty(v)) return "";
        return Environment.ExpandEnvironmentVariables(v.Replace("$SCRIPTS", scriptsDir));
    }

    void EnterSubmenu(string target)
    {
        if (!menus.ContainsKey(target)) return;
        navStack.Push(currentMenu);
        idxStack.Push(index);
        currentMenu = target;
        suppressFilter = true;
        box.Text = "";
        suppressFilter = false;
        Filter();
        ResizeToFit();
    }

    bool GoBack()
    {
        if (navStack.Count == 0) return false;
        currentMenu = navStack.Pop();
        int prevIdx = idxStack.Count > 0 ? idxStack.Pop() : 0;
        suppressFilter = true;
        box.Text = "";
        suppressFilter = false;
        Filter();
        index = Math.Max(0, Math.Min(prevIdx, shown.Count - 1));
        if (index < top) top = index;
        if (index >= top + Rows) top = index - Rows + 1;
        ResizeToFit();
        Invalidate();
        return true;
    }

    void Filter()
    {
        string q = box.Text.Trim().ToLowerInvariant();
        if (q.Length == 0)
        {
            List<MenuItemRow> cur;
            shown = menus.TryGetValue(currentMenu, out cur) ? new List<MenuItemRow>(cur) : new List<MenuItemRow>();
        }
        else
        {
            List<MenuItemRow> matches = new List<MenuItemRow>();
            // If searching from root, search root submenus + every leaf item across all submenus
            List<MenuItemRow> pool = currentMenu == "root" ? allLeaves : (menus.ContainsKey(currentMenu) ? menus[currentMenu] : allLeaves);
            if (currentMenu == "root" && menus.ContainsKey("root"))
            {
                foreach (MenuItemRow r in menus["root"])
                    if (r.IsSubmenu && r.Label.ToLowerInvariant().Contains(q)) matches.Add(r);
            }
            foreach (MenuItemRow r in pool)
            {
                string full = (r.MenuTitle + " " + r.Label).ToLowerInvariant();
                if (full.Contains(q))
                {
                    if (currentMenu == "root" && r.Menu != "root") r.RightTag = r.MenuTitle;
                    else r.RightTag = null;
                    matches.Add(r);
                }
            }
            shown = matches;
        }
        index = 0;
        top = 0;
        ResizeToFit();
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
        if (e.KeyCode == Keys.Escape)
        {
            if (box.Text.Length > 0) { box.Text = ""; e.Handled = true; e.SuppressKeyPress = true; }
            else if (!GoBack()) Close();
            e.Handled = true;
        }
        else if ((e.KeyCode == Keys.Back || e.KeyCode == Keys.Left) && box.Text.Length == 0 && navStack.Count > 0)
        {
            GoBack();
            e.Handled = true; e.SuppressKeyPress = true;
        }
        else if (e.KeyCode == Keys.Right && box.Text.Length == 0 && index < shown.Count && shown[index].IsSubmenu)
        {
            EnterSubmenu(shown[index].SubmenuTarget);
            e.Handled = true; e.SuppressKeyPress = true;
        }
        else if (e.KeyCode == Keys.Down || (e.KeyCode == Keys.Tab && !e.Shift) || (e.Control && (e.KeyCode == Keys.J || e.KeyCode == Keys.N)))
        { MoveSel(1); e.Handled = true; e.SuppressKeyPress = true; }
        else if (e.KeyCode == Keys.Up || (e.KeyCode == Keys.Tab && e.Shift) || (e.Control && (e.KeyCode == Keys.K || e.KeyCode == Keys.P)))
        { MoveSel(-1); e.Handled = true; e.SuppressKeyPress = true; }
        else if (e.KeyCode == Keys.Enter)
        { ActivateRow(); e.Handled = true; e.SuppressKeyPress = true; }
    }

    void OnClick(object o, MouseEventArgs e)
    {
        if (e.Button == MouseButtons.Right)
        {
            if (!GoBack()) Close();
            return;
        }
        int r = (e.Y - ListTop) / RowH;
        if (e.Y >= ListTop && r >= 0 && top + r < shown.Count)
        {
            index = top + r;
            ActivateRow();
        }
    }

    void ActivateRow()
    {
        if (index < 0 || index >= shown.Count) return;
        MenuItemRow it = shown[index];
        if (it.IsSubmenu)
        {
            EnterSubmenu(it.SubmenuTarget);
            return;
        }
        Hide();
        try
        {
            if (it.File == "keys:")
            {
                Thread.Sleep(120);
                if (it.Args == "#.")
                {
                    const uint Up = 2;
                    MenuApp.keybd_event(0x5B, 0, 0, UIntPtr.Zero);
                    MenuApp.keybd_event(0xBE, 0, 0, UIntPtr.Zero);
                    MenuApp.keybd_event(0xBE, 0, Up, UIntPtr.Zero);
                    MenuApp.keybd_event(0x5B, 0, Up, UIntPtr.Zero);
                }
                else
                {
                    SendKeys.SendWait(it.Args);
                }
            }
            else if (it.File == "internal:toggle-wall-match")
            {
                Directory.CreateDirectory(stateDir);
                string off = Path.Combine(stateDir, "no-wallpaper-match");
                if (matchWall) File.WriteAllText(off, "");
                else if (File.Exists(off)) File.Delete(off);
                RunHeadlessPs("Set-Theme.ps1", "-KeepWallpaper -NoSpotify");
            }
            else if (it.File.Equals("ps:Open-Path.ps1", StringComparison.OrdinalIgnoreCase))
            {
                OpenPath(Environment.ExpandEnvironmentVariables(it.Args.Trim().Trim('"')));
            }
            else if (it.File.StartsWith("ps:", StringComparison.OrdinalIgnoreCase))
            {
                RunHeadlessPs(it.File.Substring(3).Trim(), it.Args);
            }
            else if (it.File.StartsWith("psterm:", StringComparison.OrdinalIgnoreCase))
            {
                string cmd = it.File.Substring(7).Trim();
                if (!string.IsNullOrEmpty(it.Args)) cmd = cmd + " " + it.Args;
                string enc = Convert.ToBase64String(Encoding.Unicode.GetBytes(cmd));
                string wt = Environment.ExpandEnvironmentVariables("%LOCALAPPDATA%\\Microsoft\\WindowsApps\\wt.exe");
                if (File.Exists(wt))
                    Process.Start(new ProcessStartInfo("wt.exe", "powershell.exe -NoProfile -EncodedCommand " + enc) { UseShellExecute = true });
                else
                    Process.Start(new ProcessStartInfo("conhost.exe", "powershell.exe -NoProfile -EncodedCommand " + enc) { UseShellExecute = true });
            }
            else
            {
                bool isCmd = it.File.Equals("cmd.exe", StringComparison.OrdinalIgnoreCase);
                bool headless = isCmd || (it.File.EndsWith("conhost.exe", StringComparison.OrdinalIgnoreCase) && it.Args.StartsWith("--headless"));
                ProcessStartInfo psi = new ProcessStartInfo(it.File, it.Args);
                psi.UseShellExecute = !headless;
                psi.CreateNoWindow = headless;
                if (headless) psi.WindowStyle = ProcessWindowStyle.Hidden;
                else if (it.File.EndsWith("conhost.exe", StringComparison.OrdinalIgnoreCase))
                    psi.WindowStyle = ProcessWindowStyle.Normal;
                if (headless || !Ready.Open(it.File, it.Args)) Process.Start(psi);
            }
        }
        catch (Exception ex) { MessageBox.Show(it.Label + ": " + ex.Message, "Menu"); }
        Close();
    }

    // What Open-Path.ps1 does, without waiting for PowerShell: folders open in Files, or in the terminal while Files isn't there
    static void OpenPath(string path)
    {
        string local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        string files = Path.Combine(local, "Files\\Files.App.Launcher.exe"), wt = Path.Combine(local, "Microsoft\\WindowsApps\\wt.exe");
        bool folder = Directory.Exists(path);
        if (folder && File.Exists(files)) Process.Start(new ProcessStartInfo(files, "\"" + path + "\"") { UseShellExecute = true });
        else if (folder && File.Exists(wt)) Process.Start(new ProcessStartInfo(wt, "-d \"" + path + "\"") { UseShellExecute = true });
        else Process.Start(new ProcessStartInfo(path) { UseShellExecute = true });
    }

    void RunHeadlessPs(string script, string args)
    {
        // Theme and wallpaper changes have their own program, which doesn't have to start PowerShell first
        string fast = Path.Combine(scriptsDir, "Win11 Magic Install ThemeSwitch.exe");
        bool next = script == "Next-Wallpaper.ps1";
        if ((next || script == "Set-Theme.ps1") && File.Exists(fast))
        {
            Process.Start(new ProcessStartInfo(fast, next ? "-Next" : args) { UseShellExecute = false, CreateNoWindow = true });
            return;
        }
        string path = Path.IsPathRooted(script) ? script : Path.Combine(scriptsDir, script);
        string ps = "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File \"" + path + "\""
            + (string.IsNullOrEmpty(args) ? "" : (" " + args));
        Process.Start(new ProcessStartInfo("conhost.exe", ps) { UseShellExecute = false, CreateNoWindow = true });
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        int W = ClientSize.Width, H = ClientSize.Height, b = Math.Max(2, (int)(2 * s));
        using (Pen p = new Pen(ac, b)) g.DrawRectangle(p, b / 2, b / 2, W - b, H - b);
        using (Pen sep = new Pen(lineCol, 1)) g.DrawLine(sep, (int)(16 * s), ListTop - (int)(6 * s), W - (int)(16 * s), ListTop - (int)(6 * s));

        string promptGlyph = navStack.Count > 0 ? "\U000F004D" : "\U000F035C";
        TextRenderer.DrawText(g, promptGlyph, fIcon, new Rectangle((int)(16 * s), (int)(14 * s), (int)(30 * s), (int)(30 * s)), ac,
            TextFormatFlags.VerticalCenter | TextFormatFlags.HorizontalCenter | TextFormatFlags.NoPrefix);

        if (box.Text.Length == 0)
        {
            string title;
            if (!titles.TryGetValue(currentMenu, out title)) title = "System Menu";
            TextRenderer.DrawText(g, title + "...", box.Font, new Point(box.Left - 2, box.Top), muted, TextFormatFlags.NoPrefix);
        }

        int y = ListTop;
        int maxRows = Math.Min(shown.Count, top + Rows);
        for (int i = top; i < maxRows; i++, y += RowH)
        {
            MenuItemRow it = shown[i];
            bool on = i == index;
            if (on)
            {
                using (SolidBrush br = new SolidBrush(sel))
                    g.FillRectangle(br, (int)(10 * s), y, W - (int)(20 * s), RowH);
                using (SolidBrush edge = new SolidBrush(ac))
                    g.FillRectangle(edge, (int)(10 * s), y + (int)(8 * s), Math.Max(2, (int)(3 * s)), RowH - (int)(16 * s));
            }
            Color c = (on || it.Ticked) ? ac : fg;
            TextRenderer.DrawText(g, it.Icon, fIcon, new Rectangle((int)(20 * s), y, (int)(32 * s), RowH), c,
                TextFormatFlags.VerticalCenter | TextFormatFlags.HorizontalCenter | TextFormatFlags.NoPrefix);

            int rightReserve = (int)(44 * s);
            if (!string.IsNullOrEmpty(it.RightTag) && box.Text.Length > 0) rightReserve = (int)(120 * s);
            TextRenderer.DrawText(g, it.Label, fText, new Rectangle((int)(58 * s), y, W - (int)(58 * s) - rightReserve, RowH), c,
                TextFormatFlags.VerticalCenter | TextFormatFlags.Left | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);

            if (it.IsSubmenu)
            {
                TextRenderer.DrawText(g, "\u203A", fText, new Rectangle(W - (int)(38 * s), y, (int)(22 * s), RowH), on ? ac : muted,
                    TextFormatFlags.VerticalCenter | TextFormatFlags.HorizontalCenter | TextFormatFlags.NoPrefix);
            }
            else if (it.Ticked)
            {
                TextRenderer.DrawText(g, "\U000F012C", fIcon, new Rectangle(W - (int)(40 * s), y, (int)(24 * s), RowH), ac,
                    TextFormatFlags.VerticalCenter | TextFormatFlags.HorizontalCenter | TextFormatFlags.NoPrefix);
            }
            else if (!string.IsNullOrEmpty(it.RightTag) && box.Text.Length > 0)
            {
                TextRenderer.DrawText(g, it.RightTag, fTag, new Rectangle(W - (int)(124 * s), y, (int)(106 * s), RowH), muted,
                    TextFormatFlags.VerticalCenter | TextFormatFlags.Right | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
            }
        }
        if (shown.Count == 0)
        {
            TextRenderer.DrawText(g, "No matches", fText, new Rectangle((int)(58 * s), y, W - (int)(80 * s), RowH), muted,
                TextFormatFlags.VerticalCenter | TextFormatFlags.Left | TextFormatFlags.NoPrefix);
        }
    }

    protected override CreateParams CreateParams
    {
        get { CreateParams cp = base.CreateParams; cp.ExStyle |= 0x80; return cp; }
    }
}
