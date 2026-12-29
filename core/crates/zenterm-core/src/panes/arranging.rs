use crate::panes::node::{PaneNode, PaneRef, SplitAxis};
use crate::panes::ops::PaneTree;
use crate::panes::run::PaneRun;

impl PaneTree {
    /// Reverses the members of the nearest run on `axis` above `leaf`, keeping member weights.
    pub fn flipping_run(
        &self,
        axis: SplitAxis,
        around: i64,
        new_split: &mut impl FnMut() -> i64,
    ) -> Option<Self> {
        self.changing_run(around, Some(axis), new_split, |run| run.reverse())
    }

    /// Gives every member of the run holding `leaf` equal weight.
    pub fn equalizing_run(&self, leaf: i64, new_split: &mut impl FnMut() -> i64) -> Option<Self> {
        self.changing_run(leaf, None, new_split, |run| run.equalize())
    }

    /// Gives every run's members equal weight across the whole tree.
    pub fn equalizing_all_runs(&self, new_split: &mut impl FnMut() -> i64) -> Option<Self> {
        self.root.split_axis()?;
        Some(Self::new(
            self.root.equalizing_runs(new_split),
            self.focused_leaf,
        ))
    }

    fn changing_run(
        &self,
        leaf: i64,
        axis: Option<SplitAxis>,
        new_split: &mut impl FnMut() -> i64,
        change: impl FnOnce(&mut PaneRun),
    ) -> Option<Self> {
        let path = self.root.path_to(PaneRef::Leaf(leaf));
        if path.len() < 2 {
            return None;
        }
        let splits = &path[..path.len() - 1];
        let run_axis = axis.or_else(|| splits.last()?.split_axis())?;
        let nearest = splits
            .iter()
            .rposition(|node| node.split_axis() == Some(run_axis))?;
        let top = splits[PaneNode::run_top(splits, nearest)];
        let mut run = PaneRun::flatten(top)?;
        change(&mut run);
        Some(Self::new(
            self.root.replacing(top.node_ref(), run.rebuilt(new_split)),
            self.focused_leaf,
        ))
    }
}

impl PaneNode {
    fn equalizing_runs(&self, new_split: &mut impl FnMut() -> i64) -> PaneNode {
        let Some(mut run) = PaneRun::flatten(self) else {
            return self.clone();
        };
        run.map_nodes(|child| child.equalizing_runs(new_split));
        run.equalize();
        run.rebuilt(new_split)
    }
}
