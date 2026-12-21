//! Anti-cheat-safe hotkey manager using ONLY official Win32 RegisterHotKey (WM_HOTKEY).
//! ZERO SetWindowsHookEx(WH_KEYBOARD_LL), ZERO SetWindowsHookEx(WH_MOUSE_LL).
//! Automatically unregisters tiling hotkeys while Anti-Cheat Shield is active so Valorant/CoD/FACEIT
//! receive 100% raw, untouched input!
#![cfg(windows)]

use std::path::Path;
use windows_sys::Win32::Foundation::HWND;
use windows_sys::Win32::UI::Input::KeyboardAndMouse::{
    RegisterHotKey, UnregisterHotKey, MOD_ALT, MOD_CONTROL, MOD_NOREPEAT, MOD_SHIFT, MOD_WIN,
};

use crate::layout::Direction;
use crate::state::WmState;
use crate::win32::{shell_open, spawn_hidden};

// Virtual-Key codes
const VK_BACK: u32 = 0x08;
const VK_TAB: u32 = 0x09;
const VK_RETURN: u32 = 0x0D;
const VK_ESCAPE: u32 = 0x1B;
const VK_SPACE: u32 = 0x20;
const VK_LEFT: u32 = 0x25;
const VK_UP: u32 = 0x26;
const VK_RIGHT: u32 = 0x27;
const VK_DOWN: u32 = 0x28;
const VK_SNAPSHOT: u32 = 0x2C;
const VK_OEM_PLUS: u32 = 0xBB;
const VK_OEM_COMMA: u32 = 0xBC;
const VK_OEM_MINUS: u32 = 0xBD;

#[derive(Clone, Copy)]
pub struct HotkeySpec {
    pub id: i32,
    pub mods: u32,
    pub vk: u32,
    /// If true, unregistered while Anti-Cheat Shield is active so games get 100% raw input.
    pub suspend_in_shield: bool,
}

const W: u32 = MOD_WIN | MOD_NOREPEAT;
const WS: u32 = MOD_WIN | MOD_SHIFT | MOD_NOREPEAT;
const WA: u32 = MOD_WIN | MOD_ALT | MOD_NOREPEAT;
const WC: u32 = MOD_WIN | MOD_CONTROL | MOD_NOREPEAT;
const WCS: u32 = MOD_WIN | MOD_CONTROL | MOD_SHIFT | MOD_NOREPEAT;

