//! XML escaping, autounattend.xml assembly (replaces build.py), answer rendering, and target.txt generation.
use std::collections::BTreeSet;
use std::fs;
use std::path::{Path, PathBuf};

use regex::Regex;
use serde_json::Value;

const PRO_KEY: &str = "VK7JG-NPHTM-C97JM-9MPGT-3V66T";
const ARCH_ATTR: &str = "processorArchitecture=\"amd64\" publicKeyToken=\"31bf3856ad364e35\" language=\"neutral\" versionScope=\"nonSxS\"";

const EXTRACT_SCRIPT: &str = r#"
param([xml]$Document);
foreach ($file in $Document.unattend.Extensions.File) {
    $path = [System.Environment]::ExpandEnvironmentVariables($file.GetAttribute('path'));
    New-Item -ItemType Directory -Force -Path ([System.IO.Path]::GetDirectoryName($path)) | Out-Null;
    $bom = [System.IO.Path]::GetExtension($path) -eq '.ps1';
    $enc = New-Object System.Text.UTF8Encoding($bom);
    $text = $file.InnerText.Trim() -replace "`r?`n", "`r`n";
    [System.IO.File]::WriteAllText($path, $text + "`r`n", $enc);
}
"#;

const STATIC_EMBEDS: &[(&str, &str)] = &[
    (r"C:\Windows\Setup\Scripts\specialize.ps1", "specialize.ps1"),
    (r"C:\Windows\Setup\Scripts\firstlogon.ps1", "firstlogon.ps1"),
    (r"C:\Windows\Setup\Scripts\RemoveEdge.ps1", "RemoveEdge.ps1"),
    (r"C:\Windows\Setup\Scripts\EdgeGuard.ps1", "EdgeGuard.ps1"),
    (r"C:\Windows\Setup\Scripts\Set-Theme.ps1", "Set-Theme.ps1"),
    (r"C:\Windows\Setup\Scripts\Theme-Menu.ps1", "Theme-Menu.ps1"),
    (r"C:\Windows\Setup\Scripts\Performance-Mode.ps1", "Performance-Mode.ps1"),
    (r"C:\Windows\Setup\Scripts\Update-Now.ps1", "Update-Now.ps1"),
    (r"C:\Windows\Setup\Scripts\Desktop-Shell.ps1", "Desktop-Shell.ps1"),
    (r"C:\Windows\Setup\Scripts\Notify-Bar.ps1", "Notify-Bar.ps1"),
    (r"C:\Windows\Setup\Scripts\Tune.ps1", "Tune.ps1"),
    (r"C:\Windows\Setup\Scripts\Radios.ps1", "Radios.ps1"),
    (r"C:\Windows\Setup\Scripts\Apply-Update.ps1", "Apply-Update.ps1"),
    (r"C:\Windows\Setup\Scripts\Game-Mode.ps1", "Game-Mode.ps1"),
    (r"C:\Windows\Setup\Scripts\Quit-App.ps1", "Quit-App.ps1"),
    (r"C:\Windows\Setup\Scripts\Keybinds.ps1", "Keybinds.ps1"),
    (r"C:\Windows\Setup\Scripts\Keybinds.cs", "Keybinds.cs"),
    (r"C:\Windows\Setup\Scripts\Launcher.cs", "Launcher.cs"),
    (r"C:\Windows\Setup\Scripts\Bar.cs", "Bar.cs"),
    (r"C:\Windows\Setup\Scripts\Dock.cs", "Dock.cs"),
    (r"C:\Windows\Setup\Scripts\QuickSettings.cs", "QuickSettings.cs"),
    (r"C:\Windows\Setup\Scripts\Shell.cs", "Shell.cs"),
    (r"C:\Windows\Setup\Scripts\AppStore.cs", "AppStore.cs"),
    (r"C:\Windows\Setup\Scripts\Capture.cs", "Capture.cs"),
    (r"C:\Windows\Setup\Scripts\Ready.cs", "Ready.cs"),
    (r"C:\Windows\Setup\Scripts\winstall-catalog.json", "winstall-catalog.json"),
    (r"C:\Windows\Setup\Scripts\Set-Shell.ps1", "Set-Shell.ps1"),
    (r"C:\Windows\Setup\Scripts\Set-WM.ps1", "Set-WM.ps1"),
    (r"C:\Windows\Setup\Scripts\Launch-AsUser.ps1", "Launch-AsUser.ps1"),
    (r"C:\Windows\Setup\Scripts\Open-Path.ps1", "Open-Path.ps1"),
    (r"C:\Windows\Setup\Scripts\Set-Bar.ps1", "Set-Bar.ps1"),
    (r"C:\Windows\Setup\Scripts\Toggle-Transparency.ps1", "Toggle-Transparency.ps1"),
    (r"C:\Windows\Setup\Scripts\Sync-SignalRGB.ps1", "Sync-SignalRGB.ps1"),
    (r"C:\Windows\Setup\Scripts\Scan-Hardware.ps1", "Scan-Hardware.ps1"),
    (r"C:\Windows\Setup\Scripts\Set-Displays.ps1", "Set-Displays.ps1"),
    (r"C:\Windows\Setup\Scripts\Win11Custom.ps1", "Win11Custom.ps1"),
    (r"C:\Windows\Setup\Scripts\Fullscreen.ps1", "Fullscreen.ps1"),
    (r"C:\Windows\Setup\Scripts\userphase.ps1", "userphase.ps1"),
    (r"C:\Windows\Setup\Scripts\themes.json", "themes.json"),
    (r"C:\Windows\Setup\Scripts\profile.json", "profile.json"),
    (r"C:\Windows\Setup\Scripts\SetupUI.cs", "SetupUI.cs"),
    (r"C:\Windows\Setup\Scripts\Set-Autostart.ps1", "Set-Autostart.ps1"),
    (r"C:\Windows\Setup\Scripts\Set-Weather.ps1", "Set-Weather.ps1"),
    (r"C:\Windows\Setup\Scripts\Build-Tools.ps1", "Build-Tools.ps1"),
    (r"C:\Windows\Setup\Scripts\Menu.cs", "Menu.cs"),
    (r"C:\Windows\Setup\Scripts\menu.txt", "menu.txt"),
    (r"C:\Windows\Setup\Scripts\Setup-Extras.ps1", "Setup-Extras.ps1"),
    (r"C:\Windows\Setup\Scripts\Setup-OBS.ps1", "Setup-OBS.ps1"),
    (r"C:\Windows\Setup\Scripts\ThemeMenu.cs", "ThemeMenu.cs"),
    (r"C:\Windows\Setup\Scripts\ThemeSwitch.cs", "ThemeSwitch.cs"),
    (r"C:\Windows\Setup\Scripts\wallpapers.json", "wallpapers.json"),
    (r"C:\Windows\Setup\Scripts\Get-Wallpapers.ps1", "Get-Wallpapers.ps1"),
    (r"C:\Windows\Setup\Scripts\Next-Wallpaper.ps1", "Next-Wallpaper.ps1"),
    (r"C:\Windows\Setup\Scripts\Finish-Later.ps1", "Finish-Later.ps1"),
    (r"C:\Windows\Setup\Scripts\FullscreenKey.cs", "FullscreenKey.cs"),
    (r"C:\Windows\Setup\Scripts\Setup-Watchdog.ps1", "Setup-Watchdog.ps1"),
    (r"C:\Windows\Setup\Files\Setup-YubiKey.ps1", "Setup-YubiKey.ps1"),
    (r"C:\Windows\Setup\Files\komorebi\komorebi.json", "config/komorebi/komorebi.json"),
    (r"C:\Windows\Setup\Files\whkd\whkdrc", "config/whkd/whkdrc"),
    (r"C:\Windows\Setup\Files\yasb\config.yaml", "config/yasb/config.yaml"),
    (r"C:\Windows\Setup\Files\yasb\styles.css", "config/yasb/styles.css"),
];

