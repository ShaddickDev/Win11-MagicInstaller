//! Isolated, leak-proof Win32 FFI layer for win11-magic-wm.
//! ZERO SetWindowsHookEx (no WH_KEYBOARD_LL, no WH_MOUSE_LL), ZERO SetWinEventHook,
//! ZERO DLL injection, ZERO ReadProcessMemory. Every Win32 HANDLE uses RAII Drop!
#![cfg(windows)]

use std::collections::HashMap;
use std::ffi::OsStr;
use std::os::windows::ffi::OsStrExt;
use std::path::Path;
use std::ptr::{null, null_mut};

use windows_sys::Win32::Foundation::{
    CloseHandle, GetLastError, BOOL, FALSE, HANDLE, HWND, INVALID_HANDLE_VALUE, LPARAM, MAX_PATH, POINT, RECT,
    TRUE,
};
use windows_sys::Win32::Graphics::Dwm::{DwmGetWindowAttribute, DwmSetWindowAttribute};
use windows_sys::Win32::Graphics::Gdi::{
    EnumDisplayMonitors, GetMonitorInfoW, MonitorFromWindow, HDC, HMONITOR, MONITORINFOEXW,
    MONITOR_DEFAULTTONEAREST,
};
use windows_sys::Win32::System::DataExchange::{
    CloseClipboard, GetClipboardData, IsClipboardFormatAvailable, OpenClipboard, COPYDATASTRUCT,
};
use windows_sys::Win32::System::Memory::{GlobalLock, GlobalUnlock};
use windows_sys::Win32::System::Registry::{
    RegCloseKey, RegOpenKeyExW, RegQueryValueExW, HKEY, HKEY_CURRENT_USER, KEY_READ,
};
use windows_sys::Win32::System::Threading::{
    CreateProcessW, GetCurrentProcess, OpenProcess, QueryFullProcessImageNameW,
    SetProcessWorkingSetSize, TerminateProcess, CREATE_NO_WINDOW, PROCESS_INFORMATION,
    PROCESS_QUERY_LIMITED_INFORMATION, PROCESS_TERMINATE, STARTUPINFOW,
};
use windows_sys::Win32::UI::Input::KeyboardAndMouse::{GetAsyncKeyState, VK_LBUTTON, VK_RBUTTON};
use windows_sys::Win32::UI::Shell::{
    SHAppBarMessage, SHQueryUserNotificationState, ShellExecuteW, APPBARDATA,
};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    AllowSetForegroundWindow, EnumWindows, FindWindowExW, GetAncestor, GetClassNameW, GetForegroundWindow,
    GetGUIThreadInfo, GetShellWindow, GetWindow, GetWindowLongW, GetWindowRect, GetWindowTextLengthW, GetWindowTextW,
    GetWindowThreadProcessId, IsHungAppWindow, IsIconic, IsWindow, IsWindowVisible, IsZoomed, PostMessageW,
    SendMessageTimeoutW, SetForegroundWindow, SetWindowPos, ShowWindow, ShowWindowAsync, GA_ROOT, GUITHREADINFO,
    GUI_INMOVESIZE, GWL_EXSTYLE,
    GWL_STYLE, GW_OWNER, SMTO_ABORTIFHUNG, SWP_ASYNCWINDOWPOS, SWP_NOACTIVATE, SWP_NOZORDER, WM_CLOSE, WM_COPYDATA, WS_CAPTION,
    WS_EX_APPWINDOW, WS_EX_NOACTIVATE, WS_EX_TOOLWINDOW, WS_EX_TOPMOST, WS_MAXIMIZEBOX, WS_THICKFRAME,
};

use crate::anticheat::{is_never_tile, is_shield_trigger_exe, is_video_app};
use crate::layout::Rect;

pub type WinId = usize;
pub type MonId = usize;

const DWMWA_EXTENDED_FRAME_BOUNDS: u32 = 9;
const DWMWA_CLOAKED: u32 = 14;
const DWMWA_BORDER_COLOR: u32 = 34;
pub const DWMWA_COLOR_DEFAULT: u32 = 0xFFFF_FFFF;