pub const HOTKEYS: &[HotkeySpec] = &[
    // Core Workflow Launchers & Menus
    HotkeySpec { id: 1, mods: W, vk: VK_SPACE, suspend_in_shield: true },          // Super+Space -> Launcher
    HotkeySpec { id: 2, mods: WA, vk: VK_SPACE, suspend_in_shield: true },         // Super+Alt+Space -> System Menu
    HotkeySpec { id: 3, mods: W, vk: VK_ESCAPE, suspend_in_shield: true },         // Super+Esc -> Power Menu
    HotkeySpec { id: 4, mods: W, vk: b'A' as u32, suspend_in_shield: true },       // Super+A -> QuickSettings
    HotkeySpec { id: 5, mods: W, vk: b'N' as u32, suspend_in_shield: true },       // Super+N -> Notifications
    HotkeySpec { id: 6, mods: W, vk: b'K' as u32, suspend_in_shield: true },       // Super+K -> Keybindings
    HotkeySpec { id: 7, mods: WC, vk: b'V' as u32, suspend_in_shield: true },      // Super+Ctrl+V -> Clipboard
    HotkeySpec { id: 8, mods: W, vk: VK_RETURN, suspend_in_shield: true },         // Super+Enter -> Terminal
    HotkeySpec { id: 9, mods: W, vk: b'E' as u32, suspend_in_shield: true },       // Super+E -> Files
    HotkeySpec { id: 10, mods: W, vk: b'B' as u32, suspend_in_shield: true },      // Super+B -> Browser
    HotkeySpec { id: 11, mods: WS, vk: b'T' as u32, suspend_in_shield: true },     // Super+Shift+T -> btop/TaskMgr
    HotkeySpec { id: 12, mods: WS, vk: b'E' as u32, suspend_in_shield: true },     // Super+Shift+E -> Yazi
    // Bar, Theme, Wallpaper, Performance, Screenshots
    HotkeySpec { id: 13, mods: WS, vk: VK_SPACE, suspend_in_shield: true },        // Super+Shift+Space -> Toggle Bar
    HotkeySpec { id: 14, mods: WA, vk: b'B' as u32, suspend_in_shield: true },     // Super+Alt+B -> Bar Layout Menu
    HotkeySpec { id: 15, mods: WC, vk: VK_SPACE, suspend_in_shield: true },        // Super+Ctrl+Space -> Next Wallpaper
    HotkeySpec { id: 16, mods: WCS, vk: VK_SPACE, suspend_in_shield: true },       // Super+Ctrl+Shift+Space -> Theme Picker
    HotkeySpec { id: 17, mods: W, vk: VK_BACK, suspend_in_shield: true },          // Super+Backspace -> Transparency
    HotkeySpec { id: 18, mods: WA, vk: b'P' as u32, suspend_in_shield: true },     // Super+Alt+P -> Performance Mode
    HotkeySpec { id: 19, mods: W, vk: VK_OEM_COMMA, suspend_in_shield: true },     // Super+, -> Clear Notifications
    HotkeySpec { id: 20, mods: WS, vk: VK_OEM_COMMA, suspend_in_shield: true },    // Super+Shift+, -> Toggle DND
    HotkeySpec { id: 21, mods: MOD_NOREPEAT, vk: VK_SNAPSHOT, suspend_in_shield: true },             // Print -> Capture Region
    HotkeySpec { id: 22, mods: MOD_SHIFT | MOD_NOREPEAT, vk: VK_SNAPSHOT, suspend_in_shield: true }, // Shift+Print -> Fullscreen
    HotkeySpec { id: 23, mods: MOD_ALT | MOD_NOREPEAT, vk: VK_SNAPSHOT, suspend_in_shield: true },   // Alt+Print -> Active Window
    HotkeySpec { id: 24, mods: WS, vk: b'S' as u32, suspend_in_shield: true },     // Super+Shift+S -> Capture Region
    HotkeySpec { id: 25, mods: WS, vk: b'C' as u32, suspend_in_shield: true },     // Super+Shift+C -> Color Picker Eyedropper
    HotkeySpec { id: 26, mods: WS, vk: b'O' as u32, suspend_in_shield: true },     // Super+Shift+O -> OCR Text Grab
    // Window Actions
    HotkeySpec { id: 30, mods: W, vk: b'Q' as u32, suspend_in_shield: true },      // Super+Q -> Close Window
    HotkeySpec { id: 31, mods: W, vk: b'W' as u32, suspend_in_shield: true },      // Super+W -> Close Window
    HotkeySpec { id: 32, mods: W, vk: b'M' as u32, suspend_in_shield: true },      // Super+M -> Minimize
    HotkeySpec { id: 33, mods: W, vk: b'F' as u32, suspend_in_shield: true },      // Super+F -> Monocle
    HotkeySpec { id: 34, mods: WC, vk: b'F' as u32, suspend_in_shield: true },     // Super+Ctrl+F -> Monocle
    HotkeySpec { id: 35, mods: W, vk: b'T' as u32, suspend_in_shield: true },      // Super+T -> Toggle Float
    HotkeySpec { id: 36, mods: W, vk: b'V' as u32, suspend_in_shield: true },      // Super+V -> Toggle Float
    HotkeySpec { id: 37, mods: WS, vk: VK_RETURN, suspend_in_shield: true },       // Super+Shift+Enter -> Promote
    HotkeySpec { id: 38, mods: WA, vk: b'L' as u32, suspend_in_shield: true },     // Super+Alt+L -> Cycle Layout
    HotkeySpec { id: 39, mods: WS, vk: b'R' as u32, suspend_in_shield: true },     // Super+Shift+R -> Retile
    HotkeySpec { id: 40, mods: W, vk: b'P' as u32, suspend_in_shield: false },     // Super+P -> Toggle Pause
    HotkeySpec { id: 41, mods: W, vk: VK_OEM_PLUS, suspend_in_shield: true },      // Super+= -> Widen Master
    HotkeySpec { id: 42, mods: W, vk: VK_OEM_MINUS, suspend_in_shield: true },     // Super+- -> Shrink Master
    // Directional Focus & Swap
    HotkeySpec { id: 50, mods: W, vk: VK_LEFT, suspend_in_shield: true },
    HotkeySpec { id: 51, mods: W, vk: VK_RIGHT, suspend_in_shield: true },
    HotkeySpec { id: 52, mods: W, vk: VK_UP, suspend_in_shield: true },
    HotkeySpec { id: 53, mods: W, vk: VK_DOWN, suspend_in_shield: true },
    HotkeySpec { id: 54, mods: WS, vk: VK_LEFT, suspend_in_shield: true },
    HotkeySpec { id: 55, mods: WS, vk: VK_RIGHT, suspend_in_shield: true },
    HotkeySpec { id: 56, mods: WS, vk: VK_UP, suspend_in_shield: true },
    HotkeySpec { id: 57, mods: WS, vk: VK_DOWN, suspend_in_shield: true },
    // Workspaces 1..9, 0 (IDs 100..109 = focus, 110..119 = move)
    HotkeySpec { id: 100, mods: W, vk: b'1' as u32, suspend_in_shield: true },
    HotkeySpec { id: 101, mods: W, vk: b'2' as u32, suspend_in_shield: true },
    HotkeySpec { id: 102, mods: W, vk: b'3' as u32, suspend_in_shield: true },
    HotkeySpec { id: 103, mods: W, vk: b'4' as u32, suspend_in_shield: true },
    HotkeySpec { id: 104, mods: W, vk: b'5' as u32, suspend_in_shield: true },
    HotkeySpec { id: 105, mods: W, vk: b'6' as u32, suspend_in_shield: true },
    HotkeySpec { id: 106, mods: W, vk: b'7' as u32, suspend_in_shield: true },
    HotkeySpec { id: 107, mods: W, vk: b'8' as u32, suspend_in_shield: true },
    HotkeySpec { id: 108, mods: W, vk: b'9' as u32, suspend_in_shield: true },
    HotkeySpec { id: 109, mods: W, vk: b'0' as u32, suspend_in_shield: true },
    HotkeySpec { id: 110, mods: WS, vk: b'1' as u32, suspend_in_shield: true },
    HotkeySpec { id: 111, mods: WS, vk: b'2' as u32, suspend_in_shield: true },
    HotkeySpec { id: 112, mods: WS, vk: b'3' as u32, suspend_in_shield: true },
    HotkeySpec { id: 113, mods: WS, vk: b'4' as u32, suspend_in_shield: true },
    HotkeySpec { id: 114, mods: WS, vk: b'5' as u32, suspend_in_shield: true },
    HotkeySpec { id: 115, mods: WS, vk: b'6' as u32, suspend_in_shield: true },
    HotkeySpec { id: 116, mods: WS, vk: b'7' as u32, suspend_in_shield: true },
    HotkeySpec { id: 117, mods: WS, vk: b'8' as u32, suspend_in_shield: true },
    HotkeySpec { id: 118, mods: WS, vk: b'9' as u32, suspend_in_shield: true },
    HotkeySpec { id: 119, mods: WS, vk: b'0' as u32, suspend_in_shield: true },
    // Scratchpad + Workspace Cycling
    HotkeySpec { id: 120, mods: W, vk: b'S' as u32, suspend_in_shield: true },     // Super+S -> Scratchpad
    HotkeySpec { id: 121, mods: WA, vk: b'S' as u32, suspend_in_shield: true },    // Super+Alt+S -> Send to Scratchpad
    HotkeySpec { id: 122, mods: W, vk: VK_TAB, suspend_in_shield: true },          // Super+Tab -> Next Workspace
    HotkeySpec { id: 123, mods: WS, vk: VK_TAB, suspend_in_shield: true },         // Super+Shift+Tab -> Prev Workspace
];

