use crate::events::Mailbox;
use crate::{GhosttyWidget, ZtGhostty};
use gtk4::glib;
use gtk4::prelude::*;
use gtk4::subclass::prelude::*;
use std::sync::atomic::Ordering;
use std::sync::{Arc, Mutex, MutexGuard, PoisonError, Weak};

/// The grid a surface committed, with its cell size in pixels.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct SurfaceCells {
    pub columns: u16,
    pub rows: u16,
    pub cell_width_px: u32,
    pub cell_height_px: u32,
}

pub(crate) type ResizeObserver = Arc<dyn Fn(SurfaceCells) + Send + Sync>;

#[derive(Default)]
struct Gate {
    handle: usize,
    feeding: u32,
    closed: bool,
}

// What the widget shares with Ghostty's threads and with a feeder: it outlives the widget while a feed is in flight.
pub(crate) struct Surface {
    this: Weak<Surface>,
    pub mail: Mailbox,
    gate: Mutex<Gate>,
    resized: Mutex<Option<ResizeObserver>>,
}

impl Surface {
    pub fn new(widget: &GhosttyWidget) -> Arc<Self> {
        Arc::new_cyclic(|this| Self {
            this: this.clone(),
            mail: Mailbox::new(widget),
            gate: Mutex::default(),
            resized: Mutex::default(),
        })
    }

    fn gate(&self) -> MutexGuard<'_, Gate> {
        self.gate.lock().unwrap_or_else(PoisonError::into_inner)
    }

    pub fn open(&self, handle: *mut ZtGhostty) {
        self.gate().handle = handle as usize;
    }

    pub fn handle(&self) -> *mut ZtGhostty {
        self.gate().handle as *mut ZtGhostty
    }

    pub fn observe_resizes(&self, observer: ResizeObserver) {
        *self.resized.lock().unwrap_or_else(PoisonError::into_inner) = Some(observer);
    }

    pub fn resized(&self, cells: SurfaceCells) {
        let observer = self
            .resized
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .clone();
        if let Some(observer) = observer {
            observer(cells);
        }
    }

    pub fn wake(&self) {
        if self.mail.queued.swap(true, Ordering::AcqRel) {
            return;
        }
        if let Some(this) = self.this.upgrade() {
            glib::idle_add_once(move || this.drain());
        }
    }

    fn drain(&self) {
        self.mail.queued.store(false, Ordering::Release);
        let handle = self.handle();
        if handle.is_null() {
            return;
        }
        unsafe { crate::zt_ghostty_tick(handle) };
        let widget = self.mail.widget.upgrade();
        let render = self.mail.render.swap(false, Ordering::AcqRel);
        let events = self.mail.take();
        let Some(widget) = widget else {
            return;
        };
        if render {
            widget.queue_draw();
        }
        if let Some(callback) = widget.imp().callback.get() {
            for event in events {
                callback(event);
            }
        }
    }

    pub fn close(&self) {
        let mut gate = self.gate();
        let handle = gate.handle as *mut ZtGhostty;
        if gate.closed || handle.is_null() {
            return;
        }
        gate.closed = true;
        unsafe { crate::zt_ghostty_detach_widget(handle) };
        if gate.feeding == 0 {
            gate.handle = 0;
            drop(gate);
            unsafe { crate::zt_ghostty_destroy(handle) };
        }
    }

    fn feed(&self, bytes: &[u8]) -> bool {
        let handle = {
            let mut gate = self.gate();
            if gate.closed || gate.handle == 0 {
                return false;
            }
            gate.feeding += 1;
            gate.handle
        };
        if !bytes.is_empty() {
            let handle = handle as *mut ZtGhostty;
            unsafe { crate::zt_ghostty_feed_external(handle, bytes.as_ptr(), bytes.len()) };
        }
        let mut gate = self.gate();
        gate.feeding -= 1;
        if gate.closed && gate.feeding == 0 {
            let handle = std::mem::take(&mut gate.handle);
            drop(gate);
            if let Some(this) = self.this.upgrade() {
                glib::MainContext::default().invoke(move || {
                    unsafe { crate::zt_ghostty_destroy(handle as *mut ZtGhostty) };
                    drop(this);
                });
            }
        }
        true
    }
}

/// Feeds program output to a surface from any thread but the GTK thread.
#[derive(Clone)]
pub struct SurfaceFeeder(pub(crate) Arc<Surface>);

impl SurfaceFeeder {
    /// Parses `bytes` into the terminal before returning, which can wait on the GTK thread's ticks, so never call it
    /// on the GTK thread. False means the widget is gone and nothing was fed.
    pub fn feed(&self, bytes: &[u8]) -> bool {
        self.0.feed(bytes)
    }
}
