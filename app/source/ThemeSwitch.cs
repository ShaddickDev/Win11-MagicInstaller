// ThemeSwitch.cs - changes the theme on everything you can see, right away.
// Built on the PC by Build-Tools.ps1 with Windows' own C# compiler into "Win11 Magic Install ThemeSwitch.exe".
//   ThemeSwitch nord                    a theme, with one of its wallpapers
//   ThemeSwitch -KeepWallpaper [-Auto]  recolour for the wallpaper that is on screen now (-Auto: only when it is a new one)
//   ThemeSwitch -Next                   the current theme's next wallpaper
//   ThemeSwitch -Prewarm                read the colours of all wallpapers now, so that switching never waits for a big picture
// It does the bar, borders, dock, wallpaper, Windows colours and lights itself. Then it starts Set-Theme.ps1 -Rest in the
// background for what is slow or out of sight: Windows Terminal, Flow Launcher, komorebi, the lock screen and Spotify.
// Set-Theme.ps1 and Next-Wallpaper.ps1 load this same code, so there is one version of it.
// What it did and how long each part took: ~\.config\desktop-theme\theme-switch.log
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Globalization;
using System.IO;
using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32;

public sealed class ThemeRequest
{
    public string Theme = "";
    public bool Keep, Auto, Next, NoSpotify;
    public bool StartRest = true;     // false when Set-Theme.ps1 goes on with the slow part itself
}

public static class ThemeSwitch
{
    [DllImport("user32.dll")] static extern bool SetProcessDPIAware();
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int SystemParametersInfo(int a, int b, string c, int d);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SendMessageTimeout(IntPtr h, uint m, UIntPtr w, string l, uint f, uint t, out UIntPtr r);

