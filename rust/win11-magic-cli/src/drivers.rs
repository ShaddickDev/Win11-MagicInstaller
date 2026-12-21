//! Microsoft Update Catalog driver fetcher & WinPE storage driver splitter (replaces fetch-drivers.py).
use std::collections::{BTreeMap, BTreeSet, HashSet};
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::Duration;

use regex::Regex;
use serde_json::json;

const CATALOG: &str = "https://www.catalog.update.microsoft.com";
const UA: &str = "Mozilla/5.0 (Windows NT 10.0; Win64; x64)";

const INTEL_VMD: &[&str] = &[
    "09ab", "201d", "28c0", "467f", "4c3d", "7d0b", "7e4d",
    "9a0b", "a77f", "a807", "ad0b", "b06f", "e30b",
];
const AMD_RAID: &[&str] = &["7905", "7916", "7917", "43bd", "43c8"];

const BOOT_CLASSES: &[&str] = &["scsiadapter", "hdc"];
const NON_WINPE_CLASSES: &[&str] = &[
    "bluetooth", "net", "display", "audioendpoint", "media", "camera", "image", "printer",
];

struct TempDirGuard(PathBuf);
impl Drop for TempDirGuard {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn read_trim_lower(p: &Path) -> String {
    fs::read_to_string(p)
        .map(|s| s.trim().to_ascii_lowercase())
        .unwrap_or_default()
}

/// Detects Linux sysfs hardware worth fetching Windows 11 x64 drivers for.
pub fn detect_hwids() -> BTreeMap<String, String> {
    let mut found = BTreeMap::new();

    if let Ok(entries) = fs::read_dir("/sys/bus/usb/devices") {
        for entry in entries.flatten() {
            let dev = entry.path();
            let vid = read_trim_lower(&dev.join("idVendor"));
            let pid = read_trim_lower(&dev.join("idProduct"));
            if vid.is_empty() || pid.is_empty() {
                continue;
            }
            let mut classes = HashSet::new();
            classes.insert(read_trim_lower(&dev.join("bDeviceClass")));
            let name_prefix = format!("{}:", entry.file_name().to_string_lossy());
            if let Ok(sub) = fs::read_dir(&dev) {
                for s in sub.flatten() {
                    if s.file_name().to_string_lossy().starts_with(&name_prefix) {
                        classes.insert(read_trim_lower(&s.path().join("bInterfaceClass")));
                    }
                }
            }
            let prod = read_trim_lower(&dev.join("product"));
            let desc_name = if prod.is_empty() { "USB device" } else { &prod };
            if vid == "0bda" || classes.contains("e0") {
                let hwid = format!("USB\\VID_{}&PID_{}", vid.to_ascii_uppercase(), pid.to_ascii_uppercase());
                found.insert(hwid, format!("{} ({}:{})", desc_name, vid, pid));
            }
        }
    }

    if let Ok(entries) = fs::read_dir("/sys/bus/pci/devices") {
        for entry in entries.flatten() {
            let dev = entry.path();
            let vid = read_trim_lower(&dev.join("vendor")).replace("0x", "");
            let did = read_trim_lower(&dev.join("device")).replace("0x", "");
            let cls = read_trim_lower(&dev.join("class")).replace("0x", "");
            if vid.is_empty() || did.is_empty() {
                continue;
            }
            let driver = fs::canonicalize(dev.join("driver"))
                .ok()
                .and_then(|p| p.file_name().map(|n| n.to_string_lossy().to_string()))
                .unwrap_or_default();
            let is_net = cls.starts_with("02");
            let is_raid = cls.starts_with("0104") || (vid == "1022" && AMD_RAID.contains(&did.as_str()));
            let is_vmd = (vid == "8086" && INTEL_VMD.contains(&did.as_str())) || driver == "vmd";
            if is_net || is_raid || is_vmd {
                let hwid = format!("PCI\\VEN_{}&DEV_{}", vid.to_ascii_uppercase(), did.to_ascii_uppercase());
                let kind = if is_raid || is_vmd {
                    "storage controller (RAID/VMD)"
                } else {
                    "network adapter"
                };
                found.insert(hwid, format!("{} ({}:{})", kind, vid, did));
            }
        }
    }

    found
}

fn curl_bytes(url: &str, post_data: Option<&str>) -> Result<Vec<u8>, String> {
    for attempt in 0..3 {
        let mut cmd = Command::new("curl");
        cmd.args(["-fsSL", "--max-time", "60", "-A", UA]);
        if let Some(body) = post_data {
            cmd.args(["-X", "POST", "--data", body]);
        }
        cmd.arg(url);
        if let Ok(out) = cmd.output() {
            if out.status.success() {
                return Ok(out.stdout);
            }
        }
        if attempt < 2 {
            std::thread::sleep(Duration::from_secs(3));
        }
    }
    Err(format!("HTTP request failed: {}", url))
}

fn url_encode(s: &str) -> String {
    let mut out = String::with_capacity(s.len() * 2);
    for b in s.bytes() {
        if b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b'.' | b'~') {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{:02X}", b));
        }
    }
    out
}

