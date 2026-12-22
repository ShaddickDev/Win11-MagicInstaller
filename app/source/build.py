#!/usr/bin/env python3
"""Builds autounattend.xml with every Win11 Magic Install script and config file embedded in it."""
import sys
import xml.etree.ElementTree as ET
from pathlib import Path
from xml.sax.saxutils import escape

HERE = Path(__file__).parent
SRC = HERE / "src" if (HERE / "src").is_dir() else HERE
OUT = Path(sys.argv[1])

# Filled in by the app when it writes the stick, from the choices on its "Your PC" / Guided setup pages (profile.json):
# account name, computer name, region (formats + keyboard), time zone and the Windows image's language.
USER = "__W11C_USER__"
COMPUTER = "__W11C_PC__"
LOCALE = "__W11C_LOCALE__"
UILANG = "__W11C_UILANG__"
INPUT = "__W11C_LOCALE__"
TIMEZONE = "__W11C_TZ__"
PRO_KEY = "VK7JG-NPHTM-C97JM-9MPGT-3V66T"  # Microsoft's generic Win11 Pro install key; your digital licence activates it

EMBED = {
    r"C:\Windows\Setup\Scripts\specialize.ps1": SRC / "specialize.ps1",
    r"C:\Windows\Setup\Scripts\firstlogon.ps1": SRC / "firstlogon.ps1",
    r"C:\Windows\Setup\Scripts\RemoveEdge.ps1": SRC / "RemoveEdge.ps1",
    r"C:\Windows\Setup\Scripts\EdgeGuard.ps1": SRC / "EdgeGuard.ps1",
    r"C:\Windows\Setup\Scripts\Set-Theme.ps1": SRC / "Set-Theme.ps1",
    r"C:\Windows\Setup\Scripts\Theme-Menu.ps1": SRC / "Theme-Menu.ps1",
    r"C:\Windows\Setup\Scripts\Performance-Mode.ps1": SRC / "Performance-Mode.ps1",
    r"C:\Windows\Setup\Scripts\Update-Now.ps1": SRC / "Update-Now.ps1",
    r"C:\Windows\Setup\Scripts\Desktop-Shell.ps1": SRC / "Desktop-Shell.ps1",
    r"C:\Windows\Setup\Scripts\Notify-Bar.ps1": SRC / "Notify-Bar.ps1",
    r"C:\Windows\Setup\Scripts\Tune.ps1": SRC / "Tune.ps1",
    r"C:\Windows\Setup\Scripts\Radios.ps1": SRC / "Radios.ps1",
    r"C:\Windows\Setup\Scripts\Apply-Update.ps1": SRC / "Apply-Update.ps1",
    r"C:\Windows\Setup\Scripts\Game-Mode.ps1": SRC / "Game-Mode.ps1",
    r"C:\Windows\Setup\Scripts\Quit-App.ps1": SRC / "Quit-App.ps1",
    r"C:\Windows\Setup\Scripts\Keybinds.ps1": SRC / "Keybinds.ps1",
    r"C:\Windows\Setup\Scripts\Keybinds.cs": SRC / "Keybinds.cs",
    r"C:\Windows\Setup\Scripts\Launcher.cs": SRC / "Launcher.cs",
    r"C:\Windows\Setup\Scripts\Bar.cs": SRC / "Bar.cs",
    r"C:\Windows\Setup\Scripts\Dock.cs": SRC / "Dock.cs",
    r"C:\Windows\Setup\Scripts\QuickSettings.cs": SRC / "QuickSettings.cs",
    r"C:\Windows\Setup\Scripts\Shell.cs": SRC / "Shell.cs",
    r"C:\Windows\Setup\Scripts\AppStore.cs": SRC / "AppStore.cs",
    r"C:\Windows\Setup\Scripts\Capture.cs": SRC / "Capture.cs",
    r"C:\Windows\Setup\Scripts\Ready.cs": SRC / "Ready.cs",
    r"C:\Windows\Setup\Scripts\winstall-catalog.json": SRC / "winstall-catalog.json",
    r"C:\Windows\Setup\Scripts\Set-Shell.ps1": SRC / "Set-Shell.ps1",
    r"C:\Windows\Setup\Scripts\Set-WM.ps1": SRC / "Set-WM.ps1",
    r"C:\Windows\Setup\Scripts\Launch-AsUser.ps1": SRC / "Launch-AsUser.ps1",
    r"C:\Windows\Setup\Scripts\Open-Path.ps1": SRC / "Open-Path.ps1",
    r"C:\Windows\Setup\Scripts\Set-Bar.ps1": SRC / "Set-Bar.ps1",
    r"C:\Windows\Setup\Scripts\Toggle-Transparency.ps1": SRC / "Toggle-Transparency.ps1",
    r"C:\Windows\Setup\Scripts\Sync-SignalRGB.ps1": SRC / "Sync-SignalRGB.ps1",
    r"C:\Windows\Setup\Scripts\Scan-Hardware.ps1": SRC / "Scan-Hardware.ps1",
    r"C:\Windows\Setup\Scripts\Set-Displays.ps1": SRC / "Set-Displays.ps1",
    r"C:\Windows\Setup\Scripts\Win11Custom.ps1": SRC / "Win11Custom.ps1",
    r"C:\Windows\Setup\Scripts\Fullscreen.ps1": SRC / "Fullscreen.ps1",
    r"C:\Windows\Setup\Scripts\userphase.ps1": SRC / "userphase.ps1",
    r"C:\Windows\Setup\Scripts\themes.json": SRC / "themes.json",
    r"C:\Windows\Setup\Scripts\profile.json": SRC / "profile.json",
    r"C:\Windows\Setup\Scripts\SetupUI.cs": SRC / "SetupUI.cs",
    r"C:\Windows\Setup\Scripts\Set-Autostart.ps1": SRC / "Set-Autostart.ps1",
    r"C:\Windows\Setup\Scripts\Set-Weather.ps1": SRC / "Set-Weather.ps1",
    r"C:\Windows\Setup\Scripts\Build-Tools.ps1": SRC / "Build-Tools.ps1",
    r"C:\Windows\Setup\Scripts\Menu.cs": SRC / "Menu.cs",
    r"C:\Windows\Setup\Scripts\menu.txt": SRC / "menu.txt",
    r"C:\Windows\Setup\Scripts\Setup-Extras.ps1": SRC / "Setup-Extras.ps1",
    r"C:\Windows\Setup\Scripts\Setup-OBS.ps1": SRC / "Setup-OBS.ps1",
    r"C:\Windows\Setup\Scripts\ThemeMenu.cs": SRC / "ThemeMenu.cs",
    r"C:\Windows\Setup\Scripts\ThemeSwitch.cs": SRC / "ThemeSwitch.cs",
    r"C:\Windows\Setup\Scripts\wallpapers.json": SRC / "wallpapers.json",
    r"C:\Windows\Setup\Scripts\Get-Wallpapers.ps1": SRC / "Get-Wallpapers.ps1",
    r"C:\Windows\Setup\Scripts\Next-Wallpaper.ps1": SRC / "Next-Wallpaper.ps1",
    r"C:\Windows\Setup\Scripts\Finish-Later.ps1": SRC / "Finish-Later.ps1",
    r"C:\Windows\Setup\Scripts\FullscreenKey.cs": SRC / "FullscreenKey.cs",
    r"C:\Windows\Setup\Scripts\Setup-Watchdog.ps1": SRC / "Setup-Watchdog.ps1",
    r"C:\Windows\Setup\Files\Setup-YubiKey.ps1": SRC / "Setup-YubiKey.ps1",
    r"C:\Windows\Setup\Files\komorebi\komorebi.json": SRC / "config/komorebi/komorebi.json",
    r"C:\Windows\Setup\Files\whkd\whkdrc": SRC / "config/whkd/whkdrc",
    r"C:\Windows\Setup\Files\yasb\config.yaml": SRC / "config/yasb/config.yaml",
    r"C:\Windows\Setup\Files\yasb\styles.css": SRC / "config/yasb/styles.css",
}

