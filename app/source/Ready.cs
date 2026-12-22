// Ready.cs - keeps the launcher and the menus loaded, so they open at once.
// Each of them is a small program of its own. Starting one means starting .NET and compiling its code again every
// time, which is most of the wait. This program loads the same .exe files once, compiles them in the background, and
// runs them on a thread of its own when asked. It does nothing in between. If it isn't running, whoever wanted to open
// something starts the .exe as before.
// Asked with WM_COPYDATA on the hidden window "Win11MagicReady": the .exe name, a tab, its arguments (UTF-16).
// Built on the PC by Build-Tools.ps1 into "Win11 Magic Install Ready.exe" (strict C# 5).
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Reflection;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32;

static class ReadyApp
{
    [DllImport("user32.dll")] static extern bool SetProcessDPIAware();

    [STAThread]
    static void Main()
    {
        bool fresh;
        using (Mutex m = new Mutex(true, "Local\\Win11MagicReady", out fresh))
        {
            if (!fresh) return;
            try { SetProcessDPIAware(); } catch { }
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            // .NET ties these events to the first thread that asks for them. It has to be this one: the menus' threads end.
            SystemEvents.UserPreferenceChanged += delegate { };
            using (ReadyWindow w = new ReadyWindow())
            {
                Thread t = new Thread(w.LoadAll);
                t.IsBackground = true;
                t.Priority = ThreadPriority.BelowNormal;
                t.Start();
                Application.Run();
            }
        }
    }
}

sealed class Tool
{
    public string Path;
    public MethodInfo Main;
    public DateTime Stamp;
}

sealed class ReadyWindow : NativeWindow, IDisposable
{
    [StructLayout(LayoutKind.Sequential)] struct COPYDATA { public IntPtr Id; public int Size; public IntPtr Text; }
    [DllImport("user32.dll")] static extern void mouse_event(uint flags, int x, int y, int data, UIntPtr extra);

    // Most used first
    static readonly string[] Names = { "Launcher", "Menu", "QuickSettings", "Themes", "Keybinds", "Capture", "Apps" };
    readonly Dictionary<string, Tool> tools = new Dictionary<string, Tool>(StringComparer.OrdinalIgnoreCase);

    public ReadyWindow()
    {
        string dir = Path.GetDirectoryName(Application.ExecutablePath);
        foreach (string n in Names)
        {
            string file = "Win11 Magic Install " + n + ".exe";
            Tool t = new Tool();
            t.Path = Path.Combine(dir, file);
            tools[file] = t;
        }
        CreateParams cp = new CreateParams();
        cp.Caption = "Win11MagicReady";
        cp.ExStyle = 0x80;    // a tool window, never shown
        CreateHandle(cp);
    }

    public void Dispose() { DestroyHandle(); }

    protected override void WndProc(ref Message m)
    {
        if (m.Msg == 0x4A)
        {
            m.Result = IntPtr.Zero;
            try
            {
                COPYDATA d = (COPYDATA)Marshal.PtrToStructure(m.LParam, typeof(COPYDATA));
                if (d.Size > 0 && d.Size < 8192 && Open(Marshal.PtrToStringUni(d.Text, d.Size / 2))) m.Result = (IntPtr)1;
            }
            catch (Exception e) { Log(e); }
            return;
        }
        base.WndProc(ref m);
    }

    bool Open(string text)
    {
        string[] p = text.TrimEnd('\0').Split(new char[] { '\t' }, 2);
        Tool tool;
        if (!tools.TryGetValue(p[0], out tool) || !File.Exists(tool.Path)) return false;
        string[] args = p.Length > 1 ? p[1].Split(new char[] { ' ' }, StringSplitOptions.RemoveEmptyEntries) : new string[0];
        // Windows only lets the program that got the last input come to the front. An empty mouse event counts as input.
        mouse_event(1, 0, 0, 0, UIntPtr.Zero);
        Thread t = new Thread(delegate()
        {
            try { Load(tool).Invoke(null, new object[] { args }); }
            catch (Exception e)
            {
                // Open it the slow way, and stop: whoever opens the next one starts this again, fresh
                Log(e);
                try { Process.Start(new ProcessStartInfo(tool.Path, p.Length > 1 ? p[1] : "") { UseShellExecute = false }); } catch { }
                Environment.Exit(1);
            }
        });
        t.SetApartmentState(ApartmentState.STA);
        t.IsBackground = true;
        t.Start();
        return true;
    }

