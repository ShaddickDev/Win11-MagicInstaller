//! Official Microsoft Windows 11 ESD downloader with streaming pure-Rust SHA-256/SHA-1 verification.
use std::fs::{self, File};
use std::io::Read;
use std::path::Path;
use std::process::Command;

use regex::Regex;
use sha1::Sha1;
use sha2::{Digest, Sha256};

use crate::drivers::extract_cab;
use crate::xml_util::load_json_file;

const PINNED_NAME: &str = "26300.9457.260913-1737.26h2_ge_release_svc_refresh_CLIENTCONSUMER_RET_x64FRE_en-gb.esd";
const PINNED_URL: &str = "http://dl.delivery.mp.microsoft.com/filestreamingservice/files/2a0e5ba9-88b3-4255-b89c-6aab9dfdc7d0/26300.9457.260913-1737.26h2_ge_release_svc_refresh_CLIENTCONSUMER_RET_x64FRE_en-gb.esd";
const PINNED_SHA256: &str = "6c5d2f9a2916b3c580bf0f7b510535abfa3f192bdf638910661e343c3c9dd226";
const PINNED_SIZE: f64 = 6_237_917_797.0;

const CATALOGS: &[&str] = &[
    "https://go.microsoft.com/fwlink/?LinkId=2156292",
    "https://download.microsoft.com/download/8e0c23e7-ddc2-45c4-b7e1-85a808b408ee/Products-Win11-24H2-6B.cab",
];

fn wanted_lang(kit: &Path) -> String {
    let p = load_json_file(&kit.join("profile.json"));
    let mut l = p
        .get("locale")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_ascii_lowercase();
    if l.is_empty() {
        let env_lang = std::env::var("LANG").unwrap_or_else(|_| "en_GB".to_string());
        l = env_lang
            .split('.')
            .next()
            .unwrap_or("en_GB")
            .replace('_', "-")
            .to_ascii_lowercase();
    }
    if l.starts_with("en-") && l != "en-us" {
        "en-gb".to_string()
    } else {
        l
    }
}

fn host_of(url: &str) -> String {
    url.split("://")
        .nth(1)
        .unwrap_or("")
        .split('/')
        .next()
        .unwrap_or("")
        .split(':')
        .next()
        .unwrap_or("")
        .to_ascii_lowercase()
}

fn hash_file_hex(path: &Path, use_sha256: bool) -> Result<String, String> {
    let mut f = File::open(path).map_err(|e| format!("open {}: {}", path.display(), e))?;
    let mut buf = vec![0u8; 8 * 1024 * 1024];
    if use_sha256 {
        let mut h = Sha256::new();
        loop {
            let n = f.read(&mut buf).map_err(|e| e.to_string())?;
            if n == 0 {
                break;
            }
            h.update(&buf[..n]);
        }
        Ok(h.finalize().iter().map(|b| format!("{:02x}", b)).collect())
    } else {
        let mut h = Sha1::new();
        loop {
            let n = f.read(&mut buf).map_err(|e| e.to_string())?;
            if n == 0 {
                break;
            }
            h.update(&buf[..n]);
        }
        Ok(h.finalize().iter().map(|b| format!("{:02x}", b)).collect())
    }
}

fn fetch_and_verify(name: &str, url: &str, use_sha256: bool, want: &str, size: f64, kit: &Path) -> Result<(), String> {
    if want.is_empty() {
        return Err("no checksum to check the download against".to_string());
    }
    if !host_of(url).ends_with(".microsoft.com") {
        return Err("the link pointed outside Microsoft".to_string());
    }
    let dest = kit.join(name);
    let work = kit.join(".work");
    let _ = fs::create_dir_all(&work);
    let part = work.join(format!("{}.download", name));
    println!("\n  Downloading {} ({:.1} GB) straight from Microsoft", name, size / 1e9);

    let mut ok = false;
    for _ in 0..3 {
        let st = Command::new("curl")
            .args(["-fL", "-C", "-", "--retry", "5", "--retry-delay", "3", "--progress-bar", "-o"])
            .arg(&part)
            .arg(url)
            .status()
            .map_err(|e| format!("curl failed: {}", e))?;
        if st.success() {
            ok = true;
            break;
        }
        if st.code() == Some(33) {
            let _ = fs::remove_file(&part);
        }
    }
    if !ok {
        return Err("the download kept stopping".to_string());
    }

    println!("  Checking the download against Microsoft's checksum");
    let got = hash_file_hex(&part, use_sha256)?;
    if !got.eq_ignore_ascii_case(want) {
        let _ = fs::remove_file(&part);
        return Err("the download didn't match Microsoft's checksum".to_string());
    }
    fs::rename(&part, &dest).map_err(|e| format!("save {}: {}", dest.display(), e))?;
    println!("  Saved {}", dest.display());
    Ok(())
}

