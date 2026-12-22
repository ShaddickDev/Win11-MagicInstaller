// AppStore.cs - native winstall.app-style bulk Winget App Store for Win11 Magic Install.
// Compiled on the PC by Build-Tools.ps1 into "Win11 Magic Install Apps.exe" (strictly C# 5).
// Zero child HWNDs for the card grid (custom double-buffered canvas) for instant filtering,
// minimal RAM (~6 MB), zero GDI/HWND leaks, and live desktop theme sync.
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

static class AppStoreProgram
{
    public const string WindowTitle = "Win11 Magic Install \u2014 App Store";

    [DllImport("user32.dll")] static extern bool SetProcessDPIAware();
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr FindWindow(string cls, string title);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int cmd);

    [STAThread]
    static void Main(string[] args)
    {
        bool fresh;
        using (Mutex m = new Mutex(true, "Local\\Win11MagicAppStore", out fresh))
        {
            if (!fresh)
            {
                try
                {
                    IntPtr existing = FindWindow(null, WindowTitle);
                    if (existing != IntPtr.Zero)
                    {
                        ShowWindow(existing, 9); // SW_RESTORE
                        SetForegroundWindow(existing);
                    }
                }
                catch { }
                return;
            }
            try { SetProcessDPIAware(); } catch { }
            Application.EnableVisualStyles();
            try { Application.SetCompatibleTextRenderingDefault(false); } catch (InvalidOperationException) { }    // already set: running inside Ready.cs
            string dir = Path.GetDirectoryName(Application.ExecutablePath);
            Application.Run(new AppStoreForm(dir));
        }
    }
}

sealed class StoreTheme
{
    public Color Bg = Color.FromArgb(46, 52, 64);
    public Color Panel = Color.FromArgb(53, 60, 74);
    public Color Card = Color.FromArgb(59, 66, 82);
    public Color CardHover = Color.FromArgb(67, 76, 94);
    public Color CardSelected = Color.FromArgb(50, 61, 76);
    public Color Border = Color.FromArgb(76, 86, 106);
    public Color Fg = Color.FromArgb(236, 239, 244);
    public Color Sub = Color.FromArgb(180, 194, 212);
    public Color Dim = Color.FromArgb(129, 161, 193);
    public Color Accent = Color.FromArgb(136, 192, 208);
    public Color AccentFg = Color.FromArgb(46, 52, 64);
    public Color Ok = Color.FromArgb(163, 190, 140);
    public Color Danger = Color.FromArgb(191, 97, 106);

    static Color Hex(string h)
    {
        return Color.FromArgb(Convert.ToInt32(h, 16) | unchecked((int)0xFF000000));
    }

    static Color Mix(Color a, Color b, double f)
    {
        return Color.FromArgb(
            Math.Max(0, Math.Min(255, (int)(a.R + (b.R - a.R) * f))),
            Math.Max(0, Math.Min(255, (int)(a.G + (b.G - a.G) * f))),
            Math.Max(0, Math.Min(255, (int)(a.B + (b.B - a.B) * f))));
    }

    static Color? PickHex(string txt, string key)
    {
        Match m = Regex.Match(txt, "\"" + key + "\"\\s*:\\s*\"#([0-9a-fA-F]{6})\"");
        return m.Success ? Hex(m.Groups[1].Value) : (Color?)null;
    }

    public static StoreTheme Load(string scriptsDir)
    {
        StoreTheme t = new StoreTheme();
        string stateDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), ".config", "desktop-theme");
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
                    t.Bg = pb.Value;
                    t.Fg = pf.Value;
                    t.Accent = pa.Value;
                }
            }
        }
        catch { }

        t.Panel = Mix(t.Bg, t.Fg, 0.05);
        t.Card = Mix(t.Bg, t.Fg, 0.08);
        t.CardHover = Mix(t.Bg, t.Fg, 0.13);
        t.CardSelected = Mix(t.Bg, t.Accent, 0.14);
        t.Border = Mix(t.Bg, t.Fg, 0.18);
        t.Sub = Mix(t.Bg, t.Fg, 0.72);
        t.Dim = Mix(t.Bg, t.Accent, 0.75);
        int lum = (t.Accent.R * 299 + t.Accent.G * 587 + t.Accent.B * 114) / 1000;
        t.AccentFg = lum > 135 ? Color.FromArgb(30, 34, 42) : Color.White;
        return t;
    }
}

sealed class CatalogApp
{
    public string Id;
    public string Name;
    public string Category;
    public string Desc;
    public bool FromLiveSearch;
}

sealed class CatalogPreset
{
    public string Id;
    public string Name;
    public string Desc;
    public List<string> Apps = new List<string>();
}

static class MiniJson
{
    public static object Parse(string s)
    {
        if (string.IsNullOrEmpty(s)) return null;
        int idx = 0;
        return ParseValue(s, ref idx);
    }

    static void SkipWs(string s, ref int i)
    {
        while (i < s.Length && (s[i] == ' ' || s[i] == '\t' || s[i] == '\r' || s[i] == '\n' || s[i] == '\uFEFF')) i++;
    }

    static object ParseValue(string s, ref int i)
    {
        SkipWs(s, ref i);
        if (i >= s.Length) return null;
        char c = s[i];
        if (c == '{') return ParseObj(s, ref i);
        if (c == '[') return ParseArr(s, ref i);
        if (c == '"') return ParseStr(s, ref i);
        if (c == 't' && i + 4 <= s.Length && s.Substring(i, 4) == "true") { i += 4; return true; }
        if (c == 'f' && i + 5 <= s.Length && s.Substring(i, 5) == "false") { i += 5; return false; }
        if (c == 'n' && i + 4 <= s.Length && s.Substring(i, 4) == "null") { i += 4; return null; }
        int start = i;
        while (i < s.Length && "0123456789+-.eE".IndexOf(s[i]) >= 0) i++;
        if (i == start) { i++; return null; }
        double d;
        if (double.TryParse(s.Substring(start, i - start), System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out d))
            return d;
        return 0.0;
    }

    static Dictionary<string, object> ParseObj(string s, ref int i)
    {
        Dictionary<string, object> d = new Dictionary<string, object>(StringComparer.OrdinalIgnoreCase);
        i++; // '{'
        SkipWs(s, ref i);
        if (i < s.Length && s[i] == '}') { i++; return d; }
        while (i < s.Length)
        {
            SkipWs(s, ref i);
            if (i >= s.Length || s[i] != '"') break;
            string key = ParseStr(s, ref i);
            SkipWs(s, ref i);
            if (i < s.Length && s[i] == ':') i++;
            object val = ParseValue(s, ref i);
            d[key] = val;
            SkipWs(s, ref i);
            if (i < s.Length && s[i] == ',') { i++; continue; }
            if (i < s.Length && s[i] == '}') { i++; break; }
            break;
        }
        return d;
    }

    static List<object> ParseArr(string s, ref int i)
    {
        List<object> list = new List<object>();
        i++; // '['
        SkipWs(s, ref i);
        if (i < s.Length && s[i] == ']') { i++; return list; }
        while (i < s.Length)
        {
            list.Add(ParseValue(s, ref i));
            SkipWs(s, ref i);
            if (i < s.Length && s[i] == ',') { i++; continue; }
            if (i < s.Length && s[i] == ']') { i++; break; }
            break;
        }
        return list;
    }

