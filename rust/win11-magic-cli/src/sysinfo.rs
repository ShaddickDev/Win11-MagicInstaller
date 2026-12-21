//! Linux hardware/drive/monitor/Wi-Fi scanning, pc-check.json generation, and profile summary/wizard.
use std::collections::{BTreeMap, HashSet};
use std::fs;
use std::io::{self, Write};
use std::path::{Path, PathBuf};
use std::process::Command;

use regex::Regex;
use serde_json::{json, Value};

use crate::drivers::detect_hwids;
use crate::xml_util::{escape_xml, load_json_file};

pub struct DiskInfo {
    pub model: String,
    pub bus: String,
    pub size: u64,
    pub linux: bool,
}

fn collect_mounts(node: &Value, out: &mut Vec<String>) {
    if let Some(arr) = node.get("mountpoints").and_then(|v| v.as_array()) {
        for m in arr {
            if let Some(s) = m.as_str() {
                if !s.is_empty() {
                    out.push(s.to_string());
                }
            }
        }
    }
    if let Some(ch) = node.get("children").and_then(|v| v.as_array()) {
        for c in ch {
            collect_mounts(c, out);
        }
    }
}

pub fn scan_disks() -> Vec<DiskInfo> {
    let Ok(out) = Command::new("lsblk")
        .args(["-J", "-b", "-o", "NAME,PATH,TYPE,MODEL,SIZE,TRAN,RM,HOTPLUG,MOUNTPOINTS"])
        .output()
    else {
        return Vec::new();
    };
    let parsed: Value = serde_json::from_slice(&out.stdout).unwrap_or(Value::Null);
    let mut res = Vec::new();
    let re_ws = Regex::new(r"\s+").unwrap();

    for d in parsed
        .get("blockdevices")
        .and_then(|v| v.as_array())
        .into_iter()
        .flatten()
    {
        if d.get("type").and_then(|v| v.as_str()) != Some("disk") {
            continue;
        }
        if d.get("tran").and_then(|v| v.as_str()) == Some("usb") {
            continue;
        }
        let is_flag = |k: &str| -> bool {
            match d.get(k) {
                Some(Value::Bool(b)) => *b,
                Some(Value::Number(n)) => n.as_i64().unwrap_or(0) != 0,
                Some(Value::String(s)) => s == "1" || s == "true",
                _ => false,
            }
        };
        if is_flag("rm") || is_flag("hotplug") {
            continue;
        }
        let name = d.get("name").and_then(|v| v.as_str()).unwrap_or("");
        if name.starts_with("zram") || name.starts_with("loop") || name.starts_with("sr") || name.starts_with("ram") {
            continue;
        }
        let model_raw = d.get("model").and_then(|v| v.as_str()).unwrap_or("").trim();
        let model = re_ws.replace_all(model_raw, " ").to_string();
        if model.is_empty() {
            continue;
        }
        let size = match d.get("size") {
            Some(Value::Number(n)) => n.as_u64().unwrap_or(0),
            Some(Value::String(s)) => s.parse().unwrap_or(0),
            _ => 0,
        };
        let mut mounts = Vec::new();
        collect_mounts(d, &mut mounts);
        let linux = mounts.iter().any(|m| {
            matches!(m.as_str(), "/" | "/boot" | "/efi" | "/boot/efi" | "/home" | "[SWAP]")
        });
        let tran = d.get("tran").and_then(|v| v.as_str()).unwrap_or("").to_ascii_lowercase();
        let mut bus = match tran.as_str() {
            "nvme" => "NVMe".to_string(),
            "sata" | "ata" => "SATA".to_string(),
            "sas" => "SAS".to_string(),
            "scsi" => "SCSI".to_string(),
            "mmc" => "SD".to_string(),
            "" => "SATA".to_string(),
            other => other.to_ascii_uppercase(),
        };
        if name.starts_with("nvme") {
            bus = "NVMe".to_string();
        }
        res.push(DiskInfo {
            model,
            bus,
            size,
            linux,
        });
    }
    res
}

