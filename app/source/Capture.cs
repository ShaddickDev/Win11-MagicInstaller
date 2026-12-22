// Capture.cs - native 0-MB-idle screenshot, annotation, pin-to-screen, OCR & color picker tool.
// Compiled on the PC by Build-Tools.ps1 into "Win11 Magic Install Capture.exe" (strictly C# 5).
// Modes:
//   --region (default)  Frozen multi-monitor region/window capture with inline annotation bar
//   --screen            Instant active-monitor capture (copy + save PNG + preview toast)
//   --window            Instant active-window capture (copy + save PNG + preview toast)
//   --color             Magnifier eyedropper -> copies #RRGGBB hex to clipboard
//   --ocr               Select region -> Windows built-in OCR -> copies text to clipboard
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Forms;

static class CaptureProgram
{
    [DllImport("user32.dll")] static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] static extern bool SetProcessDpiAwarenessContext(IntPtr ctx);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr hWnd, out RECT r);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr hwnd, int attr, out RECT r, int size);

    [StructLayout(LayoutKind.Sequential)]
    public struct RECT { public int Left, Top, Right, Bottom; }

    public static Rectangle GetAccurateWindowRect(IntPtr hwnd)
    {
        RECT r;
        if (DwmGetWindowAttribute(hwnd, 9, out r, Marshal.SizeOf(typeof(RECT))) == 0 && r.Right > r.Left && r.Bottom > r.Top)
            return Rectangle.FromLTRB(r.Left, r.Top, r.Right, r.Bottom);
        if (GetWindowRect(hwnd, out r) && r.Right > r.Left && r.Bottom > r.Top)
            return Rectangle.FromLTRB(r.Left, r.Top, r.Right, r.Bottom);
        return Rectangle.Empty;
    }

    public static Bitmap CaptureBounds(Rectangle rect)
    {
        if (rect.Width <= 0 || rect.Height <= 0) return null;
        Bitmap bmp = new Bitmap(rect.Width, rect.Height, PixelFormat.Format32bppArgb);
        using (Graphics g = Graphics.FromImage(bmp))
        {
            g.CopyFromScreen(rect.Left, rect.Top, 0, 0, rect.Size, CopyPixelOperation.SourceCopy);
        }
        return bmp;
    }

    public static string SavePng(Bitmap bmp, string prefix)
    {
        string pics = Environment.GetFolderPath(Environment.SpecialFolder.MyPictures);
        string dir = Path.Combine(string.IsNullOrEmpty(pics) ? Environment.GetFolderPath(Environment.SpecialFolder.UserProfile) : pics, "Screenshots");
        try { Directory.CreateDirectory(dir); } catch { }
        string name = string.Format("{0}_{1:yyyy-MM-dd_HH-mm-ss}.png", prefix, DateTime.Now);
        string path = Path.Combine(dir, name);
        int suffix = 1;
        while (File.Exists(path) && suffix < 100)
        {
            path = Path.Combine(dir, string.Format("{0}_{1:yyyy-MM-dd_HH-mm-ss}_{2}.png", prefix, DateTime.Now, suffix++));
        }
        bmp.Save(path, ImageFormat.Png);
        return path;
    }

    public static void CopyBitmapSafe(Bitmap bmp)
    {
        if (bmp == null) return;
        for (int i = 0; i < 4; i++)
        {
            try
            {
                Clipboard.SetImage(bmp);
                return;
            }
            catch { Thread.Sleep(40); }
        }
    }

    public static void CopyTextSafe(string text)
    {
        if (string.IsNullOrEmpty(text)) return;
        for (int i = 0; i < 4; i++)
        {
            try
            {
                Clipboard.SetText(text);
                return;
            }
            catch { Thread.Sleep(40); }
        }
    }

    public static string RunWindowsOcr(Bitmap bmp)
    {
        if (bmp == null) return "";
        string tmpImg = Path.Combine(Path.GetTempPath(), "w11m-ocr-" + Guid.NewGuid().ToString("N") + ".png");
        try
        {
            bmp.Save(tmpImg, ImageFormat.Png);
            string ps =
                "$ErrorActionPreference='Stop';" +
                "Add-Type -AssemblyName System.Runtime.WindowsRuntime;" +
                "$asTaskGeneric = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0];" +
                "function Await($op, $rt) { $t = $asTaskGeneric.MakeGenericMethod($rt).Invoke($null, @($op)); $t.Wait(); return $t.Result };" +
                "[void][Windows.Storage.StorageFile,Windows.Storage,ContentType=WindowsRuntime];" +
                "[void][Windows.Graphics.Imaging.BitmapDecoder,Windows.Graphics.Imaging,ContentType=WindowsRuntime];" +
                "[void][Windows.Media.Ocr.OcrEngine,Windows.Media.Ocr,ContentType=WindowsRuntime];" +
                "$file = Await ([Windows.Storage.StorageFile]::GetFileFromPathAsync('" + tmpImg.Replace("'", "''") + "')) ([Windows.Storage.StorageFile]);" +
                "$stream = Await ($file.OpenAsync([Windows.Storage.FileAccessMode]::Read)) ([Windows.Storage.Streams.IRandomAccessStream]);" +
                "$dec = Await ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($stream)) ([Windows.Graphics.Imaging.BitmapDecoder]);" +
                "$sbmp = Await ($dec.GetSoftwareBitmapAsync()) ([Windows.Graphics.Imaging.SoftwareBitmap]);" +
                "$eng = [Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages();" +
                "if (-not $eng) { $eng = [Windows.Media.Ocr.OcrEngine]::TryCreateFromLanguage([Windows.Globalization.Language]::new('en-US')) };" +
                "$res = Await ($eng.RecognizeAsync($sbmp)) ([Windows.Media.Ocr.OcrResult]);" +
                "($res.Lines | ForEach-Object { $_.Text }) -join \"`r`n\"";

            ProcessStartInfo psi = new ProcessStartInfo();
            psi.FileName = "powershell.exe";
            psi.Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -Command \"" + ps.Replace("\"", "\\\"") + "\"";
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.RedirectStandardOutput = true;
            psi.StandardOutputEncoding = Encoding.UTF8;
            using (Process p = Process.Start(psi))
            {
                string text = p.StandardOutput.ReadToEnd();
                p.WaitForExit(15000);
                return (text ?? "").Trim();
            }
        }
        catch
        {
            return "";
        }
        finally
        {
            try { if (File.Exists(tmpImg)) File.Delete(tmpImg); } catch { }
        }
    }

    [STAThread]
    static void Main(string[] args)
    {
        try { SetProcessDpiAwarenessContext((IntPtr)(-4)); }
        catch { try { SetProcessDPIAware(); } catch { } }
        Application.EnableVisualStyles();
        try { Application.SetCompatibleTextRenderingDefault(false); } catch (InvalidOperationException) { }    // already set: running inside Ready.cs

        string mode = "region";
        string pinFile = null;
        for (int i = 0; i < args.Length; i++)
        {
            string a = args[i].Trim().ToLowerInvariant();
            if (a == "--screen" || a == "-printscreen" || a == "screen") mode = "screen";
            else if (a == "--window" || a == "-activewindow" || a == "window") mode = "window";
            else if (a == "--color" || a == "--picker" || a == "color") mode = "color";
            else if (a == "--ocr" || a == "ocr") mode = "ocr";
            else if (a == "--pin" && i + 1 < args.Length) { mode = "pin"; pinFile = args[++i]; }
            else if (a == "--region" || a == "-rectangleregion" || a == "region") mode = "region";
        }

        string dir = Path.GetDirectoryName(Application.ExecutablePath);
        CapTheme theme = CapTheme.Load(dir);

        // Pin mode allows unlimited floating screenshots without blocking new captures
        if (mode == "pin" && !string.IsNullOrEmpty(pinFile) && File.Exists(pinFile))
        {
            try
            {
                using (FileStream fs = new FileStream(pinFile, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                using (Image img = Image.FromStream(fs))
                {
                    Bitmap copy = new Bitmap(img);
                    Application.Run(new PinForm(copy, theme));
                }
            }
            catch { }
            finally
            {
                try { if (pinFile.StartsWith(Path.GetTempPath(), StringComparison.OrdinalIgnoreCase)) File.Delete(pinFile); } catch { }
            }
            return;
        }

        // Prevent stacking two interactive overlays at once
        ToastForm result = null;
        bool fresh;
        using (Mutex m = new Mutex(true, "Local\\Win11MagicCaptureOverlay", out fresh))
        {
            if (!fresh && (mode == "region" || mode == "color" || mode == "ocr")) return;

            if (mode == "screen")
            {
                Screen scr = Screen.FromPoint(Cursor.Position);
                using (Bitmap bmp = CaptureBounds(scr.Bounds))
                {
                    if (bmp == null) return;
                    CopyBitmapSafe(bmp);
                    string saved = SavePng(bmp, "Screenshot");
                    ShowToast(theme, bmp, "Screenshot copied & saved", Path.GetFileName(saved), saved);
                }
                return;
            }

            if (mode == "window")
            {
                IntPtr fg = GetForegroundWindow();
                Rectangle wr = fg != IntPtr.Zero ? GetAccurateWindowRect(fg) : Screen.FromPoint(Cursor.Position).Bounds;
                if (wr.Width < 16 || wr.Height < 16) wr = Screen.FromPoint(Cursor.Position).Bounds;
                Rectangle clamped = Rectangle.Intersect(wr, SystemInformation.VirtualScreen);
                if (clamped.Width < 4 || clamped.Height < 4) clamped = Screen.FromPoint(Cursor.Position).Bounds;
                using (Bitmap bmp = CaptureBounds(clamped))
                {
                    if (bmp == null) return;
                    CopyBitmapSafe(bmp);
                    string saved = SavePng(bmp, "Window");
                    ShowToast(theme, bmp, "Window copied & saved", Path.GetFileName(saved), saved);
                }
                return;
            }

            // Capture virtual desktop BEFORE showing overlay so screen is frozen cleanly
            Rectangle vs = SystemInformation.VirtualScreen;
            Bitmap frozen = CaptureBounds(vs);
            if (frozen == null) return;

            using (CaptureOverlayForm overlay = new CaptureOverlayForm(frozen, vs, theme, mode))
            {
                Application.Run(overlay);
                result = overlay.Result;
            }
        }
        // Only now: a second message loop inside the overlay's own one is not allowed. The lock is free again too, so
        // the next screenshot doesn't have to wait for this pop-up to go away.
        if (result != null) using (result) Application.Run(result);
    }

    public static void SpawnPin(Bitmap bmp)
    {
        if (bmp == null) return;
        string tmp = Path.Combine(Path.GetTempPath(), "w11m-pin-" + Guid.NewGuid().ToString("N") + ".png");
        try
        {
            bmp.Save(tmp, ImageFormat.Png);
            ProcessStartInfo psi = new ProcessStartInfo();
            psi.FileName = Path.Combine(Path.GetDirectoryName(Application.ExecutablePath), "Win11 Magic Install Capture.exe");
            if (!File.Exists(psi.FileName)) psi.FileName = Application.ExecutablePath;
            psi.Arguments = "--pin \"" + tmp + "\"";
            psi.UseShellExecute = false;
            Process.Start(psi);
        }
        catch { }
    }

    public static void ShowToast(CapTheme theme, Bitmap preview, string title, string subtitle, string filePath)
    {
        using (ToastForm toast = new ToastForm(theme, preview, title, subtitle, filePath))
        {
            Application.Run(toast);
        }
    }
}

sealed class CapTheme
{
    public Color Bg = Color.FromArgb(46, 52, 64);
    public Color Card = Color.FromArgb(59, 66, 82);
    public Color Hover = Color.FromArgb(67, 76, 94);
    public Color Border = Color.FromArgb(76, 86, 106);
    public Color Fg = Color.FromArgb(236, 239, 244);
    public Color Sub = Color.FromArgb(148, 163, 184);
    public Color Accent = Color.FromArgb(136, 192, 208);
    public Color AccentFg = Color.FromArgb(30, 34, 42);
    public Color Red = Color.FromArgb(191, 97, 106);
    public Color Yellow = Color.FromArgb(235, 203, 139);
    public Color Green = Color.FromArgb(163, 190, 140);

    static Color Hex(string h) { return Color.FromArgb(Convert.ToInt32(h, 16) | unchecked((int)0xFF000000)); }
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

    public static CapTheme Load(string scriptsDir)
    {
        CapTheme t = new CapTheme();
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
            string tf = Path.Combine(scriptsDir ?? @"C:\Windows\Setup\Scripts", "themes.json");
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
                    t.Red = PickHex(block.Groups[1].Value, "color1") ?? t.Red;
                    t.Green = PickHex(block.Groups[1].Value, "color2") ?? t.Green;
                    t.Yellow = PickHex(block.Groups[1].Value, "color3") ?? t.Yellow;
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

        t.Card = Mix(t.Bg, t.Fg, 0.08);
        t.Hover = Mix(t.Bg, t.Fg, 0.16);
        t.Border = Mix(t.Bg, t.Fg, 0.22);
        t.Sub = Mix(t.Bg, t.Fg, 0.68);
        int lum = (t.Accent.R * 299 + t.Accent.G * 587 + t.Accent.B * 114) / 1000;
        t.AccentFg = lum > 135 ? Color.FromArgb(30, 34, 42) : Color.White;
        return t;
    }
}

enum DrawTool { Select, Arrow, Rect, Pen, Highlight, Step, Blur, Text }

sealed class Annotation
{
    public DrawTool Tool;
    public Color Color;
    public Point Start;
    public Point End;
    public List<Point> Points = new List<Point>();
    public int StepNum;
    public string Text;
}

sealed class CaptureOverlayForm : Form
{
    delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumWindowsProc lpEnumFunc, IntPtr lParam);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] static extern bool IsIconic(IntPtr hWnd);
    [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr hWnd, int nIndex);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(IntPtr hwnd, int attr, out int val, int size);

    readonly Bitmap _frozen;
    readonly Rectangle _vs;
    readonly CapTheme _t;
    readonly string _mode;
    readonly List<Rectangle> _windowRects = new List<Rectangle>();
    readonly List<Annotation> _annots = new List<Annotation>();

    Rectangle _sel = Rectangle.Empty;
    Rectangle _hoverWin = Rectangle.Empty;
    bool _selecting = false;
    bool _drawing = false;
    bool _movingSel = false;
    int _resizeHandle = -1; // 0..7: TL, T, TR, R, BR, B, BL, L
    Rectangle _selBeforeDrag = Rectangle.Empty;
    Point _dragOrigin = Point.Empty;
    Point _mouse = Point.Empty;
    DrawTool _tool = DrawTool.Select;
    Color _drawColor;
    int _stepCounter = 1;
    Annotation _activeAnnot = null;
    TextBox _inlineBox = null;
    Point _inlinePt = Point.Empty;
    readonly float _scale;
    int S(int px) { return (int)Math.Round(px * _scale); }

    // Toolbar items hit-tested directly on canvas (zero child HWNDs = 0ms paint, no focus stealing!)
    sealed class BarBtn
    {
        public string Id;
        public string Label;
        public Rectangle Rect;
        public bool Active;
        public bool Primary;
        public Color? Swatch;
    }
    readonly List<BarBtn> _barBtns = new List<BarBtn>();
    Rectangle _barRect = Rectangle.Empty;
    string _hoverBtn = null;
    string _toastMsg = null;

    // The "copied" pop-up, shown by Main once this window has closed
    public ToastForm Result;

    readonly Font _fUi;
    readonly Font _fUiBold;
    readonly Font _fMono;
    readonly Font _fStep;
    readonly Font _fTextAnnot;

    public CaptureOverlayForm(Bitmap frozen, Rectangle vs, CapTheme theme, string mode)
    {
        _frozen = frozen;
        _vs = vs;
        _t = theme;
        _mode = mode;
        _drawColor = theme.Red;

        using (Graphics g = CreateGraphics()) _scale = Math.Max(1f, g.DpiX / 96f);
        _fUi = new Font("Segoe UI", 8.8f, FontStyle.Regular);
        _fUiBold = new Font("Segoe UI", 8.8f, FontStyle.Bold);
        _fMono = new Font("Consolas", 8.5f, FontStyle.Bold);
        _fStep = new Font("Segoe UI", 10.5f, FontStyle.Bold);
        _fTextAnnot = new Font("Segoe UI", 13f, FontStyle.Bold);

        FormBorderStyle = FormBorderStyle.None;
        StartPosition = FormStartPosition.Manual;
        Bounds = vs;
        TopMost = true;
        ShowInTaskbar = false;
        DoubleBuffered = true;
        KeyPreview = true;
        Cursor = Cursors.Cross;

        _mouse = new Point(Cursor.Position.X - vs.Left, Cursor.Position.Y - vs.Top);
        if (mode == "region") CollectWindows();
    }

    protected override void OnPaintBackground(PaintEventArgs e)
    {
        // Painted completely in OnPaint (DoubleBuffered) to prevent white flash on open/resize
    }

    Rectangle[] GetHandles()
    {
        int hs = S(8);
        int hh = hs / 2;
        int l = _sel.Left, r = _sel.Right, t = _sel.Top, b = _sel.Bottom;
        int mx = l + _sel.Width / 2, my = t + _sel.Height / 2;
        return new Rectangle[]
        {
            new Rectangle(l - hh, t - hh, hs, hs),
            new Rectangle(mx - hh, t - hh, hs, hs),
            new Rectangle(r - hh, t - hh, hs, hs),
            new Rectangle(r - hh, my - hh, hs, hs),
            new Rectangle(r - hh, b - hh, hs, hs),
            new Rectangle(mx - hh, b - hh, hs, hs),
            new Rectangle(l - hh, b - hh, hs, hs),
            new Rectangle(l - hh, my - hh, hs, hs)
        };
    }

    int HitHandle(Point p)
    {
        if (_sel.Width < 12 || _sel.Height < 12) return -1;
        Rectangle[] hs = GetHandles();
        int pad = S(3);
        for (int i = 0; i < hs.Length; i++)
        {
            Rectangle hr = Rectangle.Inflate(hs[i], pad, pad);
            if (hr.Contains(p)) return i;
        }
        return -1;
    }

    static Cursor CursorForHandle(int idx)
    {
        if (idx == 0 || idx == 4) return Cursors.SizeNWSE;
        if (idx == 2 || idx == 6) return Cursors.SizeNESW;
        if (idx == 1 || idx == 5) return Cursors.SizeNS;
        if (idx == 3 || idx == 7) return Cursors.SizeWE;
        return Cursors.Cross;
    }

    void CommitInlineText()
    {
        if (_inlineBox == null) return;
        string txt = _inlineBox.Text.Trim();
        Controls.Remove(_inlineBox);
        _inlineBox.Dispose();
        _inlineBox = null;
        if (!string.IsNullOrEmpty(txt))
        {
            Annotation ta = new Annotation();
            ta.Tool = DrawTool.Text;
            ta.Color = _drawColor;
            ta.Start = _inlinePt;
            ta.End = _inlinePt;
            ta.Text = txt;
            _annots.Add(ta);
        }
        Focus();
        Invalidate();
    }

    void CancelInlineText()
    {
        if (_inlineBox == null) return;
        Controls.Remove(_inlineBox);
        _inlineBox.Dispose();
        _inlineBox = null;
        Focus();
        Invalidate();
    }

    void StartInlineText(Point pt)
    {
        CommitInlineText();
        _inlinePt = pt;
        TextBox tb = new TextBox();
        tb.BorderStyle = BorderStyle.FixedSingle;
        tb.BackColor = _t.Bg;
        tb.ForeColor = _drawColor;
        tb.Font = _fTextAnnot;
        int w = S(220);
        int x = Math.Max(_sel.Left + 2, Math.Min(_sel.Right - w - 2, pt.X));
        int y = Math.Max(_sel.Top + 2, Math.Min(_sel.Bottom - S(30), pt.Y - S(12)));
        tb.SetBounds(x, y, Math.Max(S(80), Math.Min(w, _sel.Width - 6)), S(28));
        tb.KeyDown += delegate(object s, KeyEventArgs ke)
        {
            if (ke.KeyCode == Keys.Enter) { ke.Handled = true; ke.SuppressKeyPress = true; CommitInlineText(); }
            else if (ke.KeyCode == Keys.Escape) { ke.Handled = true; ke.SuppressKeyPress = true; CancelInlineText(); }
        };
        _inlineBox = tb;
        Controls.Add(tb);
        tb.Focus();
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing)
        {
            if (_frozen != null) _frozen.Dispose();
            _fUi.Dispose();
            _fUiBold.Dispose();
            _fMono.Dispose();
            _fStep.Dispose();
            _fTextAnnot.Dispose();
        }
        base.Dispose(disposing);
    }

    void CollectWindows()
    {
        EnumWindows(delegate(IntPtr hwnd, IntPtr lParam)
        {
            if (!IsWindowVisible(hwnd) || IsIconic(hwnd)) return true;
            int cloaked = 0;
            try { DwmGetWindowAttribute(hwnd, 14, out cloaked, 4); } catch { }
            if (cloaked != 0) return true;
            int ex = GetWindowLong(hwnd, -20);
            if ((ex & 0x00000080) != 0) return true; // WS_EX_TOOLWINDOW
            Rectangle r = CaptureProgram.GetAccurateWindowRect(hwnd);
            if (r.Width >= 48 && r.Height >= 48)
            {
                Rectangle rel = new Rectangle(r.Left - _vs.Left, r.Top - _vs.Top, r.Width, r.Height);
                rel = Rectangle.Intersect(rel, new Rectangle(0, 0, _vs.Width, _vs.Height));
                if (rel.Width >= 48 && rel.Height >= 48) _windowRects.Add(rel);
            }
            return true;
        }, IntPtr.Zero);
    }

    Rectangle FindWindowAt(Point p)
    {
        for (int i = 0; i < _windowRects.Count; i++)
        {
            if (_windowRects[i].Contains(p)) return _windowRects[i];
        }
        return Rectangle.Empty;
    }

    protected override void OnKeyDown(KeyEventArgs e)
    {
        if (_inlineBox != null) return;
        base.OnKeyDown(e);
        if (e.KeyCode == Keys.Escape)
        {
            if (_sel.Width > 0 && _tool != DrawTool.Select)
            {
                _tool = DrawTool.Select;
                Invalidate();
            }
            else
            {
                Close();
            }
            return;
        }
        if (_mode == "color") return;
        if (_sel.Width < 4 || _sel.Height < 4) return;

        if (e.KeyCode == Keys.Enter || (e.Control && e.KeyCode == Keys.C)) { FinishCopyAndSave(true); return; }
        if (e.Control && e.KeyCode == Keys.S) { FinishCopyAndSave(false); return; }
        if (e.Control && e.KeyCode == Keys.P) { FinishPin(); return; }
        if (e.Control && e.KeyCode == Keys.Z) { UndoAnnot(); return; }

        if (!e.Control && !e.Alt)
        {
            if (e.KeyCode == Keys.A) { _tool = DrawTool.Arrow; Invalidate(); }
            else if (e.KeyCode == Keys.R) { _tool = DrawTool.Rect; Invalidate(); }
            else if (e.KeyCode == Keys.P) { _tool = DrawTool.Pen; Invalidate(); }
            else if (e.KeyCode == Keys.H) { _tool = DrawTool.Highlight; Invalidate(); }
            else if (e.KeyCode == Keys.N) { _tool = DrawTool.Step; Invalidate(); }
            else if (e.KeyCode == Keys.B) { _tool = DrawTool.Blur; Invalidate(); }
            else if (e.KeyCode == Keys.T) { _tool = DrawTool.Text; Invalidate(); }
        }
    }

    protected override void OnMouseDoubleClick(MouseEventArgs e)
    {
        base.OnMouseDoubleClick(e);
        if (e.Button == MouseButtons.Left && _mode == "region" && _tool == DrawTool.Select
            && _sel.Width > 8 && _sel.Height > 8 && _sel.Contains(e.Location) && !_barRect.Contains(e.Location))
        {
            FinishCopyAndSave(true);
        }
    }

    protected override void OnMouseDown(MouseEventArgs e)
    {
        base.OnMouseDown(e);
        if (_inlineBox != null) CommitInlineText();
        if (e.Button == MouseButtons.Right)
        {
            if (_sel.Width > 0 && _mode == "region")
            {
                _sel = Rectangle.Empty;
                _annots.Clear();
                _stepCounter = 1;
                _tool = DrawTool.Select;
                Invalidate();
            }
            else
            {
                Close();
            }
            return;
        }
        if (e.Button != MouseButtons.Left) return;

        // Eyedropper color picker mode
        if (_mode == "color")
        {
            Color c = SamplePixel(e.Location);
            string hex = string.Format("#{0:X2}{1:X2}{2:X2}", c.R, c.G, c.B);
            CaptureProgram.CopyTextSafe(hex);
            using (Bitmap swatch = new Bitmap(44, 44))
            using (Graphics g = Graphics.FromImage(swatch))
            {
                g.Clear(c);
                Result = new ToastForm(_t, swatch, "Color copied: " + hex, string.Format("rgb({0}, {1}, {2})", c.R, c.G, c.B), null);
            }
            Close();
            return;
        }

        // Check floating toolbar click
        if (_sel.Width > 4 && _barRect.Contains(e.Location))
        {
            for (int i = 0; i < _barBtns.Count; i++)
            {
                if (_barBtns[i].Rect.Contains(e.Location))
                {
                    HandleBarClick(_barBtns[i]);
                    return;
                }
            }
            return;
        }

        // Drawing an annotation inside the selection
        if (_sel.Width > 4 && _tool != DrawTool.Select && _sel.Contains(e.Location))
        {
            if (_tool == DrawTool.Step)
            {
                Annotation st = new Annotation();
                st.Tool = DrawTool.Step;
                st.Color = _drawColor;
                st.Start = e.Location;
                st.End = e.Location;
                st.StepNum = _stepCounter++;
                _annots.Add(st);
                Invalidate();
                return;
            }
            if (_tool == DrawTool.Text)
            {
                StartInlineText(e.Location);
                return;
            }
            _drawing = true;
            _activeAnnot = new Annotation();
            _activeAnnot.Tool = _tool;
            _activeAnnot.Color = _drawColor;
            _activeAnnot.Start = e.Location;
            _activeAnnot.End = e.Location;
            if (_tool == DrawTool.Pen || _tool == DrawTool.Highlight) _activeAnnot.Points.Add(e.Location);
            Invalidate();
            return;
        }

        // Resize or move an existing selection when in Select mode
        if (_mode == "region" && _sel.Width > 8 && _sel.Height > 8 && _tool == DrawTool.Select)
        {
            int hh = HitHandle(e.Location);
            if (hh >= 0)
            {
                _resizeHandle = hh;
                _dragOrigin = e.Location;
                _selBeforeDrag = _sel;
                return;
            }
            if (_sel.Contains(e.Location))
            {
                _movingSel = true;
                _dragOrigin = e.Location;
                _selBeforeDrag = _sel;
                Cursor = Cursors.SizeAll;
                return;
            }
        }

        // Starting a new region selection
        _selecting = true;
        _dragOrigin = e.Location;
        _sel = new Rectangle(e.X, e.Y, 0, 0);
        _annots.Clear();
        _stepCounter = 1;
        _tool = DrawTool.Select;
        Invalidate();
    }

    protected override void OnMouseMove(MouseEventArgs e)
    {
        base.OnMouseMove(e);
        _mouse = e.Location;

        if (_resizeHandle >= 0)
        {
            int l = _selBeforeDrag.Left, t = _selBeforeDrag.Top, r = _selBeforeDrag.Right, b = _selBeforeDrag.Bottom;
            int dx = e.X - _dragOrigin.X, dy = e.Y - _dragOrigin.Y;
            if (_resizeHandle == 0 || _resizeHandle == 6 || _resizeHandle == 7) l += dx;
            if (_resizeHandle == 2 || _resizeHandle == 3 || _resizeHandle == 4) r += dx;
            if (_resizeHandle == 0 || _resizeHandle == 1 || _resizeHandle == 2) t += dy;
            if (_resizeHandle == 4 || _resizeHandle == 5 || _resizeHandle == 6) b += dy;
            int nl = Math.Max(0, Math.Min(l, r));
            int nt = Math.Max(0, Math.Min(t, b));
            int nr = Math.Min(_vs.Width, Math.Max(l, r));
            int nb = Math.Min(_vs.Height, Math.Max(t, b));
            _sel = Rectangle.FromLTRB(nl, nt, Math.Max(nl + 4, nr), Math.Max(nt + 4, nb));
            RebuildToolbar();
            Invalidate();
            return;
        }

        if (_movingSel)
        {
            int dx = e.X - _dragOrigin.X, dy = e.Y - _dragOrigin.Y;
            int nx = Math.Max(0, Math.Min(_vs.Width - _selBeforeDrag.Width, _selBeforeDrag.Left + dx));
            int ny = Math.Max(0, Math.Min(_vs.Height - _selBeforeDrag.Height, _selBeforeDrag.Top + dy));
            _sel = new Rectangle(nx, ny, _selBeforeDrag.Width, _selBeforeDrag.Height);
            RebuildToolbar();
            Invalidate();
            return;
        }

        if (_selecting)
        {
            int x = Math.Min(_dragOrigin.X, e.X);
            int y = Math.Min(_dragOrigin.Y, e.Y);
            int w = Math.Abs(e.X - _dragOrigin.X);
            int h = Math.Abs(e.Y - _dragOrigin.Y);
            _sel = new Rectangle(x, y, w, h);
            Invalidate();
            return;
        }

        if (_drawing && _activeAnnot != null)
        {
            Point clamped = new Point(
                Math.Max(_sel.Left, Math.Min(_sel.Right, e.X)),
                Math.Max(_sel.Top, Math.Min(_sel.Bottom, e.Y)));
            _activeAnnot.End = clamped;
            if (_activeAnnot.Tool == DrawTool.Pen || _activeAnnot.Tool == DrawTool.Highlight)
                _activeAnnot.Points.Add(clamped);
            Invalidate();
            return;
        }

        if (_sel.Width > 4)
        {
            string hb = null;
            if (_barRect.Contains(e.Location))
            {
                for (int i = 0; i < _barBtns.Count; i++)
                    if (_barBtns[i].Rect.Contains(e.Location)) { hb = _barBtns[i].Id; break; }
            }
            if (hb != null)
            {
                Cursor = Cursors.Hand;
            }
            else if (_tool == DrawTool.Select)
            {
                int hh = HitHandle(e.Location);
                Cursor = hh >= 0 ? CursorForHandle(hh) : (_sel.Contains(e.Location) ? Cursors.SizeAll : Cursors.Cross);
            }
            else
            {
                Cursor = Cursors.Cross;
            }
            if (hb != _hoverBtn)
            {
                _hoverBtn = hb;
                Invalidate(_barRect);
            }
            return;
        }

        if (_mode == "region")
        {
            Rectangle nextHover = FindWindowAt(e.Location);
            if (nextHover != _hoverWin)
            {
                _hoverWin = nextHover;
                Invalidate();
            }
            return;
        }
        Invalidate();
    }

    protected override void OnMouseUp(MouseEventArgs e)
    {
        base.OnMouseUp(e);
        if (e.Button != MouseButtons.Left) return;

        // Windows can leave out the last move before a quick release, so the place of the release counts too
        if (_resizeHandle >= 0 || _movingSel || _selecting || _drawing) OnMouseMove(e);

        if (_resizeHandle >= 0 || _movingSel)
        {
            _resizeHandle = -1;
            _movingSel = false;
            RebuildToolbar();
            Invalidate();
            return;
        }

        if (_selecting)
        {
            _selecting = false;
            // Single click without drag -> snap to hovered window
            if (_sel.Width < 6 && _sel.Height < 6 && _hoverWin.Width > 16)
            {
                _sel = _hoverWin;
            }
            if (_mode == "ocr" && _sel.Width >= 8 && _sel.Height >= 8)
            {
                FinishOcr();
                return;
            }
            RebuildToolbar();
            Invalidate();
            return;
        }

        if (_drawing && _activeAnnot != null)
        {
            _drawing = false;
            _annots.Add(_activeAnnot);
            _activeAnnot = null;
            Invalidate();
        }
    }

    void UndoAnnot()
    {
        if (_annots.Count > 0)
        {
            if (_annots[_annots.Count - 1].Tool == DrawTool.Step && _stepCounter > 1) _stepCounter--;
            _annots.RemoveAt(_annots.Count - 1);
            Invalidate();
        }
    }

    void HandleBarClick(BarBtn btn)
    {
        string id = btn.Id;
        if (id == "arrow") _tool = (_tool == DrawTool.Arrow) ? DrawTool.Select : DrawTool.Arrow;
        else if (id == "rect") _tool = (_tool == DrawTool.Rect) ? DrawTool.Select : DrawTool.Rect;
        else if (id == "pen") _tool = (_tool == DrawTool.Pen) ? DrawTool.Select : DrawTool.Pen;
        else if (id == "highlight") _tool = (_tool == DrawTool.Highlight) ? DrawTool.Select : DrawTool.Highlight;
        else if (id == "step") _tool = (_tool == DrawTool.Step) ? DrawTool.Select : DrawTool.Step;
        else if (id == "blur") _tool = (_tool == DrawTool.Blur) ? DrawTool.Select : DrawTool.Blur;
        else if (id == "text") _tool = (_tool == DrawTool.Text) ? DrawTool.Select : DrawTool.Text;
        else if (id.StartsWith("swatch:") && btn.Swatch.HasValue) _drawColor = btn.Swatch.Value;
        else if (id == "undo") UndoAnnot();
        else if (id == "ocr") { FinishOcr(); return; }
        else if (id == "pin") { FinishPin(); return; }
        else if (id == "save") { FinishCopyAndSave(false); return; }
        else if (id == "copy") { FinishCopyAndSave(true); return; }
        else if (id == "close") { Close(); return; }

        RebuildToolbar();
        Invalidate();
    }

    Bitmap RenderFinalCrop()
    {
        Rectangle r = Rectangle.Intersect(_sel, new Rectangle(0, 0, _frozen.Width, _frozen.Height));
        if (r.Width < 2 || r.Height < 2) return null;
        Bitmap outBmp = new Bitmap(r.Width, r.Height, PixelFormat.Format32bppArgb);
        using (Graphics g = Graphics.FromImage(outBmp))
        {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.DrawImage(_frozen, new Rectangle(0, 0, r.Width, r.Height), r, GraphicsUnit.Pixel);
            for (int i = 0; i < _annots.Count; i++)
            {
                DrawAnnotation(g, _annots[i], -r.Left, -r.Top, outBmp);
            }
        }
        return outBmp;
    }

    void FinishCopyAndSave(bool showToast)
    {
        using (Bitmap bmp = RenderFinalCrop())
        {
            if (bmp == null) { Close(); return; }
            CaptureProgram.CopyBitmapSafe(bmp);
            string saved = CaptureProgram.SavePng(bmp, "Screenshot");
            if (showToast)
                Result = new ToastForm(_t, bmp, "Screenshot copied & saved", Path.GetFileName(saved), saved);
            else
                Result = new ToastForm(_t, bmp, "Saved PNG & copied", saved, saved);
        }
        Close();
    }

    void FinishPin()
    {
        using (Bitmap bmp = RenderFinalCrop())
        {
            if (bmp != null)
            {
                CaptureProgram.CopyBitmapSafe(bmp);
                CaptureProgram.SpawnPin(bmp);
            }
        }
        Close();
    }

    void FinishOcr()
    {
        _toastMsg = "Running Windows OCR...";
        Invalidate();
        Update();
        using (Bitmap bmp = RenderFinalCrop())
        {
            string text = CaptureProgram.RunWindowsOcr(bmp);
            if (!string.IsNullOrEmpty(text))
            {
                CaptureProgram.CopyTextSafe(text);
                string preview = text.Length > 70 ? text.Substring(0, 70) + "..." : text;
                Result = new ToastForm(_t, bmp, "OCR text copied (" + text.Length + " chars)", preview.Replace("\r\n", " "), null);
            }
            else
            {
                Result = new ToastForm(_t, bmp, "OCR found no text", "Try selecting a sharper text region", null);
            }
        }
        Close();
    }

    void RebuildToolbar()
    {
        _barBtns.Clear();
        if (_sel.Width < 8 || _sel.Height < 8 || _mode != "region") { _barRect = Rectangle.Empty; return; }

        int padX = S(8);
        int btnH = S(28);
        int gap = S(4);
        int x = 0;

        Action<string, string, bool, bool, Color?> add = delegate(string id, string label, bool active, bool primary, Color? sw)
        {
            int w;
            if (sw.HasValue)
            {
                w = S(20);
            }
            else
            {
                Size sz = TextRenderer.MeasureText(label, primary ? _fUiBold : _fUi);
                w = sz.Width + S(12);
            }
            BarBtn b = new BarBtn();
            b.Id = id;
            b.Label = label;
            b.Active = active;
            b.Primary = primary;
            b.Swatch = sw;
            b.Rect = new Rectangle(x, 0, w, btnH);
            _barBtns.Add(b);
            x += w + gap;
        };

        add("arrow", "\u2197 Arrow", _tool == DrawTool.Arrow, false, null);
        add("rect", "\u25a1 Box", _tool == DrawTool.Rect, false, null);
        add("pen", "\u270e Pen", _tool == DrawTool.Pen, false, null);
        add("highlight", "Hi", _tool == DrawTool.Highlight, false, null);
        add("step", "1\u2022", _tool == DrawTool.Step, false, null);
        add("blur", "Blur", _tool == DrawTool.Blur, false, null);
        add("text", "T", _tool == DrawTool.Text, false, null);
        x += S(4);
        add("swatch:red", "", _drawColor.ToArgb() == _t.Red.ToArgb(), false, _t.Red);
        add("swatch:acc", "", _drawColor.ToArgb() == _t.Accent.ToArgb(), false, _t.Accent);
        add("swatch:yel", "", _drawColor.ToArgb() == _t.Yellow.ToArgb(), false, _t.Yellow);
        add("swatch:grn", "", _drawColor.ToArgb() == _t.Green.ToArgb(), false, _t.Green);
        add("swatch:wht", "", _drawColor.ToArgb() == _t.Fg.ToArgb(), false, _t.Fg);
        x += S(4);
        add("undo", "\u21b6", false, false, null);
        add("ocr", "OCR", false, false, null);
        add("pin", "Pin", false, false, null);
        add("save", "Save", false, false, null);
        add("copy", "\u2713 Copy", false, true, null);
        add("close", "\u2715", false, false, null);

        int barW = x - gap + padX * 2;
        int barH = btnH + S(10);
        // Clamp toolbar cleanly inside the monitor containing the selection (never spill across monitor seams)
        Point selCenterScreen = new Point(_vs.Left + _sel.Left + _sel.Width / 2, _vs.Top + _sel.Top + _sel.Height / 2);
        Rectangle mon = Screen.FromPoint(selCenterScreen).Bounds;
        int mLeft = mon.Left - _vs.Left + S(8);
        int mRight = mon.Right - _vs.Left - S(8);
        int mTop = mon.Top - _vs.Top + S(8);
        int mBottom = mon.Bottom - _vs.Top - S(8);
        int bx = Math.Max(mLeft, Math.Min(mRight - barW, _sel.Right - barW));
        int by = _sel.Bottom + S(8);
        if (by + barH > mBottom) by = _sel.Top - barH - S(8);
        if (by < mTop) by = Math.Min(mBottom - barH, _sel.Bottom - barH - S(8));

        _barRect = new Rectangle(bx, by, barW, barH);
        for (int i = 0; i < _barBtns.Count; i++)
        {
            Rectangle r = _barBtns[i].Rect;
            _barBtns[i].Rect = new Rectangle(bx + padX + r.X, by + S(5), r.Width, r.Height);
        }
    }

    Color SamplePixel(Point p)
    {
        int x = Math.Max(0, Math.Min(_frozen.Width - 1, p.X));
        int y = Math.Max(0, Math.Min(_frozen.Height - 1, p.Y));
        return _frozen.GetPixel(x, y);
    }

    static GraphicsPath Rounded(Rectangle r, int rad)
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

    void DrawAnnotation(Graphics g, Annotation a, int ox, int oy, Bitmap pixelSource)
    {
        Point s = new Point(a.Start.X + ox, a.Start.Y + oy);
        Point en = new Point(a.End.X + ox, a.End.Y + oy);

        if (a.Tool == DrawTool.Blur)
        {
            Rectangle br = Rectangle.FromLTRB(Math.Min(s.X, en.X), Math.Min(s.Y, en.Y), Math.Max(s.X, en.X), Math.Max(s.Y, en.Y));
            Rectangle clamp = Rectangle.Intersect(br, new Rectangle(0, 0, pixelSource.Width, pixelSource.Height));
            if (clamp.Width < 4 || clamp.Height < 4) return;
            int block = Math.Max(8, S(10));
            int sw = Math.Max(1, clamp.Width / block);
            int sh = Math.Max(1, clamp.Height / block);
            using (Bitmap tiny = new Bitmap(sw, sh, PixelFormat.Format32bppArgb))
            {
                using (Graphics tg = Graphics.FromImage(tiny))
                {
                    tg.InterpolationMode = InterpolationMode.Bilinear;
                    tg.DrawImage(pixelSource, new Rectangle(0, 0, sw, sh), clamp, GraphicsUnit.Pixel);
                }
                InterpolationMode prevInterp = g.InterpolationMode;
                PixelOffsetMode prevOff = g.PixelOffsetMode;
                g.InterpolationMode = InterpolationMode.NearestNeighbor;
                g.PixelOffsetMode = PixelOffsetMode.Half;
                g.DrawImage(tiny, clamp, new Rectangle(0, 0, sw, sh), GraphicsUnit.Pixel);
                g.InterpolationMode = prevInterp;
                g.PixelOffsetMode = prevOff;
            }
            return;
        }

        if (a.Tool == DrawTool.Rect)
        {
            Rectangle rr = Rectangle.FromLTRB(Math.Min(s.X, en.X), Math.Min(s.Y, en.Y), Math.Max(s.X, en.X), Math.Max(s.Y, en.Y));
            if (rr.Width < 2 || rr.Height < 2) return;
            using (Pen p = new Pen(a.Color, 3f))
            {
                p.LineJoin = LineJoin.Round;
                g.DrawRectangle(p, rr);
            }
            return;
        }

        if (a.Tool == DrawTool.Arrow)
        {
            using (Pen p = new Pen(a.Color, 3.5f))
            using (AdjustableArrowCap cap = new AdjustableArrowCap(5.5f, 6.5f, true))
            {
                p.StartCap = LineCap.Round;
                p.CustomEndCap = cap;
                g.DrawLine(p, s, en);
            }
            return;
        }

        if ((a.Tool == DrawTool.Pen || a.Tool == DrawTool.Highlight) && a.Points.Count > 1)
        {
            Point[] pts = new Point[a.Points.Count];
            for (int i = 0; i < a.Points.Count; i++) pts[i] = new Point(a.Points[i].X + ox, a.Points[i].Y + oy);
            Color col = a.Tool == DrawTool.Highlight ? Color.FromArgb(95, a.Color) : a.Color;
            float width = a.Tool == DrawTool.Highlight ? 18f : 3.2f;
            using (Pen p = new Pen(col, width))
            {
                p.StartCap = LineCap.Round;
                p.EndCap = LineCap.Round;
                p.LineJoin = LineJoin.Round;
                g.DrawLines(p, pts);
            }
            return;
        }

        if (a.Tool == DrawTool.Step)
        {
            Rectangle cr = new Rectangle(s.X - 13, s.Y - 13, 26, 26);
            using (SolidBrush br = new SolidBrush(a.Color))
            using (Pen wp = new Pen(Color.White, 2f))
            {
                g.FillEllipse(br, cr);
                g.DrawEllipse(wp, cr);
            }
            TextRenderer.DrawText(g, a.StepNum.ToString(), _fStep, cr, Color.White,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine);
            return;
        }

        if (a.Tool == DrawTool.Text && !string.IsNullOrEmpty(a.Text))
        {
            Size sz = TextRenderer.MeasureText(a.Text, _fTextAnnot);
            Rectangle tr = new Rectangle(s.X - 4, s.Y - 4, sz.Width + 10, sz.Height + 6);
            using (GraphicsPath gp = Rounded(tr, 5))
            using (SolidBrush bg = new SolidBrush(Color.FromArgb(205, _t.Bg)))
            {
                g.FillPath(bg, gp);
            }
            TextRenderer.DrawText(g, a.Text, _fTextAnnot, tr, a.Color,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine);
        }
    }

    void DrawLoupe(Graphics g)
    {
        int cells = 11;
        int zoom = S(10);
        int box = cells * zoom;
        int foot = S(32);
        int lx = _mouse.X + S(18);
        int ly = _mouse.Y + S(18);
        if (lx + box + S(12) > _vs.Width) lx = _mouse.X - box - S(20);
        if (ly + box + foot + S(10) > _vs.Height) ly = _mouse.Y - box - foot - S(16);

        Rectangle outer = new Rectangle(lx, ly, box, box + foot);
        using (GraphicsPath gp = Rounded(outer, S(8)))
        using (SolidBrush bg = new SolidBrush(_t.Bg))
        using (Pen border = new Pen(_t.Accent, 1.5f))
        {
            g.FillPath(bg, gp);
            g.DrawPath(border, gp);
        }

        int half = cells / 2;
        Rectangle src = new Rectangle(_mouse.X - half, _mouse.Y - half, cells, cells);
        Rectangle dst = new Rectangle(lx, ly, box, box);
        InterpolationMode prevInterp = g.InterpolationMode;
        PixelOffsetMode prevOff = g.PixelOffsetMode;
        g.InterpolationMode = InterpolationMode.NearestNeighbor;
        g.PixelOffsetMode = PixelOffsetMode.Half;
        g.DrawImage(_frozen, dst, src, GraphicsUnit.Pixel);
        g.InterpolationMode = prevInterp;
        g.PixelOffsetMode = prevOff;

        using (Pen cp = new Pen(_t.Accent, 1.5f))
        {
            g.DrawRectangle(cp, lx + half * zoom, ly + half * zoom, zoom, zoom);
        }

        Color center = SamplePixel(_mouse);
        string hex = string.Format("#{0:X2}{1:X2}{2:X2}", center.R, center.G, center.B);
        using (SolidBrush sw = new SolidBrush(center))
        {
            g.FillRectangle(sw, lx + S(8), ly + box + S(8), S(16), S(16));
        }
        TextRenderer.DrawText(g, hex, _fMono, new Rectangle(lx + S(28), ly + box + S(6), box - S(32), S(20)), _t.Fg,
            TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine);
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.DrawImageUnscaled(_frozen, 0, 0);

        // Subtle dark veil outside selection
        using (SolidBrush dim = new SolidBrush(Color.FromArgb(_mode == "color" ? 30 : 120, 14, 17, 23)))
        {
            if (_sel.Width > 2 && _sel.Height > 2)
            {
                int W = ClientSize.Width, H = ClientSize.Height;
                if (_sel.Top > 0) g.FillRectangle(dim, 0, 0, W, _sel.Top);
                if (_sel.Bottom < H) g.FillRectangle(dim, 0, _sel.Bottom, W, H - _sel.Bottom);
                if (_sel.Left > 0) g.FillRectangle(dim, 0, _sel.Top, _sel.Left, _sel.Height);
                if (_sel.Right < W) g.FillRectangle(dim, _sel.Right, _sel.Top, W - _sel.Right, _sel.Height);
            }
            else
            {
                g.FillRectangle(dim, ClientRectangle);
            }
        }

        // Hover window preview before dragging
        if (_mode == "region" && _sel.Width == 0 && _hoverWin.Width > 16)
        {
            g.DrawImage(_frozen, _hoverWin, _hoverWin, GraphicsUnit.Pixel);
            using (Pen hp = new Pen(_t.Accent, 2f))
            {
                hp.DashStyle = DashStyle.Dash;
                g.DrawRectangle(hp, _hoverWin);
            }
        }

        // Active selection + annotations
        if (_sel.Width > 2 && _sel.Height > 2)
        {
            g.SetClip(_sel);
            for (int i = 0; i < _annots.Count; i++) DrawAnnotation(g, _annots[i], 0, 0, _frozen);
            if (_activeAnnot != null) DrawAnnotation(g, _activeAnnot, 0, 0, _frozen);
            g.ResetClip();

            using (Pen sp = new Pen(_t.Accent, 2f))
            {
                g.DrawRectangle(sp, _sel);
            }

            // Resize handles
            if (_mode == "region" && !_selecting && _tool == DrawTool.Select && _sel.Width >= 16 && _sel.Height >= 16)
            {
                Rectangle[] handles = GetHandles();
                using (SolidBrush hb = new SolidBrush(Color.White))
                using (Pen hp = new Pen(_t.Accent, 1.5f))
                {
                    for (int i = 0; i < handles.Length; i++)
                    {
                        g.FillRectangle(hb, handles[i]);
                        g.DrawRectangle(hp, handles[i]);
                    }
                }
            }

            // Dimensions pill above top-left of selection
            string dimTxt = string.Format("{0} \u00d7 {1}", _sel.Width, _sel.Height);
            Size ds = TextRenderer.MeasureText(dimTxt, _fMono);
            int dx = _sel.Left;
            int dy = Math.Max(8, _sel.Top - 26);
            Rectangle dr = new Rectangle(dx, dy, ds.Width + 10, 22);
            using (GraphicsPath dp = Rounded(dr, 5))
            using (SolidBrush db = new SolidBrush(_t.Bg))
            {
                g.FillPath(db, dp);
            }
            TextRenderer.DrawText(g, dimTxt, _fMono, dr, _t.Accent,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine);
        }

        // Floating toolbar
        if (_sel.Width > 8 && !_selecting && _barRect.Width > 0)
        {
            using (GraphicsPath bp = Rounded(_barRect, 9))
            using (SolidBrush bb = new SolidBrush(_t.Bg))
            using (Pen bpen = new Pen(_t.Border, 1.2f))
            {
                g.FillPath(bb, bp);
                g.DrawPath(bpen, bp);
            }
            for (int i = 0; i < _barBtns.Count; i++)
            {
                BarBtn b = _barBtns[i];
                bool hov = (b.Id == _hoverBtn);
                if (b.Swatch.HasValue)
                {
                    Rectangle sr = new Rectangle(b.Rect.X + 2, b.Rect.Y + 6, 16, 16);
                    using (SolidBrush sb = new SolidBrush(b.Swatch.Value))
                    {
                        g.FillEllipse(sb, sr);
                    }
                    if (b.Active || hov)
                    {
                        using (Pen ring = new Pen(Color.White, 2f))
                        {
                            g.DrawEllipse(ring, sr.X - 2, sr.Y - 2, sr.Width + 4, sr.Height + 4);
                        }
                    }
                    continue;
                }
                Color fill = b.Primary ? _t.Accent : (b.Active ? _t.Hover : (hov ? _t.Card : Color.Transparent));
                if (fill != Color.Transparent)
                {
                    using (GraphicsPath gp = Rounded(b.Rect, 6))
                    using (SolidBrush fb = new SolidBrush(fill))
                    {
                        g.FillPath(fb, gp);
                    }
                }
                if (b.Active && !b.Primary)
                {
                    using (GraphicsPath gp = Rounded(b.Rect, 6))
                    using (Pen ap = new Pen(_t.Accent, 1.2f))
                    {
                        g.DrawPath(ap, gp);
                    }
                }
                Color fg = b.Primary ? _t.AccentFg : (b.Active ? _t.Accent : _t.Fg);
                TextRenderer.DrawText(g, b.Label, b.Primary ? _fUiBold : _fUi, b.Rect, fg,
                    TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine);
            }
        }

        // Loupe while picking color or dragging/positioning before selection completes
        if (_mode == "color" || _selecting || (_sel.Width == 0 && _mode == "ocr"))
        {
            DrawLoupe(g);
        }

        // Subtle instruction pill at top center before selection
        if (_sel.Width == 0 || !string.IsNullOrEmpty(_toastMsg))
        {
            string hint = !string.IsNullOrEmpty(_toastMsg) ? _toastMsg
                        : (_mode == "color" ? "Click any pixel to copy #RRGGBB hex   \u00b7   Esc to cancel"
                        : (_mode == "ocr" ? "Drag over text to copy via Windows OCR   \u00b7   Esc to cancel"
                        : "Drag to capture region   \u00b7   Click a window to snap   \u00b7   Esc to cancel"));
            Screen curScr = Screen.FromPoint(Cursor.Position);
            Size hs = TextRenderer.MeasureText(hint, _fUiBold);
            Rectangle hr = new Rectangle(curScr.Bounds.Left - _vs.Left + (curScr.Bounds.Width - hs.Width - 28) / 2,
                                         curScr.Bounds.Top - _vs.Top + 18, hs.Width + 28, 30);
            using (GraphicsPath hp = Rounded(hr, 15))
            using (SolidBrush hb = new SolidBrush(Color.FromArgb(225, _t.Bg)))
            using (Pen hpen = new Pen(_t.Border, 1f))
            {
                g.FillPath(hb, hp);
                g.DrawPath(hpen, hp);
            }
            TextRenderer.DrawText(g, hint, _fUiBold, hr, _t.Fg,
                TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine);
        }
    }
}

