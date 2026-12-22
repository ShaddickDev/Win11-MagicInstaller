//! Core workspace, tiling, anti-cheat shield, theme border & desktop-care state machine.
#![cfg(windows)]

use std::collections::{HashMap, HashSet};
use std::fs;
use std::path::{Path, PathBuf};

use crate::anticheat::{parse_hex_to_colorref, SETUP_COVER_EXE};
use crate::layout::{compute_layout, find_neighbor, Direction, LayoutKind};
use crate::win32::{
    base64_encode, close_window, enumerate_monitors, focus_window, foreground_window,
    hide_window_workspace, hide_windows_taskbar, is_window_alive, is_windows_fullscreen_busy,
    minimize_window, place_window_tiled, read_clipboard_text, read_current_wallpaper,
    scan_visible_windows, set_dwm_border_color, show_window_workspace, spawn_hidden,
    trim_minimal_explorer, trim_own_working_set, EnumWinInfo, MonId, MonitorDesc, ProcNameCache,
    WinId, DWMWA_COLOR_DEFAULT,
};

pub const NUM_WORKSPACES: usize = 10;

#[derive(Debug, Clone)]
pub struct Workspace {
    pub windows: Vec<WinId>,
    pub layout: LayoutKind,
    pub master_ratio: f32,
    pub monocle: bool,
}

impl Default for Workspace {
    fn default() -> Self {
        Self {
            windows: Vec::new(),
            layout: LayoutKind::Bsp,
            master_ratio: 0.54,
            monocle: false,
        }
    }
}

#[derive(Debug, Clone)]
pub struct MonitorState {
    pub desc: MonitorDesc,
    pub active_ws: usize,
    pub prev_ws: usize,
    pub workspaces: Vec<Workspace>,
}

impl MonitorState {
    fn new(desc: MonitorDesc) -> Self {
        Self {
            desc,
            active_ws: 0,
            prev_ws: 0,
            workspaces: (0..NUM_WORKSPACES).map(|_| Workspace::default()).collect(),
        }
    }
}

pub struct WmState {
    pub monitors: Vec<MonitorState>,
    pub focused_mon: usize,
    pub floating: HashSet<WinId>,
    /// Tracks windows we explicitly hid on inactive workspaces so we ALWAYS restore them on exit.
    pub hidden_by_wm: HashSet<WinId>,
    pub paused: bool,
    pub shield_active: bool,
    pub shield_reason: String,
    shield_clear_ticks: u32,
    pub outer_gap: i32,
    pub inner_gap: i32,
    pub border_focused: u32,
    pub border_unfocused: u32,
    pub last_focused: WinId,
    pub proc_cache: ProcNameCache,
    last_tray: WinId,
    wall_seen: Option<String>,
    wall_pending: Option<String>,
    last_clip: String,
    last_palette_mtime: Option<std::time::SystemTime>,
    state_json_path: PathBuf,
    bar_hidden_path: PathBuf,
    bar_hidden_by_shield: bool,
    tick_count: u64,
    last_json_sig: String,
    pub scripts_dir: String,
}

impl WmState {
    pub fn new(scripts_dir: String) -> Self {
        let local = std::env::var("LOCALAPPDATA").unwrap_or_else(|_| ".".to_string());
        let wm_dir = PathBuf::from(&local).join("Win11MagicWM");
        let _ = fs::create_dir_all(&wm_dir);
        let state_json_path = wm_dir.join("state.json");
        let bar_hidden_path = PathBuf::from(&local).join(r"CustomDesktop\bar-hidden");

        let descs = enumerate_monitors();
        let monitors: Vec<MonitorState> = descs.into_iter().map(MonitorState::new).collect();

        let mut st = Self {
            monitors,
            focused_mon: 0,
            floating: HashSet::new(),
            hidden_by_wm: HashSet::new(),
            paused: false,
            shield_active: false,
            shield_reason: String::new(),
            shield_clear_ticks: 0,
            outer_gap: 8,
            inner_gap: 8,
            border_focused: 0x00D0_C088, // Nord frost accent (#88c0d0 -> BGR)
            border_unfocused: 0x005E_4C43,
            last_focused: 0,
            proc_cache: ProcNameCache::new(),
            last_tray: 0,
            wall_seen: read_current_wallpaper(),
            wall_pending: None,
            last_clip: String::new(),
            last_palette_mtime: None,
            state_json_path,
            bar_hidden_path,
            bar_hidden_by_shield: false,
            tick_count: 0,
            last_json_sig: String::new(),
            scripts_dir,
        };
        st.reload_theme_colors(true);
        st
    }