pub fn scan_monitors() -> Vec<String> {
    let mut names = Vec::new();
    let Ok(entries) = fs::read_dir("/sys/class/drm") else {
        return names;
    };
    let mut paths: Vec<PathBuf> = entries.flatten().map(|e| e.path()).collect();
    paths.sort();
    for dir in paths {
        let Some(fname) = dir.file_name().and_then(|n| n.to_str()) else {
            continue;
        };
        if !fname.starts_with("card") || !fname.contains('-') {
            continue;
        }
        let status = fs::read_to_string(dir.join("status")).unwrap_or_default();
        if status.trim() != "connected" {
            continue;
        }
        let Ok(edid) = fs::read(dir.join("edid")) else {
            continue;
        };
        if edid.len() < 128 {
            continue;
        }
        for off in [54usize, 72, 90, 108] {
            if edid[off..off + 3] == [0, 0, 0] && edid[off + 3] == 0xFC {
                let raw = &edid[off + 5..off + 18];
                let end = raw.iter().position(|&b| b == b'\n').unwrap_or(raw.len());
                let name: String = raw[..end]
                    .iter()
                    .filter(|&&b| b.is_ascii())
                    .map(|&b| b as char)
                    .collect::<String>()
                    .trim()
                    .to_string();
                if !name.is_empty() && !names.contains(&name) {
                    names.push(name);
                }
            }
        }
    }
    names
}

pub fn scan_usb_peripherals() -> Vec<Value> {
    let mut res = Vec::new();
    let mut seen = HashSet::new();
    let Ok(entries) = fs::read_dir("/sys/bus/usb/devices") else {
        return res;
    };
    let mut paths: Vec<PathBuf> = entries.flatten().map(|e| e.path()).collect();
    paths.sort();
    for dev in paths {
        let Ok(vid) = fs::read_to_string(dev.join("idVendor")) else {
            continue;
        };
        let Ok(pid) = fs::read_to_string(dev.join("idProduct")) else {
            continue;
        };
        let vid = vid.trim().to_ascii_uppercase();
        let pid = pid.trim().to_ascii_uppercase();
        if vid.is_empty() || pid.is_empty() || !seen.insert((vid.clone(), pid.clone())) {
            continue;
        }
        let mut prod = String::new();
        for fnm in ["manufacturer", "product"] {
            if let Ok(v) = fs::read_to_string(dev.join(fnm)) {
                let v = v.trim();
                if !v.is_empty() {
                    if prod.is_empty() {
                        prod = v.to_string();
                    } else if v.to_ascii_lowercase().starts_with(&prod.to_ascii_lowercase()) {
                        prod = v.to_string();
                    } else {
                        prod = format!("{} {}", prod, v);
                    }
                }
            }
        }
        let name = if prod.is_empty() { format!("USB {}:{}", vid, pid) } else { prod };
        res.push(json!({"vid": vid, "pid": pid, "name": name}));
    }
    res
}

pub fn motherboard_name() -> String {
    let mut parts = Vec::new();
    for fnm in ["board_vendor", "board_name"] {
        if let Ok(v) = fs::read_to_string(Path::new("/sys/devices/virtual/dmi/id").join(fnm)) {
            let v = v.trim();
            let low = v.to_ascii_lowercase();
            if !v.is_empty() && low != "default string" && low != "to be filled by o.e.m." && low != "none" {
                parts.push(v.to_string());
            }
        }
    }
    parts.join(" ")
}

fn decode_hex_ssid(hex: &str) -> Option<String> {
    if hex.len() % 2 != 0 {
        return None;
    }
    let mut bytes = Vec::with_capacity(hex.len() / 2);
    for i in (0..hex.len()).step_by(2) {
        bytes.push(u8::from_str_radix(&hex[i..i + 2], 16).ok()?);
    }
    String::from_utf8(bytes).ok()
}

