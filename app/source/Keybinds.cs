// Keybinds.cs - Omarchy-style searchable & executable keybindings menu on Super+K (and Super+? / bar ?).
// Built on the PC by Build-Tools.ps1 with Windows' own .NET Framework C# 5 compiler into
// "Win11 Magic Install Keybinds.exe".
// Reads shortcuts live from %USERPROFILE%\.config\whkdrc plus Desktop-Shell's built-in keys, so it always
// matches what the keys really do. Type to filter by key, action or section; Enter executes; Esc closes.
// Pass --print to print all keybindings to stdout.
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

static class KeybindsApp
{
    [DllImport("user32.dll")] static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);

    [STAThread]
    static void Main(string[] args)
    {
        string dir = Path.GetDirectoryName(Application.ExecutablePath);
        if (args.Length > 0 && (args[0] == "--print" || args[0] == "-p"))
        {
            // not Console.OutputEncoding: that throws in a program without a console window, like this one
            Console.SetOut(new StreamWriter(Console.OpenStandardOutput(), new UTF8Encoding(false)) { AutoFlush = true });
            foreach (KeyRow r in KeybindParser.Load(dir))
                Console.WriteLine(string.Format("{0,-14}  {1,-28}  {2}", r.Section, r.Keys, r.Desc));
            return;
        }

        string closeName = "Local\\Win11CustomKeybindsClose";
        bool fresh;
        using (Mutex m = new Mutex(true, "Local\\Win11CustomKeybinds", out fresh))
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
            using (EventWaitHandle closeEv = new EventWaitHandle(false, EventResetMode.AutoReset, closeName))
            {
                Application.Run(new KeybindsForm(dir, closeEv));
            }
        }
    }
}

class KeyRow
{
    public string Section;
    public string Keys;
    public string Desc;
    public string Command;
    public bool IsShellBuiltIn;
}

static class KeybindParser
{
    static readonly Dictionary<string, string> KeyMap = MakeMap();

    static Dictionary<string, string> MakeMap()
    {
        Dictionary<string, string> d = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        d["win"] = "Super"; d["shift"] = "Shift"; d["ctrl"] = "Ctrl"; d["alt"] = "Alt";
        d["return"] = "Enter"; d["enter"] = "Enter"; d["space"] = "Space"; d["tab"] = "Tab";
        d["back"] = "Backspace"; d["backspace"] = "Backspace"; d["escape"] = "Esc"; d["print"] = "PrtSc";
        d["left"] = "Left"; d["right"] = "Right"; d["up"] = "Up"; d["down"] = "Down";
        d["oem_plus"] = "="; d["oem_minus"] = "-"; d["oem_2"] = "/"; d["oem_3"] = "`"; d["oem_comma"] = ",";
        d["oem_period"] = "."; d["oem_4"] = "["; d["oem_6"] = "]";
        return d;
    }

    static string PrettyKeys(string raw)
    {
        string k = Regex.Replace(raw, "shift\\s*\\+\\s*oem_2", "?", RegexOptions.IgnoreCase);
        string[] parts = k.Split('+');
        List<string> pretty = new List<string>();
        for (int i = 0; i < parts.Length; i++)
        {
            string x = parts[i].Trim();
            if (x.Length == 0) continue;
            string mapped;
            pretty.Add(KeyMap.TryGetValue(x, out mapped) ? mapped : x.ToUpperInvariant());
        }
        return string.Join(" + ", pretty.ToArray());
    }

