// Which GStreamer plugin sets this machine lacks for WebKitGTK's sound and video, asked of GStreamer itself.

use gtk4::{gio, glib};
use std::{
    cell::RefCell,
    ffi::{CStr, CString, c_char, c_int, c_void},
};
use zenterm_core::pages::{LinuxSystem, MediaPlugins, linux_system, missing_media_notice};

/// The plugin sets this machine lacks, none when GStreamer could not be asked.
pub type Lacking = Option<Vec<MediaPlugins>>;

type Waiter = Box<dyn FnOnce(&Lacking)>;

enum Check {
    NotStarted,
    Running(Vec<Waiter>),
    Done(Lacking),
}

thread_local! {
    static CHECK: RefCell<Check> = const { RefCell::new(Check::NotStarted) };
}

/// Starts asking GStreamer off the main thread, once per run, so a later `when_checked` answers at once.
pub fn check() {
    when_checked(|_| {});
}

/// Calls `then` on the main thread with what this machine lacks, at once when GStreamer has already answered.
pub fn when_checked(then: impl FnOnce(&Lacking) + 'static) {
    let mut waiter: Option<Waiter> = Some(Box::new(then));
    let done = CHECK.with_borrow_mut(|check| match check {
        Check::Done(lacking) => Some(lacking.clone()),
        Check::Running(waiting) => {
            waiting.extend(waiter.take());
            None
        }
        Check::NotStarted => {
            *check = Check::Running(waiter.take().into_iter().collect());
            glib::spawn_future_local(answer());
            None
        }
    });
    if let (Some(lacking), Some(then)) = (done, waiter) {
        then(&lacking)
    }
}

async fn answer() {
    let lacking = gio::spawn_blocking(lacking).await.ok().flatten();
    let check = CHECK.replace(Check::Done(lacking.clone()));
    if let Check::Running(waiting) = check {
        for then in waiting {
            then(&lacking)
        }
    }
}

/// The system this machine runs, as its os-release file names it.
pub fn system() -> LinuxSystem {
    let read = std::fs::read_to_string("/etc/os-release")
        .or_else(|_| std::fs::read_to_string("/usr/lib/os-release"))
        .unwrap_or_default();
    linux_system(&read)
}

/// Prints which packages this machine lacks for pages with sound or video, and nothing when it lacks none.
pub fn print_notice() {
    if let Some(notice) = lacking().and_then(|lacking| missing_media_notice(&lacking, system())) {
        println!("{notice}")
    }
}

type InitCheck = unsafe extern "C" fn(*mut c_int, *mut c_void, *mut c_void) -> c_int;
type FactoryFind = unsafe extern "C" fn(*const c_char) -> *mut c_void;
type ObjectUnref = unsafe extern "C" fn(*mut c_void);

// WebKitGTK already loads GStreamer, so asking it through dlopen adds no crate and no link-time dependency.
fn lacking() -> Lacking {
    let library = unsafe {
        libc::dlopen(
            c"libgstreamer-1.0.so.0".as_ptr(),
            libc::RTLD_NOW | libc::RTLD_LOCAL,
        )
    };
    if library.is_null() {
        return None;
    }
    let symbol = |name: &CStr| {
        let found = unsafe { libc::dlsym(library, name.as_ptr()) };
        (!found.is_null()).then_some(found)
    };
    let (init, find, unref) = unsafe {
        (
            std::mem::transmute::<*mut c_void, InitCheck>(symbol(c"gst_init_check")?),
            std::mem::transmute::<*mut c_void, FactoryFind>(symbol(c"gst_element_factory_find")?),
            std::mem::transmute::<*mut c_void, ObjectUnref>(symbol(c"gst_object_unref")?),
        )
    };
    let none = std::ptr::null_mut();
    if unsafe { init(std::ptr::null_mut(), none, none) } == 0 {
        return None;
    }
    let installed = |set: &MediaPlugins| {
        let element = CString::new(set.element()).expect("element names hold no NUL");
        let factory = unsafe { find(element.as_ptr()) };
        if !factory.is_null() {
            unsafe { unref(factory) }
        }
        !factory.is_null()
    };
    Some(
        MediaPlugins::ALL
            .into_iter()
            .filter(|set| !installed(set))
            .collect(),
    )
}
