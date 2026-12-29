use std::collections::BTreeMap;

use crate::panes::node::{PaneRect, SplitAxis};

#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Direction {
    Left,
    Right,
    Up,
    Down,
}

impl Direction {
    pub fn opposite(self) -> Self {
        match self {
            Self::Left => Self::Right,
            Self::Right => Self::Left,
            Self::Up => Self::Down,
            Self::Down => Self::Up,
        }
    }

    pub(crate) fn axis(self) -> SplitAxis {
        match self {
            Self::Left | Self::Right => SplitAxis::Vertical,
            Self::Up | Self::Down => SplitAxis::Horizontal,
        }
    }

    pub(crate) fn is_forward(self) -> bool {
        matches!(self, Self::Right | Self::Down)
    }
}

/// Returns the closest pane straight in `direction` from `from`, or `None`. Diagonal panes never qualify.
pub fn nearest_leaf(
    from: i64,
    frames: &BTreeMap<i64, PaneRect>,
    direction: Direction,
) -> Option<i64> {
    let src = *frames.get(&from)?;
    let fcx = src.mid_x();
    let fcy = src.mid_y();

    let mut best: Option<(i64, f64)> = None;
    for (&id, &rect) in frames {
        if id == from || !lies_directionally(src, rect, direction) {
            continue;
        }
        let dx = rect.mid_x() - fcx;
        let dy = rect.mid_y() - fcy;

        let (primary, perp) = match direction {
            Direction::Left => (-dx, dy.abs()),
            Direction::Right => (dx, dy.abs()),
            Direction::Up => (-dy, dx.abs()),
            Direction::Down => (dy, dx.abs()),
        };
        let score = primary + perp * 2.0;
        let better = match best {
            Some((best_id, best_score)) => {
                score < best_score || (score == best_score && id < best_id)
            }
            None => true,
        };
        if better {
            best = Some((id, score));
        }
    }
    best.map(|(id, _)| id)
}

/// Returns whether `candidate` passes the straight-neighbor filter `nearest_leaf` uses.
pub fn lies_in_direction(
    candidate: i64,
    direction: Direction,
    origin: i64,
    frames: &BTreeMap<i64, PaneRect>,
) -> bool {
    let (Some(&src), Some(&rect)) = (frames.get(&origin), frames.get(&candidate)) else {
        return false;
    };
    lies_directionally(src, rect, direction)
}

// Requires perpendicular overlap so a full-height drawer is never a vertical hop from a bottom drawer.
fn lies_directionally(src: PaneRect, candidate: PaneRect, direction: Direction) -> bool {
    let dx = candidate.mid_x() - src.mid_x();
    let dy = candidate.mid_y() - src.mid_y();
    match direction {
        Direction::Left => {
            src.max_y().min(candidate.max_y()) > src.min_y().max(candidate.min_y()) && dx < -4.0
        }
        Direction::Right => {
            src.max_y().min(candidate.max_y()) > src.min_y().max(candidate.min_y()) && dx > 4.0
        }
        Direction::Up => {
            src.max_x().min(candidate.max_x()) > src.min_x().max(candidate.min_x()) && dy < -4.0
        }
        Direction::Down => {
            src.max_x().min(candidate.max_x()) > src.min_x().max(candidate.min_x()) && dy > 4.0
        }
    }
}