pub fn register_all(hwnd: HWND, shield_active: bool) {
    for hk in HOTKEYS {
        if shield_active && hk.suspend_in_shield {
            continue;
        }
        unsafe {
            RegisterHotKey(hwnd, hk.id, hk.mods, hk.vk);
        }
    }
}

pub fn unregister_all(hwnd: HWND) {
    for hk in HOTKEYS {
        unsafe {
            UnregisterHotKey(hwnd, hk.id);
        }
    }
}

pub fn apply_shield_hotkeys(hwnd: HWND, shield_active: bool) {
    for hk in HOTKEYS {
        if hk.suspend_in_shield {
            unsafe {
                if shield_active {
                    UnregisterHotKey(hwnd, hk.id);
                } else {
                    RegisterHotKey(hwnd, hk.id, hk.mods, hk.vk);
                }
            }
        }
    }
}

fn run_tool(scripts: &str, exe: &str, args: &str) {
    let p = Path::new(scripts).join(exe);
    if p.exists() {
        shell_open(&p.to_string_lossy(), args);
    }
}

fn run_ps(scripts: &str, script: &str, args: &str) {
    let p = Path::new(scripts).join(script);
    if p.exists() {
        let cmd = format!(
            "conhost.exe --headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File \"{}\" {}",
            p.to_string_lossy(),
            args
        );
        spawn_hidden(&cmd);
    }
}