const ASFW_ANY: u32 = u32::MAX;
const SW_HIDE: i32 = 0;
const SW_SHOWNOACTIVATE: i32 = 4;
const SW_SHOW: i32 = 5;
const SW_MINIMIZE: i32 = 6;
const SW_RESTORE: i32 = 9;
const CF_UNICODETEXT: u32 = 13;
const ABM_SETSTATE: u32 = 0x0A;
const ABS_AUTOHIDE: isize = 1;

/// RAII wrapper for Win32 HANDLE — guarantees CloseHandle on Drop (zero handle leaks).
pub struct SafeHandle(pub HANDLE);

impl SafeHandle {
    pub fn is_valid(&self) -> bool {
        !self.0.is_null() && self.0 != INVALID_HANDLE_VALUE
    }
}

impl Drop for SafeHandle {
    fn drop(&mut self) {
        if self.is_valid() {
            unsafe {
                CloseHandle(self.0);
            }
        }
    }
}

pub fn to_wide(s: &str) -> Vec<u16> {
    OsStr::new(s).encode_wide().chain(std::iter::once(0)).collect()
}

pub fn to_rect(r: RECT) -> Rect {
    Rect::new(r.left, r.top, r.right, r.bottom)
}

#[derive(Debug, Clone)]
pub struct MonitorDesc {
    pub id: MonId,
    /// `\\.\DISPLAY1`: stays the same when Windows hands out new monitor ids
    pub device: String,
    pub bounds: Rect,
    pub work_area: Rect,
    pub primary: bool,
}

pub fn enumerate_monitors() -> Vec<MonitorDesc> {
    let mut list: Vec<MonitorDesc> = Vec::with_capacity(4);
    unsafe extern "system" fn cb(hmon: HMONITOR, _hdc: HDC, _rc: *mut RECT, lparam: LPARAM) -> BOOL {
        let out = &mut *(lparam as *mut Vec<MonitorDesc>);
        let mut ex: MONITORINFOEXW = std::mem::zeroed();
        ex.monitorInfo.cbSize = std::mem::size_of::<MONITORINFOEXW>() as u32;
        if GetMonitorInfoW(hmon, (&mut ex as *mut MONITORINFOEXW).cast()) != 0 {
            let mi = ex.monitorInfo;
            let end = ex.szDevice.iter().position(|&c| c == 0).unwrap_or(ex.szDevice.len());
            out.push(MonitorDesc {
                id: hmon as MonId,
                device: String::from_utf16_lossy(&ex.szDevice[..end]),
                bounds: to_rect(mi.rcMonitor),
                work_area: to_rect(mi.rcWork),
                primary: (mi.dwFlags & 1) != 0,
            });
        }
        TRUE
    }
    unsafe {
        EnumDisplayMonitors(
            null_mut(),
            null(),
            Some(cb),
            (&mut list as *mut Vec<MonitorDesc>) as LPARAM,
        );
    }
    list.sort_by_key(|m| (m.bounds.left, m.bounds.top));
    list
}

pub fn monitor_for_window(hwnd: WinId) -> MonId {
    unsafe { MonitorFromWindow(hwnd as HWND, MONITOR_DEFAULTTONEAREST) as MonId }
}

pub fn is_window_alive(hwnd: WinId) -> bool {
    hwnd != 0 && unsafe { IsWindow(hwnd as HWND) != 0 }
}

pub fn is_window_visible(hwnd: WinId) -> bool {
    hwnd != 0 && unsafe { IsWindowVisible(hwnd as HWND) != 0 }
}

pub fn is_window_minimized(hwnd: WinId) -> bool {
    hwnd != 0 && unsafe { IsIconic(hwnd as HWND) != 0 }
}

pub fn is_window_maximized(hwnd: WinId) -> bool {
    hwnd != 0 && unsafe { IsZoomed(hwnd as HWND) != 0 }
}

pub fn foreground_window() -> WinId {
    unsafe { GetForegroundWindow() as WinId }
}

pub fn window_pid(hwnd: WinId) -> u32 {
    let mut pid = 0u32;
    unsafe {
        GetWindowThreadProcessId(hwnd as HWND, &mut pid);
    }
    pid
}