pub fn escape_xml(s: &str) -> String {
    let mut out = String::with_capacity(s.len() + 16);
    for ch in s.chars() {
        match ch {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            _ => out.push(ch),
        }
    }
    out
}

pub fn escape_xml_attr(s: &str) -> String {
    let mut out = String::with_capacity(s.len() + 16);
    for ch in s.chars() {
        match ch {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            _ => out.push(ch),
        }
    }
    out
}

pub fn read_utf8_strip_bom(path: &Path) -> Result<String, String> {
    let raw = fs::read_to_string(path).map_err(|e| format!("read {}: {}", path.display(), e))?;
    Ok(raw.strip_prefix('\u{feff}').unwrap_or(&raw).to_string())
}

pub fn load_json_file(path: &Path) -> Value {
    read_utf8_strip_bom(path)
        .ok()
        .and_then(|s| serde_json::from_str(&s).ok())
        .unwrap_or_else(|| Value::Object(serde_json::Map::new()))
}

fn run_sync_cmd(order: usize, path: &str, desc: &str) -> String {
    format!(
        "        <RunSynchronousCommand wcm:action=\"add\">\n          <Order>{}</Order>\n          <Description>{}</Description>\n          <Path>{}</Path>\n        </RunSynchronousCommand>",
        order,
        escape_xml(desc),
        escape_xml(path)
    )
}

