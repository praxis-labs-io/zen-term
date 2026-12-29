use crate::GhosttyWidget;
use gtk4::{glib, prelude::*, subclass::prelude::*};
use libc::c_char;
use std::ffi::CStr;
use std::sync::{
    Mutex,
    atomic::{AtomicBool, Ordering},
};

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

pub(super) struct Mailbox {
    widget: glib::SendWeakRef<GhosttyWidget>,
    queued: AtomicBool,
    render: AtomicBool,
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

    fn send(&self, event: Event) {
        self.events.lock().unwrap().push(event);
        zt_wakeup(self);
    }

    fn drain(&self, widget: &GhosttyWidget) {
        self.queued.store(false, Ordering::Release);
        let imp = widget.imp();
        let handle = imp.handle.get();
        if handle.is_null() {
            return;
        }
        unsafe { super::zt_ghostty_tick(handle) };
        if self.render.swap(false, Ordering::AcqRel) {
            widget.queue_draw();
        }
        let events = std::mem::take(&mut *self.events.lock().unwrap());
        if let Some(callback) = imp.callback.get() {
            for event in events {
                callback(event);
            }
        }
    }
}

#[unsafe(no_mangle)]
extern "C" fn zt_wakeup(mail: &Mailbox) {
    if mail.queued.swap(true, Ordering::AcqRel) {
        return;
    }
    let weak = mail.widget.clone();
    glib::idle_add_once(move || {
        if let Some(widget) = weak.upgrade()
            && let Some(mail) = widget.imp().mail.get()
        {
            mail.drain(&widget);
        }
    });
}

#[unsafe(no_mangle)]
extern "C" fn zt_render(mail: &Mailbox) {
    mail.render.store(true, Ordering::Release);
    zt_wakeup(mail);
}

#[unsafe(no_mangle)]
extern "C" fn zt_write(mail: &Mailbox, data: *const u8, len: usize) {
    if len != 0 {
        mail.send(Event::Write(
            unsafe { std::slice::from_raw_parts(data, len) }.to_vec(),
        ));
    }
}

#[unsafe(no_mangle)]
extern "C" fn zt_automatic(mail: &Mailbox, data: *const u8, len: usize) {
    if len != 0 {
        mail.send(Event::Automatic(
            unsafe { std::slice::from_raw_parts(data, len) }.to_vec(),
        ));
    }
}

#[unsafe(no_mangle)]
extern "C" fn zt_focus(mail: &Mailbox, focused: bool) {
    mail.send(Event::Focus(focused));
}

#[unsafe(no_mangle)]
extern "C" fn zt_resize(
    mail: &Mailbox,
    columns: u16,
    rows: u16,
    cell_width: u32,
    cell_height: u32,
) {
    mail.send(Event::Resize {
        columns,
        rows,
        cell_width,
        cell_height,
    });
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
extern "C" fn zt_title(mail: &Mailbox, title: *const c_char) {
    mail.send(Event::Title(unsafe { string(title) }));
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
    mail: &Mailbox,
    state: i32,
    kind: i32,
    app: *const c_char,
    message: *const c_char,
    title: *const c_char,
) {
    if let Some((state, kind)) = status(state, kind) {
        mail.send(Event::ProgramStatus {
            state,
            kind,
            app: unsafe { string(app) },
            message: unsafe { string(message) },
            title: unsafe { string(title) },
        });
    }
}

#[test]
fn program_status_distinguishes_clear_from_unknown_values() {
    assert_eq!(status(3, 2), Some((State::Blocked, Some(Kind::Question))));
    assert_eq!(status(5, 0), Some((State::Clear, None)));
    assert_eq!(status(6, 0), None);
    assert_eq!(status(3, 4), None);
}
