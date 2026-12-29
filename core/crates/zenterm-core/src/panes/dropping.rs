use std::collections::BTreeMap;

use crate::panes::direction::Direction;
use crate::panes::node::{PaneNode, PanePoint, PaneRect, SplitAxis};
use crate::panes::ops::PaneTree;
use crate::panes::placing::PaneSlot;
use crate::panes::run::PaneRun;

/// Share of a pane's width and height around its center that triggers swap.
pub const CENTER_SHARE: f64 = 1.0 / 3.0;

/// Outcome of dropping a pane at a slot.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum PaneDrop {
    Lands { frame: PaneRect },
    Refused,
}

#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct DividerBand {
    pub axis: SplitAxis,
    pub band: PaneRect,
}

impl PaneTree {
    /// Returns the drop slot under `point` inside `bounds`, or `None` outside `bounds` or over `dragged`.
    pub fn slot(
        &self,
        point: PanePoint,
        dragged: Option<i64>,
        holds_place: bool,
        frames: &BTreeMap<i64, PaneRect>,
        bounds: PaneRect,
        reach: f64,
    ) -> Option<PaneSlot> {
        if !bounds.contains(point) {
            return None;
        }
        let edges = [
            (Direction::Left, point.x - bounds.min_x()),
            (Direction::Right, bounds.max_x() - point.x),
            (Direction::Up, point.y - bounds.min_y()),
            (Direction::Down, bounds.max_y() - point.y),
        ];
        let mut nearest_edge = edges[0];
        for candidate in &edges[1..] {
            if candidate.1 < nearest_edge.1 {
                nearest_edge = *candidate;
            }
        }
        if nearest_edge.1 < reach {
            return Some(PaneSlot::RootEdge {
                side: nearest_edge.0,
            });
        }
        let mut nearest_divider: Option<(i64, f64)> = None;
        for divider in self.root.dividers(frames) {
            if let Some(distance) = divider.distance(point) {
                let closer = match nearest_divider {
                    Some((_, best_distance)) => distance < best_distance,
                    None => true,
                };
                if closer {
                    nearest_divider = Some((divider.split, distance));
                }
            }
        }
        if let Some((split, distance)) = nearest_divider
            && distance < reach
        {
            return Some(PaneSlot::Divider { split });
        }
        let (&pane, &raw_frame) = frames.iter().find(|&(_, rect)| rect.contains(point))?;
        let frame = raw_frame.standardized();
        if dragged == Some(pane) || frame.width <= 0.0 || frame.height <= 0.0 {
            return None;
        }
        let across = (point.x - frame.mid_x()) / frame.width;
        let down = (point.y - frame.mid_y()) / frame.height;
        let reaches_center = across.abs() < CENTER_SHARE / 2.0 && down.abs() < CENTER_SHARE / 2.0;
        if reaches_center && (holds_place || dragged.is_some_and(|id| self.root.contains(id))) {
            return Some(PaneSlot::Swap { with: pane });
        }
        if across.abs() > down.abs() {
            return Some(PaneSlot::Edge {
                pane,
                side: if across < 0.0 {
                    Direction::Left
                } else {
                    Direction::Right
                },
            });
        }
        Some(PaneSlot::Edge {
            pane,
            side: if down < 0.0 {
                Direction::Up
            } else {
                Direction::Down
            },
        })
    }

    /// Returns the gap rectangle and axis of `split`, or `None` when not drawn.
    pub fn divider_band(
        &self,
        split: i64,
        frames: &BTreeMap<i64, PaneRect>,
    ) -> Option<DividerBand> {
        self.root
            .dividers(frames)
            .into_iter()
            .find(|divider| divider.split == split)
            .map(|divider| DividerBand {
                axis: divider.axis,
                band: divider.band,
            })
    }

    /// Evaluates dropping `leaf` at `slot` inside `rect` with `gap`, or returns `None` when layout shape is unchanged.
    pub fn drop(&self, leaf: i64, slot: PaneSlot, rect: PaneRect, gap: f64) -> Option<PaneDrop> {
        let mut minted = 0_i64;
        let mut mint = || {
            minted -= 1;
            minted
        };
        let placed = self.placing(leaf, slot, &mut mint)?;
        if placed.root.shape() == self.root.shape() {
            return None;
        }
        if !placed.root.keeps_floors(rect.size(), gap, &self.root) {
            return Some(PaneDrop::Refused);
        }
        let Some(frames) = placed.root.frames(rect, gap) else {
            return Some(PaneDrop::Refused);
        };
        let Some(&frame) = frames.get(&leaf) else {
            return Some(PaneDrop::Refused);
        };
        Some(PaneDrop::Lands { frame })
    }
}

struct PaneDivider {
    split: i64,
    axis: SplitAxis,
    band: PaneRect,
}

impl PaneDivider {
    // Distance along the split axis from the band's edge, or `None` outside the divider's span.
    fn distance(&self, point: PanePoint) -> Option<f64> {
        if self.axis == SplitAxis::Vertical {
            if point.y < self.band.min_y() || point.y > self.band.max_y() {
                return None;
            }
            return Some(
                ((point.x - self.band.mid_x()).abs() - self.band.width.abs() / 2.0).max(0.0),
            );
        }
        if point.x < self.band.min_x() || point.x > self.band.max_x() {
            return None;
        }
        Some(((point.y - self.band.mid_y()).abs() - self.band.height.abs() / 2.0).max(0.0))
    }
}

// Flat run-normalized tree shape used to detect drops that only change weights or nesting.
#[derive(Debug, PartialEq, Eq)]
enum PaneShape {
    Pane(i64),
    Run(SplitAxis, Vec<PaneShape>),
}

impl PaneNode {
    fn extent(&self, frames: &BTreeMap<i64, PaneRect>) -> Option<PaneRect> {
        let mut union: Option<PaneRect> = None;
        for id in self.leaf_ids() {
            if let Some(&rect) = frames.get(&id) {
                union = Some(match union {
                    Some(current) => current.union(rect),
                    None => rect,
                });
            }
        }
        union
    }

    fn dividers(&self, frames: &BTreeMap<i64, PaneRect>) -> Vec<PaneDivider> {
        let PaneNode::Split { id, axis, a, b, .. } = self else {
            return Vec::new();
        };
        let mut out = Vec::new();
        if let (Some(first), Some(second)) = (a.extent(frames), b.extent(frames)) {
            let whole = first.union(second);
            let band = if *axis == SplitAxis::Vertical {
                PaneRect::new(
                    first.max_x(),
                    whole.min_y(),
                    second.min_x() - first.max_x(),
                    whole.height,
                )
            } else {
                PaneRect::new(
                    whole.min_x(),
                    first.max_y(),
                    whole.width,
                    second.min_y() - first.max_y(),
                )
            };
            out.push(PaneDivider {
                split: *id,
                axis: *axis,
                band,
            });
        }
        out.extend(a.dividers(frames));
        out.extend(b.dividers(frames));
        out
    }

    fn shape(&self) -> PaneShape {
        let Some(run) = PaneRun::flatten(self) else {
            return PaneShape::Pane(self.first_leaf());
        };
        PaneShape::Run(
            run.axis,
            run.members
                .iter()
                .map(|member| member.node.shape())
                .collect(),
        )
    }
}