    pub fn refresh_monitors(&mut self) {
        let fresh = enumerate_monitors();
        if fresh.is_empty() {
            return;
        }
        let mut next: Vec<MonitorState> = Vec::with_capacity(fresh.len());
        for d in fresh {
            if let Some(old) = self.monitors.iter().find(|m| m.desc.id == d.id) {
                let mut m = old.clone();
                m.desc = d;
                next.push(m);
            } else {
                next.push(MonitorState::new(d));
            }
        }
        // Any orphaned windows from disconnected monitors move to monitor 0's active workspace
        let kept_ids: HashSet<MonId> = next.iter().map(|m| m.desc.id).collect();
        for old in &self.monitors {
            if !kept_ids.contains(&old.desc.id) {
                for (wi, ws) in old.workspaces.iter().enumerate() {
                    for &w in &ws.windows {
                        if is_window_alive(w) && !next[0].workspaces[wi].windows.contains(&w) {
                            next[0].workspaces[wi].windows.push(w);
                        }
                    }
                }
            }
        }
        self.monitors = next;
        if self.focused_mon >= self.monitors.len() {
            self.focused_mon = 0;
        }
        self.retile_all();
    }

    /// Reads `~/.config/desktop-theme/palette.json` for theme-matched DWM accent borders.
    pub fn reload_theme_colors(&mut self, force: bool) {
        let home = std::env::var("USERPROFILE").unwrap_or_default();
        let pj = Path::new(&home).join(r".config\desktop-theme\palette.json");
        let mtime = fs::metadata(&pj).and_then(|m| m.modified()).ok();
        if !force && mtime == self.last_palette_mtime {
            return;
        }
        self.last_palette_mtime = mtime;
        if let Ok(text) = fs::read_to_string(&pj) {
            if let Some(ac) = extract_json_hex(&text, "accent").and_then(|h| parse_hex_to_colorref(&h)) {
                self.border_focused = ac;
            }
            if let Some(bg) = extract_json_hex(&text, "background").and_then(|h| parse_hex_to_colorref(&h)) {
                self.border_unfocused = bg;
            }
        }
        if !self.shield_active {
            self.refresh_borders();
        }
    }

