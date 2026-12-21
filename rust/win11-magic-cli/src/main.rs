//! Win11 Magic Install CLI (Rust) — compiled, zero-Python backend for Linux USB creation,
//! answer-file building, target selection, Wi-Fi export, ISO download/verification, pc-check, and driver fetching.
mod download;
mod drivers;
mod sysinfo;
mod xml_util;

use std::path::Path;
use std::process;

fn usage() -> ! {
    eprintln!(
        "win11-magic-cli {}\n\
         Usage:\n\
         \x20 win11-magic-cli build-xml <source-dir> <out.xml>\n\
         \x20 win11-magic-cli answer <profile.json> <in.xml> <out.xml>\n\
         \x20 win11-magic-cli target <profile.json> <stick-dir>\n\
         \x20 win11-magic-cli wifi <out-dir>\n\
         \x20 win11-magic-cli download <kit-dir>\n\
         \x20 win11-magic-cli show <profile.json>\n\
         \x20 win11-magic-cli profile <kit-dir>\n\
         \x20 win11-magic-cli pc-check [out.json]\n\
         \x20 win11-magic-cli fetch-drivers <out-dir>\n\
         \x20 win11-magic-cli split-drivers <stage-dir>",
        env!("CARGO_PKG_VERSION")
    );
    process::exit(2);
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.is_empty() {
        usage();
    }
    let res: Result<(), String> = match args[0].as_str() {
        "--version" | "-v" => {
            println!("win11-magic-cli {}", env!("CARGO_PKG_VERSION"));
            Ok(())
        }
        "build-xml" => {
            if args.len() < 3 { usage(); }
            xml_util::build_xml(Path::new(&args[1]), Path::new(&args[2]))
        }
        "answer" => {
            if args.len() < 4 { usage(); }
            xml_util::render_answer(Path::new(&args[1]), Path::new(&args[2]), Path::new(&args[3]))
        }
        "target" => {
            if args.len() < 3 { usage(); }
            xml_util::write_target(Path::new(&args[1]), Path::new(&args[2]))
        }
        "wifi" => {
            if args.len() < 2 { usage(); }
            sysinfo::export_wifi(Path::new(&args[1]))
        }
        "download" => {
            if args.len() < 2 { usage(); }
            download::download_windows(Path::new(&args[1]))
        }
        "show" => {
            if args.len() < 2 { usage(); }
            sysinfo::show_profile(Path::new(&args[1]));
            Ok(())
        }
        "profile" => {
            if args.len() < 2 { usage(); }
            sysinfo::run_profile_interactive(Path::new(&args[1]))
        }
        "pc-check" => sysinfo::run_pc_check(args.get(1).map(|s| s.as_str())),
        "fetch-drivers" => {
            if args.len() < 2 { usage(); }
            drivers::fetch_drivers(Path::new(&args[1]))
        }
        "split-drivers" => {
            if args.len() < 2 { usage(); }
            drivers::split_drivers(Path::new(&args[1]))
        }
        _ => usage(),
    };
    if let Err(e) = res {
        eprintln!("win11-magic-cli error: {}", e);
        process::exit(1);
    }
}
