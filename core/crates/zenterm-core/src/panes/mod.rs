mod arranging;
mod direction;
mod divider_move;
mod dropping;
mod floor;
mod header_row;
#[cfg(test)]
mod header_row_tests;
mod moving;
mod node;
mod ops;
mod placing;
mod run;

#[cfg(test)]
mod tests;

use std::collections::{BTreeMap, HashSet};

pub use direction::{Direction, lies_in_direction, nearest_leaf};
pub use divider_move::ShownSplit;
pub use dropping::{CENTER_SHARE, DividerBand, PaneDrop};
pub use floor::PaneFloor;
pub use header_row::{PaneHeaderRow, PaneHeaderWidths, pane_header_row};
pub use node::{PaneDiff, PaneNode, PanePoint, PaneRect, PaneSize, SplitAxis, pane_diff};
pub use ops::{EnclosingSplit, PaneTree};
pub use placing::PaneSlot;

/// Pre-order flat representation of one `PaneNode` for FFI transport.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, PartialEq)]
pub enum FlatPaneNode {
    Leaf {
        pane_id: i64,
    },
    Split {
        split_id: i64,
        axis: SplitAxis,
        ratio: f64,
    },
}

#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq)]
pub struct FlatPaneTree {
    pub nodes: Vec<FlatPaneNode>,
    pub focused_leaf: i64,
}

#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq)]
pub struct MintedPaneTree {
    pub tree: FlatPaneTree,
    pub minted_split_ids: Vec<i64>,
}

#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct PaneFrameEntry {
    pub pane_id: i64,
    pub rect: PaneRect,
}

#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct SplitExtentEntry {
    pub split_id: i64,
    pub extent: f64,
}

impl PaneNode {
    pub fn to_flat(&self) -> Vec<FlatPaneNode> {
        let mut out = Vec::new();
        let mut stack = vec![self];
        while let Some(node) = stack.pop() {
            match node {
                PaneNode::Leaf(pane_id) => out.push(FlatPaneNode::Leaf { pane_id: *pane_id }),
                PaneNode::Split {
                    id,
                    axis,
                    ratio,
                    a,
                    b,
                } => {
                    out.push(FlatPaneNode::Split {
                        split_id: *id,
                        axis: *axis,
                        ratio: *ratio,
                    });
                    stack.push(b);
                    stack.push(a);
                }
            }
        }
        out
    }

    pub fn from_flat(nodes: &[FlatPaneNode]) -> Option<Self> {
        let mut stack: Vec<PaneNode> = Vec::new();
        for item in nodes.iter().rev() {
            match *item {
                FlatPaneNode::Leaf { pane_id } => stack.push(PaneNode::Leaf(pane_id)),
                FlatPaneNode::Split {
                    split_id,
                    axis,
                    ratio,
                } => {
                    let a = stack.pop()?;
                    let b = stack.pop()?;
                    stack.push(PaneNode::split(split_id, axis, ratio, a, b));
                }
            }
        }
        if stack.len() == 1 { stack.pop() } else { None }
    }
}

impl PaneTree {
    pub fn to_flat(&self) -> FlatPaneTree {
        FlatPaneTree {
            nodes: self.root.to_flat(),
            focused_leaf: self.focused_leaf,
        }
    }

    pub fn from_flat(flat: &FlatPaneTree) -> Option<Self> {
        Some(Self::new(
            PaneNode::from_flat(&flat.nodes)?,
            flat.focused_leaf,
        ))
    }
}

struct SentinelMinter {
    existing: HashSet<i64>,
    next: i64,
    minted: Vec<i64>,
}

impl SentinelMinter {
    fn new(root: &PaneNode) -> Self {
        let mut existing = HashSet::new();
        root.collect_split_ids(&mut existing);
        Self {
            existing,
            next: -1,
            minted: Vec::new(),
        }
    }

    fn mint(&mut self) -> i64 {
        while self.existing.contains(&self.next) {
            self.next = self.next.wrapping_sub(1);
        }
        let id = self.next;
        self.existing.insert(id);
        self.next = self.next.wrapping_sub(1);
        self.minted.push(id);
        id
    }
}

fn frames_map(entries: Vec<PaneFrameEntry>) -> BTreeMap<i64, PaneRect> {
    entries
        .into_iter()
        .map(|entry| (entry.pane_id, entry.rect))
        .collect()
}

