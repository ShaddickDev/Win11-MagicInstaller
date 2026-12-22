//! Anti-cheat Shield & Safe Window Rules (Seelen UI-inspired, Vanguard/Ricochet/EAC/BattlEye safe).
//! Platform-independent rule matching so we can unit-test every anti-cheat & game rule on Linux + Windows.

/// Protected kernel anti-cheat games, launchers, and services.
/// Whenever ANY of these executables is active in the foreground (or running as a game process),
/// Win11 Magic WM enters Zero-Touch Anti-Cheat Shield Mode:
///   - Zero SetWindowPos / ShowWindow / DwmSetWindowAttribute calls
///   - Unregisters tiling hotkeys so game input is 100% untouched
///   - Hides the status bar cleanly so no overlay sits above the game
pub const ANTICHEAT_PROTECTED_EXES: &[&str] = &[
    // Riot Vanguard (Valorant & League of Legends)
    "valorant-win64-shipping.exe",
    "valorant.exe",
    "league of legends.exe",
    "riotclientservices.exe",
    "riotclientux.exe",
    "vgc.exe",
    "vgtray.exe",
    // Activision Ricochet (Call of Duty)
    "cod.exe",
    "modernwarfare.exe",
    "blackops6.exe",
    "warzone.exe",
    "sp22-cod.exe",
    "sp23-cod.exe",
    "sp24-cod.exe",
    // FACEIT / Valve VAC / CS2
    "cs2.exe",
    "csgo.exe",
    "faceitclient.exe",
    "faceit.exe",
    // Easy Anti-Cheat / BattlEye / Javelin / mhyprot / nProtect
    "start_protected_game.exe",
    "fortniteclient-win64-shipping.exe",
    "r5apex.exe",
    "r5apex_dx12.exe",
    "rainbowsix.exe",
    "rainbowsix_be.exe",
    "rainbowsix_vulkan.exe",
    "escapefromtarkov.exe",
    "rustclient.exe",
    "tslgame.exe",
    "helldivers2.exe",
    "destiny2.exe",
    "overwatch.exe",
    "bf2042.exe",
    "fc24.exe",
    "fc25.exe",
    "eldenring.exe",
    "genshinimpact.exe",
    "starrail.exe",
    "zenlesszonezero.exe",
    "wuthering waves.exe",
    "marvel-win64-shipping.exe",
    "deadlock.exe",
    "dota2.exe",
    "pubg.exe",
    "dayz_x64.exe",
    "arma3_x64.exe",
    "starfield.exe",
    "cyberpunk2077.exe",
    "gta5.exe",
    "gta5_enhanced.exe",
    "rdr2.exe",
    "minecraft.windows.exe",
    "javaw.exe",
];

/// Processes whose windows must NEVER be tiled, moved, resized, or hidden (always float/ignored).
pub const NEVER_TILE_EXES: &[&str] = &[
    // Anti-cheat & game overlays
    "vgc.exe",
    "vgtray.exe",
    "easyanticheat.exe",
    "easyanticheat_eos.exe",
    "beservice.exe",
    "bedaisy.exe",
    "faceitservice.exe",
    "gamebar.exe",
    "gamebarpresencewriter.exe",
    "nvidia overlay.exe",
    "nvcontainer.exe",
    "radeonsoftware.exe",
    "rtss.exe",
    "msiafterburner.exe",
    // Win11 Magic Install's own UI tools
    "win11 magic install bar.exe",
    "win11 magic install shell.exe",
    "win11 magic install dock.exe",
    "win11 magic install launcher.exe",
    "win11 magic install menu.exe",
    "win11 magic install themes.exe",
    "win11 magic install keybinds.exe",
    "win11 magic install quicksettings.exe",
    "win11 magic install setup.exe",
    "win11 magic install wm.exe",
    "win11-magic-wm.exe",
    "yasb.exe",
    "flow.launcher.exe",
    // Windows shell, UAC, security, system popups (File Explorer windows are allowed in is_never_tile)
    "searchhost.exe",
    "searchapp.exe",
    "startmenuexperiencehost.exe",
    "shellexperiencehost.exe",
    "textinputhost.exe",
    "lockapp.exe",
    "consent.exe",
    "credentialuibroker.exe",
    "screenclippinghost.exe",
    "snippingtool.exe",
    "taskmgr.exe",
    "msiexec.exe",
    "twinkle tray.exe",
    "sharex.exe",
    "win11 magic install capture.exe",
    "everything.exe",
    "handy.exe",
    // Small fixed-purpose windows (the same ones komorebi.json floats)
    "calculatorapp.exe",
    "systemsettings.exe",
    "prismlauncher.exe",
    "hytalelauncher.exe",
    "yubioath-flutter.exe",
];