    static string ParseStr(string s, ref int i)
    {
        StringBuilder sb = new StringBuilder();
        i++; // '"'
        while (i < s.Length)
        {
            char c = s[i++];
            if (c == '"') break;
            if (c == '\\' && i < s.Length)
            {
                char e = s[i++];
                switch (e)
                {
                    case '"': sb.Append('"'); break;
                    case '\\': sb.Append('\\'); break;
                    case '/': sb.Append('/'); break;
                    case 'n': sb.Append('\n'); break;
                    case 'r': sb.Append('\r'); break;
                    case 't': sb.Append('\t'); break;
                    case 'b': sb.Append('\b'); break;
                    case 'f': sb.Append('\f'); break;
                    case 'u':
                        if (i + 4 <= s.Length)
                        {
                            int code;
                            if (int.TryParse(s.Substring(i, 4), System.Globalization.NumberStyles.HexNumber, null, out code))
                                sb.Append((char)code);
                            i += 4;
                        }
                        break;
                    default: sb.Append(e); break;
                }
            }
            else
            {
                sb.Append(c);
            }
        }
        return sb.ToString();
    }

    public static string Escape(string s)
    {
        if (string.IsNullOrEmpty(s)) return "";
        StringBuilder sb = new StringBuilder(s.Length + 8);
        for (int i = 0; i < s.Length; i++)
        {
            char c = s[i];
            if (c == '\\') sb.Append("\\\\");
            else if (c == '"') sb.Append("\\\"");
            else if (c == '\n') sb.Append("\\n");
            else if (c == '\r') sb.Append("\\r");
            else if (c == '\t') sb.Append("\\t");
            else sb.Append(c);
        }
        return sb.ToString();
    }
}

sealed class AppGridCanvas : Panel
{
    readonly StoreTheme _t;
    readonly Func<string, bool> _isSelected;
    readonly Func<string, bool> _isInstalled;
    readonly Func<string, string> _builtinLabel;
    readonly Action<CatalogApp> _onToggle;

    List<CatalogApp> _items = new List<CatalogApp>();
    int _hoverIndex = -1;
    int _cols = 2;
    int _cardW = 420;
    int _cardH = 88;
    const int Gap = 10;
    const int Pad = 12;

    readonly Font _fName;
    readonly Font _fDesc;
    readonly Font _fId;
    readonly Font _fBadge;

    public AppGridCanvas(StoreTheme theme, Func<string, bool> isSelected, Func<string, bool> isInstalled, Func<string, string> builtinLabel, Action<CatalogApp> onToggle)
    {
        _t = theme;
        _isSelected = isSelected;
        _isInstalled = isInstalled;
        _builtinLabel = builtinLabel;
        _onToggle = onToggle;
        DoubleBuffered = true;
        AutoScroll = true;
        BackColor = _t.Bg;

        _fName = new Font("Segoe UI", 10.5f, FontStyle.Bold);
        _fDesc = new Font("Segoe UI", 8.8f, FontStyle.Regular);
        _fId = new Font("Consolas", 8.5f, FontStyle.Regular);
        _fBadge = new Font("Segoe UI", 7.8f, FontStyle.Bold);
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing)
        {
            _fName.Dispose();
            _fDesc.Dispose();
            _fId.Dispose();
            _fBadge.Dispose();
        }
        base.Dispose(disposing);
    }

    public void SetItems(List<CatalogApp> items)
    {
        _items = items ?? new List<CatalogApp>();
        _hoverIndex = -1;
        AutoScrollPosition = new Point(0, 0);
        UpdateLayoutMetrics();
        Invalidate();
    }

    void UpdateLayoutMetrics()
    {
        int availW = Math.Max(320, ClientSize.Width - SystemInformation.VerticalScrollBarWidth - Pad * 2);
        _cols = availW >= 1120 ? 3 : (availW >= 620 ? 2 : 1);
        _cardW = (availW - Gap * (_cols - 1)) / _cols;
        int rows = (_items.Count + _cols - 1) / _cols;
        int totalH = rows > 0 ? Pad * 2 + rows * _cardH + (rows - 1) * Gap : 120;
        AutoScrollMinSize = new Size(0, totalH);
    }

    Rectangle GetCardRect(int index)
    {
        int row = index / _cols;
        int col = index % _cols;
        int x = Pad + col * (_cardW + Gap) + AutoScrollPosition.X;
        int y = Pad + row * (_cardH + Gap) + AutoScrollPosition.Y;
        return new Rectangle(x, y, _cardW, _cardH);
    }

    int HitTest(Point p)
    {
        int vx = p.X - AutoScrollPosition.X - Pad;
        int vy = p.Y - AutoScrollPosition.Y - Pad;
        if (vx < 0 || vy < 0) return -1;
        int col = vx / (_cardW + Gap);
        int row = vy / (_cardH + Gap);
        if (col >= _cols) return -1;
        if (vx % (_cardW + Gap) > _cardW || vy % (_cardH + Gap) > _cardH) return -1;
        int idx = row * _cols + col;
        return (idx >= 0 && idx < _items.Count) ? idx : -1;
    }

    protected override void OnResize(EventArgs e)
    {
        base.OnResize(e);
        UpdateLayoutMetrics();
        Invalidate();
    }

    protected override void OnMouseMove(MouseEventArgs e)
    {
        base.OnMouseMove(e);
        int idx = HitTest(e.Location);
        bool locked = idx >= 0 && _builtinLabel != null && !string.IsNullOrEmpty(_builtinLabel(_items[idx].Id));
        if (locked) idx = -1;
        if (idx != _hoverIndex)
        {
            _hoverIndex = idx;
            Cursor = idx >= 0 ? Cursors.Hand : Cursors.Default;
            Invalidate();
        }
    }

    protected override void OnMouseLeave(EventArgs e)
    {
        base.OnMouseLeave(e);
        if (_hoverIndex != -1)
        {
            _hoverIndex = -1;
            Cursor = Cursors.Default;
            Invalidate();
        }
    }

    protected override void OnMouseClick(MouseEventArgs e)
    {
        base.OnMouseClick(e);
        if (e.Button != MouseButtons.Left) return;
        int idx = HitTest(e.Location);
        if (idx >= 0 && idx < _items.Count && _onToggle != null)
        {
            if (_builtinLabel != null && !string.IsNullOrEmpty(_builtinLabel(_items[idx].Id))) return;
            _onToggle(_items[idx]);
            Invalidate();
        }
    }

    static GraphicsPath RoundedRect(Rectangle r, int rad)
    {
        GraphicsPath p = new GraphicsPath();
        int d = rad * 2;
        p.AddArc(r.X, r.Y, d, d, 180, 90);
        p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
        p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
        p.CloseFigure();
        return p;
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        base.OnPaint(e);
        Graphics g = e.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.ClearTypeGridFit;

        if (_items.Count == 0)
        {
            TextRenderer.DrawText(g, "No matching apps. Press Enter or click Search Winget to query the full Microsoft winget catalog.",
                _fDesc, new Rectangle(24, 32, Math.Max(200, ClientSize.Width - 48), 48),
                _t.Dim, TextFormatFlags.WordBreak | TextFormatFlags.Left);
            return;
        }

        Rectangle clip = e.ClipRectangle;
        for (int i = 0; i < _items.Count; i++)
        {
            Rectangle r = GetCardRect(i);
            if (!r.IntersectsWith(clip)) continue;

            CatalogApp app = _items[i];
            string bi = _builtinLabel != null ? _builtinLabel(app.Id) : null;
            bool isBi = !string.IsNullOrEmpty(bi);
            bool sel = !isBi && _isSelected(app.Id);
            bool inst = !isBi && _isInstalled(app.Id);
            bool hov = !isBi && (i == _hoverIndex);

            Color fill = isBi ? _t.Bg : (sel ? _t.CardSelected : (hov ? _t.CardHover : _t.Card));
            Color border = isBi ? _t.Card : (inst ? _t.Ok : (sel ? _t.Accent : (hov ? _t.Dim : _t.Border)));
            float bw = (sel || inst) ? 2.0f : 1.0f;

            using (GraphicsPath gp = RoundedRect(r, 9))
            using (SolidBrush br = new SolidBrush(fill))
            using (Pen pen = new Pen(border, bw))
            {
                g.FillPath(br, gp);
                g.DrawPath(pen, gp);
            }

            // Right-side status badge
            int rightEdge = r.Right - 10;
            if (isBi)
            {
                Size bs = TextRenderer.MeasureText(bi, _fBadge);
                int bwPx = bs.Width + 10;
                Rectangle brRect = new Rectangle(rightEdge - bwPx, r.Y + 9, bwPx, 19);
                using (GraphicsPath bp = RoundedRect(brRect, 8))
                using (SolidBrush bbr = new SolidBrush(_t.Card))
                {
                    g.FillPath(bbr, bp);
                }
                TextRenderer.DrawText(g, bi, _fBadge, brRect, _t.Ok,
                    TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine);
                rightEdge = brRect.Left - 6;
            }
            else if (inst || sel)
            {
                string badge = inst ? "\u2713 Installed" : "\u2713 Selected";
                Size bs = TextRenderer.MeasureText(badge, _fBadge);
                int bwPx = bs.Width + 10;
                int bhPx = 19;
                Rectangle brRect = new Rectangle(rightEdge - bwPx, r.Y + 9, bwPx, bhPx);
                using (GraphicsPath bp = RoundedRect(brRect, 8))
                using (SolidBrush bbr = new SolidBrush(inst ? _t.Ok : _t.Accent))
                {
                    g.FillPath(bbr, bp);
                }
                TextRenderer.DrawText(g, badge, _fBadge, brRect, _t.AccentFg,
                    TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine);
                rightEdge = brRect.Left - 6;
            }

            // Category tag pill
            string cat = string.IsNullOrEmpty(app.Category) ? "Winget" : app.Category;
            Size cs = TextRenderer.MeasureText(cat, _fBadge);
            int cwPx = cs.Width + 8;
            Rectangle crRect = new Rectangle(rightEdge - cwPx, r.Y + 9, cwPx, 19);
            using (GraphicsPath cp = RoundedRect(crRect, 5))
            using (SolidBrush cbr = new SolidBrush(isBi ? _t.Panel : _t.Bg))
            {
                g.FillPath(cbr, cp);
            }
            TextRenderer.DrawText(g, cat, _fBadge, crRect, isBi ? _t.Border : _t.Accent,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine);
            rightEdge = crRect.Left - 6;

            // App Name
            Rectangle nameRect = new Rectangle(r.X + 12, r.Y + 8, Math.Max(40, rightEdge - (r.X + 12)), 22);
            TextRenderer.DrawText(g, app.Name, _fName, nameRect, isBi ? _t.Sub : _t.Fg,
                TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.SingleLine);

            // Description
            Rectangle descRect = new Rectangle(r.X + 12, r.Y + 34, r.Width - 24, 22);
            TextRenderer.DrawText(g, app.Desc ?? "", _fDesc, descRect, isBi ? _t.Border : _t.Sub,
                TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.SingleLine);

            // Monospace Winget ID
            Rectangle idRect = new Rectangle(r.X + 12, r.Y + 60, r.Width - 24, 18);
            TextRenderer.DrawText(g, app.Id, _fId, idRect, isBi ? _t.Border : _t.Dim,
                TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.SingleLine);
        }
    }
}