    /// Main periodic reconcile tick (~180ms). Returns `Some(true)` if Shield just activated,
    /// `Some(false)` if Shield just deactivated (so main loop toggles tiling hotkeys).
    pub fn tick(&mut self) -> Option<bool> {
        self.tick_count = self.tick_count.wrapping_add(1);

        // Refresh monitor work areas every ~1.8s (bar edge/visibility changes)
        if self.tick_count % 10 == 0 {
            let fresh = enumerate_monitors();
            let mut wa_changed = false;
            for d in &fresh {
                if let Some(m) = self.monitors.iter_mut().find(|m| m.desc.id == d.id) {
                    if m.desc.work_area != d.work_area || m.desc.bounds != d.bounds {
                        m.desc = d.clone();
                        wa_changed = true;
                    }
                }
            }
            if wa_changed && !self.shield_active && !self.paused {
                self.retile_all();
            }
        }

        // Theme color reload every ~1s
        if self.tick_count % 6 == 0 {
            self.reload_theme_colors(false);
        }

        // Passive window scan (ZERO hooks!)
        let descs: Vec<MonitorDesc> = self.monitors.iter().map(|m| m.desc.clone()).collect();
        let visible = scan_visible_windows(&mut self.proc_cache, &descs);
        let fg = foreground_window();

        // ---- Anti-Cheat Shield & Fullscreen Game detection
        let mut trigger_reason: Option<String> = None;
        for w in &visible {
            if w.shield_trigger && (w.hwnd == fg || is_windows_fullscreen_busy()) {
                trigger_reason = Some(if w.exe.is_empty() { "fullscreen-game".to_string() } else { w.exe.clone() });
                break;
            }
        }
        // The setup screen covers everything too, but it isn't a game: the bar and tiling get ready behind it
        let setup_cover = visible.iter().any(|w| w.exe == SETUP_COVER_EXE);
        if trigger_reason.is_none() && !setup_cover && is_windows_fullscreen_busy() {
            trigger_reason = Some("fullscreen-app".to_string());
        }

        let mut shield_transition = None;
        if let Some(reason) = trigger_reason {
            self.shield_clear_ticks = 0;
            if !self.shield_active {
                self.shield_active = true;
                self.shield_reason = reason;
                self.set_bar_hidden_for_shield(true);
                self.write_state_json(true);
                shield_transition = Some(true);
            }
            // ZERO window touches, ZERO clipboard polls, ZERO explorer trims while Shield is active!
            return shield_transition;
        } else if self.shield_active {
            // Require ~1.5s of no game before leaving Shield (prevents alt-tab flicker)
            self.shield_clear_ticks += 1;
            if self.shield_clear_ticks >= 8 {
                self.shield_active = false;
                self.shield_reason.clear();
                self.shield_clear_ticks = 0;
                self.set_bar_hidden_for_shield(false);
                self.retile_all();
                self.write_state_json(true);
                shield_transition = Some(false);
            } else {
                return None;
            }
        }

        // ---- Desktop care (only when NOT in Shield mode)
        if self.tick_count % 5 == 0 {
            hide_windows_taskbar(&mut self.last_tray);
            self.check_wallpaper();
            self.poll_clipboard();
        }
        if self.tick_count % 140 == 1 {
            trim_minimal_explorer(&mut self.proc_cache);
            self.proc_cache.prune_if_large();
        }
        if self.tick_count % 330 == 0 {
            trim_own_working_set();
        }

        // ---- Reconcile managed windows per monitor/workspace
        self.reconcile_windows(&visible, fg);
        self.write_state_json(false);

        shield_transition
    }

    fn set_bar_hidden_for_shield(&mut self, hide: bool) {
        if hide {
            if !self.bar_hidden_path.exists() {
                if let Some(parent) = self.bar_hidden_path.parent() {
                    let _ = fs::create_dir_all(parent);
                }
                if fs::write(&self.bar_hidden_path, "game-mode").is_ok() {
                    self.bar_hidden_by_shield = true;
                }
            }
        } else if self.bar_hidden_by_shield {
            if let Ok(txt) = fs::read_to_string(&self.bar_hidden_path) {
                if txt.trim() == "game-mode" {
                    let _ = fs::remove_file(&self.bar_hidden_path);
                }
            }
            self.bar_hidden_by_shield = false;
        }
    }

