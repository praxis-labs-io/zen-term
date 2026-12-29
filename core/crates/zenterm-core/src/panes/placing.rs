use crate::panes::direction::Direction;
use crate::panes::node::{PaneNode, PaneRef, SplitAxis};
use crate::panes::ops::PaneTree;
use crate::panes::run::PaneRun;

/// Target position for placing a pane in a tiled layout.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PaneSlot {
    Edge { pane: i64, side: Direction },
    Divider { split: i64 },
    RootEdge { side: Direction },
    Swap { with: i64 },
    RootEnd,
}

impl PaneTree {
    /// Places `leaf` at `slot`, removing it first when already in the tree. Focus stays unchanged.
    pub fn placing(
        &self,
        leaf: i64,
        slot: PaneSlot,
        new_split: &mut impl FnMut() -> i64,
    ) -> Option<Self> {
        if let PaneSlot::Swap { with } = slot {
            return self.swapping(leaf, with);
        }
        let base = if self.root.contains(leaf) {
            PaneNode::close(&self.root, leaf)?.node
        } else {
            self.root.clone()
        };
        let placed = match slot {
            PaneSlot::Edge { pane, side } => {
                if !base.contains(pane) {
                    None
                } else {
                    PaneNode::splitting(
                        &base,
                        pane,
                        side.axis(),
                        leaf,
                        new_split(),
                        !side.is_forward(),
                    )
                }
            }
            PaneSlot::Divider { split } => {
                let path = self.root.path_to(PaneRef::Split(split));
                let PaneNode::Split { axis, a, b, .. } = *path.last()? else {
                    return None;
                };
                let (member, after) = if b.node_ref() == PaneRef::Leaf(leaf) {
                    (&**a, true)
                } else {
                    (&**b, false)
                };
                base.inserting(leaf, member.ref_without(leaf), *axis, after, new_split)
            }
            PaneSlot::RootEdge { side } => base.inserting(
                leaf,
                base.node_ref(),
                side.axis(),
                side.is_forward(),
                new_split,
            ),
            PaneSlot::RootEnd => base.inserting(
                leaf,
                base.node_ref(),
                base.split_axis().unwrap_or(SplitAxis::Vertical),
                true,
                new_split,
            ),
            PaneSlot::Swap { .. } => None,
        };
        placed.map(|root| Self::new(root, self.focused_leaf))
    }

    /// Returns the split whose divider separates `a` from `b` as neighboring members of one run.
    pub fn divider_between(&self, a: i64, b: i64, placing: Option<i64>) -> Option<i64> {
        let root = match placing {
            Some(leaf) if leaf != a && leaf != b => PaneNode::close(&self.root, leaf)
                .map(|result| result.node)
                .unwrap_or_else(|| self.root.clone()),
            _ => self.root.clone(),
        };
        let path_a = root.path_to(PaneRef::Leaf(a));
        let path_b = root.path_to(PaneRef::Leaf(b));
        let common: Vec<&PaneNode> = path_a
            .iter()
            .zip(path_b.iter())
            .take_while(|(left, right)| left.node_ref() == right.node_ref())
            .map(|(left, _)| *left)
            .collect();
        let PaneNode::Split { id, axis, .. } = *common.last()? else {
            return None;
        };
        let top = common
            .iter()
            .rev()
            .take_while(|node| node.split_axis() == Some(*axis))
            .last()
            .copied()?;
        let run = PaneRun::flatten(top)?;
        let first = run
            .members
            .iter()
            .position(|member| member.node.contains(a))?;
        let second = run
            .members
            .iter()
            .position(|member| member.node.contains(b))?;
        if first.abs_diff(second) == 1 {
            Some(*id)
        } else {
            None
        }
    }

    /// Trades places between `leaf` and `other` while keeping every split, ratio, and focus.
    pub fn swapping(&self, leaf: i64, other: i64) -> Option<Self> {
        if leaf == other || !self.root.contains(leaf) || !self.root.contains(other) {
            return None;
        }
        Some(Self::new(
            self.root.exchanging(leaf, other),
            self.focused_leaf,
        ))
    }
}

impl PaneNode {
    fn exchanging(&self, first: i64, second: i64) -> PaneNode {
        match self {
            PaneNode::Leaf(id) if *id == first => PaneNode::Leaf(second),
            PaneNode::Leaf(id) if *id == second => PaneNode::Leaf(first),
            PaneNode::Leaf(id) => PaneNode::Leaf(*id),
            PaneNode::Split {
                id,
                axis,
                ratio,
                a,
                b,
            } => PaneNode::split(
                *id,
                *axis,
                *ratio,
                a.exchanging(first, second),
                b.exchanging(first, second),
            ),
        }
    }

    pub(crate) fn inserting(
        &self,
        leaf: i64,
        target_ref: PaneRef,
        axis: SplitAxis,
        after: bool,
        new_split: &mut impl FnMut() -> i64,
    ) -> Option<PaneNode> {
        let path = self.path_to(target_ref);
        let target = *path.last()?;
        let run_above = path[..path.len() - 1]
            .iter()
            .rev()
            .take_while(|node| node.split_axis() == Some(axis))
            .last()
            .copied();
        let top = run_above.or_else(|| {
            if target.split_axis() == Some(axis) {
                Some(target)
            } else {
                None
            }
        });
        if let Some(top_node) = top
            && let Some(mut run) = PaneRun::flatten(top_node)
            && let Some(beside) = run.index_of(target.edge_member(axis, after).node_ref())
        {
            let index = if after { beside + 1 } else { beside };
            run.insert(PaneNode::Leaf(leaf), index);
            return Some(self.replacing(top_node.node_ref(), run.rebuilt(new_split)));
        }
        let (a, b) = if after {
            (target.clone(), PaneNode::Leaf(leaf))
        } else {
            (PaneNode::Leaf(leaf), target.clone())
        };
        Some(self.replacing(target_ref, PaneNode::split(new_split(), axis, 0.5, a, b)))
    }
}
