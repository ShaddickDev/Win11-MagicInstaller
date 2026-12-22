//! Pure-Rust layout geometry (Tall, Wide, Grid, Monocle). BSP is a tree of splits and lives in tree.rs.
//! Platform-independent so unit tests run on both Linux and Windows CI!

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Rect {
    pub left: i32,
    pub top: i32,
    pub right: i32,
    pub bottom: i32,
}

impl Rect {
    pub const fn new(left: i32, top: i32, right: i32, bottom: i32) -> Self {
        Self { left, top, right, bottom }
    }

    pub const fn width(&self) -> i32 {
        let w = self.right - self.left;
        if w > 0 { w } else { 0 }
    }

    pub const fn height(&self) -> i32 {
        let h = self.bottom - self.top;
        if h > 0 { h } else { 0 }
    }

    pub const fn contains(&self, x: i32, y: i32) -> bool {
        x >= self.left && x < self.right && y >= self.top && y < self.bottom
    }

    pub const fn covers(&self, o: &Rect) -> bool {
        self.left <= o.left && self.top <= o.top && self.right >= o.right && self.bottom >= o.bottom
    }

    /// Same place and size, give or take `px` on each edge.
    pub fn near(&self, o: &Rect, px: i32) -> bool {
        (self.left - o.left).abs() <= px
            && (self.top - o.top).abs() <= px
            && (self.right - o.right).abs() <= px
            && (self.bottom - o.bottom).abs() <= px
    }

    /// A rectangle of this size in the middle of this one.
    pub const fn centred(&self, w: i32, h: i32) -> Self {
        let l = self.left + (self.width() - w) / 2;
        let t = self.top + (self.height() - h) / 2;
        Self { left: l, top: t, right: l + w, bottom: t + h }
    }