    fn reconcile_windows(&mut self, visible: &[EnumWinInfo], fg: WinId) {
        let mut dirty_mons: HashSet<usize> = HashSet::new();

        // 1. Prune dead windows & windows that closed on the active workspace
        let visible_set: HashSet<WinId> = visible.iter().map(|w| w.hwnd).collect();
        self.floating.retain(|&h| is_window_alive(h));
        self.hidden_by_wm.retain(|&h| is_window_alive(h));

        for (mi, mon) in self.monitors.iter_mut().enumerate() {
            let active = mon.active_ws;
            for (wi, ws) in mon.workspaces.iter_mut().enumerate() {
                let before = ws.windows.len();
                ws.windows.retain(|&h| {
                    if !is_window_alive(h) {
                        return false;
                    }
                    if wi == active {
                        // On active workspace, drop if minimized/closed/hidden externally
                        visible_set.contains(&h) && !self.floating.contains(&h)
                    } else {
                        true
                    }
                });
                if wi == active && ws.windows.len() != before {
                    dirty_mons.insert(mi);
                }
            }
        }

        // Build lookup of all already-tracked windows across all monitors/workspaces
        let mut tracked: HashMap<WinId, (usize, usize)> = HashMap::new();
        for (mi, mon) in self.monitors.iter().enumerate() {
            for (wi, ws) in mon.workspaces.iter().enumerate() {
                for &h in &ws.windows {
                    tracked.insert(h, (mi, wi));
                }
            }
        }

        // 2. Discover new tileable windows and attach them to their monitor's active workspace
        for w in visible {
            if !w.tileable || self.floating.contains(&w.hwnd) {
                continue;
            }
            if let Some(&(mi, wi)) = tracked.get(&w.hwnd) {
                // If an app restored itself from an inactive workspace, switch it cleanly to current
                if wi != self.monitors[mi].active_ws && w.hwnd == fg {
                    self.hidden_by_wm.remove(&w.hwnd);
                    self.monitors[mi].workspaces[wi].windows.retain(|&x| x != w.hwnd);
                    let cur_ws = self.monitors[mi].active_ws;
                    self.monitors[mi].workspaces[cur_ws].windows.push(w.hwnd);
                    dirty_mons.insert(mi);
                }
                continue;
            }
            let mi = self
                .monitors
                .iter()
                .position(|m| m.desc.id == w.monitor)
                .unwrap_or(self.focused_mon.min(self.monitors.len().saturating_sub(1)));
            if let Some(mon) = self.monitors.get_mut(mi) {
                let aw = mon.active_ws;
                mon.workspaces[aw].windows.push(w.hwnd);
                tracked.insert(w.hwnd, (mi, aw));
                dirty_mons.insert(mi);
            }
        }

        // Track focused monitor
        if let Some(&(mi, _)) = tracked.get(&fg) {
            self.focused_mon = mi;
        }

        // 3. Apply layout on dirty monitors (if not paused)
        if !self.paused {
            for mi in dirty_mons {
                self.retile_monitor(mi);
            }
        }

        // 4. Update native DWM accent border on focus change
        if fg != self.last_focused {
            if self.last_focused != 0 && tracked.contains_key(&self.last_focused) {
                set_dwm_border_color(self.last_focused, self.border_unfocused);
            }
            if fg != 0 && tracked.contains_key(&fg) {
                set_dwm_border_color(fg, self.border_focused);
            }
            self.last_focused = fg;
        }
    }

    pub fn retile_all(&self) {
        if self.shield_active || self.paused {
            return;
        }
        for mi in 0..self.monitors.len() {
            self.retile_monitor(mi);
        }
    }

    pub fn retile_monitor(&self, mi: usize) {
        if self.shield_active || self.paused {
            return;
        }
        let Some(mon) = self.monitors.get(mi) else {
            return;
        };
        let ws = &mon.workspaces[mon.active_ws];
        if ws.windows.is_empty() {
            return;
        }
        let rects = compute_layout(
            ws.layout,
            mon.desc.work_area,
            ws.windows.len(),
            self.outer_gap,
            self.inner_gap,
            ws.master_ratio,
            ws.monocle,
        );
        for (&hwnd, &rect) in ws.windows.iter().zip(rects.iter()) {
            place_window_tiled(hwnd, rect);
        }
        self.refresh_borders();
    }

    fn refresh_borders(&self) {
        if self.shield_active {
            return;
        }
        let fg = foreground_window();
        for mon in &self.monitors {
            let ws = &mon.workspaces[mon.active_ws];
            for &hwnd in &ws.windows {
                let col = if hwnd == fg { self.border_focused } else { self.border_unfocused };
                set_dwm_border_color(hwnd, col);
            }
        }
    }

    // ---- Workspace & Window Commands ----