/// Browsers and players that cover the screen for a video. They aren't games, so the Shield stays off;
/// the full-screen window itself is left alone until it is a normal window again.
pub const VIDEO_FULLSCREEN_EXES: &[&str] = &[
    "chrome.exe",
    "msedge.exe",
    "firefox.exe",
    "brave.exe",
    "vivaldi.exe",
    "opera.exe",
    "zen.exe",
    "librewolf.exe",
    "floorp.exe",
    "thorium.exe",
    "chromium.exe",
    "vlc.exe",
    "mpv.exe",
    "mpc-hc64.exe",
    "spotify.exe",
    "powerpnt.exe",
];

/// The full-screen setup window at first sign-in (SetupUI.cs).
pub const SETUP_COVER_EXE: &str = "win11 magic install setup.exe";

/// Window class names that must NEVER be tiled or touched.
pub const NEVER_TILE_CLASSES: &[&str] = &[
    "Progman",
    "WorkerW",
    "Shell_TrayWnd",
    "Shell_SecondaryTrayWnd",
    "Windows.UI.Core.CoreWindow",
    "ApplicationFrameInputSinkWindow",
    "MultitaskingViewFrame",
    "ForegroundStaging",
    "TaskListThumbnailWnd",
    "NotifyIconOverflowWindow",
    "TopLevelWindowForOverflowXamlIsland",
    "Xaml_WindowedPopupClass",
    "PopupHost",
    "tooltips_class32",
    "#32770", // Standard Win32 dialog boxes (Open/Save/Properties/UAC)
    "#32768", // Win32 popup menus
    "OperationStatusWindow", // File copy progress dialogs
    "TaskManagerWindow",
    "MsiDialogCloseClass",
];

/// Window titles that must NEVER be tiled.
pub const NEVER_TILE_TITLES: &[&str] = &[
    "Program Manager",
    "Win11MagicBar",
    "Win11MagicShellCanvas",
    "Win11MagicDock",
    "Win11MagicSwitcher",
    "Win11MagicWidgets",
    "Win11 Magic Install QuickSettings",
    // Windows apps share one host process, so these go by title
    "Calculator",
    "Settings",
    "Set a password",
];

/// Parts of window titles that must NEVER be tiled (lowercase).
pub const NEVER_TILE_TITLE_PARTS: &[&str] =
    &["picture-in-picture", "picture in picture", "hytale launcher", "sharex - image editor"];

/// Returns true if the process name is a protected game or anti-cheat client that should activate Shield Mode.
pub fn is_shield_trigger_exe(exe_name: &str) -> bool {
    let lower = exe_name.trim().to_ascii_lowercase();
    if lower.is_empty() {
        return false;
    }
    // Never trigger Shield on Riot Client tray alone while idle unless a game is actually focused;
    // wait: for Vanguard/Valorant, triggering Shield on the game + RiotClientServices guarantees zero hooks!
    if ANTICHEAT_PROTECTED_EXES.iter().any(|&p| p == lower) {
        return true;
    }
    lower.contains("anticheat")
        || lower.contains("vanguard")
        || lower.contains("-win64-shipping.exe")
        || lower.contains("-win64-test.exe")
        || lower.contains("battleye")
        // BattlEye starters, such as DayZ_BE.exe
        || lower.ends_with("_be.exe")
}

pub fn is_video_app(exe_name: &str) -> bool {
    VIDEO_FULLSCREEN_EXES.iter().any(|&e| e.eq_ignore_ascii_case(exe_name.trim()))
}

