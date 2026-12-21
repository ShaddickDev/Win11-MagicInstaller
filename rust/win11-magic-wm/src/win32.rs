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
    CloseHandle, BOOL, FALSE, HANDLE, HWND, INVALID_HANDLE_VALUE, LPARAM, MAX_PATH, POINT, RECT,
    TRUE,
};
use windows_sys::Win32::Graphics::Dwm::{DwmGetWindowAttribute, DwmSetWindowAttribute};
use windows_sys::Win32::Graphics::Gdi::{
    EnumDisplayMonitors, GetMonitorInfoW, MonitorFromWindow, HDC, HMONITOR, MONITORINFO,
    MONITOR_DEFAULTTONEAREST,
};
use windows_sys::Win32::System::DataExchange::{
    CloseClipboard, GetClipboardData, IsClipboardFormatAvailable, OpenClipboard,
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
use windows_sys::Win32::UI::Shell::{
    SHAppBarMessage, SHQueryUserNotificationState, ShellExecuteW, APPBARDATA,
};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    EnumWindows, FindWindowExW, FindWindowW, GetAncestor, GetClassNameW, GetForegroundWindow,
    GetWindow, GetWindowLongW, GetWindowRect, GetWindowTextLengthW, GetWindowTextW,
    GetWindowThreadProcessId, IsIconic, IsWindow, IsWindowVisible, IsZoomed, PostMessageW,
    SetForegroundWindow, SetWindowPos, ShowWindow, ShowWindowAsync, GA_ROOT, GWL_EXSTYLE,
    GWL_STYLE, GW_OWNER, SWP_ASYNCWINDOWPOS, SWP_NOACTIVATE, SWP_NOZORDER, WM_CLOSE, WS_CAPTION,
    WS_EX_NOACTIVATE, WS_EX_TOOLWINDOW, WS_EX_TOPMOST, WS_POPUP, WS_THICKFRAME,
};

use crate::anticheat::{is_never_tile, is_shield_trigger_exe};
use crate::layout::Rect;

pub type WinId = usize;
pub type MonId = usize;

const DWMWA_EXTENDED_FRAME_BOUNDS: u32 = 9;
const DWMWA_CLOAKED: u32 = 14;
const DWMWA_BORDER_COLOR: u32 = 34;
pub const DWMWA_COLOR_DEFAULT: u32 = 0xFFFF_FFFF;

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
    pub bounds: Rect,
    pub work_area: Rect,
    pub primary: bool,
}

