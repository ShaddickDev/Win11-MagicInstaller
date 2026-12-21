using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;

[assembly: AssemblyTitle("Win11 Magic Install")]
[assembly: AssemblyDescription("Single-file self-extracting Windows 11 USB Builder")]
[assembly: AssemblyProduct("Win11 Magic Install")]
[assembly: AssemblyVersion("2.0.0.0")]

class Win11MagicInstallLauncher
{
    static int Main(string[] args)
    {
        try
        {
            string exePath = Assembly.GetExecutingAssembly().Location;
            string exeDir = Path.GetDirectoryName(exePath) ?? Environment.CurrentDirectory;

            if (args.Length >= 1 && (args[0] == "--version" || args[0] == "-v"))
            {
                Console.WriteLine("Win11 Magic Install (self-extracting launcher) " + ComputeResourceHash());
                return 0;
            }

            if (args.Length >= 1 && (args[0] == "--extract" || args[0] == "-x"))
            {
                string dest = args.Length >= 2 ? args[1] : Path.Combine(exeDir, "win11-magic-install");
                ExtractPayload(dest);
                Console.WriteLine("Extracted Win11 Magic Install to: " + dest);
                return 0;
            }

            string installDir = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "Win11 Magic Install");

            string hash = ComputeResourceHash();
            string hashFile = Path.Combine(installDir, ".payload-hash");
            string currentHash = File.Exists(hashFile) ? File.ReadAllText(hashFile).Trim() : "";

            if (!string.Equals(currentHash, hash, StringComparison.OrdinalIgnoreCase) ||
                !File.Exists(Path.Combine(installDir, "app", "make-usb.ps1")))
            {
                Console.WriteLine("Preparing Win11 Magic Install in " + installDir + "...");
                Directory.CreateDirectory(installDir);
                MigrateLegacyWin11Custom(installDir);
                ExtractPayload(installDir);
                File.WriteAllText(hashFile, hash, Encoding.ASCII);
            }
            else
            {
                MigrateLegacyWin11Custom(installDir);
            }

            RegisterNearbyIsos(exeDir, installDir);

            if (args.Length >= 1 && (args[0] == "--check-pc" || args[0] == "--pc-check"))
            {
                string checkPs = Path.Combine(installDir, "app", "check-pc.ps1");
                StringBuilder chkArgs = new StringBuilder("-NoProfile -ExecutionPolicy Bypass -File \"");
                chkArgs.Append(checkPs).Append("\"");
                for (int i = 1; i < args.Length; i++) chkArgs.Append(" ").Append(QuoteArg(args[i]));
                return RunProcess("powershell.exe", chkArgs.ToString(), installDir);
            }

            string psScript = Path.Combine(installDir, "app", "make-usb.ps1");
            StringBuilder psArgs = new StringBuilder();
            psArgs.Append("-NoProfile -ExecutionPolicy Bypass -File \"");
            psArgs.Append(psScript);
            psArgs.Append("\"");
            for (int i = 0; i < args.Length; i++)
            {
                psArgs.Append(" ");
                psArgs.Append(QuoteArg(args[i]));
            }

            return RunProcess("powershell.exe", psArgs.ToString(), installDir);
        }
        catch (Exception ex)
        {
            Console.Error.WriteLine("Win11 Magic Install failed to start: " + ex.Message);
            Console.Error.WriteLine(ex.ToString());
            try
            {
                Console.Error.WriteLine("\nPress Enter to close...");
                Console.ReadLine();
            }
            catch { }
            return 1;
        }
    }

    static Stream OpenPayloadStream()
    {
        Assembly asm = Assembly.GetExecutingAssembly();
        Stream s = asm.GetManifestResourceStream("payload.zip");
        if (s == null)
        {
            string[] names = asm.GetManifestResourceNames();
            for (int i = 0; i < names.Length; i++)
            {
                if (names[i].EndsWith("payload.zip", StringComparison.OrdinalIgnoreCase))
                {
                    s = asm.GetManifestResourceStream(names[i]);
                    break;
                }
            }
        }
        if (s == null)
            throw new InvalidOperationException("Embedded payload.zip resource not found.");
        return s;
    }

    static string ComputeResourceHash()
    {
        using (Stream s = OpenPayloadStream())
        using (SHA256 sha = SHA256.Create())
        {
            byte[] digest = sha.ComputeHash(s);
            StringBuilder sb = new StringBuilder(digest.Length * 2);
            for (int i = 0; i < digest.Length; i++)
                sb.Append(digest[i].ToString("x2"));
            return sb.ToString();
        }
    }

    static void ExtractPayload(string destDir)
    {
        Directory.CreateDirectory(destDir);
        string destFull = Path.GetFullPath(destDir);
        if (!destFull.EndsWith(Path.DirectorySeparatorChar.ToString()))
            destFull += Path.DirectorySeparatorChar;

        using (Stream s = OpenPayloadStream())
        using (ZipArchive zip = new ZipArchive(s, ZipArchiveMode.Read))
        {
            foreach (ZipArchiveEntry entry in zip.Entries)
            {
                string rel = entry.FullName.Replace('/', Path.DirectorySeparatorChar);
                if (string.IsNullOrEmpty(rel))
                    continue;
                string outPath = Path.GetFullPath(Path.Combine(destDir, rel));
                if (!outPath.StartsWith(destFull, StringComparison.OrdinalIgnoreCase))
                    continue;

                if (rel.EndsWith(Path.DirectorySeparatorChar.ToString()))
                {
                    Directory.CreateDirectory(outPath);
                    continue;
                }

                // Preserve user data files on upgrade if they already exist
                string lower = rel.ToLowerInvariant();
                if (File.Exists(outPath) &&
                    (lower == "profile.json" || lower == "pc-check.json" || lower == "apps\\winget.txt"))
                {
                    continue;
                }

                string parent = Path.GetDirectoryName(outPath);
                if (!string.IsNullOrEmpty(parent))
                    Directory.CreateDirectory(parent);

                using (Stream src = entry.Open())
                using (FileStream dst = new FileStream(outPath, FileMode.Create, FileAccess.Write, FileShare.None))
                {
                    src.CopyTo(dst);
                }
            }
        }
    }

    static void MigrateLegacyWin11Custom(string installDir)
    {
        try
        {
            string legacy = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                "Win11 Custom");
            if (!Directory.Exists(legacy)) return;
            foreach (string fn in new string[] { "profile.json", "pc-check.json" })
            {
                string src = Path.Combine(legacy, fn);
                string dst = Path.Combine(installDir, fn);
                if (File.Exists(src) && !File.Exists(dst)) File.Copy(src, dst, false);
            }
            string legApps = Path.Combine(legacy, "Apps");
            string dstApps = Path.Combine(installDir, "Apps");
            if (Directory.Exists(legApps))
            {
                Directory.CreateDirectory(dstApps);
                foreach (string f in Directory.GetFiles(legApps))
                {
                    string dst = Path.Combine(dstApps, Path.GetFileName(f));
                    if (!File.Exists(dst)) File.Copy(f, dst, false);
                }
            }
        }
        catch { }
    }

    static void RegisterNearbyIsos(string exeDir, string installDir)
    {
        try
        {
            if (string.Equals(Path.GetFullPath(exeDir).TrimEnd('\\'), Path.GetFullPath(installDir).TrimEnd('\\'), StringComparison.OrdinalIgnoreCase))
                return;

            List<string> found = new List<string>();
            foreach (string pattern in new string[] { "*.iso", "*.esd" })
            {
                string[] files = Directory.GetFiles(exeDir, pattern, SearchOption.TopDirectoryOnly);
                for (int i = 0; i < files.Length; i++)
                {
                    string f = files[i];
                    if (f.EndsWith("-custom.iso", StringComparison.OrdinalIgnoreCase))
                        continue;
                    found.Add(Path.GetFullPath(f));
                }
            }
            if (found.Count == 0)
                return;

            string workDir = Path.Combine(installDir, ".work");
            Directory.CreateDirectory(workDir);
            string addedFile = Path.Combine(workDir, "added-isos.txt");
            HashSet<string> existing = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            List<string> lines = new List<string>();
            if (File.Exists(addedFile))
            {
                string[] cur = File.ReadAllLines(addedFile);
                for (int i = 0; i < cur.Length; i++)
                {
                    string t = cur[i].Trim();
                    if (t.Length > 0 && existing.Add(t))
                        lines.Add(t);
                }
            }
            bool changed = false;
            for (int i = 0; i < found.Count; i++)
            {
                if (existing.Add(found[i]))
                {
                    lines.Add(found[i]);
                    changed = true;
                }
            }
            if (changed)
                File.WriteAllLines(addedFile, lines.ToArray(), Encoding.UTF8);
        }
        catch { }
    }

    static int RunProcess(string fileName, string arguments, string workDir)
    {
        ProcessStartInfo psi = new ProcessStartInfo();
        psi.FileName = fileName;
        psi.Arguments = arguments;
        psi.WorkingDirectory = workDir;
        psi.UseShellExecute = false;
        using (Process p = Process.Start(psi))
        {
            if (p == null)
                return 1;
            p.WaitForExit();
            return p.ExitCode;
        }
    }

    static string QuoteArg(string a)
    {
        if (string.IsNullOrEmpty(a))
            return "\"\"";
        if (a.IndexOf(' ') < 0 && a.IndexOf('\t') < 0 && a.IndexOf('"') < 0)
            return a;
        StringBuilder sb = new StringBuilder();
        sb.Append('"');
        int bs = 0;
        for (int i = 0; i < a.Length; i++)
        {
            char c = a[i];
            if (c == '\\') { bs++; }
            else if (c == '"') { sb.Append('\\', bs * 2 + 1); sb.Append('"'); bs = 0; }
            else { if (bs > 0) { sb.Append('\\', bs); bs = 0; } sb.Append(c); }
        }
        if (bs > 0) sb.Append('\\', bs * 2);
        sb.Append('"');
        return sb.ToString();
    }
}