/// Validates basic XML structure (balanced root tags, no unescaped `<` in text nodes).
pub fn validate_xml_basic(xml: &str) -> Result<(), String> {
    if !xml.starts_with("<?xml") || !xml.contains("<unattend") || !xml.contains("</unattend>") {
        return Err("Missing <unattend> root document structure".to_string());
    }
    let mut depth = 0i32;
    let bytes = xml.as_bytes();
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'<' {
            if xml[i..].starts_with("<!--") {
                let end = xml[i + 4..].find("-->").ok_or("Unterminated XML comment")?;
                i += 4 + end + 3;
                continue;
            }
            if xml[i..].starts_with("<?") {
                let end = xml[i + 2..].find("?>").ok_or("Unterminated XML PI")?;
                i += 2 + end + 2;
                continue;
            }
            let close = xml[i + 1..].find('>').ok_or("Unterminated XML tag")?;
            let tag = &xml[i + 1..i + 1 + close];
            if tag.starts_with('/') {
                depth -= 1;
                if depth < 0 {
                    return Err(format!("Unexpected closing tag </{}>", &tag[1..]));
                }
            } else if !tag.ends_with('/') {
                depth += 1;
            }
            i += close + 2;
        } else {
            i += 1;
        }
    }
    if depth != 0 {
        return Err(format!("Unbalanced XML tag depth: {}", depth));
    }
    Ok(())
}