pub fn window_class(hwnd: WinId) -> String {
    let mut buf = [0u16; 128];
    let n = unsafe { GetClassNameW(hwnd as HWND, buf.as_mut_ptr(), buf.len() as i32) };
    if n <= 0 {
        return String::new();
    }
    String::from_utf16_lossy(&buf[..n as usize])
}

pub fn window_title(hwnd: WinId) -> String {
    let len = unsafe { GetWindowTextLengthW(hwnd as HWND) };
    if len <= 0 {
        return String::new();
    }
    let cap = (len as usize).min(256) + 1;
    let mut buf = vec![0u16; cap];
    let n = unsafe { GetWindowTextW(hwnd as HWND, buf.as_mut_ptr(), cap as i32) };
    if n <= 0 {
        return String::new();
    }
    String::from_utf16_lossy(&buf[..n as usize])
}

pub fn window_rect(hwnd: WinId) -> Option<Rect> {
    let mut r: RECT = unsafe { std::mem::zeroed() };
    if unsafe { GetWindowRect(hwnd as HWND, &mut r) } != 0 {
        Some(to_rect(r))
    } else {
        None
    }
}

pub fn is_window_cloaked(hwnd: WinId) -> bool {
    let mut cloaked = 0u32;
    let hr = unsafe {
        DwmGetWindowAttribute(
            hwnd as HWND,
            DWMWA_CLOAKED,
            (&mut cloaked as *mut u32).cast(),
            std::mem::size_of::<u32>() as u32,
        )
    };
    hr == 0 && cloaked != 0
}

/// Bounded PID -> lowercase exe basename cache (max 128 entries: zero unbounded growth).
pub struct ProcNameCache {
    map: HashMap<u32, String>,
}

impl ProcNameCache {
    pub fn new() -> Self {
        Self { map: HashMap::with_capacity(64) }
    }

    pub fn get_exe_name(&mut self, pid: u32) -> String {
        if pid == 0 {
            return String::new();
        }
        if let Some(cached) = self.map.get(&pid) {
            return cached.clone();
        }
        let name = query_exe_basename(pid);
        if self.map.len() >= 128 {
            self.map.clear();
        }
        if !name.is_empty() {
            self.map.insert(pid, name.clone());
        }
        name
    }

    pub fn prune_if_large(&mut self) {
        if self.map.len() > 96 {
            self.map.clear();
        }
    }
}

/// Passive, anti-cheat-safe process basename query using ONLY PROCESS_QUERY_LIMITED_INFORMATION.
fn query_exe_basename(pid: u32) -> String {
    let h = SafeHandle(unsafe { OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid) });
    if !h.is_valid() {
        return String::new();
    }
    let mut buf = [0u16; MAX_PATH as usize * 2];
    let mut len = buf.len() as u32;
    let ok = unsafe { QueryFullProcessImageNameW(h.0, 0, buf.as_mut_ptr(), &mut len) };
    if ok == 0 || len == 0 {
        return String::new();
    }
    let full = String::from_utf16_lossy(&buf[..len as usize]);
    Path::new(&full)
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("")
        .to_ascii_lowercase()
}

#[derive(Debug, Clone)]
pub struct EnumWinInfo {
    pub hwnd: WinId,
    pub exe: String,
    pub class: String,
    pub title: String,
    pub rect: Rect,
    pub tileable: bool,
    pub maximized: bool,
    /// Covers its whole monitor without a title bar
    pub fullscreen: bool,
    /// A protected game, or something full-screen that isn't a known browser or player
    pub shield_trigger: bool,
}

fn window_style(hwnd: WinId) -> u32 {
    unsafe { GetWindowLongW(hwnd as HWND, GWL_STYLE) as u32 }
}

/// True for a window that covers all of `bounds` and has no title bar: a game, or a video in full screen.
pub fn is_window_fullscreen(hwnd: WinId, bounds: &Rect) -> bool {
    (window_style(hwnd) & WS_CAPTION) != WS_CAPTION && window_rect(hwnd).is_some_and(|r| r.covers(&bounds.inset(1)))
}

