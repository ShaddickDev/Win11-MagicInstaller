// FullscreenKey.cs - Super+Alt+F: presses F11 in the focused window (true fullscreen for browsers, games,
// Explorer...). Built on the PC by Build-Tools.ps1 into "Win11 Magic Install F11.exe": starts in a few milliseconds,
// where a PowerShell script took about half a second, which made the switch feel laggy.
using System;
using System.Runtime.InteropServices;
using System.Threading;

static class FullscreenKey
{
    [DllImport("user32.dll")] static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
    const uint Up = 2;
    static void Main()
    {
        keybd_event(0x11, 0, 0, UIntPtr.Zero); keybd_event(0x11, 0, Up, UIntPtr.Zero);   // tap Ctrl so releasing Super doesn't open Start
        foreach (byte vk in new byte[] { 0x5B, 0x5C, 0xA4, 0xA5, 0x12 }) keybd_event(vk, 0, Up, UIntPtr.Zero);   // let go of Super/Alt
        Thread.Sleep(15);
        keybd_event(0x7A, 0, 0, UIntPtr.Zero); keybd_event(0x7A, 0, Up, UIntPtr.Zero);   // F11
    }
}