/// Builds `app/autounattend.xml` from `app/source/` (exact 1:1 replacement for `app/source/build.py`).
pub fn build_xml(src_dir: &Path, out_path: &Path) -> Result<(), String> {
    let mut embeds: Vec<(String, PathBuf)> = Vec::new();
    for (dst, rel) in STATIC_EMBEDS {
        embeds.push((dst.to_string(), src_dir.join(rel)));
    }
    let layouts_dir = src_dir.join("config/yasb/layouts");
    if layouts_dir.is_dir() {
        let mut dirs: Vec<PathBuf> = fs::read_dir(&layouts_dir)
            .map_err(|e| format!("read {}: {}", layouts_dir.display(), e))?
            .filter_map(|e| e.ok().map(|x| x.path()))
            .filter(|p| p.is_dir())
            .collect();
        dirs.sort();
        for dir in dirs {
            let layout_name = dir.file_name().and_then(|n| n.to_str()).unwrap_or("");
            let mut files: Vec<PathBuf> = fs::read_dir(&dir)
                .map_err(|e| format!("read {}: {}", dir.display(), e))?
                .filter_map(|e| e.ok().map(|x| x.path()))
                .filter(|p| p.is_file())
                .collect();
            files.sort();
            for f in files {
                let fname = f.file_name().and_then(|n| n.to_str()).unwrap_or("");
                embeds.push((
                    format!(r"C:\Windows\Setup\Files\yasb\layouts\{}\{}", layout_name, fname),
                    f,
                ));
            }
        }
    }

    let missing: Vec<String> = embeds
        .iter()
        .filter(|(_, p)| !p.is_file())
        .map(|(_, p)| p.display().to_string())
        .collect();
    if !missing.is_empty() {
        return Err(format!("Missing embedded source files:\n  {}", missing.join("\n  ")));
    }

    let mut file_nodes = Vec::with_capacity(embeds.len());
    for (dst, src) in &embeds {
        let content = read_utf8_strip_bom(src)?;
        file_nodes.push(format!(
            "    <File path=\"{}\">{}</File>",
            escape_xml_attr(dst),
            escape_xml(&content)
        ));
    }

    let pe_cmds = [
        r#"reg.exe add "HKLM\SYSTEM\Setup\LabConfig" /v BypassTPMCheck /t REG_DWORD /d 1 /f"#,
        r#"reg.exe add "HKLM\SYSTEM\Setup\LabConfig" /v BypassSecureBootCheck /t REG_DWORD /d 1 /f"#,
        r#"reg.exe add "HKLM\SYSTEM\Setup\LabConfig" /v BypassRAMCheck /t REG_DWORD /d 1 /f"#,
        r#"cmd.exe /c "if not exist X:\aw-ran if not exist X:\aw-done for %i in (C D E F G H I J K L M N O P Q R S T U V W Y Z) do @if exist %i:\autoinstall.exe (start "" /wait %i:\autoinstall.exe) else if exist %i:\autowipe.cmd call %i:\autowipe.cmd""#,
    ];
    let spec_cmds = [
        (
            "powershell.exe -NoProfile -Command \"$xml = [xml]::new(); $xml.Load('C:\\Windows\\Panther\\unattend.xml'); $sb = [scriptblock]::Create($xml.unattend.Extensions.ExtractScript); Invoke-Command -ScriptBlock $sb -ArgumentList $xml;\"",
            "Extract embedded scripts",
        ),
        (
            "powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\\Windows\\Setup\\Scripts\\specialize.ps1",
            "Debloat, policies, Edge block",
        ),
    ];
    for (p, _) in &spec_cmds {
        if p.len() >= 256 {
            return Err(format!("specialize command exceeds 255 chars ({})", p.len()));
        }
    }

    let pe_xml: Vec<String> = pe_cmds
        .iter()
        .enumerate()
        .map(|(i, c)| run_sync_cmd(i + 1, c, "Bypass hardware check"))
        .collect();
    let spec_xml: Vec<String> = spec_cmds
        .iter()
        .enumerate()
        .map(|(i, (p, d))| run_sync_cmd(i + 1, p, d))
        .collect();

    let xml = format!(
        r#"<?xml version="1.0" encoding="utf-8"?>
<!-- Win11 Magic Install: local account, no OOBE, no bloat, no Edge, Rust Safe WM + Native Bar desktop.
     Put this file in the root of the Windows install USB. Scripts are embedded at the bottom. -->
<unattend xmlns="urn:schemas-microsoft-com:unattend" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">
  <settings pass="offlineServicing"></settings>
  <settings pass="windowsPE">
    <component name="Microsoft-Windows-International-Core-WinPE" {arch}>
      <SetupUILanguage>
        <UILanguage>__W11C_UILANG__</UILanguage>
      </SetupUILanguage>
      <InputLocale>__W11C_LOCALE__</InputLocale>
      <SystemLocale>__W11C_LOCALE__</SystemLocale>
      <UILanguage>__W11C_UILANG__</UILanguage>
      <UserLocale>__W11C_LOCALE__</UserLocale>
    </component>
    <component name="Microsoft-Windows-Setup" {arch}>
      <UserData>
        <ProductKey>
          <Key>{pro_key}</Key>
          <WillShowUI>OnError</WillShowUI>
        </ProductKey>
        <AcceptEula>true</AcceptEula>
      </UserData>
      <UseConfigurationSet>false</UseConfigurationSet>
      <RunSynchronous>
{pe_xml}
      </RunSynchronous>
    </component>
  </settings>
  <settings pass="generalize"></settings>
  <settings pass="specialize">
    <component name="Microsoft-Windows-Shell-Setup" {arch}>
      <ComputerName>__W11C_PC__</ComputerName>
      <ProductKey>{pro_key}</ProductKey>
      <TimeZone>__W11C_TZ__</TimeZone>
    </component>
    <component name="Microsoft-Windows-Deployment" {arch}>
      <RunSynchronous>
{spec_xml}
      </RunSynchronous>
    </component>
  </settings>
  <settings pass="auditSystem"></settings>
  <settings pass="auditUser"></settings>
  <settings pass="oobeSystem">
    <component name="Microsoft-Windows-International-Core" {arch}>
      <InputLocale>__W11C_LOCALE__</InputLocale>
      <SystemLocale>__W11C_LOCALE__</SystemLocale>
      <UILanguage>__W11C_UILANG__</UILanguage>
      <UserLocale>__W11C_LOCALE__</UserLocale>
    </component>
    <component name="Microsoft-Windows-Shell-Setup" {arch}>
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
            <Name>__W11C_USER__</Name>
            <DisplayName>__W11C_USER__</DisplayName>
            <Group>Administrators</Group>
            <Password>
              <Value></Value>
              <PlainText>true</PlainText>
            </Password>
          </LocalAccount>
        </LocalAccounts>
      </UserAccounts>
      <AutoLogon>
        <Username>__W11C_USER__</Username>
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
          <CommandLine>conhost.exe --headless cmd.exe /d /c if exist "C:\Windows\Setup\Scripts\Win11 Magic Install Setup.exe" start "" "C:\Windows\Setup\Scripts\Win11 Magic Install Setup.exe"</CommandLine>
        </SynchronousCommand>
        <SynchronousCommand wcm:action="add">
          <Order>2</Order>
          <Description>Install apps and desktop</Description>
          <CommandLine>conhost.exe --headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\Windows\Setup\Scripts\firstlogon.ps1</CommandLine>
        </SynchronousCommand>
      </FirstLogonCommands>
    </component>
  </settings>
  <Extensions xmlns="urn:custom-win11:extensions">
    <ExtractScript>{extract}</ExtractScript>
{files_xml}
  </Extensions>
</unattend>
"#,
        arch = ARCH_ATTR,
        pro_key = PRO_KEY,
        pe_xml = pe_xml.join("\n"),
        spec_xml = spec_xml.join("\n"),
        extract = escape_xml(EXTRACT_SCRIPT),
        files_xml = file_nodes.join("\n"),
    );

    validate_xml_basic(&xml)?;
    let crlf = xml.replace("\r\n", "\n").replace('\n', "\r\n");
    fs::write(out_path, crlf.as_bytes())
        .map_err(|e| format!("write {}: {}", out_path.display(), e))?;
    println!("wrote {} ({} embedded files, {} chars)", out_path.display(), embeds.len(), crlf.len());
    Ok(())
}

