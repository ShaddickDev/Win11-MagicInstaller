//! Remembers which screen, workspace and tile every window has, so they survive a restart.
//! After an update the same windows are still open and are recognised exactly. After a restart of the PC they
//! open again one by one, and each takes its old place when a window of the same program shows up.
#![cfg(windows)]

use std::collections::HashMap;
use std::fs;
use std::time::{Duration, Instant};

use crate::layout::{LayoutKind, Rect};
use crate::state::{WmState, NUM_WORKSPACES};
use crate::tree::{Tree, PLACEHOLDER};
use crate::win32::{
    frame_rect, is_window_alive, is_window_minimized, is_window_visible, place_window_tiled, window_class,
    window_pid, window_title, EnumWinInfo, WinId,
};

const HEADER: &str = "win11-magic-wm layout 1";
/// Long enough to sign in and open everything; after that, a new window is just a new window.
const WAIT_FOR_APPS: Duration = Duration::from_secs(10 * 60);

/// A window from before the restart that hasn't opened again yet.
pub struct Awaited {
    exe: String,
    class: String,
    title: String,
    rect: Rect,
}

fn clean(s: &str) -> String {
    s.replace(['\t', '\r', '\n'], " ")
}

impl WmState {
    /// The layout as text, with and without the parts that change all the time (titles and positions).
    fn layout_text(&mut self) -> (String, String) {
        let mut ids: Vec<WinId> = Vec::new();
        let mut body = String::new();
        for m in &self.monitors {
            body.push_str(&format!("monitor\t{}\t{}\t{}\n", m.active_ws, m.prev_ws, m.desc.device));
            for (wi, ws) in m.workspaces.iter().enumerate() {
                // Keep the places of windows that are still to come, unless you rearranged the workspace
                let tree = ws
                    .memory
                    .as_ref()
                    .filter(|t| t.only(&|w| ws.tiles.contains(w)) == ws.tiles)
                    .map(|t| t.only(&|w| w >= PLACEHOLDER || ws.tiles.contains(w)))
                    .unwrap_or_else(|| ws.tiles.clone());
                ids.extend(tree.windows());
                ids.extend(&ws.floats);
                ids.extend(&ws.awaited_floats);
                let all = &ids;
                let number = |w: WinId| all.iter().position(|&x| x == w).unwrap_or(0);
                let floats: Vec<String> =
                    ws.floats.iter().chain(&ws.awaited_floats).map(|&w| number(w).to_string()).collect();
                body.push_str(&format!(
                    "workspace\t{}\t{}\t{:.4}\t{}\t{}\t{}\n",
                    wi,
                    ws.layout.as_str(),
                    ws.master_ratio,
                    ws.monocle,
                    tree.to_text(&number),
                    floats.join(" ")
                ));
            }
        }
        let (mut full, mut brief) = (format!("{HEADER}\n"), String::new());
        for (n, &w) in ids.iter().enumerate() {
            let (pid, exe, class, title, r) = match self.awaited.get(&w) {
                Some(a) => (0, a.exe.clone(), a.class.clone(), a.title.clone(), a.rect),
                None => {
                    let pid = window_pid(w);
                    let rect = frame_rect(w).unwrap_or(Rect::new(0, 0, 0, 0));
                    (pid, self.proc_cache.get_exe_name(pid), clean(&window_class(w)), clean(&window_title(w)), rect)
                }
            };
            full.push_str(&format!(
                "window\t{n}\t{w}\t{pid}\t{} {} {} {}\t{exe}\t{class}\t{title}\n",
                r.left, r.top, r.right, r.bottom
            ));
            brief.push_str(&format!("{w} "));
        }
        full.push_str(&body);
        brief.push_str(&body);
        (full, brief)
    }

    /// Called about once a second. Writes when the layout has settled, and now and then for new titles.
    pub fn save_layout_when_settled(&mut self) {
        if self.awaited_until.is_some_and(|t| Instant::now() > t) {
            self.awaited_until = None;
            self.awaited.clear();
            for ws in self.monitors.iter_mut().flat_map(|m| &mut m.workspaces) {
                ws.memory = None;
                ws.awaited_floats.clear();
            }
        }
        let (full, brief) = self.layout_text();
        self.layout_age += 1;
        let settled = std::mem::replace(&mut self.layout_seen, brief.clone()) == brief;
        if settled && (brief != self.layout_saved || self.layout_age >= 60) {
            self.write_layout(&full, brief);
        }
    }

    pub fn save_layout_now(&mut self) {
        let (full, brief) = self.layout_text();
        self.write_layout(&full, brief);
    }

    fn write_layout(&mut self, full: &str, brief: String) {
        self.layout_age = 0;
        let tmp = self.layout_path.with_extension("tmp");
        if fs::write(&tmp, full).is_ok() && fs::rename(&tmp, &self.layout_path).is_ok() {
            self.layout_saved = brief;
        }
    }