sealed class PinForm : Form
{
    readonly Bitmap _bmp;
    readonly CapTheme _t;
    double _scale = 1.0;
    bool _dragging = false;
    Point _dragStart;

    public PinForm(Bitmap bmp, CapTheme theme)
    {
        _bmp = bmp;
        _t = theme;
        FormBorderStyle = FormBorderStyle.None;
        StartPosition = FormStartPosition.CenterScreen;
        TopMost = true;
        ShowInTaskbar = false;
        DoubleBuffered = true;
        ClientSize = new Size(Math.Max(60, bmp.Width + 4), Math.Max(40, bmp.Height + 4));
        BackColor = theme.Accent;
        KeyPreview = true;
        Cursor = Cursors.SizeAll;
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing && _bmp != null) _bmp.Dispose();
        base.Dispose(disposing);
    }

    protected override void OnKeyDown(KeyEventArgs e)
    {
        base.OnKeyDown(e);
        if (e.KeyCode == Keys.Escape) Close();
        else if (e.Control && e.KeyCode == Keys.C) CaptureProgram.CopyBitmapSafe(_bmp);
        else if (e.Control && e.KeyCode == Keys.S) CaptureProgram.SavePng(_bmp, "Pinned");
    }

    protected override void OnMouseDown(MouseEventArgs e)
    {
        base.OnMouseDown(e);
        if (e.Button == MouseButtons.Right) { Close(); return; }
        if (e.Button == MouseButtons.Left) { _dragging = true; _dragStart = e.Location; }
    }

    protected override void OnMouseMove(MouseEventArgs e)
    {
        base.OnMouseMove(e);
        if (_dragging) Location = new Point(Left + e.X - _dragStart.X, Top + e.Y - _dragStart.Y);
    }

    protected override void OnMouseUp(MouseEventArgs e)
    {
        base.OnMouseUp(e);
        _dragging = false;
    }

    protected override void OnMouseDoubleClick(MouseEventArgs e)
    {
        base.OnMouseDoubleClick(e);
        CaptureProgram.CopyBitmapSafe(_bmp);
    }

    protected override void OnMouseWheel(MouseEventArgs e)
    {
        base.OnMouseWheel(e);
        _scale = Math.Max(0.25, Math.Min(4.0, _scale + (e.Delta > 0 ? 0.1 : -0.1)));
        ClientSize = new Size(Math.Max(60, (int)(_bmp.Width * _scale) + 4), Math.Max(40, (int)(_bmp.Height * _scale) + 4));
        Invalidate();
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        e.Graphics.InterpolationMode = InterpolationMode.HighQualityBicubic;
        e.Graphics.DrawImage(_bmp, new Rectangle(2, 2, ClientSize.Width - 4, ClientSize.Height - 4));
        using (Pen p = new Pen(_t.Accent, 2f))
        {
            e.Graphics.DrawRectangle(p, 1, 1, ClientSize.Width - 2, ClientSize.Height - 2);
        }
    }
}

