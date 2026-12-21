# Notify-Bar.ps1 - the bar's own notifications (like mako / swaync on Hyprland), started hidden at sign-in.
#   - Reads every app notification through Windows' notification listener.
#   - Shows its own pop-ups in the theme colours at the top right of the screen you're on (where the
#     pointer is), under the bar; the bell's list opens on whichever screen's bell you clicked.
#   - The bell in the bar opens its own notification list (Super + N too). Windows' own pop-ups and
#     panel stay hidden while this runs (Desktop-Shell takes care of that).
#   - Right-click a pop-up or the bell to clear. Do Not Disturb / Focus is respected.
# If Windows refuses access, it quits and Desktop-Shell falls back to Windows' own pop-ups under the bar.
$ErrorActionPreference = 'Stop'
$m = New-Object System.Threading.Mutex($false, 'Local\BarNotifyRunning')
try { if (-not $m.WaitOne(0)) { exit 0 } } catch [System.Threading.AbandonedMutexException] { }

$dir = Join-Path $env:LOCALAPPDATA 'BarNotify'
New-Item -ItemType Directory -Force -Path $dir | Out-Null
$logFile = Join-Path $dir 'notify.log'
function Log([string]$t) { try { Add-Content -Path $logFile -Value ('{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $t) } catch { } }
$bellFile = Join-Path $dir 'bell.txt'
$utf8 = New-Object System.Text.UTF8Encoding($false)
$bellOff = [char]::ConvertFromUtf32(0xF009A)     # bell: notifications allowed, nothing waiting
$bellOn = [char]::ConvertFromUtf32(0xF116B)      # bell with a badge: something is waiting
$bellDnd = [char]::ConvertFromUtf32(0xF009B)     # crossed-out bell: Do Not Disturb
[IO.File]::WriteAllText($bellFile, $bellOff, $utf8)
$dndFile = Join-Path $dir 'dnd-on'              # the bar's own Do Not Disturb (kept across restarts)

# Allow this helper to read notifications without a question (Settings > Privacy > Notifications)
try {
    $cs = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\userNotificationListener'
    foreach ($k in $cs, "$cs\NonPackaged", "$cs\NonPackaged\C:#Windows#System32#WindowsPowerShell#v1.0#powershell.exe") {
        New-Item -Path $k -Force -ErrorAction SilentlyContinue | Out-Null
        Set-ItemProperty -Path $k -Name Value -Value 'Allow' -ErrorAction SilentlyContinue
    }
} catch { }

Add-Type -AssemblyName System.Runtime.WindowsRuntime
$null = [Windows.UI.Notifications.Management.UserNotificationListener, Windows.UI.Notifications, ContentType = WindowsRuntime]
$null = [Windows.UI.Notifications.UserNotification, Windows.UI.Notifications, ContentType = WindowsRuntime]
$null = [Windows.UI.Notifications.KnownNotificationBindings, Windows.UI.Notifications, ContentType = WindowsRuntime]
$asTask = [System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
    $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' } | Select-Object -First 1
function Await($op, [Type]$type) {
    $t = $asTask.MakeGenericMethod($type).Invoke($null, @($op))
    if (-not $t.Wait(5000)) { throw 'timed out' }
    $t.Result
}

Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
using System.Windows.Forms;

public class Note { public uint Id; public string App = "", Title = "", Body = ""; public DateTime When; }

public class QuietForm : Form {
    public bool NoActivate = true;
    protected override bool ShowWithoutActivation { get { return NoActivate; } }
    protected override CreateParams CreateParams {
        get { CreateParams p = base.CreateParams; p.ExStyle |= 0x80 | 0x8; if (NoActivate) p.ExStyle |= 0x08000000; return p; }
    }
}

public static class BarNotify {
    [DllImport("shell32.dll")] static extern int SHQueryUserNotificationState(out int state);
    [DllImport("user32.dll")] static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);

    public static Color Bg = ColorTranslator.FromHtml("#2e3440"), Fg = ColorTranslator.FromHtml("#d8dee9"),
                        Accent = ColorTranslator.FromHtml("#88c0d0"), Dim = ColorTranslator.FromHtml("#4c566a"),
                        Hover = ColorTranslator.FromHtml("#3b4252");
    public static string BarLayout = "shibumi-top";
    public static List<uint> ToRemove = new List<uint>();
    static List<QuietForm> pops = new List<QuietForm>();
    static QuietForm panel;
    static List<Note> notes = new List<Note>();
    static DateTime hiddenAt = DateTime.MinValue;
    static float k = 1;
    static Font fApp, fTitle, fBody, fHead, fSmall, fNone;
    const int MaxPops = 4, ShowMs = 6000;

    public static void Init() {
        try { SetProcessDPIAware(); } catch { }
        Application.EnableVisualStyles();
        using (Graphics g = Graphics.FromHwnd(IntPtr.Zero)) k = g.DpiX / 96f;
        EnsureFonts();
    }
    static void EnsureFonts() {
        if (fApp == null) fApp = new Font("Segoe UI Semibold", 7.5f);
        if (fTitle == null) fTitle = new Font("Segoe UI Semibold", 10f);
        if (fBody == null) fBody = new Font("Segoe UI", 9f);
        if (fHead == null) fHead = new Font("Segoe UI Semibold", 11f);
        if (fSmall == null) fSmall = new Font("Segoe UI", 9f);
        if (fNone == null) fNone = new Font("Segoe UI", 9.5f);
    }
    static int S(int px) { return (int)Math.Round(px * k); }

    public static void SetTheme(string bg, string fg, string accent, string dim, string hover) {
        try { Bg = ColorTranslator.FromHtml(bg); Fg = ColorTranslator.FromHtml(fg); Accent = ColorTranslator.FromHtml(accent);
              Dim = ColorTranslator.FromHtml(dim); Hover = ColorTranslator.FromHtml(hover); } catch { }
    }

    // Do Not Disturb, Focus, full-screen games and presentations: no pop-ups (they still go in the list)
    public static bool Dnd;              // the bar's own Do Not Disturb (bell middle-click, or the list)
    public static string DndFile;
    public static bool Quiet() {
        if (Dnd) return true;
        int s; if (SHQueryUserNotificationState(out s) != 0) return false;
        return s == 2 || s == 3 || s == 4 || s == 6 || s == 7;
    }
    // Windows' own Do Not Disturb / Focus (quiet time)
    public static bool WindowsDnd() { int s; return SHQueryUserNotificationState(out s) == 0 && s == 6; }
    public static void SetDnd(bool on) {
        Dnd = on;
        try { if (on) System.IO.File.WriteAllText(DndFile, ""); else System.IO.File.Delete(DndFile); } catch { }
        if (on) foreach (QuietForm f in pops.ToArray()) Close(f);
        if (panel != null && panel.Visible) Fill();
    }

    static Rectangle Area() { return Screen.PrimaryScreen.WorkingArea; }   // the bar reserves its space, so this starts under it
    // The list opens on the screen whose bell was clicked (the pointer is on it), not always the main one
    static Rectangle panelArea = Rectangle.Empty;
    // New pop-ups show on the screen the pointer is on (where you're working), not always the main one
    static Rectangle popArea = Rectangle.Empty;

    static Label Text(string t, Font f, Color c, int width, int maxLines) {
        Label l = new Label(); l.Text = t; l.Font = f; l.ForeColor = c; l.BackColor = Color.Transparent;
        l.AutoSize = false; l.UseMnemonic = false; l.AutoEllipsis = true;
        Size need = TextRenderer.MeasureText(t, f, new Size(width, int.MaxValue), TextFormatFlags.WordBreak);
        int line = TextRenderer.MeasureText("Ag", f).Height;
        l.Size = new Size(width, Math.Min(need.Height, line * maxLines));
        return l;
    }

    static GraphicsPath RoundPath(Rectangle r, int rad) {
        GraphicsPath p = new GraphicsPath();
        int d = rad * 2;
        if (d <= 0 || r.Width <= 0 || r.Height <= 0) { p.AddRectangle(r); return p; }
        if (d > r.Width) d = r.Width;
        if (d > r.Height) d = r.Height;
        p.AddArc(r.X, r.Y, d, d, 180, 90);
        p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
        p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
        p.CloseFigure();
        return p;
    }

    static void ApplyRoundRegion(Control c, int rad) {
        if (c == null || c.Width <= 0 || c.Height <= 0) return;
        Region prev = c.Region;
        using (GraphicsPath gp = RoundPath(new Rectangle(0, 0, c.Width, c.Height), rad)) {
            c.Region = new Region(gp);
        }
        if (prev != null) prev.Dispose();
    }

    // One card: app name, title and text. Used by pop-ups and the list.
    static Panel Card(Note n, int width, bool inList) {
        EnsureFonts();
        Panel p = new Panel(); p.BackColor = inList ? Hover : Bg; p.Width = width;
        int pad = S(12), inner = width - pad * 2 - (inList ? S(22) : 0), y = S(10);
        Label app = Text(n.App.ToUpperInvariant(), fApp, Accent, inner, 1);
        app.Location = new Point(pad, y); p.Controls.Add(app); y += app.Height + S(2);
        if (n.Title.Length > 0) {
            Label t = Text(n.Title, fTitle, Fg, inner, 2);
            t.Location = new Point(pad, y); p.Controls.Add(t); y += t.Height + S(2);
        }
        if (n.Body.Length > 0) {
            Label b = Text(n.Body, fBody, Fg, inner, inList ? 4 : 3);
            b.Location = new Point(pad, y); p.Controls.Add(b); y += b.Height;
        }
        p.Height = y + S(10);
        if (inList) ApplyRoundRegion(p, S(10));
        return p;
    }

    static void Hook(Control c, EventHandler enter, EventHandler leave, MouseEventHandler click) {
        c.MouseEnter += enter; c.MouseLeave += leave; c.MouseUp += click;
        foreach (Control x in c.Controls) Hook(x, enter, leave, click);
    }

    public static void Popup(Note n) {
        if (Quiet() || (panel != null && panel.Visible)) return;
        int w = S(380), b = Math.Max(1, S(1));
        QuietForm f = new QuietForm();
        f.FormBorderStyle = FormBorderStyle.None; f.ShowInTaskbar = false; f.TopMost = true;
        f.StartPosition = FormStartPosition.Manual; f.BackColor = Dim; f.Padding = new Padding(b);   // subtle rounded border
        Panel c = Card(n, w - b * 2, false); c.Location = new Point(b, b);
        f.Controls.Add(c); f.ClientSize = new Size(w, c.Height + b * 2);
        ApplyRoundRegion(c, S(11));
        ApplyRoundRegion(f, S(12));
        f.Opacity = 0; f.Tag = n;
        Timer life = new Timer(); life.Interval = ShowMs;
        life.Tick += delegate { life.Stop(); Close(f); };
        Timer fade = new Timer(); fade.Interval = 15;
        fade.Tick += delegate { f.Opacity = Math.Min(1.0, f.Opacity + 0.12); if (f.Opacity >= 1) fade.Stop(); };
        Hook(c, delegate { life.Stop(); c.BackColor = Hover; }, delegate { c.BackColor = Bg; life.Start(); },
            delegate(object s, MouseEventArgs e) {
                if (e.Button == MouseButtons.Right) { lock (ToRemove) ToRemove.Add(n.Id); Close(f); }   // clear it
                else { Close(f); Toggle(); }                                                          // open the list
            });
        f.FormClosed += delegate { life.Dispose(); fade.Dispose(); };
        pops.Insert(0, f);
        popArea = Screen.FromPoint(Cursor.Position).WorkingArea;   // the screen you're on now: the whole stack moves there
        while (pops.Count > MaxPops) Close(pops[pops.Count - 1]);
        Layout();
        f.Show(); fade.Start(); life.Start();
    }

    static void Close(QuietForm f) { pops.Remove(f); if (!f.IsDisposed) f.Close(); Layout(); }

    static bool IsBottomBar() {
        return BarLayout != null && BarLayout.EndsWith("-bottom", StringComparison.OrdinalIgnoreCase);
    }
    static bool IsLeftBar() {
        return BarLayout != null && BarLayout.EndsWith("-left", StringComparison.OrdinalIgnoreCase);
    }

    static void Layout() {
        Rectangle a = popArea.IsEmpty ? Area() : popArea;
        bool leftBar = IsLeftBar();
        if (IsBottomBar()) {
            int xRight = a.Right - S(12);
            int y = a.Bottom - S(8);
            foreach (QuietForm f in pops) {
                y -= f.Height;
                f.Location = new Point(xRight - f.Width, y);
                y -= S(8);
            }
        } else {
            int y = a.Top + S(8);
            foreach (QuietForm f in pops) {
                int x = leftBar ? (a.Left + S(12)) : (a.Right - S(12) - f.Width);
                f.Location = new Point(x, y);
                y += f.Height + S(8);
            }
        }
    }

    public static void Dismiss(uint id) {
        foreach (QuietForm f in pops.ToArray()) if (((Note)f.Tag).Id == id) Close(f);
    }

    // ---------------- the list, from the bell ----------------
    public static void SetNotes(List<Note> list) {
        notes = list;
        if (panel != null && panel.Visible) Fill();
    }

    public static void Toggle() {
        if (panel != null && panel.Visible) { panel.Hide(); return; }
        if ((DateTime.Now - hiddenAt).TotalMilliseconds < 500) return;   // that click on the bell just closed it
        foreach (QuietForm f in pops.ToArray()) Close(f);
        panelArea = Screen.FromPoint(Cursor.Position).WorkingArea;
        if (panel == null) {
            panel = new QuietForm(); panel.NoActivate = false;
            panel.FormBorderStyle = FormBorderStyle.None; panel.ShowInTaskbar = false; panel.TopMost = true;
            panel.StartPosition = FormStartPosition.Manual; panel.KeyPreview = true;
            panel.KeyDown += delegate(object s, KeyEventArgs e) { if (e.KeyCode == Keys.Escape) panel.Hide(); };
            panel.Deactivate += delegate { panel.Hide(); };
            panel.VisibleChanged += delegate { if (!panel.Visible) hiddenAt = DateTime.Now; };
            Timer outside = new Timer(); outside.Interval = 100;     // a click anywhere else closes it
            outside.Tick += delegate {
                if (panel.Visible && Control.MouseButtons != MouseButtons.None && !panel.Bounds.Contains(Cursor.Position)) panel.Hide();
            };
            outside.Start();
        }
        Fill();
        panel.Show(); panel.Activate(); SetForegroundWindow(panel.Handle);
    }

    static void Fill() {
        EnsureFonts();
        int w = S(400), b = Math.Max(1, S(1));
        Rectangle a = panelArea.IsEmpty ? Area() : panelArea;
        panel.SuspendLayout();
        Control[] old = new Control[panel.Controls.Count];
        panel.Controls.CopyTo(old, 0);
        panel.Controls.Clear();
        foreach (Control c in old) c.Dispose();
        panel.BackColor = Dim; panel.Padding = new Padding(b);
        Panel body = new Panel(); body.BackColor = Bg; body.Location = new Point(b, b); body.Width = w - b * 2;
        panel.Controls.Add(body);

        Label head = Text("Notifications", fHead, Fg, S(200), 1);
        head.Location = new Point(S(16), S(14)); body.Controls.Add(head);
        if (notes.Count > 0) {
            Label clear = Text("Clear all", fSmall, Accent, S(76), 1);
            clear.TextAlign = ContentAlignment.MiddleCenter; clear.Cursor = Cursors.Hand;
            clear.BackColor = Hover;
            clear.Size = new Size(S(74), S(24));
            clear.Location = new Point(body.Width - S(90), S(12));
            ApplyRoundRegion(clear, S(6));
            clear.Click += delegate { lock (ToRemove) foreach (Note n in notes) ToRemove.Add(n.Id); notes = new List<Note>(); Fill(); };
            body.Controls.Add(clear);
        }

        bool on = Dnd || WindowsDnd();
        Label dnd = Text((on ? "\u25CF  " : "\u25CB  ") + "Do not disturb" + (on ? "  ·  On" : "  ·  Off") + (WindowsDnd() && !Dnd ? " (Windows)" : ""),
                         fSmall, on ? Accent : Fg, body.Width - S(32), 1);
        dnd.Cursor = Cursors.Hand;
        dnd.BackColor = Hover;
        dnd.TextAlign = ContentAlignment.MiddleLeft;
        dnd.Padding = new Padding(S(10), 0, 0, 0);
        dnd.Size = new Size(body.Width - S(32), S(28));
        dnd.Location = new Point(S(16), S(42));
        ApplyRoundRegion(dnd, S(7));
        dnd.Click += delegate { SetDnd(!Dnd); };
        body.Controls.Add(dnd);

        Panel list = new Panel(); list.AutoScroll = true; list.BackColor = Bg;
        list.Location = new Point(0, S(78)); list.Width = body.Width;
        body.Controls.Add(list);
        int y = S(4);
        if (notes.Count == 0) {
            Label none = Text("You're all caught up", fNone, Dim, body.Width - S(32), 1);
            none.TextAlign = ContentAlignment.MiddleCenter;
            none.Size = new Size(body.Width - S(32), S(38));
            none.Location = new Point(S(16), S(8)); list.Controls.Add(none); y = none.Bottom + S(12);
        }
        foreach (Note n in notes) {
            Note note = n;
            Panel c = Card(n, body.Width - S(32), true); c.Location = new Point(S(16), y);
            Label x = new Label(); x.Text = "\u2715"; x.Font = fSmall; x.ForeColor = Dim;
            x.BackColor = Color.Transparent;
            x.AutoSize = true; x.Cursor = Cursors.Hand; x.Location = new Point(c.Width - S(26), S(10));
            x.Click += delegate { lock (ToRemove) ToRemove.Add(note.Id); notes.Remove(note); Fill(); };
            c.Controls.Add(x); x.BringToFront();
            list.Controls.Add(c);
            y += c.Height + S(8);
        }
        int max = (int)(a.Height * 0.78) - S(86);
        list.Height = Math.Min(y + S(4), max);
        body.Height = list.Top + list.Height + S(10);
        panel.ClientSize = new Size(w, body.Height + b * 2);
        ApplyRoundRegion(body, S(13));
        ApplyRoundRegion(panel, S(14));
        int px = IsLeftBar() ? (a.Left + S(12)) : (a.Right - panel.Width - S(12));
        int py = IsBottomBar() ? (a.Bottom - panel.Height - S(8)) : (a.Top + S(8));
        px = Math.Max(a.Left + S(4), Math.Min(px, a.Right - panel.Width - S(4)));
        py = Math.Max(a.Top + S(4), Math.Min(py, a.Bottom - panel.Height - S(4)));
        panel.Location = new Point(px, py);
        panel.ResumeLayout();
    }
}
'@

[BarNotify]::Init()
[BarNotify]::DndFile = $dndFile
[BarNotify]::Dnd = Test-Path $dndFile

# Theme colours & bar layout: live palette.json overrides themes.json when matching current-theme
$scriptHere = Split-Path -Parent $MyInvocation.MyCommand.Path
$lastThemeSig = $null
function Load-Theme {
    try {
        $state = Join-Path $env:USERPROFILE '.config\desktop-theme'
        $cur = Join-Path $state 'current-theme'
        $pal = Join-Path $state 'palette.json'
        $lay = Join-Path $state 'bar-layout'
        $name = if (Test-Path $cur) { (Get-Content $cur -Raw).Trim() } else { 'nord' }
        $layout = if (Test-Path $lay) { (Get-Content $lay -Raw).Trim().ToLowerInvariant() } else { 'shibumi-top' }
        $palTicks = if (Test-Path $pal) { (Get-Item -LiteralPath $pal).LastWriteTimeUtc.Ticks } else { 0 }
        $sig = "$name|$palTicks|$layout"
        if ($sig -eq $script:lastThemeSig) { return }
        $script:lastThemeSig = $sig
        [BarNotify]::BarLayout = $layout
        $themesPath = Join-Path $scriptHere 'themes.json'
        if (-not (Test-Path -LiteralPath $themesPath)) { $themesPath = 'C:\Windows\Setup\Scripts\themes.json' }
        $t = (Get-Content $themesPath -Raw | ConvertFrom-Json).$name
        $bg = if ($t) { $t.background } else { '#2e3440' }
        $fg = if ($t) { $t.foreground } else { '#d8dee9' }
        $ac = if ($t) { $t.accent } else { '#88c0d0' }
        $dim = if ($t -and $t.color8) { $t.color8 } else { '#4c566a' }
        $hov = if ($t -and $t.color0) { $t.color0 } else { '#3b4252' }
        if (Test-Path $pal) {
            try {
                $pj = Get-Content $pal -Raw | ConvertFrom-Json
                if ($pj.theme -eq $name -and $pj.background -and $pj.foreground -and $pj.accent) {
                    $bg = $pj.background; $fg = $pj.foreground; $ac = $pj.accent
                }
            } catch { }
        }
        [BarNotify]::SetTheme($bg, $fg, $ac, $dim, $hov)
    } catch { }
}
Load-Theme

# Access to notifications
$listener = [Windows.UI.Notifications.Management.UserNotificationListener]::Current
$access = $listener.GetAccessStatus()
if ($access -ne 'Allowed') {
    try { $access = Await ($listener.RequestAccessAsync()) ([Windows.UI.Notifications.Management.UserNotificationListenerAccessStatus]) } catch { Log "access request failed: $_" }
}
if ("$access" -ne 'Allowed') {
    # Fallback: Windows keeps its own pop-ups (moved under the bar by Desktop-Shell) and the bell opens
    # Windows' notification list
    Log "No access to notifications ($access). Windows pop-ups stay on, moved under the bar."
    $fb = New-Object System.Windows.Forms.Timer; $fb.Interval = 200
    $fb.add_Tick({
        $tg = Join-Path $dir 'toggle'
        if (Test-Path $tg) { Remove-Item $tg -Force -ErrorAction SilentlyContinue; Start-Process 'ms-actioncenter:' }
        Remove-Item (Join-Path $dir 'clear'), (Join-Path $dir 'dnd') -Force -ErrorAction SilentlyContinue
    })
    $fb.Start(); [System.Windows.Forms.Application]::Run(); exit 1
}
# Tells Desktop-Shell that the bar owns notifications now, so it hides Windows' own pop-ups and panel
$active = New-Object System.Threading.Mutex($true, 'Local\BarNotifyActive')
Log 'Running: the bar owns notifications'

$listType = [System.Collections.Generic.IReadOnlyList[Windows.UI.Notifications.UserNotification]]
$toastKind = [Windows.UI.Notifications.NotificationKinds]::Toast
$generic = [Windows.UI.Notifications.KnownNotificationBindings]::ToastGeneric
$seen = New-Object 'System.Collections.Generic.HashSet[uint32]'
$first = $true
$appNames = @{}

function Read-Notes {
    $out = New-Object 'System.Collections.Generic.List[Note]'
    foreach ($u in (Await ($listener.GetNotificationsAsync($toastKind)) $listType)) {
        $n = New-Object Note
        $n.Id = $u.Id
        $n.When = $u.CreationTime.LocalDateTime
        try {
            $key = $u.AppInfo.AppUserModelId
            if (-not $appNames.ContainsKey($key)) { $appNames[$key] = $u.AppInfo.DisplayInfo.DisplayName }
            $n.App = [string]$appNames[$key]
        } catch { $n.App = 'App' }
        try {
            $texts = @($u.Notification.Visual.GetBinding($generic).GetTextElements() | ForEach-Object { $_.Text } | Where-Object { $_ })
            if ($texts.Count -gt 0) { $n.Title = $texts[0] }
            if ($texts.Count -gt 1) { $n.Body = ($texts[1..($texts.Count - 1)] -join "`n") }
        } catch { }
        $out.Add($n)
    }
    $out.Sort([Comparison[Note]] { param($a, $b) $b.When.CompareTo($a.When) })
    return , $out      # the comma keeps it a list (PowerShell 5.1 unrolls single items otherwise)
}

$lastBell = $null; $lastSig = $null; $tick = 0
$poll = New-Object System.Windows.Forms.Timer
$poll.Interval = 150
$poll.add_Tick({
    try {
        # Clicks on the bell (the bar writes these files), QuickSettings dismiss.<id>, and Super + N
        $tg = Join-Path $dir 'toggle'; $cl = Join-Path $dir 'clear'; $dn = Join-Path $dir 'dnd'
        if (Test-Path $dn) { Remove-Item $dn -Force -ErrorAction SilentlyContinue; [BarNotify]::SetDnd(-not [BarNotify]::Dnd) }
        if (Test-Path $tg) { Remove-Item $tg -Force -ErrorAction SilentlyContinue; [BarNotify]::Toggle() }
        if (Test-Path $cl) {
            Remove-Item $cl -Force -ErrorAction SilentlyContinue
            foreach ($n in Read-Notes) { [BarNotify]::ToRemove.Add($n.Id) }
        }
        foreach ($df in @(Get-ChildItem -LiteralPath $dir -Filter 'dismiss.*' -ErrorAction SilentlyContinue)) {
            $idPart = $df.Name.Substring(8)
            Remove-Item -LiteralPath $df.FullName -Force -ErrorAction SilentlyContinue
            [uint32]$uid = 0
            if ([uint32]::TryParse($idPart, [ref]$uid)) { [BarNotify]::ToRemove.Add($uid) }
        }
        # Cleared from a pop-up or the list: remove it from Windows too
        $ids = @(); [System.Threading.Monitor]::Enter([BarNotify]::ToRemove)
        try { $ids = @([BarNotify]::ToRemove); [BarNotify]::ToRemove.Clear() } finally { [System.Threading.Monitor]::Exit([BarNotify]::ToRemove) }
        foreach ($id in $ids) { try { $listener.RemoveNotification([uint32]$id) } catch { }; [BarNotify]::Dismiss([uint32]$id) }

        $script:tick++
        if ($ids.Count -eq 0 -and ($script:tick % 4) -ne 0) { return }   # read the list every 0.6 s
        if (($script:tick % 40) -eq 0) { Load-Theme }

        $notes = Read-Notes
        foreach ($n in $notes) {
            if ($seen.Add($n.Id) -and -not $script:first) { [BarNotify]::Popup($n) }
        }
        $script:first = $false
        $sig = ($notes | ForEach-Object { $_.Id }) -join ','
        if ($sig -ne $script:lastSig) {
            $script:lastSig = $sig
            [BarNotify]::SetNotes($notes)
            # Export live notifications as JSON for Win11 Magic Install QuickSettings.exe
            try {
                $nf = Join-Path $dir 'notifications.json'
                $items = @($notes | ForEach-Object {
                    [ordered]@{ id = "$($_.Id)"; app = "$($_.App)"; title = "$($_.Title)"; body = "$($_.Body)"; when = $_.When.ToString('HH:mm') }
                })
                $jsonOut = if ($items.Count -eq 0) { '[]' } elseif ($items.Count -eq 1) { '[' + ($items[0] | ConvertTo-Json -Compress) + ']' } else { ($items | ConvertTo-Json -Compress) }
                [IO.File]::WriteAllText($nf, $jsonOut, $utf8)
            } catch { }
        }
        $bell = if ([BarNotify]::Dnd -or [BarNotify]::WindowsDnd()) { $bellDnd } elseif ($notes.Count -gt 0) { $bellOn } else { $bellOff }
        if ($bell -ne $script:lastBell) { [IO.File]::WriteAllText($bellFile, $bell, $utf8); $script:lastBell = $bell }
    } catch { Log "tick: $_" }
})
$poll.Start()
[System.Windows.Forms.Application]::Run()