/// Fills placeholders in `autounattend.xml` from `profile.json` (replaces `w11c.py answer`).
pub fn render_answer(prof_path: &Path, src_xml: &Path, dst_xml: &Path) -> Result<(), String> {
    let p = load_json_file(prof_path);
    let mut q = serde_json::Map::new();
    if let Some(obj) = p.as_object() {
        for (k, v) in obj {
            if k != "disk" {
                q.insert(k.clone(), v.clone());
            }
        }
    }
    let get_str = |key: &str, def: &str| -> String {
        p.get(key)
            .and_then(|v| v.as_str())
            .filter(|s| !s.is_empty())
            .unwrap_or(def)
            .to_string()
    };
    let loc = get_str("locale", "en-US");
    let uilang = std::env::var("W11C_UILANG")
        .ok()
        .filter(|s| !s.trim().is_empty())
        .unwrap_or_else(|| loc.clone());
    let prof_json = serde_json::to_string(&Value::Object(q))
        .map_err(|e| format!("serialize profile: {}", e))?;

    let mut x = read_utf8_strip_bom(src_xml)?;
    let repls = [
        ("__W11C_USER__", get_str("user", "User")),
        ("__W11C_PC__", get_str("pc", "WIN11-PC")),
        ("__W11C_LOCALE__", loc),
        ("__W11C_UILANG__", uilang),
        ("__W11C_TZ__", get_str("tz", "UTC")),
        ("__W11C_PROFILE__", prof_json),
    ];
    for (needle, val) in &repls {
        x = x.replace(needle, &escape_xml(val));
    }
    let re = Regex::new(r"__W11C_[A-Z0-9_]+__").unwrap();
    let leftover: BTreeSet<String> = re.find_iter(&x).map(|m| m.as_str().to_string()).collect();
    if !leftover.is_empty() {
        return Err(format!(
            "Unresolved placeholder(s) in answer file: {}",
            leftover.into_iter().collect::<Vec<_>>().join(", ")
        ));
    }
    validate_xml_basic(&x)?;
    fs::write(dst_xml, x.as_bytes()).map_err(|e| format!("write {}: {}", dst_xml.display(), e))?;
    Ok(())
}