sealed class ToastForm : Form
{
    readonly CapTheme _t;
    readonly Bitmap _thumb;
    readonly string _title;
    readonly string _sub;
    readonly string _filePath;
    readonly System.Windows.Forms.Timer _timer;
    readonly Font _fTitle;
    readonly Font _fSub;

    public ToastForm(CapTheme theme, Bitmap preview, string title, string sub, string filePath)
    {
        _t = theme;
        _title = title ?? "";
        _sub = sub ?? "";
        _filePath = filePath;
        if (preview != null)
        {
            _thumb = new Bitmap(48, 48);
            using (Graphics g = Graphics.FromImage(_thumb))
            {
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.Clear(theme.Card);
                float ratio = Math.Min(48f / preview.Width, 48f / preview.Height);
                int w = Math.Max(1, (int)(preview.Width * ratio));
                int h = Math.Max(1, (int)(preview.Height * ratio));
                g.DrawImage(preview, (48 - w) / 2, (48 - h) / 2, w, h);
            }
        }

        _fTitle = new Font("Segoe UI", 9.5f, FontStyle.Bold);
        _fSub = new Font("Segoe UI", 8.3f, FontStyle.Regular);

        FormBorderStyle = FormBorderStyle.None;
        StartPosition = FormStartPosition.Manual;
        ShowInTaskbar = false;
        TopMost = true;
        DoubleBuffered = true;
        Size = new Size(320, 68);
        BackColor = theme.Bg;
        Cursor = Cursors.Hand;

        Rectangle wa = Screen.FromPoint(Cursor.Position).WorkingArea;
        Location = new Point(wa.Right - Width - 16, wa.Bottom - Height - 16);

        _timer = new System.Windows.Forms.Timer();
        _timer.Interval = 2800;
        _timer.Tick += delegate { Close(); };
        Shown += delegate { _timer.Start(); };
    }