    public static readonly string StateDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), @".config\desktop-theme");
    static readonly UTF8Encoding Utf8 = new UTF8Encoding(false);
    const string EffectName = "Win11 Magic Theme";

    [STAThread]
    static int Main(string[] args)
    {
        try { SetProcessDPIAware(); } catch { }
        string dir = Path.GetDirectoryName(Application.ExecutablePath);
        ThemeRequest q = new ThemeRequest();
        foreach (string a in args)
        {
            switch (a.TrimStart('-', '/').ToLowerInvariant())
            {
                case "keepwallpaper": q.Keep = true; break;
                case "auto": q.Auto = true; break;
                case "next": q.Next = true; break;
                case "nospotify": q.NoSpotify = true; break;
                case "prewarm": Prewarm(dir); return 0;
                default: if (!a.StartsWith("-")) q.Theme = a; break;
            }
        }
        try { return Apply(dir, q) == null ? 1 : 0; }
        catch (Exception ex) { Log("Failed: " + ex.Message); return 1; }
    }

    // ---------------------------------------------------------------- files
    static string FilePath(string name) { return Path.Combine(StateDir, name); }
    // Other programs read and write these files at the same moments: wait for them instead of failing
    static T Patiently<T>(Func<T> what)
    {
        for (int i = 0; ; i++)
        {
            try { return what(); }
            catch (FileNotFoundException) { throw; }
            catch (DirectoryNotFoundException) { throw; }
            catch (IOException) { if (i >= 50) throw; }
            catch (UnauthorizedAccessException) { if (i >= 50) throw; }
            Thread.Sleep(20);
        }
    }
    // "" only when there is no such file. One that stays unreadable is an error: it must not pass for an empty one.
    static string ReadAll(string path)
    {
        try
        {
            return Patiently(delegate()
            {
                using (FileStream fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                using (StreamReader r = new StreamReader(fs)) return r.ReadToEnd();
            });
        }
        catch (FileNotFoundException) { return ""; }
        catch (DirectoryNotFoundException) { return ""; }
    }
    static string ReadLine1(string path) { return ReadAll(path).Split('\n')[0].Trim(); }
    static void Write(string path, string text) { Patiently(delegate() { File.WriteAllText(path, text, Utf8); return 0; }); }

    // The bar and the others may be reading the file at this moment: swap it in whole, and try again if it is held open
    static void WriteWhole(string path, string text)
    {
        string tmp = path + "." + Process.GetCurrentProcess().Id + ".tmp";
        File.WriteAllText(tmp, text, Utf8);
        for (int i = 0; i < 20; i++)
        {
            try
            {
                if (File.Exists(path)) File.Replace(tmp, path, null); else File.Move(tmp, path);
                return;
            }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
            Thread.Sleep(10);
        }
        try { Write(path, text); } finally { try { File.Delete(tmp); } catch { } }
    }

    public static void Log(string text)
    {
        try
        {
            string f = FilePath("theme-switch.log");
            FileInfo i = new FileInfo(f);
            if (i.Exists && i.Length > 100 * 1024)
            {
                string[] all = File.ReadAllLines(f);
                string[] last = new string[Math.Min(200, all.Length)];
                Array.Copy(all, all.Length - last.Length, last, 0, last.Length);
                File.WriteAllLines(f, last);
            }
            File.AppendAllText(f, DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss.fff", CultureInfo.InvariantCulture) + "  " + text + "\r\n");
        }
        catch { }
    }

    // A lock that also works between a normal and an administrator process. Null when it can't be had in time.
    public static Mutex Take(string name, int ms)
    {
        Mutex m = null;
        try
        {
            MutexSecurity sec = new MutexSecurity();
            sec.AddAccessRule(new MutexAccessRule(WindowsIdentity.GetCurrent().User, MutexRights.FullControl, AccessControlType.Allow));
            bool made;
            m = new Mutex(false, "Local\\" + name, out made, sec);
            try { if (m.WaitOne(ms)) return m; } catch (AbandonedMutexException) { return m; }
        }
        catch { }
        if (m != null) m.Dispose();
        return null;
    }
    public static void Release(Mutex m) { if (m != null) { try { m.ReleaseMutex(); } catch { } m.Dispose(); } }

    static bool Running(string name)
    {
        Process[] ps = Process.GetProcessesByName(name);
        foreach (Process p in ps) p.Dispose();
        return ps.Length > 0;
    }

    // ---------------------------------------------------------------- colours
    static double[] Rgb(string hex)
    {
        int n = Convert.ToInt32(hex.TrimStart('#'), 16);
        return new double[] { (n >> 16) & 255, (n >> 8) & 255, n & 255 };
    }
    static string ToHex(double r, double g, double b) { return "#" + ((int)Math.Round(r)).ToString("x2") + ((int)Math.Round(g)).ToString("x2") + ((int)Math.Round(b)).ToString("x2"); }
    static string Mix(string a, string b, double f)
    {
        double[] x = Rgb(a), y = Rgb(b);
        return ToHex(x[0] + (y[0] - x[0]) * f, x[1] + (y[1] - x[1]) * f, x[2] + (y[2] - x[2]) * f);
    }
    static double[] ToHsl(double r, double g, double b)
    {
        r /= 255; g /= 255; b /= 255;
        double mx = Math.Max(r, Math.Max(g, b)), mn = Math.Min(r, Math.Min(g, b)), l = (mx + mn) / 2;
        if (mx == mn) return new double[] { 0, 0, l };
        double d = mx - mn, s = l > 0.5 ? d / (2 - mx - mn) : d / (mx + mn);
        double h = mx == r ? (g - b) / d + (g < b ? 6 : 0) : mx == g ? (b - r) / d + 2 : (r - g) / d + 4;
        return new double[] { h * 60, s, l };
    }
    static string FromHsl(double h, double s, double l)
    {
        double c = (1 - Math.Abs(2 * l - 1)) * s, hp = ((h % 360) + 360) % 360 / 60, x = c * (1 - Math.Abs(hp % 2 - 1)), m = l - c / 2;
        double r, g, b;
        switch ((int)Math.Floor(hp))
        {
            case 0: r = c; g = x; b = 0; break;
            case 1: r = x; g = c; b = 0; break;
            case 2: r = 0; g = c; b = x; break;
            case 3: r = 0; g = x; b = c; break;
            case 4: r = x; g = 0; b = c; break;
            default: r = c; g = 0; b = x; break;
        }
        return ToHex((r + m) * 255, (g + m) * 255, (b + m) * 255);
    }
    static double Luma(string c)
    {
        double[] v = Rgb(c);
        for (int i = 0; i < 3; i++) { double x = v[i] / 255; v[i] = x <= 0.03928 ? x / 12.92 : Math.Pow((x + 0.055) / 1.055, 2.4); }
        return 0.2126 * v[0] + 0.7152 * v[1] + 0.0722 * v[2];
    }
    static double Contrast(string a, string b) { double x = Luma(a), y = Luma(b); return (Math.Max(x, y) + 0.05) / (Math.Min(x, y) + 0.05); }

    sealed class Theme
    {
        public string Key, Bg, Fg, Accent, Red;
        public bool Light;
    }

    static Theme FindTheme(string scripts, string key, List<string> names)
    {
        string f = Path.Combine(scripts, "themes.json");
        if (!File.Exists(f)) f = @"C:\Windows\Setup\Scripts\themes.json";
        Theme found = null;
        foreach (Match m in Regex.Matches(File.ReadAllText(f), "\"([a-z0-9-]+)\"\\s*:\\s*\\{([^}]*)\\}"))
        {
            names.Add(m.Groups[1].Value);
            if (!string.Equals(m.Groups[1].Value, key, StringComparison.OrdinalIgnoreCase)) continue;
            string body = m.Groups[2].Value;
            found = new Theme();
            found.Key = m.Groups[1].Value;
            found.Bg = Pick(body, "background"); found.Fg = Pick(body, "foreground");
            found.Accent = Pick(body, "accent"); found.Red = Pick(body, "color1");
            found.Light = Regex.IsMatch(body, "\"light\"\\s*:\\s*true");
        }
        return found;
    }
    static string Pick(string json, string key)
    {
        Match m = Regex.Match(json, "\"" + key + "\"\\s*:\\s*\"(#[0-9a-fA-F]{6})\"");
        return m.Success ? m.Groups[1].Value : "#808080";
    }

    // A wallpaper's colours, pywal-style:
    //   Dark / Light - the hue of its darkest / brightest third: the bar's background on dark / light themes
    //   Accent       - its most common vivid hue; null for a black-and-white picture
    sealed class WallColours { public double[] Dark, Light, Accent; }

    static WallColours ReadColours(string path)
    {
        const int W = 96, H = 54;
        byte[] px = new byte[W * H * 4];
        using (FileStream fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
        using (Image img = Image.FromStream(fs, false, false))
        using (Bitmap bmp = new Bitmap(W, H, PixelFormat.Format32bppArgb))
        {
            using (Graphics g = Graphics.FromImage(bmp)) { g.InterpolationMode = InterpolationMode.HighQualityBilinear; g.DrawImage(img, 0, 0, W, H); }
            BitmapData d = bmp.LockBits(new Rectangle(0, 0, W, H), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
            try { Marshal.Copy(d.Scan0, px, 0, px.Length); } finally { bmp.UnlockBits(d); }
        }
        int n = W * H;
        double[] luma = new double[n];
        int[] order = new int[n];
        double[,] bins = new double[18, 4];
        for (int i = 0; i < n; i++)
        {
            int b = px[i * 4], g = px[i * 4 + 1], r = px[i * 4 + 2];
            luma[i] = 0.299 * r + 0.587 * g + 0.114 * b;
            order[i] = i;
            double mx = Math.Max(r, Math.Max(g, b)), mn = Math.Min(r, Math.Min(g, b));
            double sat = mx > 0 ? (mx - mn) / mx : 0, val = mx / 255;
            if (sat < 0.18 || val < 0.25) continue;
            int k = (int)Math.Floor(Color.FromArgb(r, g, b).GetHue() / 20) % 18;
            double w = sat * val;
            bins[k, 0] += r * w; bins[k, 1] += g * w; bins[k, 2] += b * w; bins[k, 3] += w;
        }
        Array.Sort(luma, order);
        int third = (int)Math.Round(n / 3.0), top = 0;
        WallColours c = new WallColours();
        c.Dark = Average(px, order, 0, third);
        c.Light = Average(px, order, n - third, third);
        for (int k = 1; k < 18; k++) if (bins[k, 3] > bins[top, 3]) top = k;
        double t = bins[top, 3];
        if (t >= n * 0.004) c.Accent = ToHsl(bins[top, 0] / t, bins[top, 1] / t, bins[top, 2] / t);    // enough of it is coloured
        return c;
    }
    static double[] Average(byte[] px, int[] order, int from, int count)
    {
        double r = 0, g = 0, b = 0;
        for (int i = from; i < from + count; i++) { int p = order[i] * 4; b += px[p]; g += px[p + 1]; r += px[p + 2]; }
        return ToHsl(r / count, g / count, b / count);
    }

    // Reading a 15 MB picture takes longer than everything else together, so the answer is kept per file
    static string CacheFile { get { return FilePath("wallpaper-colours.tsv"); } }
    static string CacheKey(string path)
    {
        FileInfo i = new FileInfo(path);
        return i.FullName + "\t" + i.LastWriteTimeUtc.Ticks + "\t" + i.Length + "\t";
    }
    static string Nums(double[] v)
    {
        if (v == null) return "-";
        return string.Join(" ", Array.ConvertAll(v, delegate(double x) { return x.ToString("R", CultureInfo.InvariantCulture); }));
    }
    static double[] Nums(string s)
    {
        if (s == "-") return null;
        return Array.ConvertAll(s.Split(' '), delegate(string x) { return double.Parse(x, CultureInfo.InvariantCulture); });
    }
    static WallColours GetColours(string path, out bool cached)
    {
        cached = false;
        try
        {
            string key = CacheKey(path);
            foreach (string line in ReadAll(CacheFile).Split('\n'))
            {
                if (!line.StartsWith(key, StringComparison.OrdinalIgnoreCase)) continue;
                try
                {
                    string[] v = line.Substring(key.Length).Trim().Split('\t');
                    WallColours c = new WallColours();
                    c.Dark = Nums(v[0]); c.Light = Nums(v[1]); c.Accent = Nums(v[2]);
                    if (c.Dark.Length == 3 && c.Light.Length == 3) { cached = true; return c; }
                }
                catch { }
            }
            WallColours fresh = ReadColours(path);
            Remember(key, fresh);
            return fresh;
        }
        catch { return null; }
    }
    static void Remember(string key, WallColours c)
    {
        Mutex m = Take("Win11MagicWallColours", 1000);
        try
        {
            string own = key.Substring(0, key.IndexOf('\t') + 1);
            StringBuilder sb = new StringBuilder();
            foreach (string line in ReadAll(CacheFile).Split('\n'))
            {
                string l = line.TrimEnd('\r');
                int t = l.IndexOf('\t');
                if (t <= 0 || l.StartsWith(own, StringComparison.OrdinalIgnoreCase) || !File.Exists(l.Substring(0, t))) continue;    // replaced or gone
                sb.Append(l).Append("\r\n");
            }
            sb.Append(key).Append(Nums(c.Dark)).Append('\t').Append(Nums(c.Light)).Append('\t').Append(Nums(c.Accent)).Append("\r\n");
            WriteWhole(CacheFile, sb.ToString());
        }
        catch { }
        finally { Release(m); }
    }

    // ---------------------------------------------------------------- wallpapers
    static string PicturesDir { get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyPictures), "Wallpapers"); } }

    // Community wallpapers of one theme, by name ("catppuccin-*" doesn't count "catppuccin-latte-*")
    static List<string> Community(string theme, List<string> names)
    {
        List<string> list = new List<string>();
        if (!Directory.Exists(PicturesDir)) return list;
        foreach (string f in Directory.GetFiles(PicturesDir, theme + "-*"))
        {
            string n = Path.GetFileName(f), ext = Path.GetExtension(f).ToLowerInvariant();
            if (ext != ".png" && ext != ".jpg" && ext != ".jpeg") continue;
            bool other = false;
            foreach (string k in names)
                if (k.StartsWith(theme + "-", StringComparison.OrdinalIgnoreCase) && n.StartsWith(k + "-", StringComparison.OrdinalIgnoreCase)) other = true;
            if (!other) list.Add(f);
        }
        list.Sort(StringComparer.CurrentCultureIgnoreCase);
        return list;
    }
    public static bool HasCommunity(string scripts, string theme)
    {
        List<string> names = new List<string>();
        FindTheme(scripts, theme, names);
        return Community(theme, names).Count > 0;
    }

    static string MadePath(string theme) { return Path.Combine(PicturesDir, "theme-" + theme + ".png"); }

    // A plain wallpaper in the theme's own colours, for themes that have no others (and part of the rotation)
    static string MakeWallpaper(Theme t)
    {
        int w = 0, h = 0;
        foreach (Screen s in Screen.AllScreens) { w = Math.Max(w, s.Bounds.Width); h = Math.Max(h, s.Bounds.Height); }
        if (w < 640 || h < 480) { w = 2560; h = 1440; }
        string file = MadePath(t.Key);
        try
        {
            if (File.Exists(file))
                using (FileStream fs = File.OpenRead(file)) using (Image old = Image.FromStream(fs, false, false)) if (old.Width == w && old.Height == h) return file;
        }
        catch { }
        Directory.CreateDirectory(PicturesDir);
        Color bg = ColorTranslator.FromHtml(t.Bg), ac = ColorTranslator.FromHtml(t.Accent);
        Rectangle all = new Rectangle(0, 0, w, h);
        string tmp = file + "." + Process.GetCurrentProcess().Id + ".tmp";
        using (Bitmap bmp = new Bitmap(w, h))
        {
            using (Graphics g = Graphics.FromImage(bmp))
            using (LinearGradientBrush grad = new LinearGradientBrush(all, bg, ColorTranslator.FromHtml(Mix(t.Bg, t.Accent, 0.18)), 60f))
            using (GraphicsPath path = new GraphicsPath())
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.FillRectangle(grad, all);
                path.AddEllipse((int)(w * 0.45), (int)(h * 0.35), (int)(w * 0.9), (int)(h * 1.1));    // soft accent glow, bottom right
                using (PathGradientBrush glow = new PathGradientBrush(path))
                {
                    glow.CenterColor = Color.FromArgb(70, ac);
                    glow.SurroundColors = new Color[] { Color.FromArgb(0, ac) };
                    g.FillPath(glow, path);
                }
            }
            bmp.Save(tmp, ImageFormat.Png);
        }
        try { File.Delete(file); File.Move(tmp, file); return file; }
        catch (IOException) { return tmp; }
    }

    static string CurrentWallpaper()
    {
        string v = null;
        using (RegistryKey k = Registry.CurrentUser.OpenSubKey(@"Control Panel\Desktop")) if (k != null) v = k.GetValue("WallPaper") as string;
        if (!string.IsNullOrEmpty(v) && File.Exists(v)) return v;
        v = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), @"Microsoft\Windows\Themes\TranscodedWallpaper");    // the original isn't a plain file
        return File.Exists(v) ? v : null;
    }

    // Everything the next switches need, worked out ahead of them at low priority
    public static void Prewarm(string scripts)
    {
        Mutex only = Take("Win11MagicThemePrewarm", 0);
        if (only == null) return;
        try
        {
            try { Process.GetCurrentProcess().PriorityClass = ProcessPriorityClass.BelowNormal; } catch { }
            List<string> names = new List<string>();
            Theme t = FindTheme(scripts, ReadLine1(FilePath("current-theme")), names);
            if (t != null) MakeWallpaper(t);
            if (!Directory.Exists(PicturesDir)) return;
            foreach (string f in Directory.GetFiles(PicturesDir))
            {
                string ext = Path.GetExtension(f).ToLowerInvariant();
                bool cached;
                if (ext == ".png" || ext == ".jpg" || ext == ".jpeg") GetColours(f, out cached);
            }
        }
        catch (Exception ex) { Log("Prewarm: " + ex.Message); }
        finally { Release(only); }
    }

    // ---------------------------------------------------------------- the switch
    // Returns the id of this change (also in palette.json, so the slow part can tell when a newer one has taken over),
    // "" when there was nothing to do, null when there is no such theme.
    public static string Apply(string scripts, ThemeRequest q)
    {
        Stopwatch clock = Stopwatch.StartNew();
        Directory.CreateDirectory(StateDir);
        string id, wall, notes;
        Theme t;
        Thread later = null, lights;
        long lit = -1;
        Mutex turn = Take("Win11MagicThemeSwitch", 15000);     // two quick picks: one after the other, the last one stays
        try
        {
            List<string> names = new List<string>();
            string now = ReadLine1(FilePath("current-theme"));
            string key = string.IsNullOrEmpty(q.Theme) || q.Next ? (now.Length > 0 ? now : "nord") : q.Theme;
            t = FindTheme(scripts, key, names);
            if (t == null) return null;
            bool match = !File.Exists(FilePath("no-wallpaper-match"));

            bool change = !q.Keep;
            if (q.Keep) wall = CurrentWallpaper();
            else
            {
                List<string> walls = Community(t.Key, names);
                if (q.Next)
                {
                    if (File.Exists(MadePath(t.Key))) walls.Add(MadePath(t.Key));
                    string shown = CurrentWallpaper() ?? "";
                    int at = walls.FindIndex(delegate(string p) { return string.Equals(p, shown, StringComparison.OrdinalIgnoreCase); });
                    wall = walls.Count > 0 ? walls[(at + 1) % walls.Count] : MakeWallpaper(t);
                }
                else wall = walls.Count > 0 ? walls[new Random().Next(walls.Count)] : MakeWallpaper(t);
            }
            if (q.Auto && (!match || wall == null)) return "";
            string stamp = wall == null ? "" : t.Key + "|" + wall + "|" + File.GetLastWriteTimeUtc(wall).Ticks;
            if (q.Auto && ReadLine1(FilePath("synced-wallpaper")) == stamp) return "";

            // the theme's colours, tinted by the wallpaper
            string bg = t.Bg, fg = t.Fg, ac = t.Accent;
            bool cached = false;
            WallColours wc = match && wall != null ? GetColours(wall, out cached) : null;
            if (wc != null)
            {
                double[] own = Rgb(t.Bg), tint = t.Light ? wc.Light : wc.Dark;
                // Background: the theme's own lightness, in the wallpaper's hue (kept gentle, so text stays easy to read)
                double tintS = Math.Min(tint[1] * 1.4, 0.38);
                bg = FromHsl(tint[0], tintS < 0.04 ? 0 : tintS, ToHsl(own[0], own[1], own[2])[2]);
                if (wc.Accent != null)
                {
                    double aS = Math.Min(Math.Max(wc.Accent[1], 0.45), 0.85);
                    double aL = t.Light ? Math.Min(Math.Max(wc.Accent[2], 0.32), 0.48) : Math.Min(Math.Max(wc.Accent[2], 0.6), 0.78);
                    ac = FromHsl(wc.Accent[0], aS, aL);
                    // Readable on the bar: push it lighter (darker on light themes) until it stands out from the background
                    for (int i = 0; i < 10 && Contrast(ac, bg) < 3.0; i++)
                    {
                        aL = t.Light ? aL - 0.04 : aL + 0.03;
                        ac = FromHsl(wc.Accent[0], aS, Math.Min(Math.Max(aL, 0.05), 0.95));
                    }
                }
                if (Contrast(fg, bg) < 4.5) bg = t.Bg;    // never at the cost of readable text
            }
            long tColours = clock.ElapsedMilliseconds;

            // Marked as synced before the wallpaper changes, so the wallpaper watcher knows this one is done
            if (wall != null) Write(FilePath("synced-wallpaper"), stamp + "\r\n");
            id = DateTime.UtcNow.Ticks.ToString(CultureInfo.InvariantCulture);
            string palette = "{\r\n    \"theme\":  \"" + t.Key + "\",\r\n    \"background\":  \"" + bg + "\",\r\n    \"foreground\":  \"" + fg
                + "\",\r\n    \"accent\":  \"" + ac + "\",\r\n    \"wallpaper\":  \"" + (wall ?? "").Replace("\\", "\\\\").Replace("\"", "\\\"")
                + "\",\r\n    \"fromWallpaper\":  " + (match && wall != null ? "true" : "false") + ",\r\n    \"id\":  \"" + id + "\"\r\n}\r\n";
            WriteWhole(FilePath("palette.json"), palette);
            if (now != t.Key) WriteWhole(FilePath("current-theme"), t.Key + "\r\n");
            Signal("Win11MagicBarReload"); Signal("Win11MagicShellReload"); Signal("Win11MagicDockReload");
            try { WriteYasb(t, bg, fg, ac); } catch (Exception ex) { Log("YASB: " + ex.Message); }
            long tSignal = clock.ElapsedMilliseconds;

            lights = new Thread(delegate() { try { if (SendLights(bg, ac)) lit = clock.ElapsedMilliseconds; } catch (Exception ex) { Log("Lights: " + ex.Message); } });
            lights.IsBackground = true; lights.Start();
            Thread wm = new Thread(TellWindowManager);
            wm.IsBackground = true; wm.Start();

            using (RegistryKey k = Registry.CurrentUser.CreateSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize"))
            {
                k.SetValue("AppsUseLightTheme", t.Light ? 1 : 0, RegistryValueKind.DWord);
                k.SetValue("SystemUsesLightTheme", t.Light ? 1 : 0, RegistryValueKind.DWord);
            }
            double[] a = Rgb(ac);
            using (RegistryKey k = Registry.CurrentUser.CreateSubKey(@"Software\Microsoft\Windows\DWM"))
                k.SetValue("AccentColor", unchecked((int)(0xff000000u | (uint)a[2] << 16 | (uint)a[1] << 8 | (uint)a[0])), RegistryValueKind.DWord);

            if (change)
            {
                using (RegistryKey k = Registry.CurrentUser.CreateSubKey(@"Control Panel\Desktop"))
                {
                    k.SetValue("WallpaperStyle", "10"); k.SetValue("TileWallpaper", "0");
                }
                SystemParametersInfo(20, 0, wall, 3);
                Signal("Win11MagicShellReload");      // our own desktop reads the picture's path from the registry
            }
            notes = "colours " + tColours + " ms" + (cached || wc == null ? "" : " (picture read)") + ", bar told " + tSignal + " ms, wallpaper " + (change ? clock.ElapsedMilliseconds + " ms" : "kept");
            // Every open window hears about the new colours; one that is stuck must not hold up the rest
            later = new Thread(delegate()
            {
                UIntPtr r;
                SendMessageTimeout((IntPtr)0xffff, 0x1A, UIntPtr.Zero, "ImmersiveColorSet", 2, 300, out r);
            });
            later.IsBackground = true; later.Start();
        }
        finally { Release(turn); }

        lights.Join(2000);
        if (q.StartRest)
        {
            // Not told directly: start the sync now, beside the slow part instead of after it has started
            string sync = Path.Combine(scripts, "Sync-SignalRGB.ps1");
            bool syncNow = lit < 0 && File.Exists(FilePath("signalrgb-sync")) && File.Exists(sync);
            if (syncNow)
            {
                try { using (Process.Start(new ProcessStartInfo("conhost.exe", "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File \"" + sync + "\" -Sync") { UseShellExecute = false, CreateNoWindow = true })) { } }
                catch (Exception ex) { syncNow = false; Log("Sync-SignalRGB.ps1 did not start: " + ex.Message); }
            }
            string args = "--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File \"" + Path.Combine(scripts, "Set-Theme.ps1") + "\" " + t.Key + " -Rest -Id " + id
                + (q.Keep ? " -KeepWallpaper" : "") + (q.Auto ? " -Auto" : "") + (q.NoSpotify || q.Next ? " -NoSpotify" : "") + (syncNow ? " -NoLights" : "");
            try { using (Process.Start(new ProcessStartInfo("conhost.exe", args) { UseShellExecute = false, CreateNoWindow = true })) { } }
            catch (Exception ex) { Log("Set-Theme.ps1 did not start: " + ex.Message); }
        }
        later.Join(5000);
        Log(t.Key + " " + id + ": " + notes + ", lights " + (lit < 0 ? "left to the sync" : lit + " ms") + ", all windows " + clock.ElapsedMilliseconds + " ms");
        return id;
    }

    static void Signal(string name)
    {
        try { using (EventWaitHandle ev = EventWaitHandle.OpenExisting("Local\\" + name)) ev.Set(); } catch { }
    }

    static void TellWindowManager()
    {
        try
        {
            if (!Running("Win11 Magic Install WM")) return;
            using (NamedPipeClientStream p = new NamedPipeClientStream(".", "Win11MagicWM", PipeDirection.InOut))
            {
                p.Connect(500);
                byte[] b = Encoding.UTF8.GetBytes("reload-theme");
                p.Write(b, 0, b.Length); p.Flush();
                p.Read(new byte[1024], 0, 1024);
            }
        }
        catch { }
    }

    // The YASB bar reads its colours from a marked block in styles.css, and reloads that file by itself
    static void WriteYasb(Theme t, string bg, string fg, string ac)
    {
        string css = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), @".config\yasb\styles.css");
        const string shipped = @"C:\Windows\Setup\Files\yasb\styles.css", mark = "theme-colors-start";
        string old = ReadAll(css), text = old;
        if (!text.Contains(mark)) text = ReadAll(shipped);
        if (!text.Contains(mark)) return;
        string line15 = Mix(bg, fg, 0.15);
        string nl = text.Contains("\r\n") ? "\r\n" : "\n";
        string block = string.Join(nl, new string[] {
            "    /* theme-colors-start (Set-Theme.ps1 rewrites this block; now: " + t.Key + ") */",
            "    --background: " + bg + ";", "    --background2: " + line15 + ";", "    --accent: " + ac + ";", "    --text: " + fg + ";",
            "    --accentText: " + bg + ";", "    --hover: " + Mix(bg, fg, 0.25) + ";", "    --mutedBG: " + Mix(bg, fg, 0.08) + ";",
            "    --border: " + line15 + ";", "    --redFlash: " + t.Red + ";", "    --subtext: " + Mix(bg, fg, 0.7) + ";", "    /* theme-colors-end */", "" });
        text = Regex.Replace(text, @"(?s)[ \t]*/\* theme-colors-start.*?theme-colors-end \*/\r?\n", block.Replace("$", "$$"));
        if (text == old) return;
        Directory.CreateDirectory(Path.GetDirectoryName(css));
        Write(css, text);     // in place: YASB watches this very file
    }

    // The usual case only: SignalRGB is running with our effect loaded, so it just needs the new colours. Anything else
    // (first time, an updated effect, SignalRGB closed) is left to Sync-SignalRGB.ps1, which runs after this every time.
    static bool SendLights(string bg, string ac)
    {
        if (!File.Exists(FilePath("signalrgb-sync"))) return false;
        string launcher = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), @"VortxEngine\SignalRgbLauncher.exe");
        string known = FilePath("signalrgb-effect");
        if (!File.Exists(launcher) || !File.Exists(known)) return false;
        if (new WindowsPrincipal(WindowsIdentity.GetCurrent()).IsInRole(WindowsBuiltInRole.Administrator)) return false;    // it would inherit that
        Mutex turn = Take("Win11MagicSignalRgbSync", 0);
        if (turn == null) return false;       // a sync is busy; the one after this takes the newest colours
        try
        {
            string[] k = ReadAll(known).Replace("\r", "").Split('\n');       // code, when it was written, colours last sent
            long since;
            if (k.Length < 2 || !long.TryParse(k[1], out since)) return false;
            Process[] ps = Process.GetProcessesByName("SignalRgb");
            if (ps.Length == 0 || ps[0].StartTime.ToUniversalTime().Ticks < since) return false;
            string shown = null;
            using (RegistryKey r = Registry.CurrentUser.OpenSubKey(@"Software\WhirlwindFX\SignalRgb\effects\selected")) if (r != null) shown = r.GetValue("name") as string;
            string both = bg + " " + ac;
            if (k.Length > 2 && k[2] == both && shown == EffectName) return false;       // already on: sending it again blinks
            string url = "--url=\"effect/apply/" + Uri.EscapeDataString(EffectName) + "?color1=" + bg.TrimStart('#') + "&color2=" + ac.TrimStart('#') + "&-silentlaunch-\"";
            using (Process.Start(new ProcessStartInfo(launcher, url) { UseShellExecute = false, CreateNoWindow = true })) { }
            File.WriteAllLines(known, new string[] { k[0], k[1], both });
            File.AppendAllText(FilePath("signalrgb-sync.log"), DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss", CultureInfo.InvariantCulture) + "  Sent " + bg + " / " + ac + " to SignalRGB.\r\n");
            return true;
        }
        finally { Release(turn); }
    }
}