/// Exports saved Linux Wi-Fi profiles (iwd + NetworkManager) as Windows WLANProfile XMLs.
pub fn export_wifi(out_dir: &Path) -> Result<(), String> {
    let mut nets: BTreeMap<String, String> = BTreeMap::new();

    if let Ok(entries) = fs::read_dir("/var/lib/iwd") {
        for e in entries.flatten() {
            let p = e.path();
            if p.extension().and_then(|s| s.to_str()) != Some("psk") {
                continue;
            }
            let Some(stem) = p.file_stem().and_then(|s| s.to_str()) else {
                continue;
            };
            let ssid = if let Some(hex) = stem.strip_prefix('=') {
                match decode_hex_ssid(hex) {
                    Some(s) => s,
                    None => continue,
                }
            } else {
                stem.to_string()
            };
            if let Ok(text) = fs::read_to_string(&p) {
                for line in text.lines() {
                    if let Some(pw) = line.strip_prefix("Passphrase=") {
                        if !pw.is_empty() {
                            nets.insert(ssid.clone(), pw.to_string());
                        }
                    }
                }
            }
        }
    }

    if let Ok(out) = Command::new("nmcli").args(["-t", "-f", "NAME,TYPE", "connection", "show"]).output() {
        if out.status.success() {
            for line in String::from_utf8_lossy(&out.stdout).lines() {
                let Some((name_esc, typ)) = line.rsplit_once(':') else {
                    continue;
                };
                if typ != "802-11-wireless" {
                    continue;
                }
                let name = name_esc.replace("\\:", ":");
                if let Ok(g) = Command::new("nmcli")
                    .args([
                        "-s", "-g",
                        "802-11-wireless.ssid,802-11-wireless-security.key-mgmt,802-11-wireless-security.psk",
                        "connection", "show", &name,
                    ])
                    .output()
                {
                    let lines: Vec<String> = String::from_utf8_lossy(&g.stdout)
                        .lines()
                        .map(|s| s.to_string())
                        .collect();
                    if lines.len() >= 3 && matches!(lines[1].as_str(), "wpa-psk" | "sae") && !lines[2].is_empty() {
                        nets.insert(lines[0].clone(), lines[2].clone());
                    }
                }
            }
        }
    }

    fs::create_dir_all(out_dir).map_err(|e| format!("mkdir {}: {}", out_dir.display(), e))?;
    for (i, (ssid, pw)) in nets.iter().enumerate() {
        let xml = format!(
            "<?xml version=\"1.0\"?>\n<WLANProfile xmlns=\"http://www.microsoft.com/networking/WLAN/profile/v1\">\n  <name>{s}</name>\n  <SSIDConfig><SSID><name>{s}</name></SSID></SSIDConfig>\n  <connectionType>ESS</connectionType>\n  <connectionMode>auto</connectionMode>\n  <MSM><security>\n    <authEncryption><authentication>WPA2PSK</authentication><encryption>AES</encryption><useOneX>false</useOneX></authEncryption>\n    <sharedKey><keyType>passPhrase</keyType><protected>false</protected><keyMaterial>{p}</keyMaterial></sharedKey>\n  </security></MSM>\n</WLANProfile>\n",
            s = escape_xml(ssid),
            p = escape_xml(pw)
        );
        let fp = out_dir.join(format!("wifi{}.xml", i + 1));
        fs::write(&fp, xml.as_bytes()).map_err(|e| format!("write {}: {}", fp.display(), e))?;
    }
    if nets.is_empty() {
        println!("  Wi-Fi: none saved on this PC (wired is fine)");
    } else {
        println!("  Wi-Fi: {} saved network(s) carried over", nets.len());
    }
    Ok(())
}