    protected override bool ShowWithoutActivation { get { return true; } }

    protected override void Dispose(bool disposing)
    {
        if (disposing)
        {
            if (_timer != null) { _timer.Stop(); _timer.Dispose(); }
            if (_thumb != null) _thumb.Dispose();
            _fTitle.Dispose();
            _fSub.Dispose();
        }
        base.Dispose(disposing);
    }

    protected override void OnMouseClick(MouseEventArgs e)
    {
        base.OnMouseClick(e);
        if (e.Button == MouseButtons.Left && !string.IsNullOrEmpty(_filePath) && File.Exists(_filePath))
        {
            // The Files app if it is there, otherwise Explorer
            string files = Environment.ExpandEnvironmentVariables(@"%LOCALAPPDATA%\Files\Files.App.Launcher.exe");
            try
            {
                if (File.Exists(files)) Process.Start(files, "\"" + Path.GetDirectoryName(_filePath) + "\"");
                else Process.Start("explorer.exe", "/select,\"" + _filePath + "\"");
            }
            catch { }
        }
        Close();
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        using (Pen p = new Pen(_t.Accent, 1.5f))
        {
            g.DrawRectangle(p, 0, 0, Width - 1, Height - 1);
        }
        if (_thumb != null) g.DrawImage(_thumb, 10, 10, 48, 48);
        int tx = _thumb != null ? 68 : 14;
        TextRenderer.DrawText(g, _title, _fTitle, new Rectangle(tx, 12, Width - tx - 10, 22), _t.Fg,
            TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.SingleLine);
        TextRenderer.DrawText(g, _sub, _fSub, new Rectangle(tx, 34, Width - tx - 10, 20), _t.Sub,
            TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.SingleLine);
    }
}