fn visible_top_level() -> Vec<WinId> {
    let mut raw: Vec<WinId> = Vec::with_capacity(64);
    unsafe extern "system" fn cb(hwnd: HWND, lparam: LPARAM) -> BOOL {
        if IsWindowVisible(hwnd) != 0 {
            let out = &mut *(lparam as *mut Vec<WinId>);
            out.push(hwnd as WinId);
        }
        TRUE
    }
    unsafe {
        EnumWindows(Some(cb), (&mut raw as *mut Vec<WinId>) as LPARAM);
    }
    raw
}

/// Changes when a window opens, closes, is minimized or gets the focus, or when a mouse button goes down or up.
/// Costs a fraction of a full scan, so it can run often and new windows are tiled at once.
pub fn desktop_signature() -> u64 {
    // The order of the windows doesn't matter, so add up one hash per window
    fn mix(h: u64) -> u64 {
        let x = (h ^ (h >> 31)).wrapping_mul(0x9E37_79B9_7F4A_7C15);
        x ^ (x >> 29)
    }
    let sum = visible_top_level()
        .into_iter()
        .filter(|&h| !is_window_minimized(h))
        .fold(0u64, |acc, h| acc.wrapping_add(mix(h as u64)));
    sum ^ mix(foreground_window() as u64).rotate_left(17) ^ mix(moving_window() as u64).rotate_left(34) ^ mouse_held() as u64
}

/// Enumerates visible top-level windows passively (zero hooks!) and classifies tileability + anti-cheat triggers.
pub fn scan_visible_windows(
    cache: &mut ProcNameCache,
    monitors: &[MonitorDesc],
) -> Vec<EnumWinInfo> {
    let raw = visible_top_level();
    let mut out = Vec::with_capacity(raw.len());
    for hwnd in raw {
        if is_window_cloaked(hwnd) {
            continue;
        }
        let root = unsafe { GetAncestor(hwnd as HWND, GA_ROOT) as WinId };
        if root != hwnd {
            continue;
        }
        let style = window_style(hwnd);
        let ex_style = unsafe { GetWindowLongW(hwnd as HWND, GWL_EXSTYLE) as u32 };
        let owner = unsafe { GetWindow(hwnd as HWND, GW_OWNER) };
        if !owner.is_null() && (ex_style & WS_EX_APPWINDOW) == 0 {
            continue;
        }
        if (ex_style & WS_EX_TOOLWINDOW) != 0 || (ex_style & WS_EX_NOACTIVATE) != 0 {
            continue;
        }
        let rect = match window_rect(hwnd) {
            Some(r) if r.width() >= 120 && r.height() >= 80 => r,
            _ => continue,
        };

        let exe = cache.get_exe_name(window_pid(hwnd));
        let class = window_class(hwnd);
        let title = window_title(hwnd);
        let monitor = monitor_for_window(hwnd);

        // Borderless full-screen games cover the full monitor without a caption
        let fullscreen = monitors.iter().any(|m| m.id == monitor && is_window_fullscreen(hwnd, &m.bounds));
        let shell = exe == "explorer.exe"
            || exe.starts_with("win11 magic install")
            || class == "Progman"
            || class == "WorkerW";
        // A borderless game has no resize border; a maximized app that draws its own title bar does
        let sizable = (style & WS_THICKFRAME) != 0;
        let shield_trigger =
            is_shield_trigger_exe(&exe) || (fullscreen && !sizable && !shell && !is_video_app(&exe));
        let normal_window = sizable && (style & WS_MAXIMIZEBOX) != 0;
        let topmost = (ex_style & WS_EX_TOPMOST) != 0;
        let tileable = !shield_trigger
            && !fullscreen
            && !topmost
            && normal_window
            && !is_window_minimized(hwnd)
            && !is_never_tile(&exe, &class, &title);

        out.push(EnumWinInfo {
            hwnd,
            exe,
            class,
            title,
            rect,
            tileable,
            maximized: is_window_maximized(hwnd),
            fullscreen,
            shield_trigger,
        });
    }
    out
}