fn extents_map(entries: Vec<SplitExtentEntry>) -> BTreeMap<i64, f64> {
    entries
        .into_iter()
        .map(|entry| (entry.split_id, entry.extent))
        .collect()
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_floor_width() -> f64 {
    PaneFloor::WIDTH
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_floor_height() -> f64 {
    PaneFloor::HEIGHT
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_center_share() -> f64 {
    CENTER_SHARE
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_floor_extent(axis: SplitAxis) -> f64 {
    PaneFloor::extent(axis)
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_floor_has_room_to_split(width: f64, height: f64, axis: SplitAxis, gap: f64) -> bool {
    PaneFloor::has_room_to_split(width, height, axis, gap)
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_floor_best_fit_axis(width: f64, height: f64, gap: f64) -> SplitAxis {
    PaneFloor::best_fit_axis(width, height, gap)
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_nearest_leaf(
    from: i64,
    frames: Vec<PaneFrameEntry>,
    direction: Direction,
) -> Option<i64> {
    let map = frames_map(frames);
    nearest_leaf(from, &map, direction)
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_lies_in_direction(
    candidate: i64,
    direction: Direction,
    origin: i64,
    frames: Vec<PaneFrameEntry>,
) -> bool {
    let map = frames_map(frames);
    lies_in_direction(candidate, direction, origin, &map)
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_node_minimum_extent(nodes: Vec<FlatPaneNode>, axis: SplitAxis, gap: f64) -> f64 {
    PaneNode::from_flat(&nodes)
        .map(|root| root.minimum_extent(axis, gap))
        .unwrap_or(0.0)
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_node_keeps_floors(
    nodes: Vec<FlatPaneNode>,
    size: PaneSize,
    gap: f64,
    replacing: Vec<FlatPaneNode>,
) -> bool {
    let (Some(root), Some(current)) =
        (PaneNode::from_flat(&nodes), PaneNode::from_flat(&replacing))
    else {
        return false;
    };
    root.keeps_floors(size, gap, &current)
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_node_frames(
    nodes: Vec<FlatPaneNode>,
    rect: PaneRect,
    gap: f64,
) -> Option<Vec<PaneFrameEntry>> {
    let root = PaneNode::from_flat(&nodes)?;
    let frames = root.frames(rect, gap)?;
    Some(
        frames
            .into_iter()
            .map(|(pane_id, rect)| PaneFrameEntry { pane_id, rect })
            .collect(),
    )
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_tree_splitting(
    tree: FlatPaneTree,
    leaf: i64,
    axis: SplitAxis,
    new_leaf: i64,
    new_split: i64,
    new_leaf_first: bool,
) -> FlatPaneTree {
    let Some(parsed) = PaneTree::from_flat(&tree) else {
        return tree;
    };
    parsed
        .splitting(leaf, axis, new_leaf, new_split, new_leaf_first)
        .to_flat()
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_tree_closing(tree: FlatPaneTree, leaf: i64) -> Option<FlatPaneTree> {
    let parsed = PaneTree::from_flat(&tree)?;
    parsed.closing(leaf).map(|out| out.to_flat())
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_tree_edge_split_id(
    tree: FlatPaneTree,
    leaf: i64,
    axis: SplitAxis,
    positive: bool,
) -> Option<i64> {
    let parsed = PaneTree::from_flat(&tree)?;
    parsed.edge_split_id(leaf, axis, positive)
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_tree_enclosing_split(
    tree: FlatPaneTree,
    leaf: i64,
    axis: SplitAxis,
) -> Option<EnclosingSplit> {
    let parsed = PaneTree::from_flat(&tree)?;
    parsed.enclosing_split(leaf, axis)
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_tree_ratio(tree: FlatPaneTree, split: i64) -> Option<f64> {
    let parsed = PaneTree::from_flat(&tree)?;
    parsed.ratio(split)
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_tree_shown_split(
    tree: FlatPaneTree,
    split: i64,
    gap: f64,
    extents: Vec<SplitExtentEntry>,
) -> Option<ShownSplit> {
    let parsed = PaneTree::from_flat(&tree)?;
    let map = extents_map(extents);
    parsed.shown_split(split, gap, |id| map.get(&id).copied())
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_tree_moving_divider(
    tree: FlatPaneTree,
    split: i64,
    ratio: f64,
    gap: f64,
    extents: Vec<SplitExtentEntry>,
) -> Option<FlatPaneTree> {
    let parsed = PaneTree::from_flat(&tree)?;
    let map = extents_map(extents);
    parsed
        .moving_divider(split, ratio, gap, |id| map.get(&id).copied())
        .map(|out| out.to_flat())
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_tree_moving(
    tree: FlatPaneTree,
    leaf: i64,
    direction: Direction,
    frames: Vec<PaneFrameEntry>,
) -> Option<MintedPaneTree> {
    let parsed = PaneTree::from_flat(&tree)?;
    let map = frames_map(frames);
    let mut minter = SentinelMinter::new(&parsed.root);
    let moved = parsed.moving(leaf, direction, &map, &mut || minter.mint())?;
    Some(MintedPaneTree {
        tree: moved.to_flat(),
        minted_split_ids: minter.minted,
    })
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_tree_placing(tree: FlatPaneTree, leaf: i64, slot: PaneSlot) -> Option<MintedPaneTree> {
    let parsed = PaneTree::from_flat(&tree)?;
    let mut minter = SentinelMinter::new(&parsed.root);
    let placed = parsed.placing(leaf, slot, &mut || minter.mint())?;
    Some(MintedPaneTree {
        tree: placed.to_flat(),
        minted_split_ids: minter.minted,
    })
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_tree_divider_between(
    tree: FlatPaneTree,
    a: i64,
    b: i64,
    placing: Option<i64>,
) -> Option<i64> {
    let parsed = PaneTree::from_flat(&tree)?;
    parsed.divider_between(a, b, placing)
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_tree_swapping(tree: FlatPaneTree, leaf: i64, other: i64) -> Option<FlatPaneTree> {
    let parsed = PaneTree::from_flat(&tree)?;
    parsed.swapping(leaf, other).map(|out| out.to_flat())
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_tree_slot(
    tree: FlatPaneTree,
    point: PanePoint,
    dragged: Option<i64>,
    holds_place: bool,
    frames: Vec<PaneFrameEntry>,
    bounds: PaneRect,
    reach: f64,
) -> Option<PaneSlot> {
    let parsed = PaneTree::from_flat(&tree)?;
    let map = frames_map(frames);
    parsed.slot(point, dragged, holds_place, &map, bounds, reach)
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_tree_divider_band(
    tree: FlatPaneTree,
    split: i64,
    frames: Vec<PaneFrameEntry>,
) -> Option<DividerBand> {
    let parsed = PaneTree::from_flat(&tree)?;
    let map = frames_map(frames);
    parsed.divider_band(split, &map)
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_tree_drop(
    tree: FlatPaneTree,
    leaf: i64,
    slot: PaneSlot,
    rect: PaneRect,
    gap: f64,
) -> Option<PaneDrop> {
    let parsed = PaneTree::from_flat(&tree)?;
    parsed.drop(leaf, slot, rect, gap)
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_tree_flipping_run(
    tree: FlatPaneTree,
    axis: SplitAxis,
    around: i64,
) -> Option<MintedPaneTree> {
    let parsed = PaneTree::from_flat(&tree)?;
    let mut minter = SentinelMinter::new(&parsed.root);
    let flipped = parsed.flipping_run(axis, around, &mut || minter.mint())?;
    Some(MintedPaneTree {
        tree: flipped.to_flat(),
        minted_split_ids: minter.minted,
    })
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_tree_equalizing_run(tree: FlatPaneTree, leaf: i64) -> Option<MintedPaneTree> {
    let parsed = PaneTree::from_flat(&tree)?;
    let mut minter = SentinelMinter::new(&parsed.root);
    let equalized = parsed.equalizing_run(leaf, &mut || minter.mint())?;
    Some(MintedPaneTree {
        tree: equalized.to_flat(),
        minted_split_ids: minter.minted,
    })
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_tree_equalizing_all_runs(tree: FlatPaneTree) -> Option<MintedPaneTree> {
    let parsed = PaneTree::from_flat(&tree)?;
    let mut minter = SentinelMinter::new(&parsed.root);
    let equalized = parsed.equalizing_all_runs(&mut || minter.mint())?;
    Some(MintedPaneTree {
        tree: equalized.to_flat(),
        minted_split_ids: minter.minted,
    })
}
