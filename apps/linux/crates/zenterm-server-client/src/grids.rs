use crate::SizeOwner;
use std::sync::{Condvar, Mutex, MutexGuard, PoisonError};
use std::time::{Duration, Instant};

/// A terminal grid in cells.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Grid {
    pub columns: u16,
    pub rows: u16,
}

impl Grid {
    pub fn is_valid(self) -> bool {
        self.columns > 0 && self.rows > 0
    }
}

/// A grid as the surface draws it, with its cell size in pixels.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct SurfaceGrid {
    pub grid: Grid,
    pub cell_width: u32,
    pub cell_height: u32,
}

/// The grids of one attached surface: what the viewer fits, what the server announced, and what the surface draws.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct AttachmentGrids {
    /// The grid this viewer's own area fits, which is all it ever reports to the server.
    pub fit: Grid,
    /// The terminal's grid as the server last announced it.
    pub terminal: Grid,
    /// The grid last asked of the surface.
    pub requested: SurfaceGrid,
    /// The grid the surface last said it committed.
    pub confirmed: SurfaceGrid,
    pub owner: SizeOwner,
}

impl AttachmentGrids {
    /// Records the viewer's fit and answers whether it changed.
    pub fn set_viewer_fit(&mut self, fit: Grid) -> bool {
        let changed = self.fit != fit;
        self.fit = fit;
        changed
    }

    /// Records the server's announced grid and answers whether it changed.
    pub fn set_terminal(&mut self, terminal: Grid) -> bool {
        let changed = self.terminal != terminal;
        self.terminal = terminal;
        changed
    }

    /// Whether the surface has yet to commit the grid last asked of it.
    pub fn resize_pending(&self) -> bool {
        self.requested.grid.is_valid() && self.requested != self.confirmed
    }

    /// Whether the surface draws the announced grid, so output painted for that grid can be fed.
    pub fn can_feed(&self) -> bool {
        self.terminal.is_valid() && self.terminal == self.requested.grid && !self.resize_pending()
    }
}

/// Why output was not fed.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FeedRefusal {
    Closed,
    /// Output arrived before the server announced any grid.
    NoGrid,
    /// The surface did not reach the announced grid in time.
    TimedOut,
}

#[derive(Default)]
struct Gate {
    grids: AttachmentGrids,
    dirty: bool,
    applying: bool,
    feeding: bool,
    closing: bool,
    queued: bool,
    awaiting: bool,
}

impl Gate {
    fn wants_layout(&mut self) -> bool {
        let wanted = !self.queued
            && self.dirty
            && !self.feeding
            && !self.applying
            && !self.closing
            && !self.awaiting;
        self.queued |= wanted;
        wanted
    }
}

/// Orders surface resizes against output feeds between the toolkit thread and the delivery thread.
///
/// Each method that returns `bool` answers whether the caller must now schedule one `begin_layout` on the toolkit
/// thread.
#[derive(Default)]
pub struct GridGate {
    gate: Mutex<Gate>,
    changed: Condvar,
}

impl GridGate {
    fn lock(&self) -> MutexGuard<'_, Gate> {
        self.gate.lock().unwrap_or_else(PoisonError::into_inner)
    }

    pub fn grids(&self) -> AttachmentGrids {
        self.lock().grids.clone()
    }

    /// The viewer's area or scale changed.
    pub fn viewport_changed(&self) -> bool {
        let mut gate = self.lock();
        gate.dirty = true;
        gate.wants_layout()
    }

    /// The server announced the terminal's grid, in stream order.
    pub fn terminal_sized(&self, terminal: Grid) -> bool {
        let mut gate = self.lock();
        if gate.grids.set_terminal(terminal) {
            gate.dirty = true;
        }
        gate.wants_layout()
    }

    pub fn set_owner(&self, owner: SizeOwner) {
        self.lock().grids.owner = owner;
    }

    /// Starts a layout on the toolkit thread and answers the announced grid to draw, which is zero before the first
    /// announcement. `None` means a feed or a surface resize is in flight and the layout runs after it.
    pub fn begin_layout(&self) -> Option<Grid> {
        let mut gate = self.lock();
        gate.queued = false;
        if gate.closing || gate.feeding || gate.applying || gate.awaiting {
            return None;
        }
        gate.dirty = false;
        gate.applying = true;
        Some(gate.grids.terminal)
    }

    /// Ends a layout with the viewer's fit and the grid asked of the surface, and answers whether the fit changed.
    pub fn finish_layout(&self, fit: Grid, requested: Option<SurfaceGrid>) -> (bool, bool) {
        let mut gate = self.lock();
        gate.applying = false;
        let mut fit_changed = false;
        if !gate.closing {
            fit_changed = gate.grids.set_viewer_fit(fit);
            if let Some(requested) = requested {
                gate.grids.requested = requested;
                gate.awaiting = gate.grids.resize_pending();
            }
        }
        let layout = gate.wants_layout();
        self.changed.notify_all();
        (fit_changed, layout)
    }

    /// The surface committed a grid. Safe on the surface's own thread. A grid nobody asked for, as a new scale or
    /// font makes, wants a layout to ask for the announced grid again.
    pub fn surface_resized(&self, confirmed: SurfaceGrid) -> bool {
        let mut gate = self.lock();
        gate.grids.confirmed = confirmed;
        let pending = gate.grids.resize_pending();
        if gate.awaiting {
            gate.awaiting = pending;
        } else if pending {
            gate.dirty = true;
        }
        let layout = gate.wants_layout();
        self.changed.notify_all();
        layout
    }

    /// Waits on the delivery thread, at most `timeout`, until the surface draws the announced grid, then holds
    /// layouts off until `end_feed`.
    pub fn begin_feed(&self, timeout: Duration) -> Result<(), FeedRefusal> {
        let deadline = Instant::now() + timeout;
        let mut gate = self.lock();
        loop {
            if gate.closing {
                return Err(FeedRefusal::Closed);
            }
            if !gate.applying && !gate.dirty && gate.grids.can_feed() {
                gate.feeding = true;
                return Ok(());
            }
            if !gate.grids.terminal.is_valid() {
                return Err(FeedRefusal::NoGrid);
            }
            let left = deadline.saturating_duration_since(Instant::now());
            if left.is_zero() {
                return Err(FeedRefusal::TimedOut);
            }
            gate = self
                .changed
                .wait_timeout(gate, left)
                .unwrap_or_else(PoisonError::into_inner)
                .0;
        }
    }

    pub fn end_feed(&self) -> bool {
        let mut gate = self.lock();
        gate.feeding = false;
        gate.wants_layout()
    }

    /// Refuses every later feed and layout, and wakes a waiting feed.
    pub fn close(&self) {
        self.lock().closing = true;
        self.changed.notify_all();
    }
}