    static string Describe(string cmd, string note)
    {
        if (!string.IsNullOrEmpty(note))
            return char.ToUpperInvariant(note[0]) + note.Substring(1);

        Match km = Regex.Match(cmd, "komorebic(?:\\.exe)?\\s+(.+)$", RegexOptions.IgnoreCase);
        if (km.Success)
        {
            string[] a = Regex.Split(km.Groups[1].Value.Trim(), "\\s+");
            string verb = a[0].ToLowerInvariant();
            string arg1 = a.Length > 1 ? a[1] : "";
            string arg2 = a.Length > 2 ? a[2] : "";
            int ws;
            if (verb == "focus") return "Focus window " + arg1;
            if (verb == "move") return "Move window " + arg1;
            if (verb == "stack") return "Stack onto window " + arg1;
            if (verb == "focus-workspace" && int.TryParse(arg1, out ws)) return "Go to workspace " + (ws + 1);
            if (verb == "move-to-workspace" && int.TryParse(arg1, out ws)) return "Move window to workspace " + (ws + 1);
            if (verb == "send-to-workspace" && int.TryParse(arg1, out ws)) return "Send window to workspace " + (ws + 1) + " (stay here)";
            if (verb == "cycle-workspace") return arg1 == "next" ? "Next workspace" : "Previous workspace";
            if (verb == "focus-last-workspace") return "Last workspace you were on";
            if (verb == "cycle-move-workspace-to-monitor") return "Move workspace to " + (arg1 == "next" ? "right" : "left") + " monitor";
            if (verb == "cycle-move-to-monitor") return "Move window to " + (arg1 == "next" ? "right" : "left") + " monitor";
            if (verb == "cycle-monitor") return "Focus " + (arg1 == "next" ? "right" : "left") + " monitor";
            if (verb == "resize-axis") return (arg2 == "increase" ? "Grow" : "Shrink") + " window " + (arg1 == "horizontal" ? "width" : "height");
            if (verb == "cycle-stack") return "Next window in stack" + (arg1 == "previous" ? " (back)" : "");
            if (verb == "cycle-layout") return "Next tiling layout";
            if (verb == "flip-layout") return "Flip split orientation";
            if (verb == "toggle-float") return "Float / tile window";
            if (verb == "toggle-monocle") return "Expand window in workspace (monocle)";
            if (verb == "toggle-maximize") return "Maximise window";
            if (verb == "toggle-pause") return "Pause / resume tiling";
            if (verb == "promote") return "Promote to main window";
            if (verb == "unstack") return "Unstack window";
            if (verb == "retile") return "Re-tile all windows";
            if (verb == "minimize") return "Minimise window";
            if (verb == "close") return "Close window";
            if (verb == "reload-configuration") return "Reload komorebi configuration";
            return string.Join(" ", a);
        }
        if (cmd.IndexOf("whkd", StringComparison.OrdinalIgnoreCase) >= 0) return "Restart hotkeys (whkd)";
        Match pm = Regex.Match(cmd, "\\\\([\\w-]+)\\.ps1");
        if (pm.Success) return pm.Groups[1].Value.Replace("-", " ");
        return cmd;
    }

    static string NormalizeCombo(string pretty)
    {
        if (string.IsNullOrEmpty(pretty)) return "";
        string[] parts = pretty.Split('+');
        List<string> toks = new List<string>(parts.Length);
        for (int i = 0; i < parts.Length; i++)
        {
            string t = parts[i].Trim().ToLowerInvariant();
            if (t == "win") t = "super";
            else if (t == "escape") t = "esc";
            else if (t == "return") t = "enter";
            if (t.Length > 0) toks.Add(t);
        }
        toks.Sort(StringComparer.Ordinal);
        return string.Join("+", toks.ToArray());
    }

    // The built-in window manager when it's the one running (it takes the same commands as komorebic), else null
    public static string RustWm(string scriptsDir)
    {
        Process[] running = Process.GetProcessesByName("Win11 Magic Install WM");
        foreach (Process p in running) p.Dispose();
        string exe = Path.Combine(scriptsDir, "Win11 Magic Install WM.exe");
        return running.Length > 0 && File.Exists(exe) ? exe : null;
    }

    public static List<KeyRow> Load(string scriptsDir)
    {
        bool rust = RustWm(scriptsDir) != null;
        List<KeyRow> all = new List<KeyRow>();
        HashSet<string> seenDesc = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        HashSet<string> seenKeys = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        // Core system keys handled directly by Desktop-Shell
        AddBuiltIn(all, seenDesc, seenKeys, "Menus", "Super + Space", "App launcher: apps, windows, =math, /files", "\"" + Path.Combine(scriptsDir, "Win11 Magic Install Launcher.exe") + "\"");
        AddBuiltIn(all, seenDesc, seenKeys, "Menus", "Super (tap)", "App launcher", "\"" + Path.Combine(scriptsDir, "Win11 Magic Install Launcher.exe") + "\"");
        AddBuiltIn(all, seenDesc, seenKeys, "Menus", "Super + Alt + Space", "System menu: style, bar, setup, updates, power", "\"" + Path.Combine(scriptsDir, "Win11 Magic Install Menu.exe") + "\"");
        AddBuiltIn(all, seenDesc, seenKeys, "Menus", "Super + Esc", "Power menu: lock, sleep, relaunch, restart, shut down", "\"" + Path.Combine(scriptsDir, "Win11 Magic Install Menu.exe") + "\" system");
        AddBuiltIn(all, seenDesc, seenKeys, "Menus", "Super + K", "Show & search all keybindings", "");
        AddBuiltIn(all, seenDesc, seenKeys, "Menus", "Super + Ctrl + V", "Clipboard history", "\"" + Path.Combine(scriptsDir, "Win11 Magic Install Launcher.exe") + "\" --clipboard");
        AddBuiltIn(all, seenDesc, seenKeys, "Menus", "Super + N", "Notifications (Quick Settings)", "\"" + Path.Combine(scriptsDir, "Win11 Magic Install QuickSettings.exe") + "\" --tab notifications");
        AddBuiltIn(all, seenDesc, seenKeys, "Menus", "Super + A", "Quick Settings: Wi-Fi, Bluetooth, Audio, Brightness", "\"" + Path.Combine(scriptsDir, "Win11 Magic Install QuickSettings.exe") + "\"");
        AddBuiltIn(all, seenDesc, seenKeys, "Menus", "Ctrl + Esc", "Windows Start menu (backup)", "");
        AddBuiltIn(all, seenDesc, seenKeys, "Menus", "Super + S", "File Explorer (unless you changed its shortcut)", "");

        string rc = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".config\\whkdrc");
        if (!File.Exists(rc)) rc = @"C:\Windows\Setup\Files\whkd\whkdrc";
        if (!File.Exists(rc)) rc = Path.Combine(scriptsDir, "config\\whkd\\whkdrc");