    pub fn focus_workspace(&mut self, target_ws: usize) {
        if self.shield_active || target_ws >= NUM_WORKSPACES || self.monitors.is_empty() {
            return;
        }
        let mi = self.focused_mon.min(self.monitors.len() - 1);
        let cur = self.monitors[mi].active_ws;
        if cur == target_ws {
            return;
        }
        // Hide current workspace windows
        let to_hide: Vec<WinId> = self.monitors[mi].workspaces[cur].windows.clone();
        for h in to_hide {
            hide_window_workspace(h);
            self.hidden_by_wm.insert(h);
        }
        self.monitors[mi].prev_ws = cur;
        self.monitors[mi].active_ws = target_ws;

        // Show target workspace windows
        let to_show: Vec<WinId> = self.monitors[mi].workspaces[target_ws]
            .windows
            .iter()
            .copied()
            .filter(|&h| is_window_alive(h))
            .collect();
        self.monitors[mi].workspaces[target_ws].windows = to_show.clone();
        for &h in &to_show {
            self.hidden_by_wm.remove(&h);
            show_window_workspace(h);
        }
        self.retile_monitor(mi);
        if let Some(&first) = to_show.first() {
            focus_window(first);
        }
        self.write_state_json(true);
    }

    pub fn toggle_scratchpad(&mut self) {
        if self.monitors.is_empty() {
            return;
        }
        let mi = self.focused_mon.min(self.monitors.len() - 1);
        if self.monitors[mi].active_ws == 9 {
            let prev = self.monitors[mi].prev_ws;
            self.focus_workspace(prev);
        } else {
            self.focus_workspace(9);
        }
    }

    pub fn cycle_workspace(&mut self, forward: bool) {
        if self.monitors.is_empty() {
            return;
        }
        let mi = self.focused_mon.min(self.monitors.len() - 1);
        let cur = self.monitors[mi].active_ws;
        let next = if forward {
            (cur + 1) % NUM_WORKSPACES
        } else {
            (cur + NUM_WORKSPACES - 1) % NUM_WORKSPACES
        };
        self.focus_workspace(next);
    }

    pub fn move_focused_to_workspace(&mut self, target_ws: usize, follow: bool) {
        if self.shield_active || target_ws >= NUM_WORKSPACES || self.monitors.is_empty() {
            return;
        }
        let fg = foreground_window();
        if fg == 0 {
            return;
        }
        let mi = self.focused_mon.min(self.monitors.len() - 1);
        let cur = self.monitors[mi].active_ws;
        if cur == target_ws {
            return;
        }
        if !self.monitors[mi].workspaces[cur].windows.contains(&fg) {
            return;
        }
        self.monitors[mi].workspaces[cur].windows.retain(|&h| h != fg);
        if !self.monitors[mi].workspaces[target_ws].windows.contains(&fg) {
            self.monitors[mi].workspaces[target_ws].windows.push(fg);
        }
        if follow {
            self.focus_workspace(target_ws);
            focus_window(fg);
        } else {
            hide_window_workspace(fg);
            self.hidden_by_wm.insert(fg);
            self.retile_monitor(mi);
        }
        self.write_state_json(true);
    }

    pub fn cycle_layout(&mut self, forward: bool) {
        if self.shield_active || self.monitors.is_empty() {
            return;
        }
        let mi = self.focused_mon.min(self.monitors.len() - 1);
        let aw = self.monitors[mi].active_ws;
        let ws = &mut self.monitors[mi].workspaces[aw];
        ws.monocle = false;
        ws.layout = if forward { ws.layout.next() } else { ws.layout.prev() };
        self.retile_monitor(mi);
        self.write_state_json(true);
    }

    pub fn toggle_monocle(&mut self) {
        if self.shield_active || self.monitors.is_empty() {
            return;
        }
        let mi = self.focused_mon.min(self.monitors.len() - 1);
        let aw = self.monitors[mi].active_ws;
        self.monitors[mi].workspaces[aw].monocle = !self.monitors[mi].workspaces[aw].monocle;
        self.retile_monitor(mi);
        self.write_state_json(true);
    }

