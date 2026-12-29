use crate::panes::node::{PaneNode, PaneRef, SplitAxis};

// Chain of nested splits on one axis represented as a flat weighted list.
#[derive(Debug, Clone)]
pub(crate) struct PaneRun {
    pub(crate) axis: SplitAxis,
    pub(crate) members: Vec<PaneRunMember>,
}

#[derive(Debug, Clone)]
pub(crate) struct PaneRunMember {
    pub(crate) node: PaneNode,
    pub(crate) weight: f64,
}

impl PaneRun {
    pub(crate) fn flatten(node: &PaneNode) -> Option<Self> {
        let axis = node.split_axis()?;
        let mut members = Vec::new();
        Self::collect_members(node, axis, 1.0, &mut members);
        Some(Self { axis, members })
    }

    fn collect_members(
        node: &PaneNode,
        axis: SplitAxis,
        weight: f64,
        out: &mut Vec<PaneRunMember>,
    ) {
        match node {
            PaneNode::Split {
                axis: split_axis,
                ratio,
                a,
                b,
                ..
            } if *split_axis == axis => {
                Self::collect_members(a, axis, weight * ratio, out);
                Self::collect_members(b, axis, weight * (1.0 - ratio), out);
            }
            _ => out.push(PaneRunMember {
                node: node.clone(),
                weight,
            }),
        }
    }

    pub(crate) fn rebuilt(&self, new_split: &mut impl FnMut() -> i64) -> PaneNode {
        let last = self
            .members
            .last()
            .expect("PaneRun has at least two members");
        let mut node = last.node.clone();
        let mut total = last.weight;
        for member in self.members[..self.members.len() - 1].iter().rev() {
            total += member.weight;
            let ratio = if total > 0.0 {
                member.weight / total
            } else {
                0.5
            };
            node = PaneNode::split(new_split(), self.axis, ratio, member.node.clone(), node);
        }
        node
    }

    pub(crate) fn index_of(&self, target: PaneRef) -> Option<usize> {
        self.members
            .iter()
            .position(|member| member.node.node_ref() == target)
    }

    pub(crate) fn insert(&mut self, node: PaneNode, index: usize) {
        let total: f64 = self.members.iter().map(|member| member.weight).sum();
        let count = self.members.len() as f64;
        for member in &mut self.members {
            member.weight *= count / (count + 1.0);
        }
        self.members.insert(
            index,
            PaneRunMember {
                node,
                weight: total / (count + 1.0),
            },
        );
    }

    pub(crate) fn exchange_nodes(&mut self, first: usize, second: usize) {
        let temp = self.members[first].node.clone();
        self.members[first].node = self.members[second].node.clone();
        self.members[second].node = temp;
    }

    pub(crate) fn reverse(&mut self) {
        self.members.reverse();
    }

    pub(crate) fn equalize(&mut self) {
        for member in &mut self.members {
            member.weight = 1.0;
        }
    }

    pub(crate) fn map_nodes(&mut self, mut transform: impl FnMut(&PaneNode) -> PaneNode) {
        for member in &mut self.members {
            member.node = transform(&member.node);
        }
    }
}