        string currentSection = "Apps";
        Dictionary<string, bool> collapsedWs = new Dictionary<string, bool>(StringComparer.OrdinalIgnoreCase);

        if (File.Exists(rc))
        {
            foreach (string rawLine in File.ReadAllLines(rc))
            {
                string line = rawLine.Trim();
                if (line.Length == 0 || line.StartsWith(".")) continue;
                if (line.StartsWith("#"))
                {
                    string h = line.Substring(1).Trim();
                    if (h.Length > 0 && h.Length < 40 && h.IndexOf(':') < 0
                        && !h.StartsWith("Hyprland", StringComparison.OrdinalIgnoreCase)
                        && !h.StartsWith("Omarchy", StringComparison.OrdinalIgnoreCase)
                        && !h.StartsWith("Windows'", StringComparison.OrdinalIgnoreCase)
                        && !h.StartsWith("Win+L", StringComparison.OrdinalIgnoreCase)
                        && !h.StartsWith("Press", StringComparison.OrdinalIgnoreCase)
                        && !h.StartsWith("Tap ", StringComparison.OrdinalIgnoreCase)
                        && !h.StartsWith("Mouse", StringComparison.OrdinalIgnoreCase))
                    {
                        int paren = h.IndexOf(" (");
                        currentSection = paren > 0 ? h.Substring(0, paren).Trim() : h;
                    }
                    continue;
                }

                int colon = line.IndexOf(':');
                if (colon <= 0) continue;
                string keyPart = line.Substring(0, colon).Trim();
                if (!Regex.IsMatch(keyPart, "^[a-zA-Z0-9_ +]+$")) continue;
                string rest = line.Substring(colon + 1).Trim();
                string note = null;
                int hash = rest.IndexOf(" # ");
                if (hash >= 0)
                {
                    note = rest.Substring(hash + 3).Trim();
                    rest = rest.Substring(0, hash).Trim();
                }

                // komorebi features the built-in window manager doesn't have
                if (rust && Regex.IsMatch(rest, "^komorebic\\s+(stack|unstack|cycle-stack|cycle-move-workspace-to-monitor)\\b")) continue;

                string pretty = PrettyKeys(keyPart);
                string desc = Describe(rest, note);

                // Collapse numbered workspace lines into 1-0 summary row
                Match wm = Regex.Match(desc, "^(Go to|Move window to|Send window to) workspace \\d+(.*)$");
                if (wm.Success)
                {
                    string kind = wm.Groups[1].Value;
                    string tail = wm.Groups[2].Value;
                    if (!collapsedWs.ContainsKey(kind))
                    {
                        collapsedWs[kind] = true;
                        string mods = Regex.Replace(pretty, "\\s*\\+\\s*\\d$", "");
                        all.Add(new KeyRow { Section = currentSection, Keys = mods + " + 1-0", Desc = kind + " workspace 1-10" + tail, Command = rest });
                    }
                    continue;
                }

                string normKey = NormalizeCombo(pretty);
                bool newKey = seenKeys.Add(normKey);
                bool newDesc = seenDesc.Add(desc);
                if (!newKey || !newDesc) continue;
                all.Add(new KeyRow { Section = currentSection, Keys = pretty, Desc = desc, Command = rest });
            }
        }

