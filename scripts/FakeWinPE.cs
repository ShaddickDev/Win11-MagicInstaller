// Stand-ins for the Windows Setup tools autowipe.cmd calls, for scripts/test-autowipe.ps1. One program, copied under
// each tool's name. It never touches a real disk: "drives" are folders under %FAKE_ROOT% given a letter with subst.
// %FAKE% holds comma separated faults, for example "blank,cleanfail".
using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;

static class FakeWinPE
{
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    static extern bool DefineDosDevice(int flags, string device, string target);

    static readonly string Root = Environment.GetEnvironmentVariable("FAKE_ROOT");
    static readonly string Faults = "," + Environment.GetEnvironmentVariable("FAKE") + ",";
    static bool Has(string f) { return Faults.Contains("," + f + ","); }
    static void Say(string s) { Console.WriteLine(s); }

    static int Main(string[] a)
    {
        string me = Path.GetFileNameWithoutExtension(Environment.GetCommandLineArgs()[0]).ToLowerInvariant();
        string all = string.Join(" ", a);
        if (me != "ping") File.AppendAllText(Path.Combine(Root, "calls.txt"), me + " " + all + "\r\n");
        switch (me)
        {
            case "reg":
                if (all.Contains("PEFirmwareType")) Say("    PEFirmwareType    REG_DWORD    " + (Has("bios") ? "0x1" : "0x2"));
                return 0;
            case "dism": return Dism(all);
            case "diskpart": return Diskpart(File.ReadAllLines(a[1]));
            case "format":
                if (all.Contains("FAT32") && (Has("efifail") || (Has("needfull") && all.Contains("/Q")) || (Has("neednotrim") && !all.Contains("/NoTrim")))) { Say("Incorrect function."); return 4; }
                if (all.Contains("NTFS") && Has("ntfsfail")) { Say("Incorrect function."); return 4; }
                Say("Format complete."); return 0;
            case "w11m-fat32":
                if (Has("rawfail") || (Has("rawntfsfail") && all.Contains("--ntfs"))) { Say("error: write test: writing failed with 1 Incorrect function."); return 3; }
                if (all.Contains("--boot")) { Say("the PC starts Windows on drive 0 next (Boot0009)"); return 0; }
                Say("Windows sees " + a[0] + (all.Contains("--ntfs") ? " as NTFS" : " as FAT32")); return 0;
            case "chkdsk": return 0;
            case "bcdboot":
                if (Has("bcdfail") || (Has("bcdonce") && Count("bcd") == 1)) { Say("Failure when attempting to copy boot files."); return 1; }
                return 0;
        }
        return 0;   // ping, fsutil, drvload, wpeutil
    }

    static int Count(string name)
    {
        string f = Path.Combine(Root, name + ".count");
        int n = File.Exists(f) ? int.Parse(File.ReadAllText(f)) : 0;
        File.WriteAllText(f, (++n).ToString());
        return n;
    }

    static int Dism(string all)
    {
        if (all.Contains("Get-WimInfo"))
        {
            Say("Index : 1\r\nName : Windows 11 Home\r\n\r\nIndex : 6\r\nName : " + (Has("nopro") ? "Windows 11 Education" : "Windows 11 Pro"));
            return 0;
        }
        if (all.Contains("Apply-Image"))
        {
            if (Has("dismcorrupt")) { Say("Error: 1392\r\n\r\nThe file or directory is corrupted and unreadable."); return 1392; }
            if (Has("dismfull")) { Say("Error: 112\r\n\r\nThere is not enough space on the disk."); return 112; }
            if (Has("dismio") || (Has("dismonce") && Count("dism") == 1)) { Say("Error: 0x8007045d\r\n\r\nThe request could not be performed because of an I/O device error."); return unchecked((int)0x8007045d); }
            if (Has("dismother")) { Say("Error: 87\r\n\r\nThe parameter is incorrect."); return 87; }
            Directory.CreateDirectory(@"W:\Windows\System32\config");
        }
        return 0;
    }