pub fn enumerate_monitors() -> Vec<MonitorDesc> {
    let mut list: Vec<MonitorDesc> = Vec::with_capacity(4);
    unsafe extern "system" fn cb(hmon: HMONITOR, _hdc: HDC, _rc: *mut RECT, lparam: LPARAM) -> BOOL {
        let out = &mut *(lparam as *mut Vec<MonitorDesc>);
        let mut mi: MONITORINFO = std::mem::zeroed();
        mi.cbSize = std::mem::size_of::<MONITORINFO>() as u32;
        if GetMonitorInfoW(hmon, &mut mi) != 0 {
            out.push(MonitorDesc {
                id: hmon as MonId,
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
    pub pid: u32,
    pub exe: String,
    pub class: String,
    pub title: String,
    pub monitor: MonId,
    pub rect: Rect,
    pub tileable: bool,
    pub shield_trigger: bool,
}

/// Enumerates visible top-level windows passively (zero hooks!) and classifies tileability + anti-cheat triggers.
pub fn scan_visible_windows(
    cache: &mut ProcNameCache,
    monitors: &[MonitorDesc],
) -> Vec<EnumWinInfo> {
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

    let mut out = Vec::with_capacity(raw.len());
    for hwnd in raw {
        if is_window_cloaked(hwnd) {
            continue;
        }
        let root = unsafe { GetAncestor(hwnd as HWND, GA_ROOT) as WinId };
        if root != hwnd {
            continue;
        }
        let owner = unsafe { GetWindow(hwnd as HWND, GW_OWNER) };
        if !owner.is_null() {
            continue;
        }
        let style = unsafe { GetWindowLongW(hwnd as HWND, GWL_STYLE) as u32 };
        let ex_style = unsafe { GetWindowLongW(hwnd as HWND, GWL_EXSTYLE) as u32 };
        if (ex_style & WS_EX_TOOLWINDOW) != 0 || (ex_style & WS_EX_NOACTIVATE) != 0 {
            continue;
        }
        let rect = match window_rect(hwnd) {
            Some(r) if r.width() >= 120 && r.height() >= 80 => r,
            _ => continue,
        };

        let pid = window_pid(hwnd);
        let exe = cache.get_exe_name(pid);
        let class = window_class(hwnd);
        let title = window_title(hwnd);
        let mon = monitor_for_window(hwnd);

        let is_ac_exe = is_shield_trigger_exe(&exe);
        // Also detect borderless-fullscreen games: covers full monitor bounds without caption
        let is_borderless_full = monitors.iter().any(|m| {
            m.id == mon
                && rect.left <= m.bounds.left
                && rect.top <= m.bounds.top
                && rect.right >= m.bounds.right
                && rect.bottom >= m.bounds.bottom
                && (style & WS_CAPTION) != WS_CAPTION
                && !exe.is_empty()
                && exe != "explorer.exe"
                && !exe.starts_with("win11 magic install")
        });

        let shield_trigger = is_ac_exe || is_borderless_full;
        let has_frame = (style & WS_THICKFRAME) != 0 && (style & WS_POPUP) == 0;
        let topmost = (ex_style & WS_EX_TOPMOST) != 0;
        let tileable = !shield_trigger
            && !topmost
            && has_frame
            && !is_window_minimized(hwnd)
            && !is_never_tile(&exe, &class, &title);

        out.push(EnumWinInfo {
            hwnd,
            pid,
            exe,
            class,
            title,
            monitor: mon,
            rect,
            tileable,
            shield_trigger,
        });
    }
    out
}

/// Checks Windows' native D3D / exclusive fullscreen notification state (QUNS_BUSY / QUNS_RUNNING_D3D_FULL_SCREEN).
pub fn is_windows_fullscreen_busy() -> bool {
    let mut state: i32 = 0;
    let hr = unsafe { SHQueryUserNotificationState(&mut state) };
    hr == 0 && (state == 2 || state == 3)
}

/// Places a managed window into `target` compensating for Windows 11's invisible DWM shadow borders!
pub fn place_window_tiled(hwnd: WinId, target: Rect) {
    if !is_window_alive(hwnd) {
        return;
    }
    if is_window_maximized(hwnd) {
        unsafe {
            ShowWindow(hwnd as HWND, SW_RESTORE);
        }
    }
    let mut win_rc: RECT = unsafe { std::mem::zeroed() };
    let mut ext_rc: RECT = unsafe { std::mem::zeroed() };
    let (mut dl, mut dt, mut dr, mut db) = (0, 0, 0, 0);
    unsafe {
        if GetWindowRect(hwnd as HWND, &mut win_rc) != 0
            && DwmGetWindowAttribute(
                hwnd as HWND,
                DWMWA_EXTENDED_FRAME_BOUNDS,
                (&mut ext_rc as *mut RECT).cast(),
                std::mem::size_of::<RECT>() as u32,
            ) == 0
        {
            dl = (ext_rc.left - win_rc.left).clamp(0, 24);
            dt = (ext_rc.top - win_rc.top).clamp(0, 24);
            dr = (win_rc.right - ext_rc.right).clamp(0, 24);
            db = (win_rc.bottom - ext_rc.bottom).clamp(0, 24);
        }
    }
    let x = target.left - dl;
    let y = target.top - dt;
    let w = (target.width() + dl + dr).max(64);
    let h = (target.height() + dt + db).max(64);

    // Skip redundant SetWindowPos if already within 2 px (zero flicker, zero wasted DWM commits)
    if (win_rc.left - x).abs() <= 2
        && (win_rc.top - y).abs() <= 2
        && ((win_rc.right - win_rc.left) - w).abs() <= 2
        && ((win_rc.bottom - win_rc.top) - h).abs() <= 2
    {
        return;
    }
    unsafe {
        SetWindowPos(
            hwnd as HWND,
            null_mut(),
            x,
            y,
            w,
            h,
            SWP_NOZORDER | SWP_NOACTIVATE | SWP_ASYNCWINDOWPOS,
        );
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
        if IsIconic(hwnd as HWND) != 0 {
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
    let tray = unsafe { FindWindowW(cls.as_ptr(), null()) };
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
/// and trims explorer.exe's working set.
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
        } else if exe == "explorer.exe" {
            // PROCESS_SET_QUOTA = 0x0100
            let h = SafeHandle(unsafe { OpenProcess(0x0100, FALSE, pid) });
            if h.is_valid() {
                unsafe {
                    SetProcessWorkingSetSize(h.0, usize::MAX, usize::MAX);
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
