# Fullscreen.ps1 - presses F11 in the focused window (true fullscreen for browsers, games, Explorer...).
# Bound to Super+Alt+F. Releases the held Super/Alt keys first so the app sees a plain F11.
Add-Type -Namespace Kb -Name Native -MemberDefinition '[DllImport("user32.dll")] public static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);'
$up = 2
[Kb.Native]::keybd_event(0x11, 0, 0, [UIntPtr]::Zero)      # tap Ctrl so releasing Super doesn't open Start
[Kb.Native]::keybd_event(0x11, 0, $up, [UIntPtr]::Zero)
foreach ($vk in 0x5B, 0x5C, 0xA4, 0xA5, 0x12) { [Kb.Native]::keybd_event([byte]$vk, 0, $up, [UIntPtr]::Zero) }
Start-Sleep -Milliseconds 30
[Kb.Native]::keybd_event(0x7A, 0, 0, [UIntPtr]::Zero)      # F11
[Kb.Native]::keybd_event(0x7A, 0, $up, [UIntPtr]::Zero)