        if (rust)
        {
            AddBuiltIn(all, seenDesc, seenKeys, "Mouse", "Drag a title bar", "Move a tile: drop it on another tile to split that one", "");
            AddBuiltIn(all, seenDesc, seenKeys, "Mouse", "Drag an edge", "Resize a tile and its neighbours", "");
        }
        if (rust) return all;      // the mouse keys below need Desktop-Shell, which only runs beside komorebi
        AddBuiltIn(all, seenDesc, seenKeys, "Mouse", "Super + Left-drag", "Move window (drop on another tile to swap)", "");
        AddBuiltIn(all, seenDesc, seenKeys, "Mouse", "Super + Right-drag", "Resize window from nearest edge or corner", "");
        AddBuiltIn(all, seenDesc, seenKeys, "Mouse", "Super + Scroll", "Next / previous workspace", "");
        return all;
    }

    static void AddBuiltIn(List<KeyRow> list, HashSet<string> seenDesc, HashSet<string> seenKeys, string sec, string keys, string desc, string cmd)
    {
        seenDesc.Add(desc);
        seenKeys.Add(NormalizeCombo(keys));
        list.Add(new KeyRow { Section = sec, Keys = keys, Desc = desc, Command = cmd, IsShellBuiltIn = true });
    }
}

class KeybindsForm : Form
{
    Color bg = Color.FromArgb(46, 52, 64), fg = Color.FromArgb(216, 222, 233), ac = Color.FromArgb(136, 192, 208);
    Color sel, muted, lineCol;
    readonly List<KeyRow> all;
    readonly string scripts;
    List<KeyRow> shown;
    int index, top;
    const int Rows = 12;
    readonly TextBox box = new TextBox();
    Font fKey, fDesc, fSec, fIcon, fBox;
    float s;
    System.Windows.Forms.Timer closeWatch;

    public KeybindsForm(string scriptsDir, EventWaitHandle closeEv)
    {
        scripts = scriptsDir;
        LoadTheme(Path.Combine(scriptsDir, "themes.json"));
        sel = Mix(bg, fg, 0.08);
        muted = Mix(bg, fg, 0.45);
        lineCol = Mix(bg, fg, 0.14);

        all = KeybindParser.Load(scriptsDir);
        shown = new List<KeyRow>(all);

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
        fKey = new Font(mono, 10.5f, FontStyle.Bold);
        fDesc = new Font(FontOr("Segoe UI", mono), 10.5f);
        fSec = new Font(FontOr("Segoe UI", mono), 9f);
        fIcon = new Font(FontOr("JetBrainsMono Nerd Font", FontOr("JetBrainsMono NFP", "Segoe UI Symbol")), 13.5f);

        int w = (int)(760 * s);
        ClientSize = new Size(w, ListTop + RowH * Rows + (int)(12 * s));
        Rectangle scr = Screen.FromPoint(Cursor.Position).WorkingArea;
        Location = new Point(scr.Left + (scr.Width - Width) / 2, scr.Top + (scr.Height - Height) / 2);

        box.BorderStyle = BorderStyle.None;
        box.BackColor = bg;
        box.ForeColor = fg;
        fBox = new Font(mono, 13.5f);
        box.Font = fBox;
        box.SetBounds((int)(50 * s), (int)(18 * s), w - (int)(72 * s), (int)(28 * s));
        box.TextChanged += delegate { Filter(); };
        Controls.Add(box);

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
        MouseClick += delegate(object o, MouseEventArgs e)
        {
            int r = (e.Y - ListTop) / RowH;
            if (e.Y >= ListTop && r >= 0 && top + r < shown.Count) { index = top + r; ExecuteSelected(); }
        };
        MouseWheel += delegate(object o, MouseEventArgs e) { MoveSel(e.Delta > 0 ? -1 : 1); };
        Shown += delegate
        {
            Activate();
            try { KeybindsApp.SetForegroundWindow(Handle); } catch { }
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
            if (fKey != null) { fKey.Dispose(); fKey = null; }
            if (fDesc != null) { fDesc.Dispose(); fDesc = null; }
            if (fSec != null) { fSec.Dispose(); fSec = null; }
            if (fIcon != null) { fIcon.Dispose(); fIcon = null; }
            if (fBox != null) { fBox.Dispose(); fBox = null; }    // not box.Font: closing twice would dispose the font all windows share
        };
    }

    int ListTop { get { return (int)(60 * s); } }
    int RowH { get { return (int)(38 * s); } }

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

