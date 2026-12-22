// ThemeMenu.cs - the theme dropdown that opens under the bar's palette icon.
// Built on the PC by Build-Tools.ps1 with Windows' own C# compiler into "Win11 Magic Install Themes.exe".
// A small box right under the icon: every theme with its colours, the one in use ticked, and
// "Next wallpaper" and "Match bar to wallpaper" at the bottom. Click (or Up/Down + Enter) applies; Esc or clicking away closes it.
// Clicking the icon again while it's open just closes it.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Forms;

static class ThemeApp
{
    [DllImport("user32.dll")] static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    public static readonly string Stamp = Path.Combine(Path.GetTempPath(), "win11custom-themes.closed");

    [STAThread]
    static void Main(string[] args)
    {
        // The click on the icon that closed the dropdown (it lost focus) must not open it again straight away
        try { if (File.Exists(Stamp) && (DateTime.UtcNow - File.GetLastWriteTimeUtc(Stamp)).TotalMilliseconds < 450) return; } catch { }
        string closeName = "Local\\Win11CustomThemesClose";
        bool fresh;
        using (var m = new Mutex(true, "Local\\Win11CustomThemes", out fresh))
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
                Application.Run(new ThemeForm(Path.Combine(dir, "themes.json"), dir, args.Length > 0 && args[0] == "--center", closeEv));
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

class ThemeRow { public string Key, Name; public Color[] Swatch; public bool Action; }

class ThemeForm : Form
{
    Color bg = Color.FromArgb(46, 52, 64), fg = Color.FromArgb(216, 222, 233), ac = Color.FromArgb(136, 192, 208), sel, muted, line;
    readonly List<ThemeRow> rows = new List<ThemeRow>();
    readonly string scripts;
    string current = "nord";
    string stateDir;
    bool matchWall = true;
    bool signalRgbSync;
    Color[] live;    // the bar's colours now (palette.json): background, accent
    int index = -1;
    Font fText, fIcon;
    float s;
    System.Windows.Forms.Timer closeWatch;

    int Pad { get { return (int)(8 * s); } }
    int RowH { get { return (int)(36 * s); } }

    static Color Hex(string h) { return Color.FromArgb(Convert.ToInt32(h, 16) | unchecked((int)0xFF000000)); }
    static Color Mix(Color a, Color b, double f)
    {
        return Color.FromArgb((int)(a.R + (b.R - a.R) * f), (int)(a.G + (b.G - a.G) * f), (int)(a.B + (b.B - a.B) * f));
    }
    static string FontOr(string want, string fallback)
    {
        // Asking for the font by name is quick; going through every installed one is not. Windows gives another when it's missing.
        try { using (Font f = new Font(want, 9f)) if (string.Equals(f.Name, want, StringComparison.OrdinalIgnoreCase)) return f.Name; }
        catch { }
        return fallback;
    }

    public ThemeForm(string themesFile, string scriptsDir, bool center, EventWaitHandle closeEv)
    {
        scripts = scriptsDir;
        try
        {
            stateDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".config\\desktop-theme");
            var cf = Path.Combine(stateDir, "current-theme");
            if (File.Exists(cf)) current = File.ReadAllText(cf).Trim();
            matchWall = !File.Exists(Path.Combine(stateDir, "no-wallpaper-match"));
            signalRgbSync = File.Exists(Path.Combine(stateDir, "signalrgb-sync"));
        }
        catch { }
        try
        {
            string json = File.ReadAllText(themesFile);
            foreach (Match t in Regex.Matches(json, "\"([a-z0-9-]+)\"\\s*:\\s*\\{([^}]*)\\}"))
            {
                string body = t.Groups[2].Value;
                Func<string, Color> get = k =>
                {
                    var m = Regex.Match(body, "\"" + k + "\"\\s*:\\s*\"#([0-9a-fA-F]{6})\"");
                    return m.Success ? Hex(m.Groups[1].Value) : Color.Gray;
                };
                var nm = Regex.Match(body, "\"name\"\\s*:\\s*\"([^\"]*)\"");
                var row = new ThemeRow
                {
                    Key = t.Groups[1].Value,
                    Name = nm.Success ? nm.Groups[1].Value : t.Groups[1].Value,
                    Swatch = new[] { get("background"), get("accent"), get("color1"), get("color2"), get("color3"), get("foreground") }
                };
                rows.Add(row);
                if (row.Key == current) { bg = row.Swatch[0]; ac = row.Swatch[1]; fg = row.Swatch[5]; index = rows.Count - 1; }
            }
        }
        catch { }
        rows.Add(new ThemeRow { Key = "#wall", Name = "Next wallpaper", Action = true });
        rows.Add(new ThemeRow { Key = "#match", Name = "Match bar to wallpaper", Action = true });
        rows.Add(new ThemeRow { Key = "#signalrgb", Name = "SignalRGB theme sync", Action = true });
        rows.Add(new ThemeRow { Key = "#bar", Name = "Bar layout...", Action = true });
        if (index < 0) index = 0;
        // The colours the bar really has (taken from the wallpaper), so this box matches it too
        try
        {
            string pj = File.ReadAllText(Path.Combine(stateDir, "palette.json"));
            Func<string, Color?> pget = k =>
            {
                var m = Regex.Match(pj, "\"" + k + "\"\\s*:\\s*\"#([0-9a-fA-F]{6})\"");
                return m.Success ? Hex(m.Groups[1].Value) : (Color?)null;
            };
            var tm = Regex.Match(pj, "\"theme\"\\s*:\\s*\"([^\"]*)\"");
            Color? pb = pget("background"), pa = pget("accent"), pf = pget("foreground");
            if (tm.Success && tm.Groups[1].Value == current && pb.HasValue && pa.HasValue && pf.HasValue)
            {
                bg = pb.Value; ac = pa.Value; fg = pf.Value;
                live = new[] { bg, ac };
            }
        }
        catch { }
        sel = Mix(bg, fg, 0.09); muted = Mix(bg, fg, 0.45); line = Mix(bg, fg, 0.15);

        using (var g = CreateGraphics()) s = g.DpiX / 96f;
        FormBorderStyle = FormBorderStyle.None; ShowInTaskbar = false; TopMost = true;
        StartPosition = FormStartPosition.Manual; BackColor = bg; KeyPreview = true; DoubleBuffered = true;
        fText = new Font(FontOr("JetBrainsMono Nerd Font", "Segoe UI"), 10.5f);
        fIcon = new Font(FontOr("JetBrainsMono Nerd Font", "Segoe UI Symbol"), 11.5f);
        int w = (int)(260 * s);
        ClientSize = new Size(w, Pad * 2 + RowH * rows.Count + (int)(9 * s));

        // Position smartly against the active bar edge (top/bottom/left/right), kept on that screen
        string barLayout = "shibumi-top";
        try
        {
            string blf = Path.Combine(stateDir, "bar-layout");
            if (File.Exists(blf)) barLayout = File.ReadAllText(blf).Trim().ToLowerInvariant();
        }
        catch { }

        var cur = Cursor.Position;
        var scr = Screen.FromPoint(cur);
        var wa = scr.WorkingArea;
        int gap = (int)(6 * s);
        int x, y;
        if (center)
        {
            x = wa.Left + (wa.Width - w) / 2;
            y = wa.Top + (wa.Height - Height) / 3;
        }
        else if (barLayout.EndsWith("-bottom"))
        {
            x = cur.X - w / 2;
            y = wa.Bottom - Height - gap;
        }
        else if (barLayout.EndsWith("-left"))
        {
            x = wa.Left + gap;
            y = cur.Y - Height / 2;
        }
        else if (barLayout.EndsWith("-right"))
        {
            x = wa.Right - w - gap;
            y = cur.Y - Height / 2;
        }
        else
        {
            x = cur.X - w / 2;
            y = Math.Max(wa.Top + gap, scr.Bounds.Top + (int)(44 * s));
        }
        x = Math.Max(wa.Left + gap, Math.Min(x, wa.Right - w - gap));
        y = Math.Max(wa.Top + gap, Math.Min(y, wa.Bottom - Height - gap));
        Location = new Point(x, y);

        KeyDown += OnKey;
        Deactivate += delegate { CloseMenu(); };
        MouseMove += delegate (object o, MouseEventArgs e) { int r = RowAt(e.Y); if (r >= 0 && r != index) { index = r; Invalidate(); } };
        MouseClick += delegate (object o, MouseEventArgs e) { int r = RowAt(e.Y); if (r >= 0) { index = r; Pick(); } };
        MouseWheel += delegate (object o, MouseEventArgs e) { MoveSel(e.Delta > 0 ? -1 : 1); };
        Shown += delegate { Activate(); try { ThemeApp.SetForegroundWindow(Handle); } catch { } };
        closeWatch = new System.Windows.Forms.Timer();
        closeWatch.Interval = 50;
        closeWatch.Tick += delegate { if (closeEv != null && closeEv.WaitOne(0)) CloseMenu(); };
        closeWatch.Start();
        FormClosed += delegate
        {
            if (closeWatch != null) { closeWatch.Stop(); closeWatch.Dispose(); closeWatch = null; }
            if (fText != null) { fText.Dispose(); fText = null; }
            if (fIcon != null) { fIcon.Dispose(); fIcon = null; }
        };
    }

    bool leaving;
    void CloseMenu()
    {
        if (leaving) return;
        leaving = true;
        try { File.WriteAllText(ThemeApp.Stamp, ""); } catch { }
        Close();
    }

    int TopOf(int i) { return Pad + i * RowH + (rows[i].Action ? (int)(9 * s) : 0); }
    int RowAt(int y)
    {
        for (int i = 0; i < rows.Count; i++) if (y >= TopOf(i) && y < TopOf(i) + RowH) return i;
        return -1;
    }

    void MoveSel(int d) { index = (index + d + rows.Count) % rows.Count; Invalidate(); }

    void OnKey(object o, KeyEventArgs e)
    {
        if (e.KeyCode == Keys.Escape) { CloseMenu(); e.Handled = true; }
        else if (e.KeyCode == Keys.Down || e.KeyCode == Keys.J || e.KeyCode == Keys.Tab) { MoveSel(1); e.Handled = true; e.SuppressKeyPress = true; }
        else if (e.KeyCode == Keys.Up || e.KeyCode == Keys.K) { MoveSel(-1); e.Handled = true; e.SuppressKeyPress = true; }
        else if (e.KeyCode == Keys.Enter || e.KeyCode == Keys.Space) { Pick(); e.Handled = true; e.SuppressKeyPress = true; }
    }

    void Pick()
    {
        if (index < 0 || index >= rows.Count) return;
        var r = rows[index];
        if (r.Key == "#bar")
        {
            try
            {
                string menuExe = Path.Combine(scripts, "Win11 Magic Install Menu.exe");
                if (!File.Exists(menuExe)) menuExe = @"C:\Windows\Setup\Scripts\Win11 Magic Install Menu.exe";
                if (File.Exists(menuExe) && !Ready.Open(menuExe, "bar")) Process.Start(new ProcessStartInfo(menuExe, "bar") { UseShellExecute = true });
            }
            catch (Exception ex) { MessageBox.Show(r.Name + ": " + ex.Message, "Themes"); }
            CloseMenu();
            return;
        }
        string ps, fast = null;       // fast: the same thing for ThemeSwitch.exe, which doesn't have to start PowerShell first
        if (r.Key == "#match")
        {
            // Switch it over and recolour straight away, keeping the wallpaper that's on screen
            try
            {
                Directory.CreateDirectory(stateDir);
                string off = Path.Combine(stateDir, "no-wallpaper-match");
                if (matchWall) File.WriteAllText(off, ""); else File.Delete(off);
            }
            catch { }
            ps = "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File \"" + Path.Combine(scripts, "Set-Theme.ps1") + "\" -KeepWallpaper -NoSpotify";
            fast = "-KeepWallpaper -NoSpotify";
        }
        else if (r.Key == "#signalrgb")
        {
            ps = "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File \"" + Path.Combine(scripts, "Sync-SignalRGB.ps1") + (signalRgbSync ? "\" -Disable" : "\" -Enable");
        }
        else
        {
            fast = r.Action ? "-Next" : r.Key;
            ps = r.Action
            ? "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File \"" + Path.Combine(scripts, "Next-Wallpaper.ps1") + "\""
            : "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File \"" + Path.Combine(scripts, "Set-Theme.ps1") + "\" " + r.Key;
        }
        string exe = Path.Combine(scripts, "Win11 Magic Install ThemeSwitch.exe");
        bool direct = fast != null && File.Exists(exe);
        try
        {
            var psi = new ProcessStartInfo(direct ? exe : "conhost.exe", direct ? fast : ps) { UseShellExecute = false, CreateNoWindow = true };
            Process.Start(psi);
        }
        catch (Exception ex) { MessageBox.Show(r.Name + ": " + ex.Message, "Themes"); }
        CloseMenu();
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        var g = e.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        int W = ClientSize.Width, H = ClientSize.Height, b = Math.Max(1, (int)(1 * s));
        using (var p = new Pen(ac, b)) g.DrawRectangle(p, 0, 0, W - b, H - b);
        for (int i = 0; i < rows.Count; i++)
        {
            var r = rows[i];
            int y = TopOf(i);
            if (i > 0 && r.Action && !rows[i - 1].Action)
                using (var p = new Pen(line, 1)) g.DrawLine(p, Pad + (int)(6 * s), y - (int)(5 * s), W - Pad - (int)(6 * s), y - (int)(5 * s));
            if (i == index) using (var br = new SolidBrush(sel)) g.FillRectangle(br, Pad, y, W - 2 * Pad, RowH);
            bool on = r.Key == current || (r.Key == "#match" && matchWall) || (r.Key == "#signalrgb" && signalRgbSync);
            Color c = i == index || on ? ac : fg;
            int x = Pad + (int)(10 * s);
            if (r.Key == "#match")
            {
                // the bar's colours now: its background with the accent on it
                int sw = (int)(62 * s), sh = (int)(18 * s), sy = y + (RowH - sh) / 2;
                Color lb = live != null ? live[0] : bg, la = live != null ? live[1] : ac;
                using (var br = new SolidBrush(lb)) g.FillRectangle(br, x, sy, sw, sh);
                using (var p = new Pen(line, 1)) g.DrawRectangle(p, x, sy, sw - 1, sh - 1);
                using (var br = new SolidBrush(la)) g.FillRectangle(br, x + (int)(5 * s), sy + (int)(5 * s), sw - (int)(10 * s), sh - (int)(10 * s));
            }
            else if (r.Key == "#signalrgb")
            {
                TextRenderer.DrawText(g, "\U000F0335", fIcon, new Rectangle(x, y, (int)(62 * s), RowH), c,
                    TextFormatFlags.VerticalCenter | TextFormatFlags.Left | TextFormatFlags.NoPrefix);
            }
            else if (r.Key == "#bar")
            {
                TextRenderer.DrawText(g, "\U000F0513", fIcon, new Rectangle(x, y, (int)(62 * s), RowH), c,
                    TextFormatFlags.VerticalCenter | TextFormatFlags.Left | TextFormatFlags.NoPrefix);
            }
            else if (r.Action)
            {
                TextRenderer.DrawText(g, "\U000F0E09", fIcon, new Rectangle(x, y, (int)(62 * s), RowH), c,
                    TextFormatFlags.VerticalCenter | TextFormatFlags.Left | TextFormatFlags.NoPrefix);
            }
            else
            {
                // the theme's colours: background tile with four dots on it
                int sw = (int)(62 * s), sh = (int)(18 * s), sy = y + (RowH - sh) / 2;
                using (var br = new SolidBrush(r.Swatch[0])) g.FillRectangle(br, x, sy, sw, sh);
                using (var p = new Pen(line, 1)) g.DrawRectangle(p, x, sy, sw - 1, sh - 1);
                int d = (int)(9 * s);
                for (int k = 1; k <= 4; k++)
                    using (var br = new SolidBrush(r.Swatch[k])) g.FillEllipse(br, x + (int)(5 * s) + (k - 1) * (int)(14 * s), sy + (sh - d) / 2, d, d);
            }
            TextRenderer.DrawText(g, r.Name, fText, new Rectangle(x + (int)(74 * s), y, W - x - (int)(110 * s), RowH), c,
                TextFormatFlags.VerticalCenter | TextFormatFlags.Left | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
            if (on)
                TextRenderer.DrawText(g, "\U000F012C", fIcon, new Rectangle(W - Pad - (int)(30 * s), y, (int)(24 * s), RowH), ac,
                    TextFormatFlags.VerticalCenter | TextFormatFlags.HorizontalCenter | TextFormatFlags.NoPrefix);
        }
    }

    protected override CreateParams CreateParams
    {
        get { var cp = base.CreateParams; cp.ExStyle |= 0x80; return cp; }   // tool window: not in Alt+Tab, no shadow
    }
}