    pub fn inset(&self, px: i32) -> Self {
        let l = self.left + px;
        let t = self.top + px;
        let r = (self.right - px).max(l + 1);
        let b = (self.bottom - px).max(t + 1);
        Self { left: l, top: t, right: r, bottom: b }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LayoutKind {
    Bsp,
    Tall,
    Wide,
    Grid,
}

impl LayoutKind {
    pub fn as_str(&self) -> &'static str {
        match self {
            LayoutKind::Bsp => "BSP",
            LayoutKind::Tall => "TALL",
            LayoutKind::Wide => "WIDE",
            LayoutKind::Grid => "GRID",
        }
    }

    pub fn next(&self) -> Self {
        match self {
            LayoutKind::Bsp => LayoutKind::Tall,
            LayoutKind::Tall => LayoutKind::Wide,
            LayoutKind::Wide => LayoutKind::Grid,
            LayoutKind::Grid => LayoutKind::Bsp,
        }
    }

    pub fn prev(&self) -> Self {
        match self {
            LayoutKind::Bsp => LayoutKind::Grid,
            LayoutKind::Tall => LayoutKind::Bsp,
            LayoutKind::Wide => LayoutKind::Tall,
            LayoutKind::Grid => LayoutKind::Wide,
        }
    }

    pub fn from_name(s: &str) -> Self {
        match s.trim().to_ascii_lowercase().as_str() {
            "tall" | "verticalstack" | "master" => LayoutKind::Tall,
            "wide" | "horizontalstack" | "ultrawide" => LayoutKind::Wide,
            "grid" | "columns" => LayoutKind::Grid,
            _ => LayoutKind::Bsp,
        }
    }
}

/// Computes tile rectangles for `count` windows (every layout but BSP) inside `work_area` with inner & outer gaps.
/// `master_ratio` is clamped to [0.25, 0.80] and controls the primary split ratio.
pub fn compute_layout(
    layout: LayoutKind,
    work_area: Rect,
    count: usize,
    outer_gap: i32,
    inner_gap: i32,
    master_ratio: f32,
    monocle: bool,
) -> Vec<Rect> {
    if count == 0 {
        return Vec::new();
    }
    let area = work_area.inset(outer_gap.max(0));
    if count == 1 || monocle {
        return vec![area; count];
    }
    let ratio = master_ratio.clamp(0.25, 0.80);
    let gap = inner_gap.max(0);

    match layout {
        LayoutKind::Bsp | LayoutKind::Tall => compute_tall(area, count, gap, ratio),
        LayoutKind::Wide => compute_wide(area, count, gap, ratio),
        LayoutKind::Grid => compute_grid(area, count, gap),
    }
}

fn compute_tall(area: Rect, count: usize, gap: i32, ratio: f32) -> Vec<Rect> {
    let mut out = Vec::with_capacity(count);
    let avail_w = (area.width() - gap).max(2);
    let master_w = ((avail_w as f32) * ratio).round() as i32;
    let master_w = master_w.clamp(1, avail_w - 1);
    out.push(Rect::new(area.left, area.top, area.left + master_w, area.bottom));

    let stack_n = count - 1;
    let sx = area.left + master_w + gap;
    let total_gap = gap * (stack_n as i32 - 1);
    let avail_h = (area.height() - total_gap).max(stack_n as i32);
    let each_h = avail_h / (stack_n as i32);
    let mut y = area.top;
    for i in 0..stack_n {
        let bottom = if i + 1 == stack_n { area.bottom } else { y + each_h };
        out.push(Rect::new(sx, y, area.right, bottom));
        y = bottom + gap;
    }
    out
}

fn compute_wide(area: Rect, count: usize, gap: i32, ratio: f32) -> Vec<Rect> {
    let mut out = Vec::with_capacity(count);
    let avail_h = (area.height() - gap).max(2);
    let master_h = ((avail_h as f32) * ratio).round() as i32;
    let master_h = master_h.clamp(1, avail_h - 1);
    out.push(Rect::new(area.left, area.top, area.right, area.top + master_h));

    let stack_n = count - 1;
    let sy = area.top + master_h + gap;
    let total_gap = gap * (stack_n as i32 - 1);
    let avail_w = (area.width() - total_gap).max(stack_n as i32);
    let each_w = avail_w / (stack_n as i32);
    let mut x = area.left;
    for i in 0..stack_n {
        let right = if i + 1 == stack_n { area.right } else { x + each_w };
        out.push(Rect::new(x, sy, right, area.bottom));
        x = right + gap;
    }
    out
}

fn compute_grid(area: Rect, count: usize, gap: i32) -> Vec<Rect> {
    let cols = (count as f32).sqrt().ceil() as usize;
    let rows = (count + cols - 1) / cols;
    let total_gx = gap * (cols as i32 - 1);
    let total_gy = gap * (rows as i32 - 1);
    let cell_w = ((area.width() - total_gx).max(cols as i32)) / (cols as i32);
    let cell_h = ((area.height() - total_gy).max(rows as i32)) / (rows as i32);

    let mut out = Vec::with_capacity(count);
    for idx in 0..count {
        let r = idx / cols;
        let c = idx % cols;
        let is_last_row = r + 1 == rows;
        let row_cols = if is_last_row { count - r * cols } else { cols };
        let y = area.top + (r as i32) * (cell_h + gap);
        let bottom = if is_last_row { area.bottom } else { y + cell_h };

        if is_last_row && row_cols < cols {
            let row_gx = gap * (row_cols as i32 - 1);
            let rw = ((area.width() - row_gx).max(row_cols as i32)) / (row_cols as i32);
            let x = area.left + (c as i32) * (rw + gap);
            let right = if c + 1 == row_cols { area.right } else { x + rw };
            out.push(Rect::new(x, y, right, bottom));
        } else {
            let x = area.left + (c as i32) * (cell_w + gap);
            let right = if c + 1 == cols { area.right } else { x + cell_w };
            out.push(Rect::new(x, y, right, bottom));
        }
    }
    out
}

/// Direction for focus/swap navigation between tiled rectangles.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Direction {
    Left,
    Right,
    Up,
    Down,
}