fn capture_screen(scripts_dir: &str, mode: &str) {
    let cap = Path::new(scripts_dir).join("Win11 Magic Install Capture.exe");
    if cap.exists() {
        shell_open(&cap.to_string_lossy(), mode);
        return;
    }
    let sx_arg = match mode {
        "--screen" => "-PrintScreen",
        "--window" => "-ActiveWindow",
        _ => "-RectangleRegion",
    };
    for env_key in ["ProgramFiles", "ProgramFiles(x86)"] {
        if let Ok(pf) = std::env::var(env_key) {
            let sx = Path::new(&pf).join(r"ShareX\ShareX.exe");
            if sx.exists() {
                shell_open(&sx.to_string_lossy(), sx_arg);
                return;
            }
        }
    }
    shell_open("ms-screenclip:", "");
}

pub fn dispatch_hotkey(id: i32, st: &mut WmState) {
    let sd = st.scripts_dir.clone();
    match id {
        1 => run_tool(&sd, "Win11 Magic Install Launcher.exe", ""),
        2 => run_tool(&sd, "Win11 Magic Install Menu.exe", ""),
        3 => run_tool(&sd, "Win11 Magic Install Menu.exe", "system"),
        4 => run_tool(&sd, "Win11 Magic Install QuickSettings.exe", ""),
        5 => run_tool(&sd, "Win11 Magic Install QuickSettings.exe", "--tab notifications"),
        6 => run_tool(&sd, "Win11 Magic Install Keybinds.exe", ""),
        7 => run_tool(&sd, "Win11 Magic Install Launcher.exe", "--clipboard"),
        8 => shell_open("wt.exe", ""),
        9 => {
            let home = std::env::var("USERPROFILE").unwrap_or_else(|_| "C:\\".to_string());
            run_ps(&sd, "Open-Path.ps1", &format!("\"{}\"", home));
        }
        10 => shell_open("https://duckduckgo.com", ""),
        11 => shell_open("taskmgr.exe", ""),
        12 => shell_open("wt.exe", "yazi"),
        13 => run_ps(&sd, "Set-Bar.ps1", "-Toggle"),
        14 => run_tool(&sd, "Win11 Magic Install Menu.exe", "bar"),
        15 => run_ps(&sd, "Next-Wallpaper.ps1", ""),
        16 => run_tool(&sd, "Win11 Magic Install Themes.exe", "--center"),
        17 => run_ps(&sd, "Toggle-Transparency.ps1", ""),
        18 => run_ps(&sd, "Performance-Mode.ps1", "toggle"),
        19 => {
            if let Ok(local) = std::env::var("LOCALAPPDATA") {
                let p = Path::new(&local).join(r"BarNotify\clear");
                let _ = std::fs::write(p, "");
            }
        }
        20 => {
            if let Ok(local) = std::env::var("LOCALAPPDATA") {
                let p = Path::new(&local).join(r"BarNotify\dnd");
                let _ = std::fs::write(p, "");
            }
        }
        21 | 24 => capture_screen(&sd, "--region"),
        22 => capture_screen(&sd, "--screen"),
        23 => capture_screen(&sd, "--window"),
        25 => capture_screen(&sd, "--color"),
        26 => capture_screen(&sd, "--ocr"),
        30 | 31 => st.close_focused(),
        32 => st.minimize_focused(),
        33 | 34 => st.toggle_monocle(),
        35 | 36 => st.toggle_float(),
        37 => st.promote_focused(),
        38 => st.cycle_layout(true),
        39 => {
            st.refresh_monitors();
            st.retile_all();
        }
        40 => st.toggle_pause(),
        41 => st.adjust_ratio(0.05),
        42 => st.adjust_ratio(-0.05),
        50 => st.focus_dir(Direction::Left),
        51 => st.focus_dir(Direction::Right),
        52 => st.focus_dir(Direction::Up),
        53 => st.focus_dir(Direction::Down),
        54 => st.swap_dir(Direction::Left),
        55 => st.swap_dir(Direction::Right),
        56 => st.swap_dir(Direction::Up),
        57 => st.swap_dir(Direction::Down),
        100..=109 => st.focus_workspace((id - 100) as usize),
        110..=119 => st.move_focused_to_workspace((id - 110) as usize, true),
        120 => st.toggle_scratchpad(),
        121 => st.move_focused_to_workspace(9, false),
        122 => st.cycle_workspace(true),
        123 => st.cycle_workspace(false),
        _ => {}
    }
}
