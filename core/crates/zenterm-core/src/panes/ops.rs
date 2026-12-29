use crate::panes::node::{PaneNode, SplitAxis};

#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct EnclosingSplit {
    pub split: i64,
    pub on_side_a: bool,
}

#[derive(Debug, Clone, PartialEq)]
pub struct PaneTree {
    pub root: PaneNode,
    pub focused_leaf: i64,
}

pub(crate) struct CloseResult {
    pub(crate) node: PaneNode,
    pub(crate) promoted_focus: Option<i64>,
}

impl PaneTree {
    pub fn new(root: PaneNode, focused_leaf: i64) -> Self {
        Self { root, focused_leaf }
    }

    pub fn single_leaf(id: i64) -> Self {
        Self {
            root: PaneNode::Leaf(id),
            focused_leaf: id,
        }
    }

    pub fn leaf_ids(&self) -> Vec<i64> {
        self.root.leaf_ids()
    }

    pub fn contains(&self, id: i64) -> bool {
        self.root.contains(id)
    }

    /// Splits `leaf` in two and focuses `new_leaf`, placing `new_leaf` after `leaf` unless `new_leaf_first`.
    pub fn splitting(
        &self,
        leaf: i64,
        axis: SplitAxis,
        new_leaf: i64,
        new_split: i64,
        new_leaf_first: bool,
    ) -> Self {
        let Some(new_root) =
            PaneNode::splitting(&self.root, leaf, axis, new_leaf, new_split, new_leaf_first)
        else {
            return self.clone();
        };
        Self {
            root: new_root,
            focused_leaf: new_leaf,
        }
    }

    /// Closes `leaf`, returning `None` when it is the only leaf. Focus moves to the promoted sibling if `leaf` was focused.
    pub fn closing(&self, leaf: i64) -> Option<Self> {
        if !self.root.contains(leaf) {
            return Some(self.clone());
        }
        let result = PaneNode::close(&self.root, leaf)?;
        let new_focus = if leaf == self.focused_leaf {
            result
                .promoted_focus
                .unwrap_or_else(|| result.node.first_leaf())
        } else if result.node.contains(self.focused_leaf) {
            self.focused_leaf
        } else {
            result.node.first_leaf()
        };
        Some(Self {
            root: result.node,
            focused_leaf: new_focus,
        })
    }

    /// Returns the divider a resize of `leaf` moves: the grow side first, then the opposite side, or `None`.
    pub fn edge_split_id(&self, leaf: i64, axis: SplitAxis, positive: bool) -> Option<i64> {
        if !self.root.contains(leaf) {
            return None;
        }
        self.root
            .nearest_split(leaf, axis, positive)
            .or_else(|| self.root.nearest_split(leaf, axis, !positive))
    }

    /// Returns the nearest ancestor split of `leaf` on `axis` and whether `leaf` is on its `a` side.
    pub fn enclosing_split(&self, leaf: i64, axis: SplitAxis) -> Option<EnclosingSplit> {
        if !self.root.contains(leaf) {
            return None;
        }
        self.root.enclosing_split(leaf, axis)
    }

    pub fn ratio(&self, split: i64) -> Option<f64> {
        self.root.ratio(split)
    }
}

impl PaneNode {
    pub(crate) fn splitting(
        node: &PaneNode,
        leaf: i64,
        axis: SplitAxis,
        new_leaf: i64,
        new_split: i64,
        new_leaf_first: bool,
    ) -> Option<PaneNode> {
        match node {
            PaneNode::Leaf(id) => {
                if *id != leaf {
                    return None;
                }
                let (a, b) = if new_leaf_first {
                    (PaneNode::Leaf(new_leaf), PaneNode::Leaf(*id))
                } else {
                    (PaneNode::Leaf(*id), PaneNode::Leaf(new_leaf))
                };
                Some(PaneNode::split(new_split, axis, 0.5, a, b))
            }
            PaneNode::Split {
                id,
                axis: node_axis,
                ratio,
                a,
                b,
            } => {
                if let Some(new_a) =
                    Self::splitting(a, leaf, axis, new_leaf, new_split, new_leaf_first)
                {
                    return Some(PaneNode::split(
                        *id,
                        *node_axis,
                        *ratio,
                        new_a,
                        (**b).clone(),
                    ));
                }
                if let Some(new_b) =
                    Self::splitting(b, leaf, axis, new_leaf, new_split, new_leaf_first)
                {
                    return Some(PaneNode::split(
                        *id,
                        *node_axis,
                        *ratio,
                        (**a).clone(),
                        new_b,
                    ));
                }
                None
            }
        }
    }

    pub(crate) fn close(node: &PaneNode, leaf: i64) -> Option<CloseResult> {
        match node {
            PaneNode::Leaf(id) => {
                if *id == leaf {
                    None
                } else {
                    Some(CloseResult {
                        node: node.clone(),
                        promoted_focus: None,
                    })
                }
            }
            PaneNode::Split {
                id,
                axis,
                ratio,
                a,
                b,
            } => {
                if a.contains(leaf) {
                    return match Self::close(a, leaf) {
                        None => Some(CloseResult {
                            node: (**b).clone(),
                            promoted_focus: Some(b.first_leaf()),
                        }),
                        Some(result) => Some(CloseResult {
                            node: PaneNode::split(*id, *axis, *ratio, result.node, (**b).clone()),
                            promoted_focus: result.promoted_focus,
                        }),
                    };
                }
                if b.contains(leaf) {
                    return match Self::close(b, leaf) {
                        None => Some(CloseResult {
                            node: (**a).clone(),
                            promoted_focus: Some(a.first_leaf()),
                        }),
                        Some(result) => Some(CloseResult {
                            node: PaneNode::split(*id, *axis, *ratio, (**a).clone(), result.node),
                            promoted_focus: result.promoted_focus,
                        }),
                    };
                }
                Some(CloseResult {
                    node: node.clone(),
                    promoted_focus: None,
                })
            }
        }
    }

    fn nearest_split(&self, leaf: i64, axis: SplitAxis, on_side_a: bool) -> Option<i64> {
        let PaneNode::Split {
            id,
            axis: node_axis,
            a,
            b,
            ..
        } = self
        else {
            return None;
        };
        let in_a = a.contains(leaf);
        let child = if in_a { a } else { b };
        if let Some(deeper) = child.nearest_split(leaf, axis, on_side_a) {
            return Some(deeper);
        }
        if *node_axis == axis && in_a == on_side_a {
            Some(*id)
        } else {
            None
        }
    }

    fn enclosing_split(&self, leaf: i64, axis: SplitAxis) -> Option<EnclosingSplit> {
        let PaneNode::Split {
            id,
            axis: node_axis,
            a,
            b,
            ..
        } = self
        else {
            return None;
        };
        let in_a = a.contains(leaf);
        let child = if in_a { a } else { b };
        if let Some(deeper) = child.enclosing_split(leaf, axis) {
            return Some(deeper);
        }
        if *node_axis == axis {
            Some(EnclosingSplit {
                split: *id,
                on_side_a: in_a,
            })
        } else {
            None
        }
    }

    fn ratio(&self, split: i64) -> Option<f64> {
        match self {
            PaneNode::Leaf(_) => None,
            PaneNode::Split {
                id, ratio, a, b, ..
            } => {
                if *id == split {
                    Some(*ratio)
                } else {
                    a.ratio(split).or_else(|| b.ratio(split))
                }
            }
        }
    }
}