    static int Diskpart(string[] script)
    {
        string parts = Path.Combine(Root, "partitioned");
        string sel = "";
        bool two = Has("two");
        foreach (string raw in script)
        {
            string l = raw.Trim();
            if (l == "list disk")
            {
                Say("\r\n  Disk ###  Status         Size     Free     Dyn  Gpt\r\n  --------  -------------  -------  -------  ---  ---");
                if (!Has("nodrive")) Say(Has("small") ? "  Disk 0    Online           32 GB      0 B        *"
                    : File.Exists(parts) ? "  Disk 0    Online          476 GB      0 B        *" : "  Disk 0    Online          476 GB   476 GB         ");
                Say("  Disk 1    Online           29 GB      0 B         ");
                if (two) Say("  Disk 2    Online          476 GB   476 GB         ");
            }
            else if (l.StartsWith("select disk ")) sel = l.Substring(12);
            else if (l == "detail disk")
            {
                bool usb = sel == "1";
                Say("\r\n" + (usb ? "SanDisk Ultra USB Device" : "Samsung SSD 980 (500GB)") + "\r\nDisk ID: 00000000\r\nType   : " + (usb ? "USB" : "NVMe")
                    + "\r\nStatus : Online\r\nBoot Disk  : No\r\n\r\n" + (usb ? "  Volume 1     G   WIN11CUSTOM  FAT32  Removable  29 GB  Healthy" : "There are no volumes."));
            }
            else if (l == "list partition")
                Say(File.Exists(parts) ? "  Partition ###  Type              Size     Offset\r\n  Partition 1    Primary            476 GB  1024 KB" : "\r\nThere are no partitions on this disk to show.");
            else if (l == "clean")
            {
                string bad = Has("cleanfail") ? "The request could not be completed." : Has("readonly") ? "The media is write protected."
                    : Has("cleanio") ? "The request could not be performed because of an I/O device error." : Has("gone") ? "A device which does not exist was specified." : null;
                if (bad != null) { Say("\r\nDiskPart has encountered an error: " + bad + "\r\nSee the System Event Log for more information."); return 1; }
                File.Delete(parts); Drop("S"); Drop("W");
                Say("\r\nDiskPart succeeded in cleaning the disk.");
            }
            else if (l.StartsWith("create partition"))
            {
                if (Has("partfail")) { Say("\r\nVirtual Disk Service error:\r\nThere is not enough usable space for this operation.\r\n"); return 1; }
                File.WriteAllText(parts, "");
                Say("\r\nDiskPart succeeded in creating the specified partition.");
            }
            else if (l.StartsWith("assign letter=") && !Has("noletters"))
            {
                if (Has("letterbusy") && Count("busy") == 1) { Say("\r\nVirtual Disk Service error:\r\nThe specified drive letter is not free to be assigned."); return -2147211940; }
                string d = l.Substring(14, 1), dir = Path.Combine(Root, "vol" + d);
                Directory.CreateDirectory(dir);
                if (!Has("notvisible") && !Directory.Exists(d + ":\\")) DefineDosDevice(0, d + ":", dir);
                File.WriteAllText(Path.Combine(Root, "letter" + d), "");
            }
            else if (l == "extend filesystem" && Has("growfail")) { Say("\r\nVirtual Disk Service error:\r\nThe volume cannot be extended."); return 1; }
            else if (l == "list volume")
            {
                Say("  Volume ###  Ltr  Label        Fs     Type        Size     Status     Info");
                foreach (string d in new[] { "S", "W" }) if (File.Exists(Path.Combine(Root, "letter" + d))) Say("  Volume 0     " + d + "                RAW    Partition    512 MB  Healthy");
            }
            else if (l.StartsWith("format"))
            {
                bool fat = l.Contains("fat32");
                if (Has(fat ? "efifail" : "ntfsfail") || (fat && (Has("needfull") || Has("neednotrim") || (Has("efifail1") && Count("fat") == 1))))
                { Say("\r\nVirtual Disk Service error:\r\nIncorrect function."); return 1; }
                Say("\r\nDiskPart successfully formatted the volume.");
            }
        }
        return 0;
    }

    static void Drop(string d)
    {
        if (File.Exists(Path.Combine(Root, "letter" + d))) { DefineDosDevice(2, d + ":", null); File.Delete(Path.Combine(Root, "letter" + d)); }
    }
}
