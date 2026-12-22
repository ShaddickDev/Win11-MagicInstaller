//! Hyprland-style "dwindle" tiling tree. Every window is a leaf; opening a window splits the tile it is
//! opened from, and closing one gives its space back to its neighbour, so the other tiles stay where they are.
//! Platform-independent so unit tests run on both Linux and Windows CI.

use crate::layout::{Direction, Rect};

const MIN_RATIO: f32 = 0.1;
const MAX_RATIO: f32 = 0.9;

#[derive(Debug, Clone, PartialEq)]
enum Node {
    Leaf(usize),
    Split {
        /// `None` follows the shape of the space: side by side when it is wide, stacked when it is tall.
        side_by_side: Option<bool>,
        ratio: f32,
        a: Box<Node>,
        b: Box<Node>,
    },
}

/// Where a window sat before it left the tree, so a restored window goes back to the same place.
#[derive(Debug, Clone, PartialEq)]
pub struct Slot {
    neighbour: usize,
    first: bool,
    side_by_side: Option<bool>,
    ratio: f32,
}

impl Slot {
    pub fn neighbour(&self) -> usize {
        self.neighbour
    }
}

#[derive(Debug, Clone, Default, PartialEq)]
pub struct Tree {
    root: Option<Node>,
}

fn is_side_by_side(over: Option<bool>, area: Rect) -> bool {
    over.unwrap_or(area.width() >= area.height())
}

/// The space on one axis that the two halves of a split share.
fn shared(area: Rect, side_by_side: bool, gap: i32) -> i32 {
    ((if side_by_side { area.width() } else { area.height() }) - gap).max(2)
}

fn halves(area: Rect, side_by_side: bool, ratio: f32, gap: i32) -> (Rect, Rect) {
    let avail = shared(area, side_by_side, gap);
    let first = (((avail as f32) * ratio).round() as i32).clamp(1, avail - 1);
    if side_by_side {
        let x = area.left + first;
        (
            Rect::new(area.left, area.top, x, area.bottom),
            Rect::new(x + gap, area.top, area.right, area.bottom),
        )
    } else {
        let y = area.top + first;
        (
            Rect::new(area.left, area.top, area.right, y),
            Rect::new(area.left, y + gap, area.right, area.bottom),
        )
    }
}

impl Node {
    fn contains(&self, w: usize) -> bool {
        match self {
            Node::Leaf(x) => *x == w,
            Node::Split { a, b, .. } => a.contains(w) || b.contains(w),
        }
    }

    fn collect(&self, out: &mut Vec<usize>) {
        match self {
            Node::Leaf(x) => out.push(*x),
            Node::Split { a, b, .. } => {
                a.collect(out);
                b.collect(out);
            }
        }
    }

    fn first_leaf(&self) -> usize {
        match self {
            Node::Leaf(x) => *x,
            Node::Split { a, .. } => a.first_leaf(),
        }
    }

    fn split_leaf(&mut self, slot: &Slot, new: usize) -> bool {
        match self {
            Node::Leaf(x) if *x == slot.neighbour => {
                let old = Box::new(Node::Leaf(*x));
                let new = Box::new(Node::Leaf(new));
                let (a, b) = if slot.first { (new, old) } else { (old, new) };
                *self = Node::Split { side_by_side: slot.side_by_side, ratio: slot.ratio, a, b };
                true
            }
            Node::Leaf(_) => false,
            Node::Split { a, b, .. } => a.split_leaf(slot, new) || b.split_leaf(slot, new),
        }
    }

    fn remove(self, w: usize, slot: &mut Option<Slot>) -> Option<Node> {
        match self {
            Node::Leaf(x) => (x != w).then_some(Node::Leaf(x)),
            Node::Split { side_by_side, ratio, a, b } => {
                let was_a = *a == Node::Leaf(w);
                match (a.remove(w, slot), b.remove(w, slot)) {
                    (Some(a), Some(b)) => {
                        Some(Node::Split { side_by_side, ratio, a: Box::new(a), b: Box::new(b) })
                    }
                    (Some(rest), None) | (None, Some(rest)) => {
                        *slot = Some(Slot { neighbour: rest.first_leaf(), first: was_a, side_by_side, ratio });
                        Some(rest)
                    }
                    (None, None) => None,
                }
            }
        }
    }