    /// `hidden` are the windows a killed window manager left hidden on other workspaces.
    pub fn load_layout(&mut self, hidden: &[WinId]) {
        let text = fs::read_to_string(&self.layout_path).unwrap_or_default();
        let mut lines = text.lines();
        if lines.next() != Some(HEADER) {
            return;
        }
        let mut ids: HashMap<usize, WinId> = HashMap::new();
        let mut mon = None;
        for line in lines {
            let f: Vec<&str> = line.split('\t').collect();
            let num = |i: usize| f.get(i).and_then(|s| s.parse::<usize>().ok());
            match f[0] {
                "window" if f.len() == 8 => {
                    let (Some(n), Some(h), Some(pid)) = (num(1), num(2), num(3)) else {
                        continue;
                    };
                    let same = pid != 0
                        && is_window_alive(h)
                        && window_pid(h) as usize == pid
                        && self.proc_cache.get_exe_name(pid as u32) == f[5];
                    if same {
                        // Minimized or closed to the tray by now: it has no tile
                        if (is_window_visible(h) || hidden.contains(&h)) && !is_window_minimized(h) {
                            ids.insert(n, h);
                        }
                        continue;
                    }
                    let r: Vec<i32> = f[4].split(' ').filter_map(|s| s.parse().ok()).collect();
                    if let (&[l, t, r, b], false) = (&r[..], f[5].is_empty()) {
                        let id = PLACEHOLDER | n;
                        ids.insert(n, id);
                        self.awaited.insert(
                            id,
                            Awaited {
                                exe: f[5].to_string(),
                                class: f[6].to_string(),
                                title: f[7].to_string(),
                                rect: Rect::new(l, t, r, b),
                            },
                        );
                    }
                }
                "monitor" if f.len() == 4 => {
                    mon = self.monitors.iter().position(|m| m.desc.device == f[3]);
                    if let (Some(mi), Some(active), Some(prev)) = (mon, num(1), num(2)) {
                        self.monitors[mi].active_ws = active.min(NUM_WORKSPACES - 1);
                        self.monitors[mi].prev_ws = prev.min(NUM_WORKSPACES - 1);
                    }
                }
                "workspace" if f.len() == 7 => {
                    let (Some(mi), Some(wi)) = (mon, num(1).filter(|&w| w < NUM_WORKSPACES)) else {
                        continue;
                    };
                    let ws = &mut self.monitors[mi].workspaces[wi];
                    ws.layout = LayoutKind::from_name(f[2]);
                    ws.master_ratio = f[3].parse::<f32>().unwrap_or(0.54).clamp(0.25, 0.80);
                    ws.monocle = f[4] == "true";
                    // Number 0 stands for "gone": it is never a window
                    let saved = Tree::from_text(f[5], &|n| ids.get(&n).copied().unwrap_or(0)).unwrap_or_default();
                    let memory = saved.only(&|w| w != 0);
                    ws.tiles = memory.only(&|w| w < PLACEHOLDER);
                    ws.memory = Some(memory);
                    for w in f[6].split(' ').filter_map(|s| s.parse().ok()).filter_map(|n: usize| ids.get(&n)) {
                        if *w >= PLACEHOLDER {
                            ws.awaited_floats.push(*w);
                        } else {
                            ws.floats.push(*w);
                            self.floating.insert(*w);
                        }
                    }
                }
                _ => {}
            }
        }
        // Forget windows of a screen that isn't there: they join whichever screen they open on
        let placed: Vec<WinId> = self
            .monitors
            .iter()
            .flat_map(|m| &m.workspaces)
            .flat_map(|ws| ws.memory.iter().flat_map(|t| t.windows()).chain(ws.awaited_floats.iter().copied()))
            .collect();
        self.awaited.retain(|id, _| placed.contains(id));
        if !self.awaited.is_empty() {
            self.awaited_until = Some(Instant::now() + WAIT_FOR_APPS);
        }
    }

    /// Gives a window that just opened the place it had before the restart. False when it had none.
    pub fn take_old_place(&mut self, w: &EnumWinInfo) -> bool {
        // Windows apps share one host process, so only the title tells them apart
        let host = w.exe == "applicationframehost.exe";
        let best = self
            .awaited
            .iter()
            .filter(|(_, a)| a.exe == w.exe && (!host || a.title == w.title))
            .max_by_key(|(id, a)| (a.title == w.title, a.class == w.class, std::cmp::Reverse(**id)))
            .map(|(&id, _)| id);
        let Some((id, a)) = best.and_then(|id| self.awaited.remove_entry(&id)) else {
            return false;
        };
        let h = w.hwnd;
        for mi in 0..self.monitors.len() {
            for wi in 0..NUM_WORKSPACES {
                let ws = &mut self.monitors[mi].workspaces[wi];
                if ws.awaited_floats.contains(&id) {
                    ws.awaited_floats.retain(|&x| x != id);
                    ws.floats.push(h);
                    self.floating.insert(h);
                    place_window_tiled(h, a.rect);
                } else if ws.memory.as_ref().is_some_and(|t| t.contains(id)) {
                    ws.fill(id, h);
                } else {
                    continue;
                }
                if wi == self.monitors[mi].active_ws {
                    self.dirty.insert(mi);
                } else {
                    self.hide(h);
                    self.save_hidden_list();
                }
                return true;
            }
        }
        false
    }
}