    pub fn toggle_float(&mut self) {
        if self.shield_active || self.monitors.is_empty() {
            return;
        }
        let fg = foreground_window();
        if fg == 0 {
            return;
        }
        if self.floating.remove(&fg) {
            // Re-tile on current monitor/workspace
            let mi = self.focused_mon.min(self.monitors.len() - 1);
            let aw = self.monitors[mi].active_ws;
            if !self.monitors[mi].workspaces[aw].windows.contains(&fg) {
                self.monitors[mi].workspaces[aw].windows.push(fg);
            }
            self.retile_monitor(mi);
        } else {
            self.floating.insert(fg);
            set_dwm_border_color(fg, DWMWA_COLOR_DEFAULT);
            for mi in 0..self.monitors.len() {
                let aw = self.monitors[mi].active_ws;
                let before = self.monitors[mi].workspaces[aw].windows.len();
                self.monitors[mi].workspaces[aw].windows.retain(|&h| h != fg);
                if self.monitors[mi].workspaces[aw].windows.len() != before {
                    self.retile_monitor(mi);
                }
            }
        }
        self.write_state_json(true);
    }

    pub fn toggle_pause(&mut self) {
        self.paused = !self.paused;
        if !self.paused {
            self.retile_all();
        }
        self.write_state_json(true);
    }

    pub fn promote_focused(&mut self) {
        if self.shield_active || self.monitors.is_empty() {
            return;
        }
        let fg = foreground_window();
        let mi = self.focused_mon.min(self.monitors.len() - 1);
        let aw = self.monitors[mi].active_ws;
        let wins = &mut self.monitors[mi].workspaces[aw].windows;
        if let Some(pos) = wins.iter().position(|&h| h == fg) {
            if pos > 0 {
                let w = wins.remove(pos);
                wins.insert(0, w);
                self.retile_monitor(mi);
            }
        }
    }

    pub fn adjust_ratio(&mut self, delta: f32) {
        if self.shield_active || self.monitors.is_empty() {
            return;
        }
        let mi = self.focused_mon.min(self.monitors.len() - 1);
        let aw = self.monitors[mi].active_ws;
        let ws = &mut self.monitors[mi].workspaces[aw];
        ws.master_ratio = (ws.master_ratio + delta).clamp(0.25, 0.80);
        self.retile_monitor(mi);
    }

    pub fn focus_dir(&mut self, dir: Direction) {
        if self.shield_active || self.monitors.is_empty() {
            return;
        }
        let mi = self.focused_mon.min(self.monitors.len() - 1);
        let mon = &self.monitors[mi];
        let ws = &mon.workspaces[mon.active_ws];
        if ws.windows.len() <= 1 {
            return;
        }
        let fg = foreground_window();
        let cur = ws.windows.iter().position(|&h| h == fg).unwrap_or(0);
        let rects = compute_layout(
            ws.layout,
            mon.desc.work_area,
            ws.windows.len(),
            self.outer_gap,
            self.inner_gap,
            ws.master_ratio,
            false,
        );
        if let Some(next_idx) = find_neighbor(&rects, cur, dir) {
            focus_window(ws.windows[next_idx]);
        }
    }

    pub fn swap_dir(&mut self, dir: Direction) {
        if self.shield_active || self.monitors.is_empty() {
            return;
        }
        let mi = self.focused_mon.min(self.monitors.len() - 1);
        let aw = self.monitors[mi].active_ws;
        let ws = &self.monitors[mi].workspaces[aw];
        if ws.windows.len() <= 1 {
            return;
        }
        let fg = foreground_window();
        let Some(cur) = ws.windows.iter().position(|&h| h == fg) else {
            return;
        };
        let rects = compute_layout(
            ws.layout,
            self.monitors[mi].desc.work_area,
            ws.windows.len(),
            self.outer_gap,
            self.inner_gap,
            ws.master_ratio,
            false,
        );
        if let Some(other) = find_neighbor(&rects, cur, dir) {
            self.monitors[mi].workspaces[aw].windows.swap(cur, other);
            self.retile_monitor(mi);
        }
    }

    pub fn close_focused(&self) {
        if self.shield_active {
            return;
        }
        let fg = foreground_window();
        if fg != 0 {
            close_window(fg);
        }
    }