    fn swap(&mut self, x: usize, y: usize) {
        match self {
            Node::Leaf(w) if *w == x => *w = y,
            Node::Leaf(w) if *w == y => *w = x,
            Node::Leaf(_) => {}
            Node::Split { a, b, .. } => {
                a.swap(x, y);
                b.swap(x, y);
            }
        }
    }

    fn place(&self, area: Rect, gap: i32, out: &mut Vec<(usize, Rect)>) {
        match self {
            Node::Leaf(w) => out.push((*w, area)),
            Node::Split { side_by_side, ratio, a, b } => {
                let (ra, rb) = halves(area, is_side_by_side(*side_by_side, area), *ratio, gap);
                a.place(ra, gap, out);
                b.place(rb, gap, out);
            }
        }
    }

    fn move_edge(&mut self, w: usize, edge: Direction, px: i32, area: Rect, gap: i32) -> bool {
        let Node::Split { side_by_side, ratio, a, b } = self else {
            return false;
        };
        let sbs = is_side_by_side(*side_by_side, area);
        let (ra, rb) = halves(area, sbs, *ratio, gap);
        let in_a = a.contains(w);
        if !in_a && !b.contains(w) {
            return false;
        }
        // The closest split that has this edge wins
        let deeper = if in_a { a.move_edge(w, edge, px, ra, gap) } else { b.move_edge(w, edge, px, rb, gap) };
        if deeper {
            return true;
        }
        let ours = match edge {
            Direction::Right => sbs && in_a,
            Direction::Left => sbs && !in_a,
            Direction::Down => !sbs && in_a,
            Direction::Up => !sbs && !in_a,
        };
        if ours {
            // Tiles you are resizing keep their arrangement, even when one goes from tall to wide
            *side_by_side = Some(sbs);
            a.pin(ra, gap);
            b.pin(rb, gap);
            *ratio = (*ratio + px as f32 / shared(area, sbs, gap) as f32).clamp(MIN_RATIO, MAX_RATIO);
        }
        ours
    }

    fn pin(&mut self, area: Rect, gap: i32) {
        if let Node::Split { side_by_side, ratio, a, b } = self {
            let sbs = is_side_by_side(*side_by_side, area);
            let (ra, rb) = halves(area, sbs, *ratio, gap);
            *side_by_side = Some(sbs);
            a.pin(ra, gap);
            b.pin(rb, gap);
        }
    }

    fn flip(&mut self, w: usize, area: Rect, gap: i32) -> bool {
        let Node::Split { side_by_side, ratio, a, b } = self else {
            return false;
        };
        let sbs = is_side_by_side(*side_by_side, area);
        if **a == Node::Leaf(w) || **b == Node::Leaf(w) {
            *side_by_side = Some(!sbs);
            return true;
        }
        let (ra, rb) = halves(area, sbs, *ratio, gap);
        a.flip(w, ra, gap) || b.flip(w, rb, gap)
    }
}

/// Ids from here on stand for saved windows that haven't opened again yet.
pub const PLACEHOLDER: usize = 1 << (usize::BITS - 1);

impl Node {
    fn write(&self, name: &dyn Fn(usize) -> usize, out: &mut String) {
        match self {
            Node::Leaf(w) => out.push_str(&format!("{} ", name(*w))),
            Node::Split { side_by_side, ratio, a, b } => {
                let dir = match side_by_side {
                    None => 'a',
                    Some(true) => 'h',
                    Some(false) => 'v',
                };
                out.push_str(&format!("{dir}{ratio:.4} "));
                a.write(name, out);
                b.write(name, out);
            }
        }
    }

