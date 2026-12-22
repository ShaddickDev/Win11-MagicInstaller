//! Core workspace, tiling, anti-cheat shield, theme border & desktop-care state machine.
#![cfg(windows)]

use std::collections::{HashMap, HashSet};
use std::fs;
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use crate::anticheat::{is_video_app, parse_hex_to_colorref, SETUP_COVER_EXE};
use crate::layout::{compute_layout, find_neighbor, Direction, LayoutKind, Rect};
use crate::memory::Awaited;
use crate::tree::{Slot, Tree};
use crate::win32::{
    base64_encode, close_window, cursor_pos, desktop_signature, enumerate_monitors, focus_desktop,
    focus_window, foreground_window, frame_rect, fullscreen_state, hide_window_workspace,
    hide_windows_taskbar, is_desktop, is_window_alive, is_window_fullscreen, is_window_hung,
    is_window_maximized, is_window_visible, may_tile_by_hand, minimize_window, monitor_for_window,
    mouse_held, moving_window, place_window_tiled, read_clipboard_text, read_current_wallpaper,
    scan_visible_windows, set_dwm_border_color, show_window_workspace, spawn_hidden,
    trim_minimal_explorer, trim_own_working_set, window_pid, window_rect, EnumWinInfo,
    FullscreenState, MonitorDesc, ProcNameCache, WinId, DWMWA_COLOR_DEFAULT,
};

pub const NUM_WORKSPACES: usize = 10;
const SCRATCHPAD: usize = 9;
/// How long a window gets to appear or disappear after a workspace switch before we believe what we see.
const SETTLE: Duration = Duration::from_secs(3);
/// Programs often put their window back where it was last time just after opening.
const STARTUP: Duration = Duration::from_millis(2500);

#[derive(Debug, Clone)]
pub struct Workspace {
    pub tiles: Tree,
    /// Windows you floated by hand; they belong to this workspace like the tiles do.
    pub floats: Vec<WinId>,
    /// The tile used last: new windows open next to it, and it gets the focus when you come back.
    pub last: WinId,
    pub layout: LayoutKind,
    pub master_ratio: f32,
    pub monocle: bool,
    /// The tiles from before a restart, with placeholders for windows that haven't opened again yet.
    pub memory: Option<Tree>,
    pub awaited_floats: Vec<WinId>,
}

impl Default for Workspace {
    fn default() -> Self {
        Self {
            tiles: Tree::default(),
            floats: Vec::new(),
            last: 0,
            layout: LayoutKind::Bsp,
            master_ratio: 0.54,
            monocle: false,
            memory: None,
            awaited_floats: Vec::new(),
        }
    }
}

impl Workspace {
    fn all(&self) -> Vec<WinId> {
        let mut v = self.tiles.windows();
        v.extend(&self.floats);
        v
    }

    fn is_empty(&self) -> bool {
        self.tiles.is_empty() && self.floats.is_empty()
    }

    /// Where every tile goes. `spread` ignores monocle, to know what is next to what.
    fn rects(&self, work: Rect, outer: i32, inner: i32, spread: bool) -> Vec<(WinId, Rect)> {
        let monocle = self.monocle && !spread;
        if self.layout == LayoutKind::Bsp && !monocle {
            return self.tiles.rects(work.inset(outer), inner);
        }
        let wins = self.tiles.windows();
        let rects = compute_layout(self.layout, work, wins.len(), outer, inner, self.master_ratio, monocle);
        wins.into_iter().zip(rects).collect()
    }

    fn remove(&mut self, h: WinId) -> Option<Slot> {
        self.floats.retain(|&x| x != h);
        let slot = self.tiles.remove(h);
        if self.last == h {
            self.last = slot.as_ref().map_or(0, |s| s.neighbour());
        }
        slot
    }

    /// Puts a window that opened again in the place of its placeholder.
    pub fn fill(&mut self, placeholder: WinId, h: WinId) {
        let Some(memory) = &mut self.memory else {
            return;
        };
        let untouched = memory.only(&|w| self.tiles.contains(w)) == self.tiles;
        memory.rename(placeholder, h);
        let mut goal = memory.only(&|w| w == h || self.tiles.contains(w));
        if untouched {
            self.tiles = goal;
        } else if !goal.remove(h).is_some_and(|slot| self.tiles.insert_at(&slot, h)) {
            self.tiles.insert(Some(self.last), h, false);
        }
        if self.last == 0 {
            self.last = h;
        }
    }

    /// The window to focus when this workspace is shown.
    fn preferred(&self) -> Option<WinId> {
        if self.last != 0 && self.tiles.contains(self.last) {
            return Some(self.last);
        }
        self.tiles.windows().first().or(self.floats.last()).copied()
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

    fn active(&self) -> &Workspace {
        &self.workspaces[self.active_ws]
    }

    fn active_mut(&mut self) -> &mut Workspace {
        &mut self.workspaces[self.active_ws]
    }
}

/// A window being dragged or resized with the mouse, and where it was before.
struct Drag {
    hwnd: WinId,
    start: Rect,
}

/// Attempts to put a tile in its place. Some programs have a minimum size, so this gives up after a few.
struct Correction {
    want: Rect,
    seen: Rect,
    tries: u32,
    total: u32,
}

pub struct WmState {
    pub monitors: Vec<MonitorState>,
    /// Monitors that are unplugged or asleep, so their windows can go home when they return.
    parked: Vec<MonitorState>,
    pub focused_mon: usize,
    /// Windows you floated by hand, remembered while they are minimized.
    pub floating: HashSet<WinId>,
    /// Tracks windows we explicitly hid on inactive workspaces so we ALWAYS restore them on exit.
    hidden_by_wm: HashSet<WinId>,
    /// Shows (true) and hides (false) that the window hasn't carried out yet.
    pending: HashMap<WinId, (bool, Instant)>,
    /// Where minimized windows go when they come back.
    slots: HashMap<WinId, Slot>,
    /// Every window seen so far: one that isn't in here has just been opened.
    seen: HashSet<WinId>,
    started: bool,
    /// Windows of programs running as administrator, which Windows doesn't let us move.
    unmovable: HashSet<WinId>,
    opened: HashMap<WinId, Instant>,
    corrections: HashMap<WinId, Correction>,
    /// Tiles that already got extra room for their program's minimum size, once per change of the layout.
    widened: HashSet<WinId>,
    last_rects: HashMap<WinId, Rect>,
    drag: Option<Drag>,
    /// A mouse button was down at the last look; tiles stay put until it is released.
    held: bool,
    pub dirty: HashSet<usize>,
    signature: u64,
    /// Windows from before a restart that haven't opened again, by placeholder.
    pub awaited: HashMap<WinId, Awaited>,
    pub awaited_until: Option<Instant>,
    pub layout_path: PathBuf,
    pub layout_seen: String,
    pub layout_saved: String,
    pub layout_age: u32,
    /// Windows is shutting down and closes every program: the saved layout has to stay as it is.
    shutting_down: bool,
    pub paused: bool,
    pub shield_active: bool,
    pub shield_reason: String,
    shield_clear_ticks: u32,
    pub outer_gap: i32,
    pub inner_gap: i32,
    pub border_focused: u32,
    pub border_unfocused: u32,
    pub last_focused: WinId,
    /// The last window we focused ourselves: seeing it in front says nothing about where you clicked.
    own_focus: WinId,
    cursor_mon: Option<usize>,
    pub failed_hotkeys: Vec<i32>,
    pub proc_cache: ProcNameCache,
    last_tray: WinId,
    wall_seen: Option<String>,
    wall_pending: Option<String>,
    last_clip: String,
    last_palette_mtime: Option<std::time::SystemTime>,
    state_json_path: PathBuf,
    hidden_list_path: PathBuf,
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

