use crate::panes::node::{PaneNode, PaneRef, SplitAxis};
use crate::panes::ops::PaneTree;

/// Drawn geometry of a split once every pane's floor is met, with each side's minimum extent.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct ShownSplit {
    pub ratio: f64,
    pub extent: f64,
    pub least_a: f64,
    pub least_b: f64,
}

impl PaneTree {
    /// Returns `split` as drawn using `extent_of` for each split's drawn extent on its axis, or `None`.
    pub fn shown_split(
        &self,
        split: i64,
        gap: f64,
        extent_of: impl Fn(i64) -> Option<f64>,
    ) -> Option<ShownSplit> {
        DividerMove::new(split, &self.root, gap, extent_of)
            .map(|divider_move| divider_move.shown_split)
    }

    /// Moves `split`'s divider toward `ratio`, pushing floored panes and taking room past them, or returns `None`.
    pub fn moving_divider(
        &self,
        split: i64,
        ratio: f64,
        gap: f64,
        extent_of: impl Fn(i64) -> Option<f64>,
    ) -> Option<Self> {
        let divider_move = DividerMove::new(split, &self.root, gap, extent_of)?;
        let moved = divider_move.moving(ratio)?;
        Some(Self::new(
            self.root
                .replacing(PaneRef::Split(divider_move.scope_id), moved),
            self.focused_leaf,
        ))
    }
}

#[derive(Debug, Clone, Copy)]
struct Span {
    start: f64,
    end: f64,
}

impl Span {
    fn extent(self) -> f64 {
        self.end - self.start
    }

    fn ratio(self, divider: f64) -> f64 {
        (divider - self.start) / self.extent()
    }
}

struct DividerMove<'a> {
    shown_split: ShownSplit,
    scope_id: i64,
    shown_span: Span,
    shown_divider: f64,
    split: i64,
    // Outermost split on the axis around the moved divider whose panes fit, so an overfull row blocks only itself.
    root: &'a PaneNode,
    axis: SplitAxis,
    gap: f64,
    canvas: Span,
}

impl<'a> DividerMove<'a> {
    const TOLERANCE: f64 = 0.001;