    pub fn minimize_focused(&self) {
        if self.shield_active {
            return;
        }
        let fg = foreground_window();
        if fg != 0 {
            minimize_window(fg);
        }
    }

    /// Clean-exit safety guarantee: restores ALL windows hidden on off-screen workspaces
    /// and resets DWM border colors so no user window is ever left hidden or orphaned!
    pub fn restore_all_on_exit(&mut self) {
        let to_restore: Vec<WinId> = self.hidden_by_wm.drain().collect();
        for h in to_restore {
            show_window_workspace(h);
        }
        for mon in &self.monitors {
            for ws in &mon.workspaces {
                for &h in &ws.windows {
                    if is_window_alive(h) {
                        set_dwm_border_color(h, DWMWA_COLOR_DEFAULT);
                    }
                }
            }
        }
        self.set_bar_hidden_for_shield(false);
    }

    /// Handles a text command from Named Pipe IPC (`Bar.cs`, `Menu.cs`, `Set-Bar.ps1`, CLI).
    pub fn handle_command(&mut self, raw: &str) -> String {
        let parts: Vec<&str> = raw.trim().split_whitespace().collect();
        if parts.is_empty() {
            return "ok".to_string();
        }
        match parts[0].to_ascii_lowercase().as_str() {
            "focus-workspace" => {
                if let Some(idx) = parts.get(1).and_then(|s| s.parse::<usize>().ok()) {
                    self.focus_workspace(idx);
                }
            }
            "move-to-workspace" => {
                if let Some(idx) = parts.get(1).and_then(|s| s.parse::<usize>().ok()) {
                    self.move_focused_to_workspace(idx, true);
                }
            }
            "send-to-workspace" => {
                if let Some(idx) = parts.get(1).and_then(|s| s.parse::<usize>().ok()) {
                    self.move_focused_to_workspace(idx, false);
                }
            }
            "cycle-workspace" => {
                let prev = parts.get(1).map_or(false, |s| s.eq_ignore_ascii_case("previous"));
                self.cycle_workspace(!prev);
            }
            "cycle-layout" => {
                let prev = parts.get(1).map_or(false, |s| s.eq_ignore_ascii_case("previous"));
                self.cycle_layout(!prev);
            }
            "set-layout" => {
                if let Some(name) = parts.get(1) {
                    if let Some(mon) = self.monitors.get_mut(self.focused_mon) {
                        let aw = mon.active_ws;
                        mon.workspaces[aw].monocle = false;
                        mon.workspaces[aw].layout = LayoutKind::from_name(name);
                    }
                    self.retile_all();
                    self.write_state_json(true);
                }
            }
            "toggle-monocle" => self.toggle_monocle(),
            "toggle-float" => self.toggle_float(),
            "toggle-pause" => self.toggle_pause(),
            "pause" => {
                self.paused = true;
                self.write_state_json(true);
            }
            "resume" => {
                self.paused = false;
                self.retile_all();
                self.write_state_json(true);
            }
            "retile" => {
                self.refresh_monitors();
                self.retile_all();
            }
            "promote" => self.promote_focused(),
            "reload-theme" | "reload-configuration" => {
                self.reload_theme_colors(true);
                self.retile_all();
            }
            "focus" => {
                if let Some(d) = parts.get(1).and_then(|s| parse_dir(s)) {
                    self.focus_dir(d);
                }
            }
            "move" => {
                if let Some(d) = parts.get(1).and_then(|s| parse_dir(s)) {
                    self.swap_dir(d);
                }
            }
            "status" => {
                return self.build_state_json();
            }
            _ => {}
        }
        "ok".to_string()
    }