/// The rules for a window you ask to be tiled by hand: anything but games, the shell and our own tools.
pub fn may_tile_by_hand(cache: &mut ProcNameCache, hwnd: WinId) -> bool {
    is_window_visible(hwnd)
        && !is_never_tile(&cache.get_exe_name(window_pid(hwnd)), &window_class(hwnd), &window_title(hwnd))
}

/// The window being dragged or resized with the mouse right now, or 0.
/// Asks Windows for the state of the foreground thread; nothing is hooked.
pub fn moving_window() -> WinId {
    unsafe {
        let mut gi: GUITHREADINFO = std::mem::zeroed();
        gi.cbSize = std::mem::size_of::<GUITHREADINFO>() as u32;
        if GetGUIThreadInfo(0, &mut gi) == 0 || (gi.flags & GUI_INMOVESIZE) == 0 {
            return 0;
        }
        gi.hwndMoveSize as WinId
    }
}

/// A mouse button is down: you may be dragging a window, so nothing should move under your hand.
pub fn mouse_held() -> bool {
    unsafe { (GetAsyncKeyState(VK_LBUTTON as i32) as u16 | GetAsyncKeyState(VK_RBUTTON as i32) as u16) & 0x8000 != 0 }
}

/// The desktop itself has the focus (no window does).
pub fn is_desktop(hwnd: WinId) -> bool {
    hwnd == 0 || matches!(window_class(hwnd).as_str(), "Progman" | "WorkerW")
}

pub fn focus_desktop() {
    unsafe {
        let shell = GetShellWindow();
        if !shell.is_null() {
            SetForegroundWindow(shell);
        }
    }
}