        let monitors: Vec<MonitorState> = enumerate_monitors().into_iter().map(MonitorState::new).collect();
        let focused_mon = monitors.iter().position(|m| m.desc.primary).unwrap_or(0);

        let mut st = Self {
            monitors,
            parked: Vec::new(),
            focused_mon,
            floating: HashSet::new(),
            hidden_by_wm: HashSet::new(),
            pending: HashMap::new(),
            slots: HashMap::new(),
            seen: HashSet::new(),
            started: false,
            unmovable: HashSet::new(),
            opened: HashMap::new(),
            corrections: HashMap::new(),
            widened: HashSet::new(),
            last_rects: HashMap::new(),
            drag: None,
            held: false,
            dirty: HashSet::new(),
            signature: 0,
            awaited: HashMap::new(),
            awaited_until: None,
            layout_path: wm_dir.join("layout.txt"),
            layout_seen: String::new(),
            layout_saved: String::new(),
            layout_age: 0,
            shutting_down: false,
            paused: false,
            shield_active: false,
            shield_reason: String::new(),
            shield_clear_ticks: 0,
            outer_gap: 8,
            inner_gap: 8,
            border_focused: 0x00D0_C088, // Nord frost accent (#88c0d0 -> BGR)
            border_unfocused: 0x005E_4C43,
            last_focused: 0,
            own_focus: 0,
            cursor_mon: None,
            failed_hotkeys: Vec::new(),
            proc_cache: ProcNameCache::new(),
            last_tray: 0,
            wall_seen: read_current_wallpaper(),
            wall_pending: None,
            last_clip: String::new(),
            last_palette_mtime: None,
            state_json_path: wm_dir.join("state.json"),
            hidden_list_path: wm_dir.join("hidden-windows.txt"),
            bar_hidden_path: PathBuf::from(&local).join(r"CustomDesktop\bar-hidden"),
            bar_hidden_by_shield: false,
            tick_count: 0,
            last_json_sig: String::new(),
            scripts_dir,
        };
        let hidden = st.windows_left_hidden();
        st.load_layout(&hidden);
        st.show_right_windows(&hidden);
        st.reload_theme_colors(true);
        st
    }

    // ---- Windows on other workspaces are hidden. The list on disk brings them back if we were killed. ----

    fn windows_left_hidden(&mut self) -> Vec<WinId> {
        let text = fs::read_to_string(&self.hidden_list_path).unwrap_or_default();
        let mut found = Vec::new();
        for line in text.lines() {
            let mut f = line.splitn(3, ' ');
            let (Some(h), Some(pid), Some(exe)) = (
                f.next().and_then(|s| s.parse::<WinId>().ok()),
                f.next().and_then(|s| s.parse::<u32>().ok()),
                f.next(),
            ) else {
                continue;
            };
            // Window numbers are reused, so it has to be the same program too
            if is_window_alive(h)
                && !is_window_visible(h)
                && window_pid(h) == pid
                && self.proc_cache.get_exe_name(pid) == exe
            {
                found.push(h);
            }
        }
        found
    }

    /// At the start: shows the windows of the workspaces you see and hides the others.
    fn show_right_windows(&mut self, hidden: &[WinId]) {
        self.hidden_by_wm.extend(hidden);
        self.sync_visibility();
        for &h in hidden {
            if self.locate(h).is_none() {
                self.show(h);
            }
        }
        for m in &mut self.monitors {
            for ws in &mut m.workspaces {
                ws.last = ws.tiles.windows().first().copied().unwrap_or(0);
                self.seen.extend(ws.all());
            }
        }
        self.dirty.extend(0..self.monitors.len());
        self.save_hidden_list();
    }

    fn sync_visibility(&mut self) {
        let mut wanted = Vec::new();
        for mon in &self.monitors {
            for (wi, ws) in mon.workspaces.iter().enumerate() {
                wanted.extend(ws.all().into_iter().map(|h| (h, wi == mon.active_ws)));
            }
        }
        for (h, visible) in wanted {
            if visible && self.hidden_by_wm.contains(&h) {
                self.show(h);
            } else if !visible && !self.hidden_by_wm.contains(&h) {
                self.hide(h);
            }
        }
    }

    /// Windows asks every program to close: remember the layout as it is now, and then keep still.
    pub fn begin_shutdown(&mut self) {
        if !self.shutting_down {
            self.save_layout_now();
            self.shutting_down = true;
        }
    }

    pub fn cancel_shutdown(&mut self) {
        self.shutting_down = false;
    }

    pub fn save_hidden_list(&mut self) {
        let hidden: Vec<WinId> = self.hidden_by_wm.iter().copied().collect();
        let mut text = String::new();
        for h in hidden {
            let pid = window_pid(h);
            text.push_str(&format!("{} {} {}\n", h, pid, self.proc_cache.get_exe_name(pid)));
        }
        let _ = fs::write(&self.hidden_list_path, text);
    }

    pub fn hide(&mut self, h: WinId) {
        self.hidden_by_wm.insert(h);
        self.pending.insert(h, (false, Instant::now() + SETTLE));
        hide_window_workspace(h);
    }

    fn show(&mut self, h: WinId) {
        self.hidden_by_wm.remove(&h);
        self.pending.insert(h, (true, Instant::now() + SETTLE));
        show_window_workspace(h);
    }

    // ---- Monitors ----

    fn check_monitors(&mut self) {
        let fresh = enumerate_monitors();
        if fresh.is_empty() {
            return;
        }
        let same = fresh.len() == self.monitors.len()
            && fresh.iter().zip(&self.monitors).all(|(d, m)| d.id == m.desc.id && d.device == m.desc.device);
        if !same {
            self.apply_monitors(fresh);
            return;
        }
        // The bar moved or changed size, or the resolution changed
        for (mi, d) in fresh.into_iter().enumerate() {
            let m = &mut self.monitors[mi];
            if m.desc.work_area != d.work_area || m.desc.bounds != d.bounds {
                m.desc = d;
                self.dirty.insert(mi);
            }
        }
    }