    fn read<'a>(words: &mut impl Iterator<Item = &'a str>, id: &dyn Fn(usize) -> usize, depth: u32) -> Option<Node> {
        let word = words.next().filter(|_| depth < 64)?;
        let side_by_side = match word.chars().next()? {
            'a' => None,
            'h' => Some(true),
            'v' => Some(false),
            _ => return word.parse().ok().map(|n| Node::Leaf(id(n))),
        };
        let ratio = word[1..].parse::<f32>().ok().filter(|r| (MIN_RATIO..=MAX_RATIO).contains(r))?;
        let a = Box::new(Node::read(words, id, depth + 1)?);
        let b = Box::new(Node::read(words, id, depth + 1)?);
        Some(Node::Split { side_by_side, ratio, a, b })
    }

    fn rename(&mut self, from: usize, to: usize) {
        match self {
            Node::Leaf(w) if *w == from => *w = to,
            Node::Leaf(_) => {}
            Node::Split { a, b, .. } => {
                a.rename(from, to);
                b.rename(from, to);
            }
        }
    }
}

impl Tree {
    /// One line of text: each split before its two halves, windows by the number `name` gives them.
    pub fn to_text(&self, name: &dyn Fn(usize) -> usize) -> String {
        let mut out = String::new();
        if let Some(r) = &self.root {
            r.write(name, &mut out);
        }
        out.trim_end().to_string()
    }

    pub fn from_text(text: &str, id: &dyn Fn(usize) -> usize) -> Option<Tree> {
        if text.trim().is_empty() {
            return Some(Tree::default());
        }
        let mut words = text.split_whitespace();
        let root = Node::read(&mut words, id, 0)?;
        words.next().is_none().then_some(Tree { root: Some(root) })
    }

    pub fn rename(&mut self, from: usize, to: usize) {
        if let Some(r) = &mut self.root {
            r.rename(from, to);
        }
    }

    /// The same tree with only the windows `keep` accepts.
    pub fn only(&self, keep: &dyn Fn(usize) -> bool) -> Tree {
        let mut t = self.clone();
        for w in self.windows() {
            if !keep(w) {
                t.remove(w);
            }
        }
        t
    }

    pub fn is_empty(&self) -> bool {
        self.root.is_none()
    }

    pub fn contains(&self, w: usize) -> bool {
        self.root.as_ref().is_some_and(|r| r.contains(w))
    }

    /// All windows, in reading order of the tree.
    pub fn windows(&self) -> Vec<usize> {
        let mut out = Vec::new();
        if let Some(r) = &self.root {
            r.collect(&mut out);
        }
        out
    }

    /// Splits the tile of `target` (or the last tile) and puts `new` in one half.
    pub fn insert(&mut self, target: Option<usize>, new: usize, first: bool) {
        let neighbour = target
            .filter(|&t| self.contains(t))
            .or_else(|| self.windows().last().copied())
            .unwrap_or(0);
        self.insert_at(&Slot { neighbour, first, side_by_side: None, ratio: 0.5 }, new);
    }

    /// Puts a window back where it was. False when its old neighbour is gone.
    pub fn insert_at(&mut self, slot: &Slot, new: usize) -> bool {
        if self.contains(new) {
            return true;
        }
        match &mut self.root {
            None => {
                self.root = Some(Node::Leaf(new));
                true
            }
            Some(r) => r.split_leaf(slot, new),
        }
    }

    pub fn remove(&mut self, w: usize) -> Option<Slot> {
        let mut slot = None;
        self.root = self.root.take().and_then(|r| r.remove(w, &mut slot));
        slot
    }

    pub fn swap(&mut self, x: usize, y: usize) {
        if x != y && self.contains(x) && self.contains(y) {
            if let Some(r) = &mut self.root {
                r.swap(x, y);
            }
        }
    }