/// Returns true if a window with this exe/class/title must NEVER be touched by tiling.
pub fn is_never_tile(exe_name: &str, class_name: &str, title: &str) -> bool {
    if is_shield_trigger_exe(exe_name) {
        return true;
    }
    let exe_l = exe_name.trim().to_ascii_lowercase();
    // Windows wouldn't say whose window it is, which is how protected games look: hands off
    if exe_l.is_empty() {
        return true;
    }
    if exe_l == "explorer.exe" && !class_name.eq_ignore_ascii_case("CabinetWClass") {
        return true;
    }
    // Steam's main window only: its friends list, news and sign-in are small windows of their own
    if exe_l == "steamwebhelper.exe" && title != "Steam" {
        return true;
    }
    if NEVER_TILE_EXES.iter().any(|&e| e == exe_l) {
        return true;
    }
    if NEVER_TILE_CLASSES.iter().any(|&c| c.eq_ignore_ascii_case(class_name)) {
        return true;
    }
    if class_name.starts_with("Qt") && exe_l == "yasb.exe" {
        return true;
    }
    if NEVER_TILE_TITLES.iter().any(|&t| t.eq_ignore_ascii_case(title)) {
        return true;
    }
    let title_l = title.to_lowercase();
    NEVER_TILE_TITLE_PARTS.iter().any(|&p| title_l.contains(p))
        || title_l.starts_with("setup - ")
        || title_l.ends_with(" installer")
}

/// Parse a hex color (`#RRGGBB`) into Windows COLORREF (`0x00BBGGRR`).
pub fn parse_hex_to_colorref(hex: &str) -> Option<u32> {
    let h = hex.trim().trim_start_matches('#');
    if h.len() != 6 {
        return None;
    }
    let r = u32::from_str_radix(&h[0..2], 16).ok()?;
    let g = u32::from_str_radix(&h[2..4], 16).ok()?;
    let b = u32::from_str_radix(&h[4..6], 16).ok()?;
    Some((b << 16) | (g << 8) | r)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn detects_valorant_cod_and_ue_games() {
        assert!(is_shield_trigger_exe("VALORANT-Win64-Shipping.exe"));
        assert!(is_shield_trigger_exe("cod.exe"));
        assert!(is_shield_trigger_exe("SomeNewGame-Win64-Shipping.exe"));
        assert!(is_shield_trigger_exe("EasyAntiCheat_EOS.exe"));
        assert!(is_shield_trigger_exe("start_protected_game.exe"));
        assert!(is_shield_trigger_exe("DayZ_BE.exe"));
        assert!(is_shield_trigger_exe("Arma3BattlEye.exe"));
        assert!(is_shield_trigger_exe("BattlEyeLauncher.exe"));
        assert!(!is_shield_trigger_exe("adobe.exe"));
        assert!(!is_shield_trigger_exe("WindowsTerminal.exe"));
        assert!(!is_shield_trigger_exe("chrome.exe"));
    }

    #[test]
    fn excludes_shell_dialogs_and_own_tools() {
        assert!(!is_never_tile("explorer.exe", "CabinetWClass", "Files"));
        assert!(is_never_tile("explorer.exe", "Progman", "Program Manager"));
        assert!(is_never_tile("explorer.exe", "SomeNewShellPopup", ""));
        assert!(is_never_tile("", "UnrealWindow", "A protected game"));
        assert!(!is_never_tile("steamwebhelper.exe", "SDL_app", "Steam"));
        assert!(is_never_tile("steamwebhelper.exe", "SDL_app", "Friends List"));
        assert!(is_never_tile("applicationframehost.exe", "ApplicationFrameWindow", "Settings"));
        assert!(is_never_tile("foo.tmp", "TWizardForm", "Setup - Foo"));
        assert!(is_never_tile("chrome.exe", "#32770", "Save As"));
        assert!(is_never_tile("chrome.exe", "Chrome_WidgetWin_1", "Picture-in-Picture"));
        assert!(is_never_tile("Win11 Magic Install Bar.exe", "WindowsForms10", "Win11MagicBar"));
        assert!(!is_never_tile("WindowsTerminal.exe", "CASCADIA_HOSTING_WINDOW_CLASS", "PowerShell"));
    }

    #[test]
    fn full_screen_video_is_not_a_game() {
        assert!(is_video_app("chrome.exe"));
        for game in ANTICHEAT_PROTECTED_EXES {
            assert!(!is_video_app(game));
        }
        assert!(!is_video_app(""));
    }

    #[test]
    fn hex_to_colorref_converts_rgb_to_bgr() {
        assert_eq!(parse_hex_to_colorref("#88c0d0"), Some(0x00D0C088));
        assert_eq!(parse_hex_to_colorref("ff0022"), Some(0x002200FF));
        assert_eq!(parse_hex_to_colorref("bad"), None);
    }
}