    pub fn refresh_monitors(&mut self) {
        let fresh = enumerate_monitors();
        if self.shield_active || fresh.is_empty() {
            return;
        }
        self.apply_monitors(fresh);
    }

    fn apply_monitors(&mut self, fresh: Vec<MonitorDesc>) {
        let focused = self.monitors.get(self.focused_mon).map(|m| m.desc.device.clone());
        let mut old = std::mem::take(&mut self.monitors);
        let mut returned = Vec::new();
        for d in fresh {
            let state = if let Some(i) = old.iter().position(|m| m.desc.device == d.device) {
                MonitorState { desc: d, ..old.remove(i) }
            } else if let Some(i) = self.parked.iter().position(|m| m.desc.device == d.device) {
                returned.push(self.monitors.len());
                MonitorState { desc: d, ..self.parked.remove(i) }
            } else {
                MonitorState::new(d)
            };
            self.monitors.push(state);
        }
        // A monitor that went away: its windows wait on the main one
        let main = self.monitors.iter().position(|m| m.desc.primary).unwrap_or(0);
        for gone in old {
            for (wi, ws) in gone.workspaces.iter().enumerate() {
                let into = &mut self.monitors[main].workspaces[wi];
                for h in ws.tiles.windows() {
                    into.tiles.insert(None, h, false);
                }
                into.floats.extend(&ws.floats);
            }
            self.parked.push(gone);
        }
        // A monitor that came back: its windows go home, as far as they are still open
        for back in returned {
            let homes: Vec<(usize, WinId)> = self.monitors[back]
                .workspaces
                .iter()
                .enumerate()
                .flat_map(|(wi, ws)| ws.all().into_iter().map(move |h| (wi, h)))
                .collect();
            for (wi, h) in homes {
                let mut found = false;
                for (mi, mon) in self.monitors.iter_mut().enumerate() {
                    if mi != back {
                        for ws in &mut mon.workspaces {
                            if ws.tiles.contains(h) || ws.floats.contains(&h) {
                                ws.remove(h);
                                found = true;
                            }
                        }
                    }
                }
                if !found {
                    self.monitors[back].workspaces[wi].remove(h);
                }
            }
        }
        self.focused_mon = self
            .monitors
            .iter()
            .position(|m| Some(&m.desc.device) == focused.as_ref())
            .unwrap_or(main);
        self.cursor_mon = None;
        // Windows can have changed between a shown and a hidden workspace
        self.sync_visibility();
        self.save_hidden_list();
        self.dirty.extend(0..self.monitors.len());
    }

    fn monitor_at(&self, x: i32, y: i32) -> Option<usize> {
        self.monitors.iter().position(|m| m.desc.bounds.contains(x, y))
    }

    fn monitor_of(&self, h: WinId) -> usize {
        let id = monitor_for_window(h);
        self.monitors.iter().position(|m| m.desc.id == id).unwrap_or(self.focused_mon)
    }

    /// The monitor and workspace a window belongs to.
    fn locate(&self, h: WinId) -> Option<(usize, usize)> {
        if h == 0 {
            return None;
        }
        self.monitors.iter().enumerate().find_map(|(mi, m)| {
            m.workspaces
                .iter()
                .position(|ws| ws.tiles.contains(h) || ws.floats.contains(&h))
                .map(|wi| (mi, wi))
        })
    }