    // Loaded from memory, so an update can replace the .exe while this runs. A replaced .exe is loaded again.
    static MethodInfo Load(Tool t)
    {
        lock (t)
        {
            DateTime stamp = File.GetLastWriteTimeUtc(t.Path);
            if (t.Main == null || stamp != t.Stamp)
            {
                t.Main = Assembly.Load(File.ReadAllBytes(t.Path)).EntryPoint;
                t.Stamp = stamp;
            }
            return t.Main;
        }
    }

    public void LoadAll()
    {
        foreach (string n in Names)
        {
            Tool t = tools["Win11 Magic Install " + n + ".exe"];
            try { if (File.Exists(t.Path)) Compile(Load(t).Module.Assembly); }
            catch (Exception e) { Log(e); }
        }
        Thread w = new Thread(Warm);
        w.SetApartmentState(ApartmentState.STA);
        w.IsBackground = true;
        w.Priority = ThreadPriority.BelowNormal;
        w.Start();
    }

    // The first window of a program also waits for fonts, themes and .NET's drawing code. Makes one like the menus' and
    // draws it into a picture, without ever showing it, so the first real one doesn't wait.
    static void Warm()
    {
        try
        {
            using (Form f = new Form())
            using (TextBox box = new TextBox())
            using (Font icon = new Font("JetBrainsMono Nerd Font", 14f))
            using (Font text = new Font("Segoe UI", 11f))
            using (Bitmap b = new Bitmap(400, 200))
            using (Graphics g = Graphics.FromImage(b))
            using (System.Windows.Forms.Timer t = new System.Windows.Forms.Timer())
            {
                f.FormBorderStyle = FormBorderStyle.None;
                f.ShowInTaskbar = false;
                f.Opacity = 0.98;
                f.ClientSize = b.Size;
                box.BorderStyle = BorderStyle.None;
                box.Font = text;
                f.Controls.Add(box);
                IntPtr h = f.Handle;
                h = box.Handle;
                f.DrawToBitmap(b, new Rectangle(Point.Empty, b.Size));
                g.SmoothingMode = SmoothingMode.AntiAlias;
                using (GraphicsPath p = new GraphicsPath()) { p.AddArc(0, 0, 20, 20, 0, 90); g.FillPath(Brushes.Navy, p); }
                if (FontFamily.Families.Length == 0) return;    // the first look through the installed fonts is slow
                g.DrawString("Aa", text, Brushes.White, 0, 0);
                TextRenderer.DrawText(g, "Aa \U000F035C", icon, new Rectangle(0, 0, 200, 40), Color.White, TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix);
                TextRenderer.DrawText(g, "Aa", text, new Rectangle(0, 40, 200, 40), Color.White, TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis);
                TextRenderer.MeasureText("Aa", text);
                t.Interval = 1000;
                t.Start();
                Application.DoEvents();
            }
        }
        catch (Exception e) { Log(e); }
    }

    static void Compile(Assembly a)
    {
        const BindingFlags all = BindingFlags.DeclaredOnly | BindingFlags.Instance | BindingFlags.Static | BindingFlags.Public | BindingFlags.NonPublic;
        foreach (Type type in a.GetTypes())
        {
            if (type.ContainsGenericParameters) continue;
            List<MethodBase> list = new List<MethodBase>(type.GetMethods(all));
            list.AddRange(type.GetConstructors(all));
            foreach (MethodBase m in list)
            {
                if (m.IsAbstract || m.ContainsGenericParameters || m.GetMethodBody() == null) continue;
                try { RuntimeHelpers.PrepareMethod(m.MethodHandle); } catch { }
            }
        }
    }

    static void Log(Exception e)
    {
        try
        {
            string dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "CustomDesktop");
            Directory.CreateDirectory(dir);
            string f = Path.Combine(dir, "ready.log");
            if (File.Exists(f) && new FileInfo(f).Length > 100000) File.Delete(f);
            File.AppendAllText(f, DateTime.Now.ToString("s") + " " + e + "\r\n");
        }
        catch { }
    }
}