fn tag_val(block: &str, tag: &str) -> String {
    let open = format!("<{}>", tag);
    let close = format!("</{}>", tag);
    let Some(s) = block.find(&open) else {
        return String::new();
    };
    let rest = &block[s + open.len()..];
    let Some(e) = rest.find(&close) else {
        return String::new();
    };
    rest[..e].trim().to_string()
}

pub fn download_windows(kit: &Path) -> Result<(), String> {
    let lang = wanted_lang(kit);
    if lang == "en-gb" {
        match fetch_and_verify(PINNED_NAME, PINNED_URL, true, PINNED_SHA256, PINNED_SIZE, kit) {
            Ok(()) => return Ok(()),
            Err(e) => println!("  Newest release: {}. Asking Microsoft's catalog.", e),
        }
    } else {
        println!("  Language is {}. Asking Microsoft's catalog.", lang);
    }

    let work = kit.join(".work");
    fs::create_dir_all(&work).map_err(|e| e.to_string())?;
    let cab = work.join("products.cab");
    let mut got_cab = false;
    for u in CATALOGS {
        let out = Command::new("curl")
            .args(["-fsSL", "--max-time", "60", "-w", "%{url_effective}", "-o"])
            .arg(&cab)
            .arg(u)
            .output();
        if let Ok(o) = out {
            if o.status.success() {
                let eff = String::from_utf8_lossy(&o.stdout);
                if host_of(eff.trim()).ends_with(".microsoft.com") && cab.is_file() {
                    got_cab = true;
                    break;
                }
            }
        }
    }
    if !got_cab {
        return Err("Couldn't get Microsoft's catalog.".to_string());
    }
    if !extract_cab(&cab, &work, Some("products.xml")) {
        return Err("Couldn't unpack Microsoft's catalog (install bsdtar, cabextract, or 7z).".to_string());
    }
    let xml = fs::read_to_string(work.join("products.xml"))
        .map_err(|e| format!("read products.xml: {}", e))?;

    let re_file = Regex::new(r"(?is)<File\b[^>]*>(.*?)</File>").unwrap();
    struct Entry {
        lang: String,
        fname: String,
        url: String,
        sha256: String,
        sha1: String,
        size: f64,
    }
    let mut entries = Vec::new();
    for cap in re_file.captures_iter(&xml) {
        let blk = &cap[1];
        if tag_val(blk, "Architecture") != "x64" || tag_val(blk, "Edition") != "Professional" {
            continue;
        }
        let fname = tag_val(blk, "FileName");
        if !fname.contains("CLIENTCONSUMER") {
            continue;
        }
        entries.push(Entry {
            lang: tag_val(blk, "LanguageCode").to_ascii_lowercase(),
            fname,
            url: tag_val(blk, "FilePath"),
            sha256: tag_val(blk, "Sha256"),
            sha1: tag_val(blk, "Sha1"),
            size: tag_val(blk, "Size").parse().unwrap_or(0.0),
        });
    }

    let prefix = format!("{}-", lang.split('-').next().unwrap_or("en"));
    let mut try_langs = vec![lang.clone()];
    for e in &entries {
        if e.lang.starts_with(&prefix) && !try_langs.contains(&e.lang) {
            try_langs.push(e.lang.clone());
        }
    }
    for fb in ["en-gb", "en-us"] {
        if !try_langs.iter().any(|x| x == fb) {
            try_langs.push(fb.to_string());
        }
    }

    let pick = try_langs
        .iter()
        .find_map(|l| entries.iter().find(|e| &e.lang == l))
        .ok_or_else(|| "No 64-bit Pro download in Microsoft's catalog.".to_string())?;

    let (use_sha256, want) = if !pick.sha256.is_empty() {
        (true, pick.sha256.as_str())
    } else {
        (false, pick.sha1.as_str())
    };
    fetch_and_verify(&pick.fname, &pick.url, use_sha256, want, pick.size, kit)
}