# Automatically embed every YASB bar layout under config/yasb/layouts/<name>/{config.yaml,styles.css}
layouts_dir = SRC / "config/yasb/layouts"
if layouts_dir.is_dir():
    for layout in sorted(p for p in layouts_dir.iterdir() if p.is_dir()):
        for fname in sorted(p for p in layout.iterdir() if p.is_file()):
            win_dst = rf"C:\Windows\Setup\Files\yasb\layouts\{layout.name}\{fname.name}"
            EMBED[win_dst] = fname

# Writes each <File> back to disk during the specialize pass.
# .ps1 gets a UTF-8 BOM (Windows PowerShell 5.1 needs it), everything else plain UTF-8.
EXTRACT = r"""
param([xml]$Document);
foreach ($file in $Document.unattend.Extensions.File) {
    $path = [System.Environment]::ExpandEnvironmentVariables($file.GetAttribute('path'));
    New-Item -ItemType Directory -Force -Path ([System.IO.Path]::GetDirectoryName($path)) | Out-Null;
    $bom = [System.IO.Path]::GetExtension($path) -eq '.ps1';
    $enc = New-Object System.Text.UTF8Encoding($bom);
    $text = $file.InnerText.Trim() -replace "`r?`n", "`r`n";
    [System.IO.File]::WriteAllText($path, $text + "`r`n", $enc);
}
"""

