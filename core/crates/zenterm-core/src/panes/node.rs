use std::collections::{BTreeMap, HashSet};

#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct PanePoint {
    pub x: f64,
    pub y: f64,
}

#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct PaneSize {
    pub width: f64,
    pub height: f64,
}

#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct PaneRect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

impl PaneRect {
    pub fn new(x: f64, y: f64, width: f64, height: f64) -> Self {
        Self {
            x,
            y,
            width,
            height,
        }
    }

    pub fn min_x(self) -> f64 {
        self.x.min(self.x + self.width)
    }

    pub fn max_x(self) -> f64 {
        self.x.max(self.x + self.width)
    }

    pub fn mid_x(self) -> f64 {
        (self.min_x() + self.max_x()) / 2.0
    }

    pub fn min_y(self) -> f64 {
        self.y.min(self.y + self.height)
    }

    pub fn max_y(self) -> f64 {
        self.y.max(self.y + self.height)
    }

    pub fn mid_y(self) -> f64 {
        (self.min_y() + self.max_y()) / 2.0
    }

    pub fn size(self) -> PaneSize {
        PaneSize {
            width: self.width.abs(),
            height: self.height.abs(),
        }
    }

    pub fn standardized(self) -> Self {
        Self {
            x: self.min_x(),
            y: self.min_y(),
            width: self.width.abs(),
            height: self.height.abs(),
        }
    }

    pub fn contains(self, point: PanePoint) -> bool {
        point.x >= self.min_x()
            && point.x < self.max_x()
            && point.y >= self.min_y()
            && point.y < self.max_y()
    }

    pub fn union(self, other: Self) -> Self {
        let min_x = self.min_x().min(other.min_x());
        let min_y = self.min_y().min(other.min_y());
        let max_x = self.max_x().max(other.max_x());
        let max_y = self.max_y().max(other.max_y());
        Self {
            x: min_x,
            y: min_y,
            width: max_x - min_x,
            height: max_y - min_y,
        }
    }
}

/// `Vertical` places panes side by side; `Horizontal` stacks them.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum SplitAxis {
    Vertical,
    Horizontal,
}

#[derive(Debug, Clone, PartialEq)]
pub enum PaneNode {
    Leaf(i64),
    Split {
        id: i64,
        axis: SplitAxis,
        ratio: f64,
        a: Box<PaneNode>,
        b: Box<PaneNode>,
    },
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub(crate) enum PaneRef {
    Leaf(i64),
    Split(i64),
}

#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PaneDiff {
    pub created: Vec<i64>,
    pub removed: Vec<i64>,
    pub retained: Vec<i64>,
}

/// Computes created, removed, and retained pane ids while preserving input order.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_diff(old: Vec<i64>, new: Vec<i64>) -> PaneDiff {
    let old_set: HashSet<i64> = old.iter().copied().collect();
    let new_set: HashSet<i64> = new.iter().copied().collect();
    PaneDiff {
        created: new
            .iter()
            .copied()
            .filter(|id| !old_set.contains(id))
            .collect(),
        removed: old
            .iter()
            .copied()
            .filter(|id| !new_set.contains(id))
            .collect(),
        retained: new
            .iter()
            .copied()
            .filter(|id| old_set.contains(id))
            .collect(),
    }
}

impl PaneNode {
    pub fn split(id: i64, axis: SplitAxis, ratio: f64, a: Self, b: Self) -> Self {
        Self::Split {
            id,
            axis,
            ratio,
            a: Box::new(a),
            b: Box::new(b),
        }
    }

    /// Returns leaf ids in a-before-b order.
    pub fn leaf_ids(&self) -> Vec<i64> {
        let mut out = Vec::new();
        self.collect_leaf_ids(&mut out);
        out
    }

    fn collect_leaf_ids(&self, out: &mut Vec<i64>) {
        match self {
            Self::Leaf(id) => out.push(*id),
            Self::Split { a, b, .. } => {
                a.collect_leaf_ids(out);
                b.collect_leaf_ids(out);
            }
        }
    }

    /// Returns the leaf reached by descending into `a`.
    pub fn first_leaf(&self) -> i64 {
        match self {
            Self::Leaf(id) => *id,
            Self::Split { a, .. } => a.first_leaf(),
        }
    }

    pub fn contains(&self, id: i64) -> bool {
        match self {
            Self::Leaf(leaf_id) => *leaf_id == id,
            Self::Split { a, b, .. } => a.contains(id) || b.contains(id),
        }
    }

    pub(crate) fn collect_split_ids(&self, out: &mut HashSet<i64>) {
        if let Self::Split { id, a, b, .. } = self {
            out.insert(*id);
            a.collect_split_ids(out);
            b.collect_split_ids(out);
        }
    }

    pub(crate) fn node_ref(&self) -> PaneRef {
        match self {
            Self::Leaf(id) => PaneRef::Leaf(*id),
            Self::Split { id, .. } => PaneRef::Split(*id),
        }
    }

    pub(crate) fn split_axis(&self) -> Option<SplitAxis> {
        match self {
            Self::Leaf(_) => None,
            Self::Split { axis, .. } => Some(*axis),
        }
    }