    fn is_tile(&self, h: WinId) -> bool {
        self.locate(h).is_some_and(|(mi, wi)| self.monitors[mi].workspaces[wi].tiles.contains(h))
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

    /// Runs every ~45ms. Every 4th call (`full`) looks at everything; the others only when a window opened,
    /// closed or got the focus, or a drag ended. Returns `Some(true)` if Shield just activated,
    /// `Some(false)` if Shield just deactivated (so main loop toggles tiling hotkeys).
    pub fn tick(&mut self, full: bool) -> Option<bool> {
        if self.shutting_down {
            return None;
        }
        if self.monitors.is_empty() {
            self.monitors = enumerate_monitors().into_iter().map(MonitorState::new).collect();
            return None;
        }
        if full {
            self.tick_count = self.tick_count.wrapping_add(1);
        }
        if !self.shield_active {
            let sig = desktop_signature();
            if !full && sig == self.signature {
                return None;
            }
            self.signature = sig;
            // Monitors and work areas every ~1.8s (bar edge/visibility changes)
            if full && self.tick_count % 10 == 0 {
                self.check_monitors();
            }
        } else if !full {
            return None;
        }

        // Theme color reload every ~1s
        if full && self.tick_count % 6 == 0 {
            self.reload_theme_colors(false);
        }

        // Passive window scan (ZERO hooks!)
        let descs: Vec<MonitorDesc> = self.monitors.iter().map(|m| m.desc.clone()).collect();
        let visible = scan_visible_windows(&mut self.proc_cache, &descs);
        let fg = foreground_window();

        // ---- Anti-Cheat Shield & Fullscreen Game detection
        let covered = fullscreen_state();
        let mut trigger_reason = visible
            .iter()
            .find(|w| w.shield_trigger && (w.hwnd == fg || covered != FullscreenState::No))
            .map(|w| if w.exe.is_empty() { "fullscreen-game".to_string() } else { w.exe.clone() });
        // The setup screen covers everything too, but it isn't a game: the bar and tiling get ready behind it.
        // Neither is a full-screen video, which would otherwise stop tiling and hotkeys on every monitor.
        let harmless = visible
            .iter()
            .any(|w| w.exe == SETUP_COVER_EXE || (w.fullscreen && is_video_app(&w.exe)));
        if trigger_reason.is_none()
            && (covered == FullscreenState::Exclusive || (covered == FullscreenState::Covered && !harmless))
            && !visible.iter().any(|w| w.exe == SETUP_COVER_EXE)
        {
            trigger_reason = Some("fullscreen-app".to_string());
        }

        let mut shield_transition = None;
        if let Some(reason) = trigger_reason {
            self.shield_clear_ticks = 0;
            if !self.shield_active {
                self.shield_active = true;
                self.shield_reason = reason;
                self.drag = None;
                self.set_bar_hidden_for_shield(true);
                self.write_state_json(true);
                shield_transition = Some(true);
            }
            // ZERO window touches, ZERO clipboard polls, ZERO explorer trims while Shield is active!
            return shield_transition;
        } else if self.shield_active {
            // Require ~1.5s of no game before leaving Shield (prevents alt-tab flicker)
            self.shield_clear_ticks += 1;
            if self.shield_clear_ticks < 8 {
                return None;
            }
            self.shield_active = false;
            self.shield_reason.clear();
            self.shield_clear_ticks = 0;
            self.set_bar_hidden_for_shield(false);
            // Retiled below, after windows that turned out to be games have been let go
            self.check_monitors();
            self.dirty.extend(0..self.monitors.len());
            shield_transition = Some(false);
        }

        // ---- Desktop care (only when NOT in Shield mode)
        if full {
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
        }

        // ---- Reconcile managed windows per monitor/workspace
        self.reconcile_windows(&visible, fg);
        self.write_state_json(shield_transition.is_some());
        if full && self.tick_count % 5 == 0 && !self.held {
            self.save_layout_when_settled();
        }

        shield_transition
    }

    fn reconcile_windows(&mut self, visible: &[EnumWinInfo], fg: WinId) {
        let now = Instant::now();
        let info: HashMap<WinId, &EnumWinInfo> = visible.iter().map(|w| (w.hwnd, w)).collect();

        self.pending.retain(|&h, &mut (want, until)| {
            is_window_alive(h) && is_window_visible(h) != want && (now < until || is_window_hung(h))
        });
        self.opened.retain(|_, t| now - *t < STARTUP);
        self.floating.retain(|&h| is_window_alive(h));
        self.hidden_by_wm.retain(|&h| is_window_alive(h));
        self.unmovable.retain(|&h| is_window_alive(h));
        self.slots.retain(|&h, _| is_window_alive(h));
        self.seen.retain(|&h| is_window_alive(h));

        let moving = moving_window();
        let held = moving != 0 || mouse_held();
        let released = std::mem::replace(&mut self.held, held) && !held;
        let mut dropped = self.drag.take_if(|d| d.hwnd != moving);
        if dropped.is_none() && released {
            // Some programs drag their window themselves, without telling Windows
            if let (Some(&start), Some(end)) = (self.last_rects.get(&fg), window_rect(fg)) {
                if self.is_tile(fg) && !end.near(&start, 4) {
                    dropped = Some(Drag { hwnd: fg, start });
                }
            }
        }
        if moving != 0 && self.drag.is_none() {
            let start = self.last_rects.get(&moving).copied().or_else(|| window_rect(moving));
            self.drag = start.map(|start| Drag { hwnd: moving, start });
        }

        // 1. Let go of windows that closed, were minimized or turned out to be a game
        let mut focus_next = None;
        for mi in 0..self.monitors.len() {
            let active = self.monitors[mi].active_ws;
            for wi in 0..NUM_WORKSPACES {
                for h in self.monitors[mi].workspaces[wi].all() {
                    let alive = is_window_alive(h);
                    let gone = !alive
                        || (wi == active
                            && !self.pending.contains_key(&h)
                            && info.get(&h).map_or(true, |w| w.shield_trigger));
                    if !gone {
                        continue;
                    }
                    let slot = self.monitors[mi].workspaces[wi].remove(h);
                    if wi != active {
                        continue;
                    }
                    self.dirty.insert(mi);
                    if h == self.last_focused {
                        focus_next = Some(mi);
                    }
                    if let (true, Some(slot)) = (alive, slot) {
                        self.slots.insert(h, slot);
                    }
                }
            }
        }

        // 2. Remember which tile you are in before looking at new windows: they open next to it
        if let Some((mi, wi)) = self.locate(fg) {
            let mon = &mut self.monitors[mi];
            if wi == mon.active_ws && mon.workspaces[wi].tiles.contains(fg) {
                mon.workspaces[wi].last = fg;
            }
        }

        // 3. Tile new windows
        let mut newest: HashMap<usize, WinId> = HashMap::new();
        for w in visible {
            let h = w.hwnd;
            if h == moving || self.pending.contains_key(&h) || self.unmovable.contains(&h) {
                continue;
            }
            if let Some((mi, wi)) = self.locate(h) {
                // A program brought its window back from another workspace by itself: it joins this one
                if wi != self.monitors[mi].active_ws && h == fg {
                    let float = self.monitors[mi].workspaces[wi].floats.contains(&h);
                    self.monitors[mi].workspaces[wi].remove(h);
                    self.hidden_by_wm.remove(&h);
                    self.add_window(mi, h, float);
                }
                continue;
            }
            if w.tileable && !self.seen.contains(&h) && !self.awaited.is_empty() && self.take_old_place(w) {
                self.opened.insert(h, now);
                continue;
            }
            if self.floating.contains(&h) {
                let mi = self.monitor_of(h);
                self.monitors[mi].active_mut().floats.push(h);
                continue;
            }
            if !w.tileable {
                continue;
            }
            if dropped.as_ref().is_some_and(|d| d.hwnd == h) {
                continue; // a new window you are holding, such as a tab dragged out of a browser: see 4
            }
            // New windows open on the monitor you are using; others stay on theirs
            let opened_now = self.started && !self.seen.contains(&h);
            let mi = if opened_now { self.focused_mon } else { self.monitor_of(h) };
            let ws = self.monitors[mi].active_mut();
            let back = self.slots.remove(&h).is_some_and(|slot| ws.tiles.insert_at(&slot, h));
            if !back {
                let target = newest.get(&mi).copied().unwrap_or(ws.last);
                ws.tiles.insert(Some(target), h, false);
                newest.insert(mi, h);
            }
            if h == fg || ws.last == 0 {
                ws.last = h;
            }
            self.opened.insert(h, now);
            self.dirty.insert(mi);
        }
        self.seen.extend(visible.iter().map(|w| w.hwnd));
        self.started = true;

        // 4. A window you just let go of
        if let Some(d) = dropped {
            let tileable = info.get(&d.hwnd).is_some_and(|w| w.tileable);
            self.finish_drag(&d, tileable);
        }

        // 5. Focus: which monitor you are on, and the accent border
        self.follow_focus(fg);
        if let Some(mi) = focus_next {
            // Windows picks the next window by age, which can be on the other monitor. Stay on this one.
            let elsewhere = self.locate(fg).map_or(is_desktop(fg), |(m, _)| m != mi);
            if elsewhere {
                if let Some(h) = self.monitors[mi].active().preferred() {
                    self.give_focus(mi, h);
                }
            }
        }

        if held {
            // Keep the places from before the drag, and add windows that are new
            for w in visible {
                self.last_rects.entry(w.hwnd).or_insert(w.rect);
            }
        } else {
            self.last_rects = visible.iter().map(|w| (w.hwnd, w.rect)).collect();
        }

        // 6. Put everything in its place, but never pull a window out of your hand
        if !held && !self.paused {
            if !self.dirty.is_empty() {
                self.widened.clear();
            }
            for mi in std::mem::take(&mut self.dirty) {
                self.retile_monitor(mi);
            }
            self.correct_tiles(&info, now);
        }
    }

    fn follow_focus(&mut self, fg: WinId) {
        let cursor = cursor_pos().and_then(|(x, y)| self.monitor_at(x, y));
        if fg != self.last_focused {
            if fg != self.own_focus {
                if let Some((mi, _)) = self.locate(fg) {
                    self.focused_mon = mi;
                } else if is_desktop(fg) {
                    self.focused_mon = cursor.unwrap_or(self.focused_mon);
                }
            }
            self.own_focus = 0;
            for (h, color) in [(self.last_focused, self.border_unfocused), (fg, self.border_focused)] {
                if self.is_tile(h) {
                    set_dwm_border_color(h, color);
                }
            }
            self.last_focused = fg;
        } else if cursor != self.cursor_mon && self.cursor_mon.is_some() && is_desktop(fg) {
            // No window has the focus, so the monitor you point at is the one you mean
            self.focused_mon = cursor.unwrap_or(self.focused_mon);
        }
        self.cursor_mon = cursor;
    }

    /// Catches up with a click that came less than a tick before a hotkey.
    pub fn sync_focus(&mut self) {
        self.widened.clear();
        let fg = foreground_window();
        if fg == self.last_focused || fg == self.own_focus {
            return;
        }
        if let Some((mi, wi)) = self.locate(fg) {
            self.focused_mon = mi;
            if self.monitors[mi].workspaces[wi].tiles.contains(fg) {
                self.monitors[mi].workspaces[wi].last = fg;
            }
        }
    }

    fn give_focus(&mut self, mi: usize, h: WinId) {
        self.focused_mon = mi;
        self.own_focus = h;
        let ws = self.monitors[mi].active_mut();
        if ws.tiles.contains(h) {
            ws.last = h;
        }
        focus_window(h);
    }

    /// Adds a window to the visible workspace of a monitor, next to the tile used last.
    fn add_window(&mut self, mi: usize, h: WinId, float: bool) {
        let ws = self.monitors[mi].active_mut();
        if float {
            ws.floats.push(h);
        } else {
            ws.tiles.insert(Some(ws.last), h, false);
            ws.last = h;
        }
        self.dirty.insert(mi);
    }

    fn rects_of(&self, mi: usize, spread: bool) -> Vec<(WinId, Rect)> {
        let m = &self.monitors[mi];
        m.active().rects(m.desc.work_area, self.outer_gap, self.inner_gap, spread)
    }

    // ---- Mouse: dropping a tile on another one splits it, dragging an edge resizes the neighbours too ----

    fn finish_drag(&mut self, d: &Drag, tileable: bool) {
        let h = d.hwnd;
        let (Some(end), Some((x, y))) = (window_rect(h), cursor_pos()) else {
            return;
        };
        if is_window_maximized(h) {
            return;
        }
        let Some((mi, wi)) = self.locate(h) else {
            if tileable {
                self.drop_tile(h, None, x, y);
            }
            return;
        };
        if wi != self.monitors[mi].active_ws {
            return;
        }
        if self.monitors[mi].active().floats.contains(&h) {
            let to = self.monitor_of(h);
            if to != mi {
                self.monitors[mi].active_mut().remove(h);
                self.monitors[to].active_mut().floats.push(h);
                self.focused_mon = to;
            }
            return;
        }
        self.dirty.insert(mi);
        let resized = (end.width() - d.start.width()).abs() > 4 || (end.height() - d.start.height()).abs() > 4;
        // Crossing to a monitor with another scale changes the size too, so that is a move
        if resized && self.monitor_at(x, y).unwrap_or(mi) == mi {
            for (edge, px) in [
                (Direction::Left, end.left - d.start.left),
                (Direction::Right, end.right - d.start.right),
                (Direction::Up, end.top - d.start.top),
                (Direction::Down, end.bottom - d.start.bottom),
            ] {
                if px.abs() > 4 {
                    self.drag_edge(mi, h, edge, px);
                }
            }
        } else {
            self.drop_tile(h, Some(mi), x, y);
        }
    }

    fn drag_edge(&mut self, mi: usize, h: WinId, edge: Direction, px: i32) {
        let gap = self.inner_gap;
        let area = self.monitors[mi].desc.work_area.inset(self.outer_gap);
        let ws = self.monitors[mi].active_mut();
        if ws.monocle {
            return;
        }
        let master = ws.tiles.windows().first() == Some(&h);
        let (size, inner_edge) = match ws.layout {
            LayoutKind::Bsp => {
                ws.tiles.move_edge(h, edge, px, area, gap);
                return;
            }
            LayoutKind::Tall => (area.width(), if master { Direction::Right } else { Direction::Left }),
            LayoutKind::Wide => (area.height(), if master { Direction::Down } else { Direction::Up }),
            LayoutKind::Grid => return,
        };
        if edge == inner_edge {
            ws.master_ratio = (ws.master_ratio + px as f32 / (size - gap).max(2) as f32).clamp(0.25, 0.80);
        }
    }

    fn drop_tile(&mut self, h: WinId, from: Option<usize>, x: i32, y: i32) {
        let to = self.monitor_at(x, y).or(from).unwrap_or(self.focused_mon);
        let under = self.rects_of(to, false).into_iter().find(|(_, r)| r.contains(x, y));
        let same = from == Some(to);
        // Let go over its own place, or between tiles: it goes back
        if same && under.map_or(true, |(t, _)| t == h) {
            return;
        }
        if let Some(mi) = from {
            if let (true, Some((t, _))) = (same && self.monitors[to].active().layout != LayoutKind::Bsp, under) {
                self.monitors[mi].active_mut().tiles.swap(h, t);
                return;
            }
            self.monitors[mi].active_mut().remove(h);
            self.dirty.insert(mi);
        }
        // The half of the tile under the cursor decides the side
        let first = under.is_some_and(|(t, r)| {
            let now = self.rects_of(to, true).into_iter().find(|&(w, _)| w == t).map_or(r, |(_, now)| now);
            if now.width() >= now.height() {
                x < (r.left + r.right) / 2
            } else {
                y < (r.top + r.bottom) / 2
            }
        });
        let ws = self.monitors[to].active_mut();
        let target = under.map_or(ws.last, |(t, _)| t);
        ws.tiles.insert(Some(target), h, first);
        ws.last = h;
        self.focused_mon = to;
        self.dirty.insert(to);
    }

    // ---- Placement ----

    pub fn retile_all(&mut self) {
        self.corrections.clear();
        for mi in 0..self.monitors.len() {
            self.retile_monitor(mi);
        }
    }

    pub fn retile_monitor(&mut self, mi: usize) {
        if self.shield_active || self.paused || mi >= self.monitors.len() {
            return;
        }
        let bounds = self.monitors[mi].desc.bounds;
        for (h, rect) in self.rects_of(mi, false) {
            // A full-screen video keeps its tile for later
            if !is_window_fullscreen(h, &bounds) {
                self.place(mi, h, rect);
            }
        }
        self.refresh_borders();
    }

    fn place(&mut self, mi: usize, h: WinId, rect: Rect) {
        self.last_rects.remove(&h); // it's about to change, and not because of you
        if !place_window_tiled(h, rect) {
            self.monitors[mi].active_mut().remove(h);
            self.unmovable.insert(h);
            self.dirty.insert(mi);
        }
    }

    /// Puts back tiles that moved by themselves, such as programs that restore their old size after opening.
    fn correct_tiles(&mut self, info: &HashMap<WinId, &EnumWinInfo>, now: Instant) {
        for mi in 0..self.monitors.len() {
            for (h, want) in self.rects_of(mi, false) {
                let Some(w) = info.get(&h) else {
                    continue;
                };
                let settling = self.opened.get(&h).is_some_and(|&t| now - t < STARTUP);
                // Maximized by you: leave it until the layout changes
                if w.fullscreen || self.pending.contains_key(&h) || (w.maximized && !settling) {
                    continue;
                }
                let Some(seen) = frame_rect(h) else {
                    continue;
                };
                if seen.near(&want, 4) && !w.maximized {
                    self.corrections.remove(&h);
                    continue;
                }
                let c = self.corrections.entry(h).or_insert(Correction { want, seen, tries: 0, total: 0 });
                if c.want != want {
                    *c = Correction { want, seen, tries: 0, total: 0 };
                } else if c.seen != seen {
                    c.seen = seen;
                    c.tries = 0;
                }
                if c.tries < 4 && c.total < 40 {
                    c.tries += 1;
                    c.total += 1;
                    self.place(mi, h, want);
                } else if c.tries >= 4 && self.widened.insert(h) && self.make_room(mi, h, want, seen) {
                    self.retile_monitor(mi);
                    break; // every tile may have moved
                }
            }
        }
        self.corrections.retain(|&h, _| is_window_alive(h));
    }

    /// Some programs refuse to get smaller than a certain size and would cover the tile next to them.
    /// Gives such a window the size it insists on, and the neighbours the rest.
    fn make_room(&mut self, mi: usize, h: WinId, want: Rect, seen: Rect) -> bool {
        let gap = self.inner_gap;
        let area = self.monitors[mi].desc.work_area.inset(self.outer_gap);
        let ws = self.monitors[mi].active_mut();
        if ws.layout != LayoutKind::Bsp || ws.monocle {
            return false;
        }
        let mut changed = false;
        for (horizontal, over, size, all) in [
            (true, seen.width() - want.width(), seen.width(), area.width()),
            (false, seen.height() - want.height(), seen.height(), area.height()),
        ] {
            // Not for one that wants nearly everything: the others have to stay usable
            if over > 4 && size <= all * 3 / 4 {
                changed |= ws.tiles.grow(h, horizontal, over, area, gap);
            }
        }
        changed
    }

    fn refresh_borders(&self) {
        if self.shield_active {
            return;
        }
        let fg = foreground_window();
        for mon in &self.monitors {
            for h in mon.active().tiles.windows() {
                set_dwm_border_color(h, if h == fg { self.border_focused } else { self.border_unfocused });
            }
        }
    }

    // ---- Workspace & Window Commands ----

    /// The monitor commands act on, or `None` while nothing may be touched.
    fn target(&self) -> Option<usize> {
        (!self.shield_active && self.focused_mon < self.monitors.len()).then_some(self.focused_mon)
    }

    pub fn focus_workspace(&mut self, target_ws: usize) {
        let Some(mi) = self.target() else {
            return;
        };
        let cur = self.monitors[mi].active_ws;
        if target_ws >= NUM_WORKSPACES || cur == target_ws {
            return;
        }
        self.monitors[mi].prev_ws = cur;
        self.monitors[mi].active_ws = target_ws;
        let leaving = self.monitors[mi].workspaces[cur].all();
        let coming = self.monitors[mi].active().all();

        // Place and show first and hide last, so there is no flash of empty desktop in between
        self.retile_monitor(mi);
        for h in coming {
            self.show(h);
        }
        match self.monitors[mi].active().preferred() {
            Some(h) => self.give_focus(mi, h),
            None => {
                // Otherwise Windows gives the focus to a window on the other monitor
                focus_desktop();
                self.own_focus = foreground_window();
            }
        }
        for h in leaving {
            self.hide(h);
        }
        self.save_hidden_list();
        self.save_layout_now(); // a switch is worth remembering at once
        self.write_state_json(true);
    }

    /// Goes to a window wherever it is: on another workspace, on another monitor or minimized.
    fn focus_any(&mut self, h: WinId) {
        if self.target().is_none() || !is_window_alive(h) {
            return;
        }
        match self.locate(h) {
            Some((mi, wi)) => {
                self.focused_mon = mi;
                self.focus_workspace(wi);
                self.give_focus(mi, h);
            }
            None => focus_window(h),
        }
        self.write_state_json(false);
    }

    pub fn focus_last_workspace(&mut self) {
        if let Some(mi) = self.target() {
            self.focus_workspace(self.monitors[mi].prev_ws);
        }
    }

    pub fn toggle_scratchpad(&mut self) {
        if let Some(mi) = self.target() {
            let on = self.monitors[mi].active_ws == SCRATCHPAD;
            self.focus_workspace(if on { self.monitors[mi].prev_ws } else { SCRATCHPAD });
        }
    }

    pub fn cycle_workspace(&mut self, forward: bool) {
        if let Some(mi) = self.target() {
            let step = if forward { 1 } else { NUM_WORKSPACES - 1 };
            self.focus_workspace((self.monitors[mi].active_ws + step) % NUM_WORKSPACES);
        }
    }

    pub fn move_focused_to_workspace(&mut self, target_ws: usize, follow: bool) {
        let fg = foreground_window();
        let Some((mi, wi)) = self.locate(fg) else {
            return;
        };
        if self.target().is_none() || target_ws >= NUM_WORKSPACES || wi == target_ws {
            return;
        }
        self.focused_mon = mi;
        let mon = &mut self.monitors[mi];
        let float = mon.workspaces[wi].floats.contains(&fg);
        mon.workspaces[wi].remove(fg);
        let ws = &mut mon.workspaces[target_ws];
        if float {
            ws.floats.push(fg);
        } else {
            ws.tiles.insert(Some(ws.last), fg, false);
            ws.last = fg;
        }
        if follow {
            self.focus_workspace(target_ws);
            self.give_focus(mi, fg);
        } else {
            self.retile_monitor(mi);
            match self.monitors[mi].active().preferred() {
                Some(h) => self.give_focus(mi, h),
                None => {
                    focus_desktop();
                    self.own_focus = foreground_window();
                }
            }
            self.hide(fg);
            self.save_hidden_list();
            self.save_layout_now();
        }
        self.write_state_json(true);
    }

    pub fn cycle_layout(&mut self, forward: bool) {
        let Some(mi) = self.target() else {
            return;
        };
        let ws = self.monitors[mi].active_mut();
        ws.monocle = false;
        ws.layout = if forward { ws.layout.next() } else { ws.layout.prev() };
        self.retile_monitor(mi);
        self.write_state_json(true);
    }

    pub fn toggle_monocle(&mut self) {
        let Some(mi) = self.target() else {
            return;
        };
        let ws = self.monitors[mi].active_mut();
        ws.monocle = !ws.monocle;
        self.retile_monitor(mi);
        self.write_state_json(true);
    }

    pub fn toggle_float(&mut self) {
        let fg = foreground_window();
        if self.target().is_none() || is_desktop(fg) || self.unmovable.contains(&fg) {
            return;
        }
        if self.is_tile(fg) {
            let Some((mi, _)) = self.locate(fg) else {
                return;
            };
            let ws = self.monitors[mi].active_mut();
            ws.remove(fg);
            ws.floats.push(fg);
            self.floating.insert(fg);
            set_dwm_border_color(fg, DWMWA_COLOR_DEFAULT);
            // Smaller and centred, so it is clearly on top of the tiles
            let wa = self.monitors[mi].desc.work_area;
            place_window_tiled(fg, wa.centred(wa.width() * 6 / 10, wa.height() * 7 / 10));
            self.retile_monitor(mi);
        } else if may_tile_by_hand(&mut self.proc_cache, fg) {
            self.floating.remove(&fg);
            let mi = self.monitor_of(fg);
            if let Some((mi, wi)) = self.locate(fg) {
                self.monitors[mi].workspaces[wi].remove(fg);
            }
            self.add_window(mi, fg, false);
            self.retile_monitor(mi);
        }
        self.write_state_json(true);
    }

    pub fn toggle_pause(&mut self) {
        self.set_paused(!self.paused);
    }

    fn set_paused(&mut self, paused: bool) {
        self.paused = paused;
        self.retile_all();
        self.write_state_json(true);
    }

    pub fn promote_focused(&mut self) {
        let Some(mi) = self.target() else {
            return;
        };
        let ws = self.monitors[mi].active_mut();
        if let Some(&main) = ws.tiles.windows().first() {
            ws.tiles.swap(main, foreground_window());
        }
        self.retile_monitor(mi);
    }

    /// Makes the focused tile wider or taller (`horizontal` false); its neighbours give or take the space.
    pub fn resize_focused(&mut self, horizontal: bool, grow: bool) {
        let Some(mi) = self.target() else {
            return;
        };
        let gap = self.inner_gap;
        let area = self.monitors[mi].desc.work_area.inset(self.outer_gap);
        let ws = self.monitors[mi].active_mut();
        let sign = if grow { 1 } else { -1 };
        if ws.layout == LayoutKind::Bsp {
            let step = (if horizontal { area.width() } else { area.height() }) / 20;
            ws.tiles.grow(foreground_window(), horizontal, sign * step, area, gap);
        } else {
            ws.master_ratio = (ws.master_ratio + 0.05 * sign as f32).clamp(0.25, 0.80);
        }
        self.retile_monitor(mi);
    }

    /// Turns the split around the focused tile (Hyprland's togglesplit).
    pub fn flip_split(&mut self) {
        let Some(mi) = self.target() else {
            return;
        };
        let gap = self.inner_gap;
        let area = self.monitors[mi].desc.work_area.inset(self.outer_gap);
        self.monitors[mi].active_mut().tiles.flip(foreground_window(), area, gap);
        self.retile_monitor(mi);
    }

    fn neighbour_monitor(&self, mi: usize, dir: Direction) -> Option<usize> {
        let bounds: Vec<Rect> = self.monitors.iter().map(|m| m.desc.bounds).collect();
        find_neighbor(&bounds, mi, dir)
    }

    fn neighbour_tile(&self, mi: usize, dir: Direction) -> Option<WinId> {
        let ws = self.monitors[mi].active();
        let tiles = self.rects_of(mi, true);
        let fg = foreground_window();
        let cur = tiles.iter().position(|t| t.0 == fg).or_else(|| tiles.iter().position(|t| t.0 == ws.last))?;
        let rects: Vec<Rect> = tiles.iter().map(|t| t.1).collect();
        find_neighbor(&rects, cur, dir).map(|i| tiles[i].0)
    }

    pub fn focus_dir(&mut self, dir: Direction) {
        let Some(mi) = self.target() else {
            return;
        };
        if let Some(h) = self.neighbour_tile(mi, dir) {
            self.give_focus(mi, h);
        } else {
            self.focus_monitor(dir);
        }
    }

    pub fn focus_monitor(&mut self, dir: Direction) {
        if let Some(to) = self.target().and_then(|mi| self.neighbour_monitor(mi, dir)) {
            self.enter_monitor(to);
        }
    }

    /// The next monitor from left to right, and round again.
    fn cycled_monitor(&self, forward: bool) -> Option<usize> {
        let n = self.monitors.len();
        self.target().filter(|_| n > 1).map(|mi| (mi + if forward { 1 } else { n - 1 }) % n)
    }

    fn enter_monitor(&mut self, to: usize) {
        if let Some(h) = self.monitors[to].active().preferred() {
            self.give_focus(to, h);
        } else {
            self.focused_mon = to;
            focus_desktop();
            self.own_focus = foreground_window();
        }
        self.write_state_json(false);
    }

    /// Swaps the focused tile with the one in that direction; at the edge it goes to the next monitor.
    pub fn move_dir(&mut self, dir: Direction) {
        let Some(mi) = self.target() else {
            return;
        };
        let fg = foreground_window();
        if !self.monitors[mi].active().tiles.contains(fg) {
            return;
        }
        if let Some(other) = self.neighbour_tile(mi, dir) {
            self.monitors[mi].active_mut().tiles.swap(fg, other);
            self.retile_monitor(mi);
        } else {
            self.move_to_monitor(dir);
        }
    }

    pub fn move_to_monitor(&mut self, dir: Direction) {
        if let Some(to) = self.target().and_then(|mi| self.neighbour_monitor(mi, dir)) {
            self.send_to_monitor(to);
        }
    }

    fn send_to_monitor(&mut self, to: usize) {
        let fg = foreground_window();
        let (Some(mi), true) = (self.target(), self.is_tile(fg)) else {
            return;
        };
        self.monitors[mi].active_mut().remove(fg);
        self.add_window(to, fg, false);
        self.focused_mon = to;
        self.retile_monitor(mi);
        self.retile_monitor(to);
        self.write_state_json(true);
    }

    pub fn close_focused(&self) {
        let fg = foreground_window();
        if !self.shield_active && !is_desktop(fg) {
            close_window(fg);
        }
    }

    pub fn minimize_focused(&self) {
        let fg = foreground_window();
        if !self.shield_active && !is_desktop(fg) {
            minimize_window(fg);
        }
    }

    /// Clean-exit safety guarantee: restores ALL windows hidden on off-screen workspaces
    /// and resets DWM border colors so no user window is ever left hidden or orphaned!
    pub fn restore_all_on_exit(&mut self) {
        if !self.shutting_down {
            self.save_layout_now();
        }
        for h in std::mem::take(&mut self.hidden_by_wm) {
            show_window_workspace(h);
        }
        let _ = fs::remove_file(&self.hidden_list_path);
        for ws in self.monitors.iter().flat_map(|m| &m.workspaces) {
            for h in ws.tiles.windows() {
                set_dwm_border_color(h, DWMWA_COLOR_DEFAULT);
            }
        }
        self.set_bar_hidden_for_shield(false);
    }

    /// Handles a text command from Named Pipe IPC (`Bar.cs`, `Menu.cs`, `Set-Bar.ps1`, CLI).
    /// `focus-workspace`, `cycle-workspace` and `cycle-layout` take an optional screen point (`X Y`)
    /// that picks the monitor, so the bar on each monitor controls its own workspaces.
    pub fn handle_command(&mut self, raw: &str) -> String {
        let parts: Vec<&str> = raw.split_whitespace().collect();
        let Some(verb) = parts.first().map(|v| v.to_ascii_lowercase()) else {
            return "ok".to_string();
        };
        let arg = parts.get(1).copied().unwrap_or("");
        let index = arg.parse::<usize>().ok();
        let forward = !arg.eq_ignore_ascii_case("previous");
        let dir = parse_dir(arg);
        self.sync_focus();
        if matches!(verb.as_str(), "focus-workspace" | "cycle-workspace" | "cycle-layout") {
            let at = |i: usize| parts.get(i).and_then(|s| s.parse::<i32>().ok());
            if let (Some(x), Some(y)) = (at(2), at(3)) {
                self.focused_mon = self.monitor_at(x, y).unwrap_or(self.focused_mon);
            }
        }
        match (verb.as_str(), index, dir) {
            ("focus-workspace", Some(i), _) => self.focus_workspace(i),
            ("move-to-workspace", Some(i), _) => self.move_focused_to_workspace(i, true),
            ("send-to-workspace", Some(i), _) => self.move_focused_to_workspace(i, false),
            ("focus-last-workspace", ..) => self.focus_last_workspace(),
            ("cycle-workspace", ..) => self.cycle_workspace(forward),
            ("cycle-layout", ..) => self.cycle_layout(forward),
            ("set-layout", ..) if !arg.is_empty() => {
                if let Some(mi) = self.target() {
                    let ws = self.monitors[mi].active_mut();
                    ws.monocle = false;
                    ws.layout = LayoutKind::from_name(arg);
                    self.retile_monitor(mi);
                    self.write_state_json(true);
                }
            }
            ("toggle-monocle", ..) => self.toggle_monocle(),
            ("toggle-float", ..) => self.toggle_float(),
            ("toggle-pause", ..) => self.toggle_pause(),
            ("pause", ..) => self.set_paused(true),
            ("resume", ..) => self.set_paused(false),
            ("retile", ..) => {
                self.refresh_monitors();
                self.retile_all();
            }
            ("promote", ..) => self.promote_focused(),
            ("flip-layout" | "toggle-split", ..) => self.flip_split(),
            ("resize-axis", ..) => {
                let grow = !parts.get(2).is_some_and(|s| s.eq_ignore_ascii_case("decrease"));
                self.resize_focused(!arg.eq_ignore_ascii_case("vertical"), grow);
            }
            ("reload-theme" | "reload-configuration", ..) => {
                self.reload_theme_colors(true);
                self.retile_all();
            }
            ("focus-window", Some(h), _) => self.focus_any(h),
            ("focus", _, Some(d)) => self.focus_dir(d),
            ("move", _, Some(d)) => self.move_dir(d),
            ("focus-monitor", _, Some(d)) => self.focus_monitor(d),
            ("move-to-monitor", _, Some(d)) => self.move_to_monitor(d),
            ("cycle-monitor", ..) => {
                if let Some(to) = self.cycled_monitor(forward) {
                    self.enter_monitor(to);
                }
            }
            ("cycle-move-to-monitor", ..) => {
                if let Some(to) = self.cycled_monitor(forward) {
                    self.send_to_monitor(to);
                }
            }
            ("close", ..) => self.close_focused(),
            ("minimize", ..) => self.minimize_focused(),
            ("status", ..) => return self.build_state_json(),
            _ => return format!("unknown command: {}", raw.trim()),
        }
        "ok".to_string()
    }

    fn build_state_json(&self) -> String {
        let mode = if self.shield_active {
            Some("SHIELD")
        } else if self.paused {
            Some("PAUSE")
        } else {
            None
        };
        let workspaces = |m: &MonitorState| -> String {
            let ws = m.active();
            let pops: Vec<&str> =
                m.workspaces.iter().map(|w| if w.is_empty() { "false" } else { "true" }).collect();
            format!(
                "\"active_workspace\":{},\"layout\":\"{}\",\"populated\":[{}]",
                m.active_ws,
                mode.unwrap_or(if ws.monocle { "MONO" } else { ws.layout.as_str() }),
                pops.join(",")
            )
        };
        let mons: Vec<String> = self
            .monitors
            .iter()
            .enumerate()
            .map(|(mi, m)| {
                let b = m.desc.bounds;
                format!(
                    "{{\"x\":{},\"y\":{},\"w\":{},\"h\":{},\"focused\":{},{}}}",
                    b.left,
                    b.top,
                    b.width(),
                    b.height(),
                    mi == self.focused_mon,
                    workspaces(m)
                )
            })
            .collect();
        let mut windows: Vec<String> = Vec::new();
        for (mi, m) in self.monitors.iter().enumerate() {
            for (wi, ws) in m.workspaces.iter().enumerate() {
                for h in ws.all() {
                    windows.push(format!("{{\"id\":{},\"monitor\":{},\"workspace\":{}}}", h, mi, wi));
                }
            }
        }
        let current = self.monitors.get(self.focused_mon).map(&workspaces).unwrap_or_else(|| {
            format!("\"active_workspace\":0,\"layout\":\"BSP\",\"populated\":[{}]", ["false"; NUM_WORKSPACES].join(","))
        });
        let ids: Vec<String> = self.failed_hotkeys.iter().map(|i| i.to_string()).collect();
        format!(
            "{{\"engine\":\"rust\",\"online\":true,{},\"paused\":{},\"shield\":{},\"shield_reason\":\"{}\",\"monitors\":[{}],\"windows\":[{}],\"failed_hotkeys\":[{}]}}",
            current,
            self.paused,
            self.shield_active,
            self.shield_reason.replace('\\', "\\\\").replace('"', "\\\""),
            mons.join(","),
            windows.join(","),
            ids.join(",")
        )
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
                // ThemeSwitch.exe does this without starting PowerShell first
                let fast = Path::new(&self.scripts_dir).join("Win11 Magic Install ThemeSwitch.exe");
                let run = if fast.exists() {
                    format!("\"{}\"", fast.to_string_lossy())
                } else {
                    format!(
                        "conhost.exe --headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File \"{}\\Set-Theme.ps1\"",
                        self.scripts_dir
                    )
                };
                let cmd = format!("{run} -KeepWallpaper -Auto -NoSpotify");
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