pub fn show_profile(prof_path: &Path) {
    let p = load_json_file(prof_path);
    let user = p.get("user").and_then(|v| v.as_str()).unwrap_or("");
    let pc = p.get("pc").and_then(|v| v.as_str()).unwrap_or("");
    let loc = p.get("locale").and_then(|v| v.as_str()).unwrap_or("");
    let tz = p.get("tz").and_then(|v| v.as_str()).unwrap_or("");
    println!("\n  Your PC: {} on {}, {}, {}", user, pc, loc, tz);
    let d = p.get("disk").and_then(|v| v.as_object());
    let disk_msg = if d.and_then(|m| m.get("auto")).and_then(|v| v.as_str()) == Some("nvme") {
        "Auto-pick on target PC (favours NVMe), erased by itself after a countdown".to_string()
    } else if let Some(model) = d.and_then(|m| m.get("model")).and_then(|v| v.as_str()) {
        let sz = d.and_then(|m| m.get("sizeGB")).and_then(|v| v.as_i64()).unwrap_or(0);
        format!("{} ({} GB), erased by itself after a countdown", model, sz)
    } else {
        "you pick the drive in Windows Setup".to_string()
    };
    println!("  Install onto: {}", disk_msg);
    let extras: Vec<&str> = p
        .get("extras")
        .and_then(|v| v.as_array())
        .map(|a| a.iter().filter_map(|x| x.as_str()).collect())
        .unwrap_or_default();
    println!("  Custom installs: {}", if extras.is_empty() { "none".to_string() } else { extras.join(", ") });
}

fn read_efivar(name: &str) -> Option<Vec<u8>> {
    fs::read(Path::new("/sys/firmware/efi/efivars").join(name)).ok()
}

fn bytes_contains(hay: &[u8], needle: &[u8]) -> bool {
    hay.windows(needle.len()).any(|w| w == needle)
}

pub fn run_pc_check(out_arg: Option<&str>) -> Result<(), String> {
    let is_uefi = Path::new("/sys/firmware/efi").is_dir();
    let sb = read_efivar("SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c");
    let db = read_efivar("db-d719b2cb-3d3a-4596-a3bc-dad00e67656f");
    let dbx = read_efivar("dbx-d719b2cb-3d3a-4596-a3bc-dad00e67656f");
    let ds = scan_disks();
    let hw = detect_hwids();
    let mut warnings = Vec::new();
    if !is_uefi {
        warnings.push("This PC started in legacy BIOS mode. Switch the firmware to UEFI (turn off CSM) before booting the stick.".to_string());
    }
    if !hw.values().any(|v| v.starts_with("network")) {
        warnings.push("No network adapter was found. The new Windows will start offline: plug in Ethernet.".to_string());
    }
    if db.is_none() && is_uefi && std::env::var("EUID").ok().as_deref() != Some("0") {
        let uid_root = fs::read_to_string("/proc/self/status")
            .ok()
            .and_then(|s| s.lines().find(|l| l.starts_with("Uid:")).map(|l| l.contains("\t0\t")))
            .unwrap_or(false);
        if !uid_root {
            warnings.push("Run it with sudo to read the Secure Boot certificates too.".to_string());
        }
    }

    let hostname = fs::read_to_string("/proc/sys/kernel/hostname")
        .unwrap_or_else(|_| "WIN11-PC".to_string());
    let pc: String = hostname
        .trim()
        .split('.')
        .next()
        .unwrap_or("WIN11-PC")
        .to_ascii_uppercase()
        .chars()
        .take(15)
        .collect();

    let disks_json: Vec<Value> = ds
        .iter()
        .map(|d| {
            let gb = ((d.size as f64) / 1_073_741_824.0).round() as u64;
            json!({"model": d.model, "bus": d.bus, "sizeGB": gb, "windows": false, "linux": d.linux})
        })
        .collect();

    let now = Command::new("date")
        .arg("+%Y-%m-%dT%H:%M:%S")
        .output()
        .map(|o| String::from_utf8_lossy(&o.stdout).trim().to_string())
        .unwrap_or_else(|_| "2026-01-01T00:00:00".to_string());

    let report = json!({
        "version": 2,
        "source": "linux",
        "checked": now,
        "pc": pc,
        "firmware": if is_uefi { "UEFI" } else { "Legacy" },
        "secureBoot": sb.as_ref().and_then(|b| b.last().map(|&v| v == 1)),
        "db2023": db.as_ref().map(|b| bytes_contains(b, b"Windows UEFI CA 2023")),
        "dbx2011Revoked": dbx.as_ref().map(|b| bytes_contains(b, b"Windows Production PCA 2011")),
        "disks": disks_json,
        "hwids": hw,
        "peripherals": scan_usb_peripherals(),
        "motherboard": motherboard_name(),
        "monitors": scan_monitors(),
        "warnings": warnings,
    });

    let out_path = match out_arg {
        Some(p) if !p.is_empty() => PathBuf::from(p),
        _ => std::env::current_dir()
            .unwrap_or_else(|_| PathBuf::from("."))
            .join("pc-check.json"),
    };
    let text = serde_json::to_string_pretty(&report).map_err(|e| e.to_string())?;
    fs::write(&out_path, text.as_bytes()).map_err(|e| format!("write {}: {}", out_path.display(), e))?;
    println!(
        "  Saved {}: {} drive(s), {} device(s) that may need drivers",
        out_path.display(),
        ds.len(),
        hw.len()
    );
    for w in &warnings {
        println!("  ! {}", w);
    }
    Ok(())
}