    void Filter()
    {
        string q = box.Text.Trim().ToLowerInvariant();
        if (q.Length == 0) shown = new List<KeyRow>(all);
        else
        {
            string[] terms = Regex.Split(q, "\\s+");
            shown = all.FindAll(delegate(KeyRow r)
            {
                string hay = (r.Keys + " " + r.Desc + " " + r.Section).ToLowerInvariant();
                for (int i = 0; i < terms.Length; i++)
                    if (terms[i].Length > 0 && !hay.Contains(terms[i])) return false;
                return true;
            });
        }
        index = 0; top = 0; Invalidate();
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
        else if (e.KeyCode == Keys.Enter) { ExecuteSelected(); e.Handled = true; e.SuppressKeyPress = true; }
    }

    void ExecuteSelected()
    {
        if (index < 0 || index >= shown.Count) return;
        KeyRow r = shown[index];
        if (string.IsNullOrEmpty(r.Command)) { Close(); return; }
        Hide();
        try
        {
            if (r.IsShellBuiltIn)
            {
                // "C:\path\tool.exe" arguments
                int end = r.Command.IndexOf('"', 1);
                Process.Start(new ProcessStartInfo(r.Command.Substring(1, end - 1), r.Command.Substring(end + 1).Trim()) { UseShellExecute = false });
            }
            else if (r.Command.StartsWith("komorebic ", StringComparison.OrdinalIgnoreCase) && KeybindParser.RustWm(scripts) != null)
            {
                Process.Start(new ProcessStartInfo(KeybindParser.RustWm(scripts), "cmd " + r.Command.Substring(10).Trim()) { UseShellExecute = false, CreateNoWindow = true });
            }
            else
            {
                string enc = Convert.ToBase64String(Encoding.Unicode.GetBytes(r.Command));
                Process.Start(new ProcessStartInfo("powershell.exe", "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -EncodedCommand " + enc)
                { UseShellExecute = false, CreateNoWindow = true });
            }
        }
        catch { }
        Close();
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        int W = ClientSize.Width, H = ClientSize.Height, b = Math.Max(2, (int)(2 * s));
        using (Pen p = new Pen(ac, b)) g.DrawRectangle(p, b / 2, b / 2, W - b, H - b);
        using (Pen sep = new Pen(lineCol, 1)) g.DrawLine(sep, (int)(16 * s), ListTop - (int)(6 * s), W - (int)(16 * s), ListTop - (int)(6 * s));

        TextRenderer.DrawText(g, "\U000F030C", fIcon, new Rectangle((int)(16 * s), (int)(14 * s), (int)(30 * s), (int)(30 * s)), ac,
            TextFormatFlags.VerticalCenter | TextFormatFlags.HorizontalCenter | TextFormatFlags.NoPrefix);

        if (box.Text.Length == 0)
            TextRenderer.DrawText(g, "Keybindings (type to filter, Enter to run)...", box.Font, new Point(box.Left - 2, box.Top), muted, TextFormatFlags.NoPrefix);

        int y = ListTop;
        int keyW = (int)(245 * s), secW = (int)(90 * s);
        int maxRows = Math.Min(shown.Count, top + Rows);
        for (int i = top; i < maxRows; i++, y += RowH)
        {
            KeyRow r = shown[i];
            bool on = i == index;
            if (on)
            {
                using (SolidBrush br = new SolidBrush(sel))
                    g.FillRectangle(br, (int)(10 * s), y, W - (int)(20 * s), RowH);
                using (SolidBrush edge = new SolidBrush(ac))
                    g.FillRectangle(edge, (int)(10 * s), y + (int)(7 * s), Math.Max(2, (int)(3 * s)), RowH - (int)(14 * s));
            }
            TextRenderer.DrawText(g, r.Keys, fKey, new Rectangle((int)(22 * s), y, keyW, RowH), on ? ac : fg,
                TextFormatFlags.VerticalCenter | TextFormatFlags.Left | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
            TextRenderer.DrawText(g, r.Desc, fDesc, new Rectangle((int)(22 * s) + keyW + (int)(8 * s), y, W - keyW - secW - (int)(52 * s), RowH), on ? ac : fg,
                TextFormatFlags.VerticalCenter | TextFormatFlags.Left | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
            TextRenderer.DrawText(g, r.Section, fSec, new Rectangle(W - secW - (int)(20 * s), y, secW, RowH), muted,
                TextFormatFlags.VerticalCenter | TextFormatFlags.Right | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
        }
        if (shown.Count == 0)
            TextRenderer.DrawText(g, "No matching keybindings", fDesc, new Rectangle((int)(22 * s), y, W - (int)(44 * s), RowH), muted,
                TextFormatFlags.VerticalCenter | TextFormatFlags.Left | TextFormatFlags.NoPrefix);
    }

    protected override CreateParams CreateParams
    {
        get { CreateParams cp = base.CreateParams; cp.ExStyle |= 0x80; return cp; }
    }
}