    pub(crate) fn path_to(&self, target: PaneRef) -> Vec<&PaneNode> {
        let mut path = Vec::new();
        if self.collect_path(target, &mut path) {
            path
        } else {
            Vec::new()
        }
    }

    fn collect_path<'a>(&'a self, target: PaneRef, path: &mut Vec<&'a PaneNode>) -> bool {
        path.push(self);
        if self.node_ref() == target {
            return true;
        }
        if let Self::Split { a, b, .. } = self
            && (a.collect_path(target, path) || b.collect_path(target, path))
        {
            return true;
        }
        path.pop();
        false
    }

    pub(crate) fn replacing(&self, target: PaneRef, replacement: PaneNode) -> PaneNode {
        let mut pending = Some(replacement);
        self.replacing_once(target, &mut pending)
    }

    fn replacing_once(&self, target: PaneRef, replacement: &mut Option<PaneNode>) -> PaneNode {
        if self.node_ref() == target
            && let Some(node) = replacement.take()
        {
            return node;
        }
        match self {
            Self::Leaf(id) => Self::Leaf(*id),
            Self::Split {
                id,
                axis,
                ratio,
                a,
                b,
            } => {
                let next_a = a.replacing_once(target, replacement);
                let next_b = if replacement.is_some() {
                    b.replacing_once(target, replacement)
                } else {
                    (**b).clone()
                };
                Self::Split {
                    id: *id,
                    axis: *axis,
                    ratio: *ratio,
                    a: Box::new(next_a),
                    b: Box::new(next_b),
                }
            }
        }
    }

    pub(crate) fn ref_without(&self, leaf: i64) -> PaneRef {
        if let Self::Split { a, b, .. } = self {
            if a.node_ref() == PaneRef::Leaf(leaf) {
                return b.node_ref();
            }
            if b.node_ref() == PaneRef::Leaf(leaf) {
                return a.node_ref();
            }
        }
        self.node_ref()
    }

    pub(crate) fn edge_member(&self, axis: SplitAxis, last: bool) -> &PaneNode {
        match self {
            Self::Split {
                axis: split_axis,
                a,
                b,
                ..
            } if *split_axis == axis => {
                if last {
                    b.edge_member(axis, last)
                } else {
                    a.edge_member(axis, last)
                }
            }
            _ => self,
        }
    }

    pub(crate) fn run_top(splits: &[&PaneNode], index: usize) -> usize {
        let mut top = index;
        let axis = splits[index].split_axis();
        while top > 0 && splits[top - 1].split_axis() == axis {
            top -= 1;
        }
        top
    }

    /// Computes each pane's frame inside `rect` with `gap` between neighbors, or `None` when floors do not fit.
    pub fn frames(&self, rect: PaneRect, gap: f64) -> Option<BTreeMap<i64, PaneRect>> {
        let rect = rect.standardized();
        if self.minimum_extent(SplitAxis::Vertical, gap) > rect.width
            || self.minimum_extent(SplitAxis::Horizontal, gap) > rect.height
        {
            return None;
        }
        let mut out = BTreeMap::new();
        self.fitted_frames(rect, gap, &mut out);
        Some(out)
    }

    fn fitted_frames(&self, rect: PaneRect, gap: f64, out: &mut BTreeMap<i64, PaneRect>) {
        match self {
            Self::Leaf(id) => {
                out.entry(*id).or_insert(rect);
            }
            Self::Split {
                axis, ratio, a, b, ..
            } => {
                let is_row = *axis == SplitAxis::Vertical;
                let (start, end) = if is_row {
                    (rect.min_x(), rect.max_x())
                } else {
                    (rect.min_y(), rect.max_y())
                };
                let divider = Self::divider(*ratio, a, b, start, end, *axis, gap);
                let (first, second) = if is_row {
                    (
                        PaneRect::new(
                            rect.min_x(),
                            rect.min_y(),
                            divider - gap / 2.0 - rect.min_x(),
                            rect.height,
                        ),
                        PaneRect::new(
                            divider + gap / 2.0,
                            rect.min_y(),
                            rect.max_x() - divider - gap / 2.0,
                            rect.height,
                        ),
                    )
                } else {
                    (
                        PaneRect::new(
                            rect.min_x(),
                            rect.min_y(),
                            rect.width,
                            divider - gap / 2.0 - rect.min_y(),
                        ),
                        PaneRect::new(
                            rect.min_x(),
                            divider + gap / 2.0,
                            rect.width,
                            rect.max_y() - divider - gap / 2.0,
                        ),
                    )
                };
                a.fitted_frames(first, gap, out);
                b.fitted_frames(second, gap, out);
            }
        }
    }

    pub(crate) fn divider(
        ratio: f64,
        a: &PaneNode,
        b: &PaneNode,
        start: f64,
        end: f64,
        axis: SplitAxis,
        gap: f64,
    ) -> f64 {
        let lowest = start + a.minimum_extent(axis, gap) + gap / 2.0;
        let highest = end - b.minimum_extent(axis, gap) - gap / 2.0;
        (start + ratio * (end - start)).max(lowest).min(highest)
    }
}