fn ask(q: &str, default: &str) -> String {
    if default.is_empty() {
        print!("  {}: ", q);
    } else {
        print!("  {} [{}]: ", q, default);
    }
    let _ = io::stdout().flush();
    let mut line = String::new();
    let _ = io::stdin().read_line(&mut line);
    let t = line.trim();
    if t.is_empty() { default.to_string() } else { t.to_string() }
}

/// Interactive terminal profile wizard (fallback when GUI isn't used; zero Python needed).
pub fn run_profile_interactive(kit_dir: &Path) -> Result<(), String> {
    let path = kit_dir.join("profile.json");
    let mut p = load_json_file(&path);
    println!("\n  Your PC: press Enter to keep the value in [brackets].\n");
    let def_user = p
        .get("user")
        .and_then(|v| v.as_str())
        .filter(|s| !s.is_empty())
        .map(|s| s.to_string())
        .or_else(|| std::env::var("SUDO_USER").ok())
        .or_else(|| std::env::var("USER").ok())
        .unwrap_or_else(|| "Owner".to_string());
    let user = ask("Account name", &def_user);
    let def_pc = p
        .get("pc")
        .and_then(|v| v.as_str())
        .filter(|s| !s.is_empty())
        .unwrap_or("WIN11-PC");
    let pc = ask("Computer name", def_pc).to_ascii_uppercase();
    let def_loc = p.get("locale").and_then(|v| v.as_str()).unwrap_or("en-GB");
    let locale = ask("Region (e.g. en-GB, en-US)", def_loc);
    let def_tz = p.get("tz").and_then(|v| v.as_str()).unwrap_or("GMT Standard Time");
    let tz = ask("Windows Time Zone", def_tz);

    if let Some(obj) = p.as_object_mut() {
        obj.insert("user".into(), json!(user));
        obj.insert("pc".into(), json!(pc));
        obj.insert("locale".into(), json!(locale));
        obj.insert("tz".into(), json!(tz));
        obj.entry("barLayout").or_insert_with(|| json!("native-top"));
        obj.entry("theme").or_insert_with(|| json!("nord"));
        obj.entry("shellMode").or_insert_with(|| json!("minimal"));
        obj.entry("disk").or_insert_with(|| json!({"auto": "nvme"}));
    }
    let out = serde_json::to_string_pretty(&p).map_err(|e| e.to_string())?;
    fs::write(&path, out.as_bytes()).map_err(|e| format!("write {}: {}", path.display(), e))?;
    show_profile(&path);
    Ok(())
}