fn html_unescape(s: &str) -> String {
    s.replace("&amp;", "&")
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&quot;", "\"")
        .replace("&#39;", "'")
        .replace("&nbsp;", " ")
}

#[derive(Clone)]
struct CatalogHit {
    id: String,
    text: String,
    date_ymd: u32,
}

fn search_once(query: &str) -> Result<Vec<CatalogHit>, String> {
    let url = format!("{}/Search.aspx?q={}", CATALOG, url_encode(query));
    let html = String::from_utf8_lossy(&curl_bytes(&url, None)?).to_string();
    let re_tr = Regex::new(r#"(?is)<tr id="([0-9a-f-]{36})_R\d+"(.*?)</tr>"#).unwrap();
    let re_td = Regex::new(r#"(?is)<td[^>]*>(.*?)</td>"#).unwrap();
    let re_tag = Regex::new(r"<[^>]+>").unwrap();
    let re_ws = Regex::new(r"\s+").unwrap();
    let re_date = Regex::new(r"\b(\d{1,2})/(\d{1,2})/(\d{4})\b").unwrap();

    let mut out = Vec::new();
    for cap in re_tr.captures_iter(&html) {
        let uid = cap[1].to_string();
        let row = &cap[2];
        let cells: Vec<String> = re_td
            .captures_iter(row)
            .map(|c| {
                let plain = html_unescape(&re_tag.replace_all(&c[1], " "));
                re_ws.replace_all(&plain, " ").trim().to_string()
            })
            .collect();
        let text = cells.join(" | ");
        let mut ymd = 19700101u32;
        if let Some(dm) = re_date.captures(&text) {
            let m: u32 = dm[1].parse().unwrap_or(0);
            let d: u32 = dm[2].parse().unwrap_or(0);
            let y: u32 = dm[3].parse().unwrap_or(0);
            if (1..=12).contains(&m) && (1..=31).contains(&d) && (1990..=2100).contains(&y) {
                ymd = y * 10000 + m * 100 + d;
            }
        }
        out.push(CatalogHit { id: uid, text, date_ymd: ymd });
    }
    Ok(out)
}

fn search_hwid(hwid: &str) -> Result<Vec<CatalogHit>, String> {
    let bare = hwid.split('\\').nth(1).unwrap_or(hwid);
    let quoted = format!("\"{}\"", bare);
    let mut seen = HashSet::new();
    let mut results = Vec::new();
    for q in [quoted.as_str(), hwid] {
        for r in search_once(q)? {
            if seen.insert(r.id.clone()) {
                results.push(r);
            }
        }
        if !results.is_empty() {
            break;
        }
    }
    Ok(results)
}

fn rank_hit(r: &CatalogHit, kind: &str) -> (bool, bool, u8, u32) {
    let t = r.text.to_ascii_lowercase();
    let title = t.split('|').nth(1).unwrap_or(&t);
    let wanted_words: &[&str] = match kind {
        "storage" => &["- scsiadapter -", "- hdc -", "- system -", "storage", "raid", "vmd", "rst"],
        "network adapter" => &["- net -", "ethernet", "wireless", "wlan"],
        _ => &["- net -", "- bluetooth -", "wireless", "wlan", "wifi", "802.11"],
    };
    let wanted = wanted_words.iter().any(|w| title.contains(w));
    let win = if t.contains("windows 11") {
        2
    } else if t.contains("windows 10") {
        1
    } else {
        0
    };
    let not_arm = !t.contains("arm64");
    (not_arm, wanted, win, r.date_ymd)
}

fn download_urls(uid: &str) -> Result<Vec<String>, String> {
    let payload = json!([{"size": 0, "languages": "", "uidInfo": uid, "updateID": uid}]).to_string();
    let body = format!("updateIDs={}", url_encode(&payload));
    let page = String::from_utf8_lossy(&curl_bytes(&format!("{}/DownloadDialog.aspx", CATALOG), Some(&body))?)
        .to_string();
    let re = Regex::new(r"downloadInformation\[\d+\]\.files\[\d+\]\.url\s*=\s*'([^']+)'").unwrap();
    Ok(re.captures_iter(&page).map(|c| c[1].to_string()).collect())
}

pub fn extract_cab(cab: &Path, dest: &Path, single_file: Option<&str>) -> bool {
    let _ = fs::create_dir_all(dest);
    let cab_s = cab.to_string_lossy().to_string();
    let dest_s = dest.to_string_lossy().to_string();

    let mut attempts: Vec<Vec<String>> = Vec::new();
    if let Some(f) = single_file {
        attempts.push(vec!["bsdtar".into(), "-xf".into(), cab_s.clone(), "-C".into(), dest_s.clone(), f.into()]);
        attempts.push(vec!["cabextract".into(), "-q".into(), "-F".into(), f.into(), "-d".into(), dest_s.clone(), cab_s.clone()]);
        attempts.push(vec!["7z".into(), "e".into(), "-y".into(), format!("-o{}", dest_s), cab_s, f.into()]);
    } else {
        attempts.push(vec!["bsdtar".into(), "-xf".into(), cab_s.clone(), "-C".into(), dest_s.clone()]);
        attempts.push(vec!["cabextract".into(), "-q".into(), "-d".into(), dest_s.clone(), cab_s.clone()]);
        attempts.push(vec!["7z".into(), "x".into(), "-y".into(), format!("-o{}", dest_s), cab_s]);
    }
    for args in attempts {
        if let Ok(st) = Command::new(&args[0]).args(&args[1..]).output() {
            if st.status.success() {
                if let Some(f) = single_file {
                    if dest.join(f).is_file() {
                        return true;
                    }
                } else {
                    return true;
                }
            }
        }
    }
    false
}

fn read_inf_text(path: &Path) -> String {
    let Ok(raw) = fs::read(path) else {
        return String::new();
    };
    if raw.len() >= 2 && raw[0] == 0xFF && raw[1] == 0xFE {
        let u16s: Vec<u16> = raw[2..]
            .chunks_exact(2)
            .map(|c| u16::from_le_bytes([c[0], c[1]]))
            .collect();
        String::from_utf16_lossy(&u16s)
    } else if raw.len() >= 2 && raw[0] == 0xFE && raw[1] == 0xFF {
        let u16s: Vec<u16> = raw[2..]
            .chunks_exact(2)
            .map(|c| u16::from_be_bytes([c[0], c[1]]))
            .collect();
        String::from_utf16_lossy(&u16s)
    } else {
        raw.iter().map(|&b| b as char).collect()
    }
}

fn collect_infs(dir: &Path, out: &mut Vec<PathBuf>) {
    if let Ok(entries) = fs::read_dir(dir) {
        for e in entries.flatten() {
            let p = e.path();
            if p.is_dir() {
                collect_infs(&p, out);
            } else if p.extension().and_then(|s| s.to_str()).map_or(false, |s| s.eq_ignore_ascii_case("inf")) {
                out.push(p);
            }
        }
    }
}

fn matches_hwid_x64(folder: &Path, hwid: &str) -> bool {
    let want = hwid.to_ascii_lowercase();
    let mut infs = Vec::new();
    collect_infs(folder, &mut infs);
    for inf in infs {
        let t = read_inf_text(&inf).to_ascii_lowercase();
        if t.contains(&want) && t.contains("ntamd64") {
            return true;
        }
    }
    false
}

pub fn fetch_drivers(out_dir: &Path) -> Result<(), String> {
    fs::create_dir_all(out_dir).map_err(|e| format!("mkdir {}: {}", out_dir.display(), e))?;
    let re_valid = Regex::new(r"(?i)^(PCI\\VEN_[0-9A-F]{4}&DEV_[0-9A-F]{4}|USB\\VID_[0-9A-F]{4}&PID_[0-9A-F]{4})$").unwrap();

    let devices: BTreeMap<String, String> = if let Ok(check_path) = std::env::var("W11C_PC_CHECK") {
        if !check_path.is_empty() {
            let cp = PathBuf::from(&check_path);
            let v = crate::xml_util::load_json_file(&cp);
            let mut map = BTreeMap::new();
            if let Some(obj) = v.get("hwids").and_then(|h| h.as_object()) {
                for (k, val) in obj {
                    if re_valid.is_match(k) {
                        map.insert(k.to_ascii_uppercase(), val.as_str().unwrap_or("device").to_string());
                    }
                }
            }
            println!(
                "  Drivers for the other PC's hardware, from {}",
                cp.file_name().and_then(|n| n.to_str()).unwrap_or(&check_path)
            );
            map
        } else {
            detect_hwids()
        }
    } else {
        detect_hwids()
    };

    if devices.is_empty() {
        println!("  No Realtek, network or RAID/VMD hardware found that needs extra drivers.");
        return Ok(());
    }

    let re_safe = Regex::new(r"[^A-Za-z0-9_.-]+").unwrap();
    let mut ok = Vec::new();
    let mut missing = Vec::new();

    for (hwid, desc) in &devices {
        println!("  {}: {}", desc, hwid);
        let mut candidates = match search_hwid(hwid) {
            Ok(c) => c,
            Err(e) => {
                println!("    catalog search failed: {}", e);
                missing.push(desc.clone());
                continue;
            }
        };
        if candidates.is_empty() {
            println!("    no driver in the Microsoft catalog (Windows probably has one built in)");
            continue;
        }
        let kind = if desc.contains("storage") {
            "storage"
        } else if desc.starts_with("network") {
            "network adapter"
        } else {
            "usb"
        };
        candidates.sort_by(|a, b| rank_hit(b, kind).cmp(&rank_hit(a, kind)));
        let mut got = false;
        for c in candidates.iter().take(6) {
            let Ok(urls) = download_urls(&c.id) else {
                continue;
            };
            for url in urls {
                let tmp_path = std::env::temp_dir().join(format!("w11m-drv-{}-{}", std::process::id(), c.date_ymd));
                let _guard = TempDirGuard(tmp_path.clone());
                let _ = fs::create_dir_all(&tmp_path);
                let cab_name = url.rsplit('/').next().unwrap_or("driver.cab");
                let cab_path = tmp_path.join(cab_name);
                let Ok(bytes) = curl_bytes(&url, None) else {
                    continue;
                };
                if fs::write(&cab_path, &bytes).is_err() {
                    continue;
                }
                let raw_name = format!("{}_{}", hwid, c.date_ymd);
                let folder = out_dir.join(re_safe.replace_all(&raw_name, "_").as_ref());
                if extract_cab(&cab_path, &folder, None) && matches_hwid_x64(&folder, hwid) {
                    let preview: String = c.text.trim_matches(|ch| ch == ' ' || ch == '|').chars().take(110).collect();
                    println!("    added: {}", preview);
                    got = true;
                    break;
                }
                let _ = fs::remove_dir_all(&folder);
            }
            if got {
                break;
            }
        }
        if got {
            ok.push(desc.clone());
        } else {
            missing.push(desc.clone());
            println!("    could not get a usable x64 driver from the catalog (Windows may have one built in)");
        }
    }

    println!("\n  Drivers added for {} device(s).", ok.len());
    if !missing.is_empty() {
        println!("  Not found: {}", missing.join("; "));
    }
    Ok(())
}

pub fn split_drivers(stage: &Path) -> Result<(), String> {
    let pe = stage.join("$WinPEDriver$");
    let later = stage.join("Drivers");
    if !pe.is_dir() {
        return Ok(());
    }
    fs::create_dir_all(&later).map_err(|e| format!("mkdir {}: {}", later.display(), e))?;
    let re_cls = Regex::new(r#"(?im)^\s*Class\s*=\s*"?([A-Za-z0-9_]+)"?"#).unwrap();

    let mut dirs: Vec<PathBuf> = fs::read_dir(&pe)
        .map_err(|e| format!("read {}: {}", pe.display(), e))?
        .filter_map(|e| e.ok().map(|x| x.path()))
        .filter(|p| p.is_dir())
        .collect();
    dirs.sort();

    for folder in dirs {
        let mut infs = Vec::new();
        collect_infs(&folder, &mut infs);
        let mut classes = BTreeSet::new();
        for inf in infs {
            let text = read_inf_text(&inf);
            if let Some(cap) = re_cls.captures(&text) {
                classes.insert(cap[1].to_ascii_lowercase());
            }
        }
        let has_boot = classes.iter().any(|c| BOOT_CLASSES.contains(&c.as_str()));
        let has_non_pe = classes.iter().any(|c| NON_WINPE_CLASSES.contains(&c.as_str()));
        let fname = folder.file_name().and_then(|n| n.to_str()).unwrap_or("");
        let cls_list: Vec<String> = classes.into_iter().collect();
        if has_boot && !has_non_pe {
            println!("  setup-time storage driver: {} ({})", fname, cls_list.join(", "));
        } else {
            let dest = later.join(fname);
            let _ = fs::remove_dir_all(&dest);
            fs::rename(&folder, &dest).map_err(|e| format!("move {}: {}", folder.display(), e))?;
            let label = if cls_list.is_empty() { "unknown".to_string() } else { cls_list.join(", ") };
            println!("  after-setup driver: {} ({})", fname, label);
        }
    }
    if fs::read_dir(&pe).map(|mut i| i.next().is_none()).unwrap_or(false) {
        let _ = fs::remove_dir(&pe);
    }
    if fs::read_dir(&later).map(|mut i| i.next().is_none()).unwrap_or(false) {
        let _ = fs::remove_dir(&later);
    }
    Ok(())
}
