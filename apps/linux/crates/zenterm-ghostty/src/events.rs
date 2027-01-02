use crate::GhosttyWidget;
use crate::surface::{Surface, SurfaceCells};
use gtk4::{glib, prelude::*};
use libc::c_char;
use std::ffi::CStr;
use std::sync::{
    Mutex,
    atomic::{AtomicBool, Ordering},
};
use std::time::Duration;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Event {
    Write(Vec<u8>),
    Automatic(Vec<u8>),
    Focus(bool),
    Resize {
        columns: u16,
        rows: u16,
        cell_width: u32,
        cell_height: u32,
    },
    Title(String),
    ProgramStatus {
        state: State,
        kind: Option<Kind>,
        app: String,
        message: String,
        title: String,
    },
    /// The program sent a desktop notification.
    Notification {
        title: String,
        body: String,
    },
    /// A command in the shell ended. `exit_code` is none when the shell did not say.
    CommandFinished {
        exit_code: Option<i64>,
        ran: Duration,
    },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum State {
    Idle,
    Working,
    Done,
    Blocked,
    Error,
    Clear,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Permission,
    Question,
    Auth,
}

pub(crate) struct Mailbox {
    pub widget: glib::SendWeakRef<GhosttyWidget>,
    pub queued: AtomicBool,
    pub render: AtomicBool,
    events: Mutex<Vec<Event>>,
}

impl Mailbox {
    pub fn new(widget: &GhosttyWidget) -> Self {
        Self {
            widget: widget.downgrade().into(),
            queued: AtomicBool::new(false),
            render: AtomicBool::new(false),
            events: Mutex::default(),
        }
    }

    pub fn take(&self) -> Vec<Event> {
        std::mem::take(&mut *self.events.lock().unwrap())
    }
}

fn send(surface: &Surface, event: Event) {
    surface.mail.events.lock().unwrap().push(event);
    surface.wake();
}

#[unsafe(no_mangle)]
extern "C" fn zt_wakeup(surface: &Surface) {
    surface.wake();
}

#[unsafe(no_mangle)]
extern "C" fn zt_render(surface: &Surface) {
    surface.mail.render.store(true, Ordering::Release);
    surface.wake();
}

#[unsafe(no_mangle)]
extern "C" fn zt_write(surface: &Surface, data: *const u8, len: usize) {
    if len != 0 {
        let bytes = unsafe { std::slice::from_raw_parts(data, len) }.to_vec();
        send(surface, Event::Write(bytes));
    }
}

#[unsafe(no_mangle)]
extern "C" fn zt_automatic(surface: &Surface, data: *const u8, len: usize) {
    if len != 0 {
        let bytes = unsafe { std::slice::from_raw_parts(data, len) }.to_vec();
        send(surface, Event::Automatic(bytes));
    }
}

#[unsafe(no_mangle)]
extern "C" fn zt_focus(surface: &Surface, focused: bool) {
    send(surface, Event::Focus(focused));
}

#[unsafe(no_mangle)]
extern "C" fn zt_resize(
    surface: &Surface,
    columns: u16,
    rows: u16,
    cell_width: u32,
    cell_height: u32,
) {
    surface.resized(SurfaceCells {
        columns,
        rows,
        cell_width_px: cell_width,
        cell_height_px: cell_height,
    });
    send(
        surface,
        Event::Resize {
            columns,
            rows,
            cell_width,
            cell_height,
        },
    );
}

unsafe fn string(ptr: *const c_char) -> String {
    if ptr.is_null() {
        return String::new();
    }
    unsafe { CStr::from_ptr(ptr) }
        .to_string_lossy()
        .into_owned()
}

#[unsafe(no_mangle)]
extern "C" fn zt_title(surface: &Surface, title: *const c_char) {
    send(surface, Event::Title(unsafe { string(title) }));
}

fn status(state: i32, kind: i32) -> Option<(State, Option<Kind>)> {
    let state = match state {
        0 => State::Idle,
        1 => State::Working,
        2 => State::Done,
        3 => State::Blocked,
        4 => State::Error,
        5 => State::Clear,
        _ => return None,
    };
    let kind = match kind {
        0 => None,
        1 => Some(Kind::Permission),
        2 => Some(Kind::Question),
        3 => Some(Kind::Auth),
        _ => return None,
    };
    Some((state, kind))
}

#[unsafe(no_mangle)]
extern "C" fn zt_status(
    surface: &Surface,
    state: i32,
    kind: i32,
    app: *const c_char,
    message: *const c_char,
    title: *const c_char,
) {
    if let Some((state, kind)) = status(state, kind) {
        let status = Event::ProgramStatus {
            state,
            kind,
            app: unsafe { string(app) },
            message: unsafe { string(message) },
            title: unsafe { string(title) },
        };
        send(surface, status);
    }
}

#[unsafe(no_mangle)]
extern "C" fn zt_notification(surface: &Surface, title: *const c_char, body: *const c_char) {
    let notification = Event::Notification {
        title: unsafe { string(title) },
        body: unsafe { string(body) },
    };
    send(surface, notification);
}

#[unsafe(no_mangle)]
extern "C" fn zt_command_finished(surface: &Surface, exit_code: i16, nanoseconds: u64) {
    let finished = Event::CommandFinished {
        exit_code: (exit_code >= 0).then_some(exit_code.into()),
        ran: Duration::from_nanos(nanoseconds),
    };
    send(surface, finished);
}

#[test]
fn program_status_distinguishes_clear_from_unknown_values() {
    assert_eq!(status(3, 2), Some((State::Blocked, Some(Kind::Question))));
    assert_eq!(status(5, 0), Some((State::Clear, None)));
    assert_eq!(status(6, 0), None);
    assert_eq!(status(3, 4), None);
}