A = 'processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS"'


def cmd(order, path, desc):
    return f"""        <RunSynchronousCommand wcm:action="add">
          <Order>{order}</Order>
          <Description>{escape(desc)}</Description>
          <Path>{escape(path)}</Path>
        </RunSynchronousCommand>"""


pe_cmds = [
    r'reg.exe add "HKLM\SYSTEM\Setup\LabConfig" /v BypassTPMCheck /t REG_DWORD /d 1 /f',
    r'reg.exe add "HKLM\SYSTEM\Setup\LabConfig" /v BypassSecureBootCheck /t REG_DWORD /d 1 /f',
    r'reg.exe add "HKLM\SYSTEM\Setup\LabConfig" /v BypassRAMCheck /t REG_DWORD /d 1 /f',
    # Auto-install onto the drive picked in the app only (see autowipe.cmd on the stick for every safety check).
    # If any check fails it shows the drive picker or hands over to Windows Setup.
    # (skipped when the stick already started it before Windows Setup: X:\aw-ran or X:\aw-done)
    r'cmd.exe /c "if not exist X:\aw-ran if not exist X:\aw-done for %i in (C D E F G H I J K L M N O P Q R S T U V W Y Z) do @if exist %i:\autoinstall.exe (start "" /wait %i:\autoinstall.exe) else if exist %i:\autowipe.cmd call %i:\autowipe.cmd"',
]
spec_cmds = [
    ("powershell.exe -NoProfile -Command \"$xml = [xml]::new(); $xml.Load('C:\\Windows\\Panther\\unattend.xml'); "
     "$sb = [scriptblock]::Create($xml.unattend.Extensions.ExtractScript); Invoke-Command -ScriptBlock $sb -ArgumentList $xml;\"",
     "Extract embedded scripts"),
    ("powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\\Windows\\Setup\\Scripts\\specialize.ps1",
     "Debloat, policies, Edge block"),
]
for p, _ in spec_cmds:
    assert len(p) < 256, (len(p), p)

missing = [str(src) for src in EMBED.values() if not src.is_file()]
if missing:
    raise SystemExit("Missing embedded source files:\n  " + "\n  ".join(missing))

files_xml = "\n".join(
    f'    <File path="{escape(dst)}">{escape(src.read_text(encoding="utf-8-sig"))}</File>'
    for dst, src in EMBED.items()
)