sealed class AppStoreForm : Form
{
    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr h, int attr, ref int val, int size);

    readonly string _scriptsDir;
    readonly StoreTheme _t;
    readonly List<string> _categories = new List<string>();
    readonly List<CatalogPreset> _presets = new List<CatalogPreset>();
    readonly List<CatalogApp> _catalogApps = new List<CatalogApp>();
    readonly Dictionary<string, CatalogApp> _appById = new Dictionary<string, CatalogApp>(StringComparer.OrdinalIgnoreCase);
    readonly List<CatalogApp> _liveResults = new List<CatalogApp>();
    readonly List<string> _selected = new List<string>();
    readonly HashSet<string> _installed = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
    readonly Dictionary<string, string> _builtin = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);

    string _activeCat = "All";
    volatile bool _installing = false;
    volatile bool _cancelRequested = false;

    TextBox _searchBox;
    Button _btnSearchWinget;
    Button _btnAddId;
    FlowLayoutPanel _presetsBar;
    FlowLayoutPanel _catsBar;
    AppGridCanvas _grid;
    Label _statusLbl;
    ProgressBar _progress;
    Button _btnImport;
    Button _btnExport;
    Button _btnCopy;
    Button _btnClear;
    Button _btnInstall;

    readonly Font _fTitle;
    readonly Font _fSub;
    readonly Font _fUi;
    readonly Font _fUiBold;

    public AppStoreForm(string scriptsDir)
    {
        _scriptsDir = string.IsNullOrEmpty(scriptsDir) ? @"C:\Windows\Setup\Scripts" : scriptsDir;
        _t = StoreTheme.Load(_scriptsDir);

        _fTitle = new Font("Segoe UI", 14.5f, FontStyle.Bold);
        _fSub = new Font("Segoe UI", 9.0f, FontStyle.Regular);
        _fUi = new Font("Segoe UI", 9.2f, FontStyle.Regular);
        _fUiBold = new Font("Segoe UI", 9.2f, FontStyle.Bold);

        Text = AppStoreProgram.WindowTitle;
        StartPosition = FormStartPosition.CenterScreen;
        Size = new Size(1020, 720);
        MinimumSize = new Size(760, 540);
        BackColor = _t.Bg;
        ForeColor = _t.Fg;
        Font = _fUi;
        KeyPreview = true;

        LoadCatalog();
        BuildLayout();
        RebuildPresetsBar();
        RebuildCatsBar();
        RefreshGrid();
        UpdateCartBar();
    }

    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        try
        {
            int dark = 1;
            DwmSetWindowAttribute(Handle, 20, ref dark, 4);
        }
        catch { }
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing)
        {
            _fTitle.Dispose();
            _fSub.Dispose();
            _fUi.Dispose();
            _fUiBold.Dispose();
        }
        base.Dispose(disposing);
    }

    protected override void OnKeyDown(KeyEventArgs e)
    {
        base.OnKeyDown(e);
        if (e.KeyCode == Keys.Escape && !_installing)
        {
            Close();
        }
        else if (e.Control && e.KeyCode == Keys.F)
        {
            _searchBox.Focus();
            _searchBox.SelectAll();
            e.SuppressKeyPress = true;
        }
    }

    void LoadCatalog()
    {
        string path = Path.Combine(_scriptsDir, "winstall-catalog.json");
        if (!File.Exists(path)) path = @"C:\Windows\Setup\Scripts\winstall-catalog.json";
        if (!File.Exists(path)) return;

        try
        {
            Dictionary<string, object> root = MiniJson.Parse(File.ReadAllText(path, Encoding.UTF8)) as Dictionary<string, object>;
            if (root == null) return;

            object catsObj;
            if (root.TryGetValue("categories", out catsObj) && catsObj is List<object>)
            {
                foreach (object o in (List<object>)catsObj)
                {
                    string c = o as string;
                    if (!string.IsNullOrEmpty(c)) _categories.Add(c);
                }
            }

            object presetsObj;
            if (root.TryGetValue("presets", out presetsObj) && presetsObj is List<object>)
            {
                foreach (object o in (List<object>)presetsObj)
                {
                    Dictionary<string, object> pd = o as Dictionary<string, object>;
                    if (pd == null) continue;
                    CatalogPreset pr = new CatalogPreset();
                    pr.Id = Str(pd, "id");
                    pr.Name = Str(pd, "name");
                    pr.Desc = Str(pd, "desc");
                    object aObj;
                    if (pd.TryGetValue("apps", out aObj) && aObj is List<object>)
                    {
                        foreach (object ao in (List<object>)aObj)
                        {
                            string pid = ao as string;
                            if (!string.IsNullOrEmpty(pid)) pr.Apps.Add(pid);
                        }
                    }
                    if (!string.IsNullOrEmpty(pr.Name) && pr.Apps.Count > 0) _presets.Add(pr);
                }
            }

            object appsObj;
            if (root.TryGetValue("apps", out appsObj) && appsObj is List<object>)
            {
                foreach (object o in (List<object>)appsObj)
                {
                    Dictionary<string, object> ad = o as Dictionary<string, object>;
                    if (ad == null) continue;
                    string pid = Str(ad, "id");
                    if (string.IsNullOrEmpty(pid)) continue;
                    CatalogApp app = new CatalogApp();
                    app.Id = pid;
                    app.Name = Str(ad, "name");
                    if (string.IsNullOrEmpty(app.Name)) app.Name = pid;
                    app.Category = Str(ad, "cat");
                    app.Desc = Str(ad, "desc");
                    object biObj;
                    if (ad.TryGetValue("builtin", out biObj) && biObj is bool && (bool)biObj)
                        _builtin[pid] = "Built-in";
                    _catalogApps.Add(app);
                    _appById[pid] = app;
                }
            }
        }
        catch { }

        // Always mark core USB kit apps as Built-in
        string[] coreIds = new string[] {
            "Google.Chrome", "Git.Git", "voidtools.Everything", "FilesCommunity.Files",
            "Microsoft.PowerShell", "Starship.Starship", "Devolutions.UniGetUI",
            "topgrade-rs.topgrade", "Giorgiotani.Peazip", "xanderfrangos.twinkletray",
            "sxyazi.yazi", "jqlang.jq", "sharkdp.fd", "BurntSushi.ripgrep.MSVC",
            "junegunn.fzf", "ajeetdsouza.zoxide", "oschwartz10612.Poppler", "Gyan.FFmpeg"
        };
        for (int i = 0; i < coreIds.Length; i++) _builtin[coreIds[i]] = "Built-in";

        // Mark any extras baked in from profile.json as "In Auto apps"
        try
        {
            string pf = Path.Combine(_scriptsDir, "profile.json");
            if (!File.Exists(pf)) pf = @"C:\Windows\Setup\Scripts\profile.json";
            if (File.Exists(pf))
            {
                Dictionary<string, object> pdict = MiniJson.Parse(File.ReadAllText(pf, Encoding.UTF8)) as Dictionary<string, object>;
                object exObj;
                if (pdict != null && pdict.TryGetValue("extras", out exObj) && exObj is List<object>)
                {
                    foreach (object o in (List<object>)exObj)
                    {
                        string ex = (o as string ?? "").ToLowerInvariant();
                        if (ex == "obs") _builtin["OBSProject.OBSStudio"] = "In Auto apps";
                        else if (ex == "discord") _builtin["Discord.Discord"] = "In Auto apps";
                        else if (ex == "spotify") _builtin["Spotify.Spotify"] = "In Auto apps";
                        else if (ex == "steam") _builtin["Valve.Steam"] = "In Auto apps";
                        else if (ex == "hytale") _builtin["HypixelStudios.Hytale"] = "In Auto apps";
                        else if (ex == "minecraft") _builtin["PrismLauncher.PrismLauncher"] = "In Auto apps";
                        else if (ex == "yubikey") _builtin["Yubico.Authenticator"] = "In Auto apps";
                        else if (ex == "protonvpn") _builtin["Proton.ProtonVPN"] = "In Auto apps";
                    }
                }
            }
        }
        catch { }
    }

    string BuiltinLabel(string id)
    {
        string v;
        return (!string.IsNullOrEmpty(id) && _builtin.TryGetValue(id, out v)) ? v : null;
    }

    static string Str(Dictionary<string, object> d, string key)
    {
        object v;
        if (d != null && d.TryGetValue(key, out v) && v != null) return v.ToString();
        return "";
    }

    Button MakeBtn(string text, bool accent, EventHandler onClick)
    {
        Button b = new Button();
        b.Text = text;
        b.AutoSize = true;
        b.FlatStyle = FlatStyle.Flat;
        b.FlatAppearance.BorderSize = 1;
        b.FlatAppearance.BorderColor = accent ? _t.Accent : _t.Border;
        b.BackColor = accent ? _t.Accent : _t.Card;
        b.ForeColor = accent ? _t.AccentFg : _t.Fg;
        b.Font = accent ? _fUiBold : _fUi;
        b.Padding = new Padding(8, 3, 8, 3);
        b.Cursor = Cursors.Hand;
        b.TabStop = false;
        if (onClick != null) b.Click += onClick;
        return b;
    }

    void BuildLayout()
    {
        // Top header container
        Panel top = new Panel();
        top.Dock = DockStyle.Top;
        top.AutoSize = true;
        top.BackColor = _t.Panel;
        top.Padding = new Padding(16, 12, 16, 10);

        TableLayoutPanel stack = new TableLayoutPanel();
        stack.Dock = DockStyle.Top;
        stack.AutoSize = true;
        stack.ColumnCount = 1;
        stack.RowCount = 4;

        // Row 0: Title + subtitle
        Panel titleRow = new Panel();
        titleRow.Dock = DockStyle.Top;
        titleRow.Height = 46;
        Label titleLbl = new Label();
        titleLbl.Text = "Winstall App Store";
        titleLbl.Font = _fTitle;
        titleLbl.ForeColor = _t.Fg;
        titleLbl.AutoSize = true;
        titleLbl.Location = new Point(0, 0);
        Label subLbl = new Label();
        subLbl.Text = "Select multiple apps or pick a 1-click pack, then batch-install silently via winget. Supports winstall.app JSON packs.";
        subLbl.Font = _fSub;
        subLbl.ForeColor = _t.Dim;
        subLbl.AutoSize = true;
        subLbl.Location = new Point(0, 26);
        titleRow.Controls.Add(titleLbl);
        titleRow.Controls.Add(subLbl);

        // Row 1: Search bar + Winget live search + Custom ID
        TableLayoutPanel searchRow = new TableLayoutPanel();
        searchRow.Dock = DockStyle.Top;
        searchRow.Height = 36;
        searchRow.ColumnCount = 3;
        searchRow.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100f));
        searchRow.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        searchRow.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        searchRow.Margin = new Padding(0, 8, 0, 6);

        Panel searchWrap = new Panel();
        searchWrap.Dock = DockStyle.Fill;
        searchWrap.BackColor = _t.Bg;
        searchWrap.Padding = new Padding(8, 6, 8, 4);
        searchWrap.Margin = new Padding(0, 0, 8, 0);
        _searchBox = new TextBox();
        _searchBox.Dock = DockStyle.Fill;
        _searchBox.BorderStyle = BorderStyle.None;
        _searchBox.BackColor = _t.Bg;
        _searchBox.ForeColor = _t.Fg;
        _searchBox.Font = _fUi;
        _searchBox.TextChanged += delegate { RefreshGrid(); };
        _searchBox.KeyDown += delegate(object s, KeyEventArgs ke)
        {
            if (ke.KeyCode == Keys.Enter)
            {
                ke.SuppressKeyPress = true;
                RunLiveWingetSearch();
            }
        };
        searchWrap.Controls.Add(_searchBox);

        _btnSearchWinget = MakeBtn("Search Winget", false, delegate { RunLiveWingetSearch(); });
        _btnSearchWinget.Height = 32;
        _btnSearchWinget.Margin = new Padding(0, 0, 6, 0);

        _btnAddId = MakeBtn("+ Custom ID", false, delegate { AddCustomWingetId(); });
        _btnAddId.Height = 32;

        searchRow.Controls.Add(searchWrap, 0, 0);
        searchRow.Controls.Add(_btnSearchWinget, 1, 0);
        searchRow.Controls.Add(_btnAddId, 2, 0);

        // Row 2: 1-click preset packs
        _presetsBar = new FlowLayoutPanel();
        _presetsBar.Dock = DockStyle.Top;
        _presetsBar.AutoSize = true;
        _presetsBar.WrapContents = true;
        _presetsBar.Margin = new Padding(0, 2, 0, 4);

        // Row 3: Category filter pills
        _catsBar = new FlowLayoutPanel();
        _catsBar.Dock = DockStyle.Top;
        _catsBar.AutoSize = true;
        _catsBar.WrapContents = true;
        _catsBar.Margin = new Padding(0, 2, 0, 0);

        stack.Controls.Add(titleRow, 0, 0);
        stack.Controls.Add(searchRow, 0, 1);
        stack.Controls.Add(_presetsBar, 0, 2);
        stack.Controls.Add(_catsBar, 0, 3);
        top.Controls.Add(stack);

        // Bottom cart & action bar
        Panel bottom = new Panel();
        bottom.Dock = DockStyle.Bottom;
        bottom.Height = 76;
        bottom.BackColor = _t.Panel;
        bottom.Padding = new Padding(16, 10, 16, 10);

        _progress = new ProgressBar();
        _progress.Dock = DockStyle.Top;
        _progress.Height = 5;
        _progress.Visible = false;

        TableLayoutPanel botRow = new TableLayoutPanel();
        botRow.Dock = DockStyle.Fill;
        botRow.ColumnCount = 6;
        botRow.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100f));
        botRow.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        botRow.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        botRow.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        botRow.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        botRow.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
        botRow.Padding = new Padding(0, 8, 0, 0);

        _statusLbl = new Label();
        _statusLbl.Dock = DockStyle.Fill;
        _statusLbl.TextAlign = ContentAlignment.MiddleLeft;
        _statusLbl.ForeColor = _t.Sub;
        _statusLbl.Font = _fUi;
        _statusLbl.AutoEllipsis = true;

        _btnImport = MakeBtn("Import JSON", false, delegate { ImportWinstallJson(); });
        _btnExport = MakeBtn("Export JSON", false, delegate { ExportWinstallJson(); });
        _btnCopy = MakeBtn("Copy Script", false, delegate { CopyWingetScript(); });
        _btnClear = MakeBtn("Clear", false, delegate { ClearSelected(); });
        _btnInstall = MakeBtn("Install Selected (0)", true, delegate { OnInstallButtonClick(); });

        _btnImport.Margin = new Padding(6, 4, 0, 4);
        _btnExport.Margin = new Padding(6, 4, 0, 4);
        _btnCopy.Margin = new Padding(6, 4, 0, 4);
        _btnClear.Margin = new Padding(6, 4, 0, 4);
        _btnInstall.Margin = new Padding(10, 4, 0, 4);

        botRow.Controls.Add(_statusLbl, 0, 0);
        botRow.Controls.Add(_btnImport, 1, 0);
        botRow.Controls.Add(_btnExport, 2, 0);
        botRow.Controls.Add(_btnCopy, 3, 0);
        botRow.Controls.Add(_btnClear, 4, 0);
        botRow.Controls.Add(_btnInstall, 5, 0);

        bottom.Controls.Add(botRow);
        bottom.Controls.Add(_progress);

        // Main custom-painted card grid
        _grid = new AppGridCanvas(
            _t,
            delegate(string id) { return IsSelected(id); },
            delegate(string id) { return _installed.Contains(id); },
            delegate(string id) { return BuiltinLabel(id); },
            delegate(CatalogApp app) { ToggleApp(app); });
        _grid.Dock = DockStyle.Fill;

        // Dock order matters in WinForms: Fill first, then Top/Bottom
        Controls.Add(_grid);
        Controls.Add(top);
        Controls.Add(bottom);
    }

    static void ClearFlowPanel(FlowLayoutPanel panel)
    {
        panel.SuspendLayout();
        while (panel.Controls.Count > 0)
        {
            Control c = panel.Controls[panel.Controls.Count - 1];
            panel.Controls.RemoveAt(panel.Controls.Count - 1);
            c.Dispose();
        }
        panel.ResumeLayout();
    }

    void RebuildPresetsBar()
    {
        ClearFlowPanel(_presetsBar);
        _presetsBar.SuspendLayout();
        Label lbl = new Label();
        lbl.Text = "Packs:";
        lbl.ForeColor = _t.Dim;
        lbl.Font = _fUiBold;
        lbl.AutoSize = true;
        lbl.Margin = new Padding(0, 6, 8, 2);
        _presetsBar.Controls.Add(lbl);

        foreach (CatalogPreset pr in _presets)
        {
            CatalogPreset capture = pr;
            int pickable = 0;
            bool allOn = true;
            for (int i = 0; i < pr.Apps.Count; i++)
            {
                if (BuiltinLabel(pr.Apps[i]) != null) continue;
                pickable++;
                if (!IsSelected(pr.Apps[i])) { allOn = false; }
            }
            if (pickable == 0) allOn = false;
            string txt = string.Format("{0}{1} ({2})", allOn ? "\u2713 " : "+ ", pr.Name, pickable);
            Button b = MakeBtn(txt, false, delegate { TogglePreset(capture); });
            b.Enabled = pickable > 0;
            b.Height = 28;
            b.Margin = new Padding(0, 2, 6, 2);
            if (allOn)
            {
                b.ForeColor = _t.Ok;
                b.FlatAppearance.BorderColor = _t.Ok;
            }
            _presetsBar.Controls.Add(b);
        }
        _presetsBar.ResumeLayout();
    }

    void RebuildCatsBar()
    {
        ClearFlowPanel(_catsBar);
        _catsBar.SuspendLayout();
        List<string> cats = new List<string>();
        cats.Add("All");
        cats.Add("Selected");
        for (int i = 0; i < _categories.Count; i++) cats.Add(_categories[i]);
        if (_liveResults.Count > 0) cats.Add("Search Results");

        foreach (string c in cats)
        {
            string catKey = c;
            string label = c == "Selected" ? string.Format("Selected ({0})", _selected.Count)
                         : (c == "Search Results" ? string.Format("Winget Results ({0})", _liveResults.Count) : c);
            bool on = string.Equals(_activeCat, catKey, StringComparison.OrdinalIgnoreCase);
            Button b = MakeBtn(label, on, delegate
            {
                _activeCat = catKey;
                RebuildCatsBar();
                RefreshGrid();
            });
            b.Height = 27;
            b.Margin = new Padding(0, 2, 6, 2);
            _catsBar.Controls.Add(b);
        }
        _catsBar.ResumeLayout();
    }

    bool IsSelected(string id)
    {
        for (int i = 0; i < _selected.Count; i++)
            if (string.Equals(_selected[i], id, StringComparison.OrdinalIgnoreCase)) return true;
        return false;
    }

    void ToggleApp(CatalogApp app)
    {
        if (_installing || app == null || BuiltinLabel(app.Id) != null) return;
        for (int i = 0; i < _selected.Count; i++)
        {
            if (string.Equals(_selected[i], app.Id, StringComparison.OrdinalIgnoreCase))
            {
                _selected.RemoveAt(i);
                RebuildPresetsBar();
                RebuildCatsBar();
                if (_activeCat == "Selected") RefreshGrid();
                UpdateCartBar();
                return;
            }
        }
        _selected.Add(app.Id);
        if (!_appById.ContainsKey(app.Id)) _appById[app.Id] = app;
        RebuildPresetsBar();
        RebuildCatsBar();
        UpdateCartBar();
    }

    void TogglePreset(CatalogPreset pr)
    {
        if (_installing) return;
        List<string> pickable = new List<string>();
        for (int i = 0; i < pr.Apps.Count; i++)
            if (BuiltinLabel(pr.Apps[i]) == null) pickable.Add(pr.Apps[i]);
        if (pickable.Count == 0) return;

        bool allOn = true;
        for (int i = 0; i < pickable.Count; i++)
            if (!IsSelected(pickable[i])) { allOn = false; break; }

        if (allOn)
        {
            for (int i = 0; i < pickable.Count; i++)
            {
                string pid = pickable[i];
                for (int j = _selected.Count - 1; j >= 0; j--)
                    if (string.Equals(_selected[j], pid, StringComparison.OrdinalIgnoreCase)) _selected.RemoveAt(j);
            }
        }
        else
        {
            for (int i = 0; i < pickable.Count; i++)
                if (!IsSelected(pickable[i])) _selected.Add(pickable[i]);
        }
        RebuildPresetsBar();
        RebuildCatsBar();
        RefreshGrid();
        UpdateCartBar();
    }

    void RefreshGrid()
    {
        string q = (_searchBox != null ? _searchBox.Text : "").Trim().ToLowerInvariant();
        List<CatalogApp> list = new List<CatalogApp>();

        if (_activeCat == "Selected")
        {
            for (int i = 0; i < _selected.Count; i++)
            {
                CatalogApp a;
                if (_appById.TryGetValue(_selected[i], out a))
                    list.Add(a);
                else
                {
                    CatalogApp custom = new CatalogApp();
                    custom.Id = _selected[i];
                    custom.Name = _selected[i];
                    custom.Category = "Custom";
                    custom.Desc = "Queued winget package";
                    list.Add(custom);
                }
            }
        }
        else if (_activeCat == "Search Results")
        {
            list.AddRange(_liveResults);
        }
        else
        {
            for (int i = 0; i < _catalogApps.Count; i++)
            {
                CatalogApp a = _catalogApps[i];
                if (_activeCat == "All" || string.Equals(a.Category, _activeCat, StringComparison.OrdinalIgnoreCase))
                    list.Add(a);
            }
            if (_liveResults.Count > 0 && _activeCat == "All")
            {
                for (int i = 0; i < _liveResults.Count; i++)
                {
                    if (!_appById.ContainsKey(_liveResults[i].Id))
                        list.Add(_liveResults[i]);
                }
            }
        }

        if (q.Length > 0 && _activeCat != "Search Results")
        {
            List<CatalogApp> filtered = new List<CatalogApp>();
            for (int i = 0; i < list.Count; i++)
            {
                CatalogApp a = list[i];
                if (a.Name.ToLowerInvariant().Contains(q)
                    || a.Id.ToLowerInvariant().Contains(q)
                    || (a.Desc ?? "").ToLowerInvariant().Contains(q)
                    || (a.Category ?? "").ToLowerInvariant().Contains(q))
                {
                    filtered.Add(a);
                }
            }
            list = filtered;
        }

        _grid.SetItems(list);
    }

    void UpdateCartBar()
    {
        int n = _selected.Count;
        if (!_installing)
        {
            _statusLbl.Text = n == 0
                ? "Click any app card or 1-click pack to queue apps for silent winget install."
                : string.Format("{0} app{1} queued \u2014 ready for silent winget batch install.", n, n == 1 ? "" : "s");
            _btnInstall.Text = string.Format("Install Selected ({0})", n);
            _btnInstall.Enabled = n > 0;
            _btnExport.Enabled = n > 0;
            _btnCopy.Enabled = n > 0;
            _btnClear.Enabled = n > 0;
            _btnImport.Enabled = true;
            _btnSearchWinget.Enabled = true;
            _btnAddId.Enabled = true;
        }
    }

    void ClearSelected()
    {
        if (_installing || _selected.Count == 0) return;
        _selected.Clear();
        RebuildPresetsBar();
        RebuildCatsBar();
        RefreshGrid();
        UpdateCartBar();
    }

    void AddCustomWingetId()
    {
        if (_installing) return;
        string initial = _searchBox.Text.Trim();
        string pid = PromptInput("Add Custom Winget Package ID", "Enter exact winget ID (e.g. Mozilla.Firefox or Valve.Steam):",
            Regex.IsMatch(initial, @"^[A-Za-z0-9][\w.+-]*\.[\w.+-]+$") ? initial : "");
        if (string.IsNullOrEmpty(pid)) return;
        pid = pid.Trim();
        if (!Regex.IsMatch(pid, @"^[A-Za-z0-9][\w.+-]*\.[\w.+-]+$"))
        {
            _statusLbl.Text = "Invalid winget ID format. Expected Vendor.AppName (e.g. Valve.Steam).";
            return;
        }
        if (!_appById.ContainsKey(pid))
        {
            CatalogApp a = new CatalogApp();
            a.Id = pid;
            a.Name = pid;
            a.Category = "Custom";
            a.Desc = "Custom winget package ID";
            _appById[pid] = a;
            _catalogApps.Insert(0, a);
        }
        if (!IsSelected(pid)) _selected.Add(pid);
        RebuildPresetsBar();
        RebuildCatsBar();
        RefreshGrid();
        UpdateCartBar();
    }

    string PromptInput(string title, string prompt, string defaultVal)
    {
        using (Form f = new Form())
        {
            f.Text = title;
            f.StartPosition = FormStartPosition.CenterParent;
            f.FormBorderStyle = FormBorderStyle.FixedDialog;
            f.MaximizeBox = false;
            f.MinimizeBox = false;
            f.Size = new Size(440, 155);
            f.BackColor = _t.Bg;
            f.ForeColor = _t.Fg;
            f.Font = _fUi;

            Label l = new Label();
            l.Text = prompt;
            l.Location = new Point(14, 14);
            l.AutoSize = true;

            TextBox tb = new TextBox();
            tb.Text = defaultVal;
            tb.Location = new Point(14, 42);
            tb.Width = 396;
            tb.BackColor = _t.Card;
            tb.ForeColor = _t.Fg;
            tb.BorderStyle = BorderStyle.FixedSingle;

            Button ok = MakeBtn("Add", true, delegate { f.DialogResult = DialogResult.OK; f.Close(); });
            ok.Location = new Point(320, 78);
            ok.Width = 90;
            Button cancel = MakeBtn("Cancel", false, delegate { f.DialogResult = DialogResult.Cancel; f.Close(); });
            cancel.Location = new Point(222, 78);
            cancel.Width = 90;

            f.AcceptButton = ok;
            f.CancelButton = cancel;
            f.Controls.Add(l);
            f.Controls.Add(tb);
            f.Controls.Add(ok);
            f.Controls.Add(cancel);
            return f.ShowDialog(this) == DialogResult.OK ? tb.Text : null;
        }
    }

    void RunLiveWingetSearch()
    {
        if (_installing) return;
        string q = _searchBox.Text.Trim();
        if (q.Length < 2)
        {
            _statusLbl.Text = "Type at least 2 characters to search the full Microsoft winget repository.";
            return;
        }

        // If exact winget ID, offer it immediately too
        _btnSearchWinget.Enabled = false;
        _statusLbl.Text = string.Format("Searching full winget repository for \"{0}\"...", q);

        ThreadPool.QueueUserWorkItem(delegate
        {
            List<CatalogApp> found = new List<CatalogApp>();
            string err = null;
            try
            {
                ProcessStartInfo psi = new ProcessStartInfo();
                psi.FileName = "winget.exe";
                psi.Arguments = string.Format("search \"{0}\" --source winget --accept-source-agreements -n 25", q.Replace("\"", ""));
                psi.UseShellExecute = false;
                psi.CreateNoWindow = true;
                psi.RedirectStandardOutput = true;
                psi.StandardOutputEncoding = Encoding.UTF8;
                using (Process p = Process.Start(psi))
                {
                    string stdout = p.StandardOutput.ReadToEnd();
                    p.WaitForExit(20000);
                    string[] lines = stdout.Split(new char[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries);
                    bool pastHeader = false;
                    foreach (string raw in lines)
                    {
                        string line = raw.Trim();
                        if (line.StartsWith("---")) { pastHeader = true; continue; }
                        if (!pastHeader || line.Length < 4) continue;
                        Match m = Regex.Match(line, @"^(.+?)\s{2,}([A-Za-z0-9][\w.+-]*\.[\w.+-]+)\s+([^\s]+)");
                        if (m.Success)
                        {
                            CatalogApp a = new CatalogApp();
                            a.Name = m.Groups[1].Value.Trim();
                            a.Id = m.Groups[2].Value.Trim();
                            a.Category = "Winget";
                            a.Desc = "Version " + m.Groups[3].Value.Trim() + " (live winget search)";
                            a.FromLiveSearch = true;
                            found.Add(a);
                        }
                    }
                }
            }
            catch (Exception ex)
            {
                err = ex.Message;
            }

            if (found.Count == 0 && Regex.IsMatch(q, @"^[A-Za-z0-9][\w.+-]*\.[\w.+-]+$"))
            {
                CatalogApp exact = new CatalogApp();
                exact.Id = q;
                exact.Name = q;
                exact.Category = "Winget";
                exact.Desc = "Exact winget package ID";
                exact.FromLiveSearch = true;
                found.Add(exact);
            }

            if (!IsDisposed && IsHandleCreated)
            {
                BeginInvoke((Action)delegate
                {
                    _btnSearchWinget.Enabled = true;
                    _liveResults.Clear();
                    _liveResults.AddRange(found);
                    for (int i = 0; i < found.Count; i++)
                        if (!_appById.ContainsKey(found[i].Id)) _appById[found[i].Id] = found[i];

                    if (err != null)
                        _statusLbl.Text = "Winget search error: " + err;
                    else if (found.Count == 0)
                        _statusLbl.Text = string.Format("No winget packages found for \"{0}\".", q);
                    else
                    {
                        _activeCat = "Search Results";
                        _statusLbl.Text = string.Format("Found {0} winget packages for \"{1}\". Click any card to select.", found.Count, q);
                    }
                    RebuildCatsBar();
                    RefreshGrid();
                });
            }
        });
    }

    void ImportWinstallJson()
    {
        if (_installing) return;
        using (OpenFileDialog dlg = new OpenFileDialog())
        {
            dlg.Title = "Import winstall.app JSON pack";
            dlg.Filter = "Winstall JSON (*.json)|*.json|All files (*.*)|*.*";
            if (dlg.ShowDialog(this) != DialogResult.OK) return;
            try
            {
                object parsed = MiniJson.Parse(File.ReadAllText(dlg.FileName, Encoding.UTF8));
                List<object> arr = parsed as List<object>;
                if (arr == null && parsed is Dictionary<string, object>)
                {
                    Dictionary<string, object> dict = (Dictionary<string, object>)parsed;
                    object appsObj;
                    if (dict.TryGetValue("apps", out appsObj) || dict.TryGetValue("packages", out appsObj))
                        arr = appsObj as List<object>;
                }
                if (arr == null)
                {
                    _statusLbl.Text = "No apps list found in JSON file.";
                    return;
                }
                int added = 0;
                for (int i = 0; i < arr.Count; i++)
                {
                    string pid = "";
                    string name = "";
                    if (arr[i] is string) pid = ((string)arr[i]).Trim();
                    else if (arr[i] is Dictionary<string, object>)
                    {
                        Dictionary<string, object> item = (Dictionary<string, object>)arr[i];
                        pid = Str(item, "_id");
                        if (string.IsNullOrEmpty(pid)) pid = Str(item, "id");
                        if (string.IsNullOrEmpty(pid)) pid = Str(item, "PackageIdentifier");
                        name = Str(item, "name");
                    }
                    if (!Regex.IsMatch(pid, @"^[A-Za-z0-9][\w.+-]*\.[\w.+-]+$")) continue;
                    if (BuiltinLabel(pid) != null) continue;
                    if (!_appById.ContainsKey(pid))
                    {
                        CatalogApp a = new CatalogApp();
                        a.Id = pid;
                        a.Name = string.IsNullOrEmpty(name) ? pid : name;
                        a.Category = "Imported";
                        a.Desc = "Imported from winstall JSON pack";
                        _appById[pid] = a;
                    }
                    if (!IsSelected(pid))
                    {
                        _selected.Add(pid);
                        added++;
                    }
                }
                RebuildPresetsBar();
                RebuildCatsBar();
                RefreshGrid();
                UpdateCartBar();
                _statusLbl.Text = string.Format("Imported +{0} app{1} from {2} ({3} total queued).",
                    added, added == 1 ? "" : "s", Path.GetFileName(dlg.FileName), _selected.Count);
            }
            catch (Exception ex)
            {
                _statusLbl.Text = "Import failed: " + ex.Message;
            }
        }
    }

    void ExportWinstallJson()
    {
        if (_selected.Count == 0) return;
        using (SaveFileDialog dlg = new SaveFileDialog())
        {
            dlg.Title = "Export winstall.app JSON pack";
            dlg.FileName = "winstall-pack.json";
            dlg.Filter = "Winstall JSON (*.json)|*.json";
            if (dlg.ShowDialog(this) != DialogResult.OK) return;
            try
            {
                StringBuilder sb = new StringBuilder();
                sb.AppendLine("{");
                sb.AppendLine("  \"name\": \"Win11 Magic Install Pack\",");
                sb.AppendLine("  \"apps\": [");
                for (int i = 0; i < _selected.Count; i++)
                {
                    string pid = _selected[i];
                    CatalogApp a;
                    string nm = _appById.TryGetValue(pid, out a) ? a.Name : pid;
                    sb.AppendFormat("    {{ \"_id\": \"{0}\", \"name\": \"{1}\" }}{2}\r\n",
                        MiniJson.Escape(pid), MiniJson.Escape(nm), i + 1 < _selected.Count ? "," : "");
                }
                sb.AppendLine("  ]");
                sb.AppendLine("}");
                File.WriteAllText(dlg.FileName, sb.ToString(), new UTF8Encoding(false));
                _statusLbl.Text = string.Format("Exported {0} apps to {1}.", _selected.Count, Path.GetFileName(dlg.FileName));
            }
            catch (Exception ex)
            {
                _statusLbl.Text = "Export failed: " + ex.Message;
            }
        }
    }

    void CopyWingetScript()
    {
        if (_selected.Count == 0) return;
        List<string> parts = new List<string>();
        for (int i = 0; i < _selected.Count; i++)
        {
            parts.Add(string.Format("winget install --id \"{0}\" --exact --silent --accept-package-agreements --accept-source-agreements", _selected[i]));
        }
        try
        {
            Clipboard.SetText(string.Join(" && ", parts.ToArray()));
            _statusLbl.Text = string.Format("Copied winstall-style winget command for {0} apps to clipboard.", _selected.Count);
        }
        catch (Exception ex)
        {
            _statusLbl.Text = "Could not copy to clipboard: " + ex.Message;
        }
    }

    void OnInstallButtonClick()
    {
        if (_installing)
        {
            _cancelRequested = true;
            _statusLbl.Text = "Cancelling after current package...";
            _btnInstall.Enabled = false;
            return;
        }
        if (_selected.Count == 0) return;

        List<string> queue = new List<string>(_selected);
        _installing = true;
        _cancelRequested = false;
        _progress.Visible = true;
        _progress.Maximum = queue.Count;
        _progress.Value = 0;
        _btnImport.Enabled = false;
        _btnExport.Enabled = false;
        _btnCopy.Enabled = false;
        _btnClear.Enabled = false;
        _btnSearchWinget.Enabled = false;
        _btnAddId.Enabled = false;
        _btnInstall.Text = "Cancel";
        _btnInstall.BackColor = _t.Danger;
        _btnInstall.ForeColor = Color.White;

        ThreadPool.QueueUserWorkItem(delegate
        {
            int okCount = 0;
            int failCount = 0;
            for (int i = 0; i < queue.Count; i++)
            {
                if (_cancelRequested) break;
                string pid = queue[i];
                CatalogApp a;
                string label = _appById.TryGetValue(pid, out a) ? a.Name : pid;

                int idxCapture = i;
                Ui(delegate
                {
                    _statusLbl.Text = string.Format("Installing {0}/{1}: {2} ({3})...", idxCapture + 1, queue.Count, label, pid);
                    _progress.Value = idxCapture;
                });

                int exitCode = RunWingetInstall(pid);
                // Retry once if another Windows Installer (MSI) transaction was busy
                if (exitCode == 1618 || exitCode == -1978334974)
                {
                    Thread.Sleep(4000);
                    if (!_cancelRequested) exitCode = RunWingetInstall(pid);
                }

                // 0 = installed, -1978335189 = already installed / no newer version
                if (exitCode == 0 || exitCode == -1978335189)
                {
                    okCount++;
                    Ui(delegate
                    {
                        _installed.Add(pid);
                        for (int j = _selected.Count - 1; j >= 0; j--)
                            if (string.Equals(_selected[j], pid, StringComparison.OrdinalIgnoreCase)) _selected.RemoveAt(j);
                        _grid.Invalidate();
                    });
                }
                else
                {
                    failCount++;
                }

                int doneCount = i + 1;
                Ui(delegate { _progress.Value = doneCount; });
            }

            Ui(delegate
            {
                _installing = false;
                _progress.Visible = false;
                _btnInstall.BackColor = _t.Accent;
                _btnInstall.ForeColor = _t.AccentFg;
                RebuildPresetsBar();
                RebuildCatsBar();
                RefreshGrid();
                UpdateCartBar();
                if (_cancelRequested)
                    _statusLbl.Text = string.Format("Cancelled. Installed {0}, failed {1}.", okCount, failCount);
                else if (failCount == 0)
                    _statusLbl.Text = string.Format("Done! Installed {0} app{1} via winget.", okCount, okCount == 1 ? "" : "s");
                else
                    _statusLbl.Text = string.Format("Finished: {0} installed, {1} failed (still selected so you can retry).", okCount, failCount);
            });
        });
    }

    static int RunWingetInstall(string pid)
    {
        try
        {
            ProcessStartInfo psi = new ProcessStartInfo();
            psi.FileName = "winget.exe";
            psi.Arguments = string.Format("install --id \"{0}\" --exact --silent --accept-package-agreements --accept-source-agreements --disable-interactivity", pid);
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            using (Process p = Process.Start(psi))
            {
                p.WaitForExit(600000); // 10 min safety cap per package
                if (!p.HasExited)
                {
                    try { p.Kill(); } catch { }
                    return -1;
                }
                return p.ExitCode;
            }
        }
        catch
        {
            return -1;
        }
    }

    void Ui(Action a)
    {
        if (!IsDisposed && IsHandleCreated)
        {
            try { BeginInvoke(a); } catch { }
        }
    }
}