    pub fn rects(&self, area: Rect, gap: i32) -> Vec<(usize, Rect)> {
        let mut out = Vec::new();
        if let Some(r) = &self.root {
            r.place(area, gap, &mut out);
        }
        out
    }

    /// Moves one edge of a window's tile by `px` (positive is right or down); the tiles on the other side follow.
    pub fn move_edge(&mut self, w: usize, edge: Direction, px: i32, area: Rect, gap: i32) -> bool {
        self.root.as_mut().is_some_and(|r| r.move_edge(w, edge, px, area, gap))
    }

    /// Makes a window's tile wider or taller by `px` (negative shrinks), whichever side it has a neighbour on.
    pub fn grow(&mut self, w: usize, horizontal: bool, px: i32, area: Rect, gap: i32) -> bool {
        let (far, near) =
            if horizontal { (Direction::Right, Direction::Left) } else { (Direction::Down, Direction::Up) };
        self.move_edge(w, far, px, area, gap) || self.move_edge(w, near, -px, area, gap)
    }

    /// Turns the split around a window from side by side to stacked, or back.
    pub fn flip(&mut self, w: usize, area: Rect, gap: i32) -> bool {
        self.root.as_mut().is_some_and(|r| r.flip(w, area, gap))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const AREA: Rect = Rect::new(0, 0, 2008, 1008);
    const GAP: i32 = 8;

    fn rect(t: &Tree, w: usize) -> Rect {
        t.rects(AREA, GAP).into_iter().find(|r| r.0 == w).unwrap().1
    }

    /// 1 on the left, 2 above 3 on the right.
    fn three() -> Tree {
        let mut t = Tree::default();
        t.insert(None, 1, false);
        t.insert(Some(1), 2, false);
        t.insert(Some(2), 3, false);
        t
    }

    #[test]
    fn a_new_window_splits_the_focused_tile_only() {
        let mut t = three();
        assert_eq!(rect(&t, 1), Rect::new(0, 0, 1000, 1008));
        assert_eq!(rect(&t, 2), Rect::new(1008, 0, 2008, 500));
        assert_eq!(rect(&t, 3), Rect::new(1008, 508, 2008, 1008));
        let (two, thr) = (rect(&t, 2), rect(&t, 3));
        t.insert(Some(1), 4, false);
        assert_eq!((rect(&t, 2), rect(&t, 3)), (two, thr));
        assert_eq!(rect(&t, 1), Rect::new(0, 0, 1000, 500)); // 1000x1008 is taller than wide
        assert_eq!(rect(&t, 4), Rect::new(0, 508, 1000, 1008));
    }

    #[test]
    fn closing_gives_the_space_to_the_neighbour() {
        let mut t = three();
        t.insert(Some(1), 4, false);
        let (two, thr) = (rect(&t, 2), rect(&t, 3));
        t.remove(1);
        assert_eq!(rect(&t, 4), Rect::new(0, 0, 1000, 1008));
        assert_eq!((rect(&t, 2), rect(&t, 3)), (two, thr));
        t.remove(4);
        t.remove(2);
        assert_eq!(rect(&t, 3), AREA);
        t.remove(3);
        assert!(t.is_empty());
    }

    #[test]
    fn a_restored_window_returns_to_its_place() {
        for w in [1, 2, 3] {
            let mut t = three();
            t.move_edge(2, Direction::Down, 150, AREA, GAP);
            let before = t.clone();
            let slot = t.remove(w).unwrap();
            assert!(!t.contains(w));
            assert!(t.insert_at(&slot, w));
            if w != 1 {
                assert_eq!(t, before, "window {w}");
            }
        }
        let mut t = three();
        let slot = t.remove(3).unwrap();
        t.remove(2);
        assert!(!t.insert_at(&slot, 3));
    }

    #[test]
    fn a_saved_tree_reads_back_and_fills_up_in_any_order() {
        let mut t = three();
        t.insert(Some(1), 4, true);
        t.move_edge(3, Direction::Up, 100, AREA, GAP);
        let text = t.to_text(&|w| w * 10);
        let back = Tree::from_text(&text, &|n| PLACEHOLDER | (n / 10)).unwrap();
        assert_eq!(back.windows().len(), 4);
        // Windows open again one by one, in another order: every step is the final layout with some missing
        let mut memory = back;
        for w in [3, 1, 2, 4] {
            memory.rename(PLACEHOLDER | w, w);
        }
        for (w, r) in t.rects(AREA, GAP) {
            let now = memory.rects(AREA, GAP).into_iter().find(|x| x.0 == w).unwrap().1;
            assert!(now.near(&r, 1), "{w}: {now:?} {r:?}");
        }
        assert_eq!(memory.only(&|w| w == 3).windows(), vec![3]);
        assert!(memory.only(&|_| false).is_empty());
        for broken in ["h0.5 1", "x", "h9 1 2", "h0.5 1 2 3", "hé 1 2"] {
            assert!(Tree::from_text(broken, &|n| n).is_none(), "{broken}");
        }
        assert!(Tree::from_text("", &|n| n).unwrap().is_empty());
    }

    #[test]
    fn dragging_an_edge_moves_the_neighbours() {
        let mut t = three();
        assert!(t.move_edge(3, Direction::Left, -200, AREA, GAP));
        assert_eq!(rect(&t, 1).right, 800);
        assert_eq!((rect(&t, 2).left, rect(&t, 3).left), (808, 808));
        assert!(t.move_edge(3, Direction::Up, 100, AREA, GAP));
        assert_eq!((rect(&t, 2).bottom, rect(&t, 3).top), (600, 608));
        // The edge of the screen has no neighbour
        assert!(!t.move_edge(1, Direction::Left, 50, AREA, GAP));
        assert!(!t.move_edge(1, Direction::Down, 50, AREA, GAP));
        t.move_edge(1, Direction::Right, 90_000, AREA, GAP);
        assert!(rect(&t, 3).width() > 100);
    }

    #[test]
    fn growing_works_from_either_side() {
        let mut t = three();
        assert!(t.grow(3, true, 100, AREA, GAP));
        assert_eq!(rect(&t, 3).width(), 1100);
        assert!(t.grow(1, true, 100, AREA, GAP));
        assert_eq!(rect(&t, 1).width(), 1000);
        assert!(t.grow(3, false, 50, AREA, GAP));
        assert_eq!(rect(&t, 3).height(), 550);
        assert!(!t.grow(1, false, 50, AREA, GAP));
    }

    #[test]
    fn swap_and_flip() {
        let mut t = three();
        let (one, thr) = (rect(&t, 1), rect(&t, 3));
        t.swap(1, 3);
        assert_eq!((rect(&t, 3), rect(&t, 1)), (one, thr));
        assert!(t.flip(1, AREA, GAP));
        assert_eq!(rect(&t, 1).height(), 1008);
        assert!(t.flip(1, AREA, GAP));
        assert_eq!(rect(&t, 1), thr);
        assert!(!Tree { root: Some(Node::Leaf(1)) }.flip(1, AREA, GAP));
    }

    #[test]
    fn tall_screens_stack_and_tiles_never_overlap() {
        let mut t = three();
        let tall = Rect::new(0, 0, 1080, 1920);
        assert!(t.rects(tall, GAP)[1].1.top > t.rects(tall, GAP)[0].1.bottom);
        for w in 4..12 {
            t.insert(Some(w - 1), w, w % 2 == 0);
        }
        let r = t.rects(AREA, GAP);
        assert_eq!(r.len(), 11);
        for (i, (_, p)) in r.iter().enumerate() {
            for (_, q) in &r[i + 1..] {
                assert!(p.right <= q.left || q.right <= p.left || p.bottom <= q.top || q.bottom <= p.top);
            }
        }
    }
}