pub fn is_window_hung(hwnd: WinId) -> bool {
    unsafe { IsHungAppWindow(hwnd as HWND) != 0 }
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum FullscreenState {
    No,
    /// Something covers the screen (QUNS_BUSY): a game, a video or a presentation
    Covered,
    /// A game has the screen to itself (QUNS_RUNNING_D3D_FULL_SCREEN)
    Exclusive,
}

pub fn fullscreen_state() -> FullscreenState {
    let mut state: i32 = 0;
    let hr = unsafe { SHQueryUserNotificationState(&mut state) };
    match (hr, state) {
        (0, 2) => FullscreenState::Covered,
        (0, 3) => FullscreenState::Exclusive,
        _ => FullscreenState::No,
    }
}

/// The part of a window you can see, without Windows 11's invisible resize borders.
pub fn frame_rect(hwnd: WinId) -> Option<Rect> {
    let mut r: RECT = unsafe { std::mem::zeroed() };
    let hr = unsafe {
        DwmGetWindowAttribute(
            hwnd as HWND,
            DWMWA_EXTENDED_FRAME_BOUNDS,
            (&mut r as *mut RECT).cast(),
            std::mem::size_of::<RECT>() as u32,
        )
    };
    if hr == 0 && r.right > r.left {
        Some(to_rect(r))
    } else {
        window_rect(hwnd)
    }
}

/// Moves a window so that its visible part fills `target`.
/// False when Windows doesn't let us move it (a program running as administrator).
pub fn place_window_tiled(hwnd: WinId, target: Rect) -> bool {
    const ERROR_ACCESS_DENIED: u32 = 5;
    if !is_window_alive(hwnd) || is_window_hung(hwnd) {
        return true;
    }
    if is_window_maximized(hwnd) {
        unsafe {
            ShowWindow(hwnd as HWND, SW_RESTORE);
        }
    }
    let (Some(win), Some(frame)) = (window_rect(hwnd), frame_rect(hwnd)) else {
        return true;
    };
    let dl = (frame.left - win.left).clamp(0, 24);
    let dt = (frame.top - win.top).clamp(0, 24);
    let dr = (win.right - frame.right).clamp(0, 24);
    let db = (win.bottom - frame.bottom).clamp(0, 24);
    let want = Rect::new(target.left - dl, target.top - dt, target.right + dr, target.bottom + db);
    // Skip redundant moves (zero flicker, zero wasted DWM commits)
    if win.near(&want, 2) {
        return true;
    }
    unsafe {
        SetWindowPos(
            hwnd as HWND,
            null_mut(),
            want.left,
            want.top,
            want.width().max(64),
            want.height().max(64),
            SWP_NOZORDER | SWP_NOACTIVATE | SWP_ASYNCWINDOWPOS,
        ) != 0
            || GetLastError() != ERROR_ACCESS_DENIED
    }
}

/// Applies Windows 11's native hardware DWM border color (zero overlay windows, 100% anti-cheat safe).
pub fn set_dwm_border_color(hwnd: WinId, colorref: u32) {
    if !is_window_alive(hwnd) {
        return;
    }
    unsafe {
        let _ = DwmSetWindowAttribute(
            hwnd as HWND,
            DWMWA_BORDER_COLOR,
            (&colorref as *const u32).cast(),
            std::mem::size_of::<u32>() as u32,
        );
    }
}

pub fn hide_window_workspace(hwnd: WinId) {
    if is_window_alive(hwnd) {
        unsafe {
            ShowWindowAsync(hwnd as HWND, SW_HIDE);
        }
    }
}

pub fn show_window_workspace(hwnd: WinId) {
    if is_window_alive(hwnd) {
        unsafe {
            ShowWindowAsync(hwnd as HWND, SW_SHOWNOACTIVATE);
        }
    }
}

pub fn focus_window(hwnd: WinId) {
    if !is_window_alive(hwnd) {
        return;
    }
    unsafe {
        if is_window_hung(hwnd) {
            // Waiting for it would freeze every hotkey
        } else if IsIconic(hwnd as HWND) != 0 {
            ShowWindow(hwnd as HWND, SW_RESTORE);
        } else if IsWindowVisible(hwnd as HWND) == 0 {
            ShowWindow(hwnd as HWND, SW_SHOW);
        }
        SetForegroundWindow(hwnd as HWND);
    }
}

pub fn close_window(hwnd: WinId) {
    if is_window_alive(hwnd) {
        unsafe {
            PostMessageW(hwnd as HWND, WM_CLOSE, 0, 0);
        }
    }
}

pub fn minimize_window(hwnd: WinId) {
    if is_window_alive(hwnd) {
        unsafe {
            ShowWindowAsync(hwnd as HWND, SW_MINIMIZE);
        }
    }
}

/// Keeps the Windows taskbar hidden cleanly on all monitors.
pub fn hide_windows_taskbar(last_tray: &mut WinId) {
    let cls = to_wide("Shell_TrayWnd");
    // The native bar has a window of this class too, to receive tray icons: that one is not the taskbar
    let mut tray = null_mut();
    loop {
        tray = unsafe { FindWindowExW(null_mut(), tray, cls.as_ptr(), null()) };
        if tray.is_null() || window_title(tray as WinId) != "Win11MagicTray" {
            break;
        }
    }
    if !tray.is_null() {
        let tid = tray as WinId;
        if tid != *last_tray {
            let mut abd: APPBARDATA = unsafe { std::mem::zeroed() };
            abd.cbSize = std::mem::size_of::<APPBARDATA>() as u32;
            abd.hWnd = tray;
            abd.lParam = ABS_AUTOHIDE;
            unsafe {
                SHAppBarMessage(ABM_SETSTATE, &mut abd);
            }
            *last_tray = tid;
        }
        unsafe {
            if IsWindowVisible(tray) != 0 {
                ShowWindow(tray, SW_HIDE);
            }
            let sec_cls = to_wide("Shell_SecondaryTrayWnd");
            let mut sw = null_mut();
            loop {
                sw = FindWindowExW(null_mut(), sw, sec_cls.as_ptr(), null());
                if sw.is_null() {
                    break;
                }
                if IsWindowVisible(sw) != 0 {
                    ShowWindow(sw, SW_HIDE);
                }
            }
        }
    }
}

/// Trims our own working set gently when idle so RAM stays ~2-4 MB indefinitely.
pub fn trim_own_working_set() {
    unsafe {
        SetProcessWorkingSetSize(GetCurrentProcess(), usize::MAX, usize::MAX);
    }
}

/// Trims Stripped Explorer (`minimal` mode): kills XAML shell bloat (NEVER touches GameBar or anti-cheats)
/// and leaves explorer.exe itself alone: emptying its memory made the next thing it opened slower.
pub fn trim_minimal_explorer(cache: &mut ProcNameCache) {
    // Only run if shell-mode is minimal (or unset)
    let home = std::env::var("USERPROFILE").unwrap_or_default();
    let mode_path = Path::new(&home).join(r".config\desktop-theme\shell-mode");
    if let Ok(text) = std::fs::read_to_string(&mode_path) {
        let m = text.trim().to_ascii_lowercase();
        if !m.is_empty() && m != "minimal" && m != "minimal-explorer" {
            return;
        }
    }
    // Check visible/enumerated shell bloat PIDs gently via EnumWindows + FindWindow
    let bloat = [
        "widgets.exe",
        "widgetservice.exe",
        "searchhost.exe",
        "startmenuexperiencehost.exe",
        "crossdeviceresume.exe",
        "phoneexperiencehost.exe",
    ];
    let mut pids: Vec<u32> = Vec::new();
    unsafe extern "system" fn cb(hwnd: HWND, lparam: LPARAM) -> BOOL {
        let out = &mut *(lparam as *mut Vec<u32>);
        let mut pid = 0u32;
        GetWindowThreadProcessId(hwnd, &mut pid);
        if pid != 0 && !out.contains(&pid) {
            out.push(pid);
        }
        TRUE
    }
    unsafe {
        EnumWindows(Some(cb), (&mut pids as *mut Vec<u32>) as LPARAM);
    }
    for pid in pids {
        let exe = cache.get_exe_name(pid);
        if bloat.iter().any(|&b| b == exe) {
            let h = SafeHandle(unsafe { OpenProcess(PROCESS_TERMINATE, FALSE, pid) });
            if h.is_valid() {
                unsafe {
                    TerminateProcess(h.0, 0);
                }
            }
        }
    }
}

/// Reads HKCU\Control Panel\Desktop\WallPaper for live wallpaper theme-sync.
pub fn read_current_wallpaper() -> Option<String> {
    let sub = to_wide(r"Control Panel\Desktop");
    let mut hkey: HKEY = null_mut();
    if unsafe { RegOpenKeyExW(HKEY_CURRENT_USER, sub.as_ptr(), 0, KEY_READ, &mut hkey) } != 0 {
        return None;
    }
    let val = to_wide("WallPaper");
    let mut buf = [0u16; 512];
    let mut bytes = (buf.len() * 2) as u32;
    let rc = unsafe {
        RegQueryValueExW(
            hkey,
            val.as_ptr(),
            null_mut(),
            null_mut(),
            buf.as_mut_ptr().cast(),
            &mut bytes,
        )
    };
    unsafe {
        RegCloseKey(hkey);
    }
    if rc != 0 || bytes < 2 {
        return None;
    }
    let chars = (bytes as usize / 2).saturating_sub(1);
    Some(String::from_utf16_lossy(&buf[..chars.min(buf.len())]))
}

/// Reads UTF-16 text from clipboard without leaking locks (skipped while Anti-Cheat Shield is active).
pub fn read_clipboard_text() -> Option<String> {
    unsafe {
        if IsClipboardFormatAvailable(CF_UNICODETEXT) == 0 {
            return None;
        }
        if OpenClipboard(null_mut()) == 0 {
            return None;
        }
        let mut result = None;
        let h = GetClipboardData(CF_UNICODETEXT);
        if !h.is_null() {
            let ptr = GlobalLock(h) as *const u16;
            if !ptr.is_null() {
                let mut len = 0usize;
                while len < 100_000 && *ptr.add(len) != 0 {
                    len += 1;
                }
                if len > 0 {
                    let slice = std::slice::from_raw_parts(ptr, len);
                    result = Some(String::from_utf16_lossy(slice));
                }
                GlobalUnlock(h);
            }
        }
        CloseClipboard();
        result
    }
}

/// Launches an app/URI cleanly via ShellExecuteW (unelevated because win11-magic-wm runs unelevated!).
pub fn shell_open(target: &str, args: &str) {
    let op = to_wide("open");
    let file = to_wide(target);
    let parms = to_wide(args);
    unsafe {
        ShellExecuteW(
            null_mut(),
            op.as_ptr(),
            file.as_ptr(),
            if args.is_empty() { null() } else { parms.as_ptr() },
            null(),
            SW_SHOW,
        );
    }
}

/// Asks Ready.cs, which keeps the launcher and menus loaded, to open one of them. False: it isn't running.
pub fn ready_open(exe: &str, args: &str) -> bool {
    let title = to_wide("Win11MagicReady");
    let text: Vec<u16> = format!("{exe}\t{args}").encode_utf16().collect();
    let data = COPYDATASTRUCT {
        dwData: 0,
        cbData: (text.len() * 2) as u32,
        lpData: text.as_ptr() as *mut _,
    };
    let mut done = 0usize;
    unsafe {
        let h = FindWindowExW(null_mut(), null_mut(), null(), title.as_ptr());
        if h.is_null() {
            return false;
        }
        AllowSetForegroundWindow(ASFW_ANY);
        SendMessageTimeoutW(h, WM_COPYDATA, 0, &data as *const _ as LPARAM, SMTO_ABORTIFHUNG, 500, &mut done) != 0
            && done == 1
    }
}

/// Opens a folder in Files, or in the terminal while Files isn't installed.
pub fn open_folder(path: &str) {
    let quoted = format!("\"{}\"", path.trim_end_matches('\\'));
    let files = std::env::var("LOCALAPPDATA").map(|l| Path::new(&l).join(r"Files\Files.App.Launcher.exe"));
    match files {
        Ok(f) if f.exists() => shell_open(&f.to_string_lossy(), &quoted),
        _ => {
            let yazi = std::env::var_os("PATH")
                .is_some_and(|p| std::env::split_paths(&p).any(|d| d.join("yazi.exe").exists()));
            shell_open("wt.exe", &format!("-d {quoted}{}", if yazi { " yazi" } else { "" }));
        }
    }
}

/// Launches a hidden background script (`conhost.exe --headless powershell.exe ...`) without flashing a window.
pub fn spawn_hidden(cmd_line: &str) {
    let mut cmd = to_wide(cmd_line);
    let mut si: STARTUPINFOW = unsafe { std::mem::zeroed() };
    si.cb = std::mem::size_of::<STARTUPINFOW>() as u32;
    let mut pi: PROCESS_INFORMATION = unsafe { std::mem::zeroed() };
    let ok = unsafe {
        CreateProcessW(
            null(),
            cmd.as_mut_ptr(),
            null(),
            null(),
            FALSE,
            CREATE_NO_WINDOW,
            null(),
            null(),
            &si,
            &mut pi,
        )
    };
    if ok != 0 {
        let _h1 = SafeHandle(pi.hThread);
        let _h2 = SafeHandle(pi.hProcess);
    }
}

/// Minimal Base64 encoder (zero dependencies!) for clipboard.tsv compatibility with Launcher.cs.
pub fn base64_encode(input: &[u8]) -> String {
    const TABLE: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(((input.len() + 2) / 3) * 4);
    let mut i = 0;
    while i < input.len() {
        let b0 = input[i] as u32;
        let b1 = if i + 1 < input.len() { input[i + 1] as u32 } else { 0 };
        let b2 = if i + 2 < input.len() { input[i + 2] as u32 } else { 0 };
        let triple = (b0 << 16) | (b1 << 8) | b2;
        out.push(TABLE[((triple >> 18) & 0x3F) as usize] as char);
        out.push(TABLE[((triple >> 12) & 0x3F) as usize] as char);
        if i + 1 < input.len() {
            out.push(TABLE[((triple >> 6) & 0x3F) as usize] as char);
        } else {
            out.push('=');
        }
        if i + 2 < input.len() {
            out.push(TABLE[(triple & 0x3F) as usize] as char);
        } else {
            out.push('=');
        }
        i += 3;
    }
    out
}

pub fn cursor_pos() -> Option<(i32, i32)> {
    let mut pt: POINT = unsafe { std::mem::zeroed() };
    if unsafe { windows_sys::Win32::UI::WindowsAndMessaging::GetCursorPos(&mut pt) } != 0 {
        Some((pt.x, pt.y))
    } else {
        None
    }
}