xml = f"""<?xml version="1.0" encoding="utf-8"?>
<!-- Win11 Magic Install: local account, no OOBE, no bloat, no Edge, komorebi + YASB/Native Bar desktop.
     Put this file in the root of the Windows install USB. Scripts are embedded at the bottom. -->
<unattend xmlns="urn:schemas-microsoft-com:unattend" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">
  <settings pass="offlineServicing"></settings>
  <settings pass="windowsPE">
    <component name="Microsoft-Windows-International-Core-WinPE" {A}>
      <SetupUILanguage>
        <UILanguage>{UILANG}</UILanguage>
      </SetupUILanguage>
      <InputLocale>{INPUT}</InputLocale>
      <SystemLocale>{LOCALE}</SystemLocale>
      <UILanguage>{UILANG}</UILanguage>
      <UserLocale>{LOCALE}</UserLocale>
    </component>
    <component name="Microsoft-Windows-Setup" {A}>
      <UserData>
        <ProductKey>
          <Key>{PRO_KEY}</Key>
          <WillShowUI>OnError</WillShowUI>
        </ProductKey>
        <AcceptEula>true</AcceptEula>
      </UserData>
      <UseConfigurationSet>false</UseConfigurationSet>
      <RunSynchronous>
{chr(10).join(cmd(i + 1, c, 'Bypass hardware check') for i, c in enumerate(pe_cmds))}
      </RunSynchronous>
    </component>
  </settings>
  <settings pass="generalize"></settings>
  <settings pass="specialize">
    <component name="Microsoft-Windows-Shell-Setup" {A}>
      <ComputerName>{COMPUTER}</ComputerName>
      <ProductKey>{PRO_KEY}</ProductKey>
      <TimeZone>{TIMEZONE}</TimeZone>
    </component>
    <component name="Microsoft-Windows-Deployment" {A}>
      <RunSynchronous>
{chr(10).join(cmd(i + 1, p, d) for i, (p, d) in enumerate(spec_cmds))}
      </RunSynchronous>
    </component>
  </settings>
  <settings pass="auditSystem"></settings>
  <settings pass="auditUser"></settings>
  <settings pass="oobeSystem">
    <component name="Microsoft-Windows-International-Core" {A}>
      <InputLocale>{INPUT}</InputLocale>
      <SystemLocale>{LOCALE}</SystemLocale>
      <UILanguage>{UILANG}</UILanguage>
      <UserLocale>{LOCALE}</UserLocale>
    </component>
    <component name="Microsoft-Windows-Shell-Setup" {A}>
      <OOBE>
        <HideEULAPage>true</HideEULAPage>
        <HideOEMRegistrationScreen>true</HideOEMRegistrationScreen>
        <HideOnlineAccountScreens>true</HideOnlineAccountScreens>
        <HideWirelessSetupInOOBE>true</HideWirelessSetupInOOBE>
        <ProtectYourPC>3</ProtectYourPC>
      </OOBE>
      <UserAccounts>
        <LocalAccounts>
          <LocalAccount wcm:action="add">
            <Name>{USER}</Name>
            <DisplayName>{USER}</DisplayName>
            <Group>Administrators</Group>
            <Password>
              <Value></Value>
              <PlainText>true</PlainText>
            </Password>
          </LocalAccount>
        </LocalAccounts>
      </UserAccounts>
      <AutoLogon>
        <Username>{USER}</Username>
        <Enabled>true</Enabled>
        <LogonCount>1</LogonCount>
        <Password>
          <Value></Value>
          <PlainText>true</PlainText>
        </Password>
      </AutoLogon>
      <FirstLogonCommands>
        <SynchronousCommand wcm:action="add">
          <Order>1</Order>
          <Description>Setup screen</Description>
          <CommandLine>conhost.exe --headless cmd.exe /d /c if exist "C:\\Windows\\Setup\\Scripts\\Win11 Magic Install Setup.exe" start "" "C:\\Windows\\Setup\\Scripts\\Win11 Magic Install Setup.exe"</CommandLine>
        </SynchronousCommand>
        <SynchronousCommand wcm:action="add">
          <Order>2</Order>
          <Description>Install apps and desktop</Description>
          <CommandLine>conhost.exe --headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\\Windows\\Setup\\Scripts\\firstlogon.ps1</CommandLine>
        </SynchronousCommand>
      </FirstLogonCommands>
    </component>
  </settings>
  <Extensions xmlns="urn:custom-win11:extensions">
    <ExtractScript>{escape(EXTRACT)}</ExtractScript>
{files_xml}
  </Extensions>
</unattend>
"""

ET.fromstring(xml)  # validate well-formed XML before writing
OUT.write_text(xml, encoding="utf-8", newline="\r\n")
print(f"wrote {OUT} ({len(EMBED)} embedded files, {len(xml)} chars)")
