use std::collections::BTreeMap;

use crate::panes::direction::{Direction, nearest_leaf};
use crate::panes::node::{PaneNode, PaneRect, PaneRef, SplitAxis};
use crate::panes::ops::PaneTree;
use crate::panes::run::PaneRun;

impl PaneTree {
    /// Moves `leaf` one step in `direction` while keeping focus unchanged, or returns `None`.
    pub fn moving(
        &self,
        leaf: i64,
        direction: Direction,
        frames: &BTreeMap<i64, PaneRect>,
        new_split: &mut impl FnMut() -> i64,
    ) -> Option<Self> {
        let path = self.root.path_to(PaneRef::Leaf(leaf));
        if path.len() < 2 {
            return None;
        }
        let splits = &path[..path.len() - 1];
        let own_axis = splits.last()?.split_axis()?;
        let axis = direction.axis();
        let own_top = PaneNode::run_top(splits, splits.len() - 1);
        let mut above = splits;
        if own_axis == axis
            && let Some(run) = PaneRun::flatten(splits[own_top])
            && let Some(place) = run.index_of(PaneRef::Leaf(leaf))
        {
            let neighbor = if direction.is_forward() {
                place.checked_add(1)
            } else {
                place.checked_sub(1)
            };
            if let Some(neighbor_index) = neighbor
                && neighbor_index < run.members.len()
            {
                let moved = self.root.moving_within_run(
                    leaf,
                    place,
                    neighbor_index,
                    &run,
                    splits[own_top],
                    direction,
                    frames,
                    new_split,
                );
                return moved.map(|root| Self::new(root, self.focused_leaf));
            }
            above = &splits[..own_top];
        }
        let closed = PaneNode::close(&self.root, leaf)?.node;
        let moved = if let Some(enclosing) = above
            .iter()
            .rposition(|node| node.split_axis() == Some(axis))
        {
            closed.inserting(
                leaf,
                splits[enclosing + 1].ref_without(leaf),
                axis,
                direction.is_forward(),
                new_split,
            )
        } else if own_axis == axis && own_top == 0 {
            None
        } else {
            closed.inserting(
                leaf,
                closed.node_ref(),
                axis,
                direction.is_forward(),
                new_split,
            )
        };
        moved.map(|root| Self::new(root, self.focused_leaf))
    }
}

impl PaneNode {
    #[allow(clippy::too_many_arguments)]
    fn moving_within_run(
        &self,
        leaf: i64,
        place: usize,
        neighbor: usize,
        run: &PaneRun,
        top: &PaneNode,
        direction: Direction,
        frames: &BTreeMap<i64, PaneRect>,
        new_split: &mut impl FnMut() -> i64,
    ) -> Option<PaneNode> {
        let branch = &run.members[neighbor].node;
        if branch.split_axis().is_none() {
            let mut exchanged = run.clone();
            exchanged.exchange_nodes(place, neighbor);
            return Some(self.replacing(top.node_ref(), exchanged.rebuilt(new_split)));
        }
        let in_branch: BTreeMap<i64, PaneRect> = frames
            .iter()
            .filter(|&(&id, _)| id == leaf || branch.contains(id))
            .map(|(&id, &rect)| (id, rect))
            .collect();
        let nearest = nearest_leaf(leaf, &in_branch, direction)?;
        let from = *frames.get(&leaf)?;
        let to = *frames.get(&nearest)?;
        let closed = PaneNode::close(self, leaf)?.node;
        let nearest_path = closed.path_to(PaneRef::Leaf(nearest));
        if nearest_path.len() < 2 {
            return None;
        }
        let nearest_axis = nearest_path[nearest_path.len() - 2].split_axis()?;
        let after = if nearest_axis == direction.axis() {
            !direction.is_forward()
        } else if nearest_axis == SplitAxis::Vertical {
            from.mid_x() > to.mid_x()
        } else {
            from.mid_y() > to.mid_y()
        };
        closed.inserting(leaf, PaneRef::Leaf(nearest), nearest_axis, after, new_split)
    }
}