    fn new(
        split: i64,
        tree: &'a PaneNode,
        gap: f64,
        extent_of: impl Fn(i64) -> Option<f64>,
    ) -> Option<Self> {
        let path = tree.path_to(PaneRef::Split(split));
        let PaneNode::Split { axis, a, b, .. } = *path.last()? else {
            return None;
        };
        let mut scope: Option<(i64, &'a PaneNode, f64)> = None;
        for &node in &path {
            if let PaneNode::Split {
                id,
                axis: node_axis,
                ..
            } = node
                && *node_axis == *axis
                && let Some(extent) = extent_of(*id)
                && extent > 0.0
                && node.minimum_extent(*axis, gap) <= extent
            {
                scope = Some((*id, node, extent));
                break;
            }
        }
        let (scope_id, scope_node, scope_extent) = scope?;
        let canvas = Span {
            start: 0.0,
            end: scope_extent,
        };
        let (shown_span, shown_divider) = Self::locate(split, scope_node, canvas, *axis, gap)?;
        let shown_split = ShownSplit {
            ratio: shown_span.ratio(shown_divider),
            extent: shown_span.extent(),
            least_a: a.minimum_extent(*axis, gap),
            least_b: b.minimum_extent(*axis, gap),
        };
        Some(Self {
            shown_split,
            scope_id,
            shown_span,
            shown_divider,
            split,
            root: scope_node,
            axis: *axis,
            gap,
            canvas,
        })
    }

    fn moving(&self, ratio: f64) -> Option<PaneNode> {
        let (before, after) = self.room(self.root)?;
        let proposed = self.shown_span.start + ratio * self.shown_span.extent();
        let target = proposed
            .max(self.canvas.start + before)
            .min(self.canvas.end - after);
        if (target - self.shown_divider).abs() <= Self::TOLERANCE {
            return None;
        }
        Some(self.placing(self.root, self.canvas, self.canvas, target))
    }

    fn locate(
        split: i64,
        node: &PaneNode,
        span: Span,
        axis: SplitAxis,
        gap: f64,
    ) -> Option<(Span, f64)> {
        let PaneNode::Split {
            id,
            axis: node_axis,
            ratio,
            a,
            b,
        } = node
        else {
            return None;
        };
        if *node_axis != axis {
            return Self::locate(split, a, span, axis, gap)
                .or_else(|| Self::locate(split, b, span, axis, gap));
        }
        let divider = PaneNode::divider(*ratio, a, b, span.start, span.end, axis, gap);
        if *id == split {
            return Some((span, divider));
        }
        Self::locate(
            split,
            a,
            Span {
                start: span.start,
                end: divider - gap / 2.0,
            },
            axis,
            gap,
        )
        .or_else(|| {
            Self::locate(
                split,
                b,
                Span {
                    start: divider + gap / 2.0,
                    end: span.end,
                },
                axis,
                gap,
            )
        })
    }

    // Minimum distance from the moved divider to each end of `node`, or `None` when absent.
    fn room(&self, node: &PaneNode) -> Option<(f64, f64)> {
        let PaneNode::Split {
            id,
            axis: node_axis,
            a,
            b,
            ..
        } = node
        else {
            return None;
        };
        let first = a.minimum_extent(self.axis, self.gap);
        let second = b.minimum_extent(self.axis, self.gap);
        if *id == self.split {
            return Some((first + self.gap / 2.0, second + self.gap / 2.0));
        }
        if let Some((before, after)) = self.room(a) {
            return Some(if *node_axis == self.axis {
                (before, after + self.gap + second)
            } else {
                (before, after)
            });
        }
        if let Some((before, after)) = self.room(b) {
            return Some(if *node_axis == self.axis {
                (first + self.gap + before, after)
            } else {
                (before, after)
            });
        }
        None
    }

    // Keeps surrounding dividers in place unless panes between them hit their floors.
    fn placing(&self, node: &PaneNode, old: Span, new: Span, target: f64) -> PaneNode {
        let PaneNode::Split {
            id,
            axis: node_axis,
            ratio,
            a,
            b,
        } = node
        else {
            return node.clone();
        };
        if *id == self.split {
            return PaneNode::split(
                *id,
                *node_axis,
                new.ratio(target),
                (**a).clone(),
                (**b).clone(),
            );
        }
        let room_in_a = self.room(a);
        let Some((before, after)) = room_in_a.or_else(|| self.room(b)) else {
            return node.clone();
        };
        if *node_axis != self.axis {
            return PaneNode::split(
                *id,
                *node_axis,
                *ratio,
                if room_in_a.is_none() {
                    (**a).clone()
                } else {
                    self.placing(a, old, new, target)
                },
                if room_in_a.is_none() {
                    self.placing(b, old, new, target)
                } else {
                    (**b).clone()
                },
            );
        }
        let was = PaneNode::divider(*ratio, a, b, old.start, old.end, self.axis, self.gap);
        let divider = if room_in_a.is_none() {
            was.min(target - before - self.gap / 2.0)
        } else {
            was.max(target + after + self.gap / 2.0)
        };
        let is_unmoved = (divider - was).abs() <= Self::TOLERANCE
            && (new.start - old.start).abs() <= Self::TOLERANCE
            && (new.end - old.end).abs() <= Self::TOLERANCE;
        let next_ratio = if is_unmoved {
            *ratio
        } else {
            new.ratio(divider)
        };
        if room_in_a.is_some() {
            let inner = self.placing(
                a,
                Span {
                    start: old.start,
                    end: was - self.gap / 2.0,
                },
                Span {
                    start: new.start,
                    end: divider - self.gap / 2.0,
                },
                target,
            );
            PaneNode::split(*id, *node_axis, next_ratio, inner, (**b).clone())
        } else {
            let inner = self.placing(
                b,
                Span {
                    start: was + self.gap / 2.0,
                    end: old.end,
                },
                Span {
                    start: divider + self.gap / 2.0,
                    end: new.end,
                },
                target,
            );
            PaneNode::split(*id, *node_axis, next_ratio, (**a).clone(), inner)
        }
    }
}