/// Writes `target.txt` onto the USB stage from `profile.json` (replaces `w11c.py target`).
pub fn write_target(prof_path: &Path, stick_dir: &Path) -> Result<(), String> {
    let t = stick_dir.join("target.txt");
    if t.exists() {
        let _ = fs::remove_file(&t);
    }
    let p = load_json_file(prof_path);
    let Some(d) = p.get("disk").and_then(|v| v.as_object()) else {
        println!("  Install onto: you pick the drive in Windows Setup");
        return Ok(());
    };
    if d.get("auto").and_then(|v| v.as_str()) == Some("nvme") {
        fs::write(&t, b"MODE=AUTO_NVME\r\n")
            .map_err(|e| format!("write {}: {}", t.display(), e))?;
        println!("  Install onto: Auto-pick on target PC (scans internal drives, favours NVMe; 10s countdown to stop)");
        return Ok(());
    }
    let model_raw = d.get("model").and_then(|v| v.as_str()).unwrap_or("");
    let size_gb = d.get("sizeGB").and_then(|v| v.as_i64()).unwrap_or(0);
    if model_raw.is_empty() || size_gb <= 0 {
        println!("  Install onto: you pick the drive in Windows Setup");
        return Ok(());
    }
    let re_clean = Regex::new(r"[^A-Za-z0-9 ._-]").unwrap();
    let re_ws = Regex::new(r"\s+").unwrap();
    let model = re_ws.replace_all(&re_clean.replace_all(model_raw, " "), " ").trim().to_string();
    let bus_raw = d.get("bus").and_then(|v| v.as_str()).unwrap_or("");
    let bus: String = bus_raw.chars().filter(|c| c.is_ascii_alphanumeric()).collect();
    let content = format!("MODEL={}\r\nBUS={}\r\nSIZEGB={}\r\n", model, bus, size_gb);
    fs::write(&t, content.as_bytes()).map_err(|e| format!("write {}: {}", t.display(), e))?;
    println!(
        "  Install onto: {}, {}, {} GB (erased by itself when the stick starts, after a countdown you can stop)",
        model, bus, size_gb
    );
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn xml_escape_and_validation_work() {
        assert_eq!(escape_xml("A & <B>"), "A &amp; &lt;B&gt;");
        let good = "<?xml version=\"1.0\"?><unattend><a/><b attr=\"1\">ok</b></unattend>";
        assert!(validate_xml_basic(good).is_ok());
        let bad = "<?xml version=\"1.0\"?><unattend><b></unattend>";
        assert!(validate_xml_basic(bad).is_err());
    }
}
