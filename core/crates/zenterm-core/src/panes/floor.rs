use crate::panes::node::{PaneNode, PaneSize, SplitAxis};

/// Minimum pane dimensions in points and split-fit rules.
pub struct PaneFloor;

impl PaneFloor {
    pub const WIDTH: f64 = 240.0;
    pub const HEIGHT: f64 = 160.0;

    /// Returns the floor along `axis`: width for `Vertical`, height for `Horizontal`.
    pub fn extent(axis: SplitAxis) -> f64 {
        match axis {
            SplitAxis::Vertical => Self::WIDTH,
            SplitAxis::Horizontal => Self::HEIGHT,
        }
    }

    /// Returns whether a pane `width` by `height` holds two panes at the floor on `axis` with `gap` between them.
    pub fn has_room_to_split(width: f64, height: f64, axis: SplitAxis, gap: f64) -> bool {
        let (along, across, across_axis) = match axis {
            SplitAxis::Vertical => (width, height, SplitAxis::Horizontal),
            SplitAxis::Horizontal => (height, width, SplitAxis::Vertical),
        };
        along >= 2.0 * Self::extent(axis) + gap && across >= Self::extent(across_axis)
    }

    /// Returns the axis that splits the longer side, or the other axis when only that has room. Squares split vertically.
    pub fn best_fit_axis(width: f64, height: f64, gap: f64) -> SplitAxis {
        let (longer, shorter) = if width >= height {
            (SplitAxis::Vertical, SplitAxis::Horizontal)
        } else {
            (SplitAxis::Horizontal, SplitAxis::Vertical)
        };
        let only_shorter_fits = !Self::has_room_to_split(width, height, longer, gap)
            && Self::has_room_to_split(width, height, shorter, gap);
        if only_shorter_fits { shorter } else { longer }
    }
}

impl PaneNode {
    /// Returns the least extent on `axis` that keeps every pane at its floor with `gap` between neighbors.
    pub fn minimum_extent(&self, axis: SplitAxis, gap: f64) -> f64 {
        match self {
            Self::Leaf(_) => PaneFloor::extent(axis),
            Self::Split {
                axis: split_axis,
                a,
                b,
                ..
            } => {
                let first = a.minimum_extent(axis, gap);
                let second = b.minimum_extent(axis, gap);
                if *split_axis == axis {
                    first + gap + second
                } else {
                    first.max(second)
                }
            }
        }
    }

    /// Returns whether every pane keeps its floor when this layout replaces `current` in `size`.
    pub fn keeps_floors(&self, size: PaneSize, gap: f64, replacing: &Self) -> bool {
        [
            (SplitAxis::Vertical, size.width),
            (SplitAxis::Horizontal, size.height),
        ]
        .into_iter()
        .all(|(axis, extent)| {
            let needed = self.minimum_extent(axis, gap);
            needed <= extent || needed <= replacing.minimum_extent(axis, gap)
        })
    }
}