/// Finds the tile next to `current` in the given `dir`: past that edge and level with it.
/// Between several, the closest one wins, then the one that shares most of the edge.
pub fn find_neighbor(rects: &[Rect], current: usize, dir: Direction) -> Option<usize> {
    let me = *rects.get(current)?;
    let mut best: Option<(usize, i32, i32)> = None;
    for (i, r) in rects.iter().enumerate() {
        if i == current {
            continue;
        }
        let gap = match dir {
            Direction::Left => me.left - r.right,
            Direction::Right => r.left - me.right,
            Direction::Up => me.top - r.bottom,
            Direction::Down => r.top - me.bottom,
        };
        let level = match dir {
            Direction::Left | Direction::Right => me.bottom.min(r.bottom) - me.top.max(r.top),
            Direction::Up | Direction::Down => me.right.min(r.right) - me.left.max(r.left),
        };
        if gap < 0 || level <= 0 {
            continue;
        }
        if best.map_or(true, |(_, bg, bl)| gap < bg || (gap == bg && level > bl)) {
            best = Some((i, gap, level));
        }
    }
    best.map(|(idx, _, _)| idx)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tall_wide_grid_and_monocle_all_valid() {
        let wa = Rect::new(0, 0, 2560, 1440);
        for layout in [LayoutKind::Tall, LayoutKind::Wide, LayoutKind::Grid] {
            let rects = compute_layout(layout, wa, 5, 10, 8, 0.52, false);
            assert_eq!(rects.len(), 5);
            for r in &rects {
                assert!(r.width() > 200 && r.height() > 200);
            }
        }
        let mono = compute_layout(LayoutKind::Tall, wa, 4, 10, 8, 0.52, true);
        assert_eq!(mono.len(), 4);
        assert_eq!(mono[0], Rect::new(10, 10, 2550, 1430));
    }

    #[test]
    fn layout_kind_roundtrips_and_cycles() {
        assert_eq!(LayoutKind::Bsp.as_str(), "BSP");
        assert_eq!(LayoutKind::Bsp.next(), LayoutKind::Tall);
        assert_eq!(LayoutKind::Tall.next(), LayoutKind::Wide);
        assert_eq!(LayoutKind::Wide.next(), LayoutKind::Grid);
        assert_eq!(LayoutKind::Grid.next(), LayoutKind::Bsp);
        assert_eq!(LayoutKind::Bsp.prev(), LayoutKind::Grid);
        assert_eq!(LayoutKind::from_name("wide"), LayoutKind::Wide);
        assert_eq!(LayoutKind::from_name("grid"), LayoutKind::Grid);
    }

    #[test]
    fn directional_neighbor_finds_adjacent_pane() {
        let wa = Rect::new(0, 0, 1920, 1080);
        let rects = compute_layout(LayoutKind::Tall, wa, 3, 8, 8, 0.5, false);
        assert_eq!(find_neighbor(&rects, 0, Direction::Right), Some(1));
        assert_eq!(find_neighbor(&rects, 1, Direction::Down), Some(2));
        assert_eq!(find_neighbor(&rects, 2, Direction::Up), Some(1));
        assert_eq!(find_neighbor(&rects, 1, Direction::Left), Some(0));
    }

    #[test]
    fn a_neighbor_must_be_in_that_direction() {
        // A full-height tile on the left, two stacked on the right: nothing is above or below the left one
        let wa = Rect::new(0, 0, 1920, 1080);
        let rects = compute_layout(LayoutKind::Tall, wa, 3, 8, 8, 0.5, false);
        assert_eq!(find_neighbor(&rects, 0, Direction::Down), None);
        assert_eq!(find_neighbor(&rects, 0, Direction::Up), None);
        // Two monitors that touch, the left one lower and smaller
        let mons = [Rect::new(-1920, 182, 0, 1262), Rect::new(0, 0, 2560, 1440)];
        assert_eq!(find_neighbor(&mons, 1, Direction::Left), Some(0));
        assert_eq!(find_neighbor(&mons, 0, Direction::Right), Some(1));
        assert_eq!(find_neighbor(&mons, 0, Direction::Up), None);
    }
}