    fn build_state_json(&self) -> String {
        let (active_ws, layout, pop) = if let Some(mon) = self.monitors.get(self.focused_mon) {
            let aw = mon.active_ws;
            let ws = &mon.workspaces[aw];
            let lay = if self.shield_active {
                "SHIELD"
            } else if self.paused {
                "PAUSE"
            } else if ws.monocle {
                "MONO"
            } else {
                ws.layout.as_str()
            };
            let mut pops = [false; NUM_WORKSPACES];
            for (i, w) in mon.workspaces.iter().enumerate() {
                pops[i] = !w.windows.is_empty();
            }
            (aw, lay, pops)
        } else {
            (0, "BSP", [false; NUM_WORKSPACES])
        };
        let pop_str: Vec<&str> = pop.iter().map(|&b| if b { "true" } else { "false" }).collect();
        let esc_reason = self.shield_reason.replace('\\', "\\\\").replace('"', "\\\"");
        format!(
            "{{\"engine\":\"rust\",\"online\":true,\"active_workspace\":{},\"layout\":\"{}\",\"paused\":{},\"shield\":{},\"shield_reason\":\"{}\",\"populated\":[{}]}}",
            active_ws,
            layout,
            self.paused,
            self.shield_active,
            esc_reason,
            pop_str.join(",")
        )
    }

    pub fn write_state_json(&mut self, force: bool) {
        let json = self.build_state_json();
        if !force && json == self.last_json_sig {
            return;
        }
        self.last_json_sig = json.clone();
        let tmp = self.state_json_path.with_extension("json.tmp");
        if fs::write(&tmp, json.as_bytes()).is_ok() {
            let _ = fs::rename(&tmp, &self.state_json_path);
        }
    }

    fn check_wallpaper(&mut self) {
        let Some(now) = read_current_wallpaper() else {
            return;
        };
        match &self.wall_seen {
            None => {
                self.wall_seen = Some(now);
            }
            Some(seen) if *seen == now => {
                self.wall_pending = None;
            }
            _ => {
                if self.wall_pending.as_deref() != Some(now.as_str()) {
                    self.wall_pending = Some(now);
                    return;
                }
                self.wall_seen = Some(now);
                self.wall_pending = None;
                let cmd = format!(
                    "conhost.exe --headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File \"{}\\Set-Theme.ps1\" -KeepWallpaper -Auto -NoSpotify",
                    self.scripts_dir
                );
                spawn_hidden(&cmd);
            }
        }
    }

    fn poll_clipboard(&mut self) {
        let Some(text) = read_clipboard_text() else {
            return;
        };
        if text.trim().is_empty() || text == self.last_clip || text.len() > 200_000 {
            return;
        }
        self.last_clip = text.clone();
        let local = std::env::var("LOCALAPPDATA").unwrap_or_default();
        if local.is_empty() {
            return;
        }
        let dir = PathBuf::from(local).join("CustomDesktop");
        let _ = fs::create_dir_all(&dir);
        let path = dir.join("clipboard.tsv");
        let encoded = base64_encode(text.as_bytes());
        let mut lines = Vec::with_capacity(60);
        lines.push(encoded.clone());
        if let Ok(existing) = fs::read_to_string(&path) {
            for line in existing.lines() {
                if !line.is_empty() && line != encoded {
                    lines.push(line.to_string());
                    if lines.len() >= 60 {
                        break;
                    }
                }
            }
        }
        let tmp = path.with_extension("tsv.tmp");
        if fs::write(&tmp, lines.join("\r\n") + "\r\n").is_ok() {
            let _ = fs::rename(&tmp, &path);
        }
    }
}

fn parse_dir(s: &str) -> Option<Direction> {
    match s.to_ascii_lowercase().as_str() {
        "left" => Some(Direction::Left),
        "right" => Some(Direction::Right),
        "up" => Some(Direction::Up),
        "down" => Some(Direction::Down),
        _ => None,
    }
}

fn extract_json_hex(json: &str, key: &str) -> Option<String> {
    let needle = format!("\"{}\"", key);
    let idx = json.find(&needle)?;
    let rest = &json[idx + needle.len()..];
    let hash = rest.find('#')?;
    let hex = rest.get(hash + 1..hash + 7)?;
    if hex.bytes().all(|b| b.is_ascii_hexdigit()) {
        Some(hex.to_string())
    } else {
        None
    }
}
