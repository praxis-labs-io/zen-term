// The render nodes that ask the compositor to blur behind the window, drawn through GTK 4.22 functions looked up at run time.

use gtk4::{glib::translate::ToGlibPtr, graphene, prelude::*};
use std::{
    ffi::{CStr, c_void},
    sync::OnceLock,
};

// GTK asks the compositor for blur under a blur node of radius 20 or more; the compositor's own settings decide its strength.
const RADIUS: f64 = 20.0;

type PushCopy = unsafe extern "C" fn(*mut gtk4::ffi::GtkSnapshot);
type AppendPaste =
    unsafe extern "C" fn(*mut gtk4::ffi::GtkSnapshot, *const graphene::ffi::graphene_rect_t, usize);

/// GTK's copy and paste snapshot functions, which a GTK before 4.22 lacks.
// Looked up at run time instead of linked, so the app still starts on a GTK before 4.22, which cannot ask for the blur anyway.
#[derive(Clone, Copy, Debug)]
pub struct BlurRequest {
    push_copy: PushCopy,
    append_paste: AppendPaste,
}

impl BlurRequest {
    /// The running GTK's functions, or `None` when it is older than 4.22.
    pub fn running() -> Option<Self> {
        static FOUND: OnceLock<Option<BlurRequest>> = OnceLock::new();
        *FOUND.get_or_init(|| {
            Self::resolve(|name| {
                let symbol = unsafe { libc::dlsym(libc::RTLD_DEFAULT, name.as_ptr()) };
                (!symbol.is_null()).then_some(symbol)
            })
        })
    }

    // Private because it trusts `lookup` to return GTK's functions.
    fn resolve(lookup: impl Fn(&CStr) -> Option<*mut c_void>) -> Option<Self> {
        let push_copy = lookup(c"gtk_snapshot_push_copy")?;
        let append_paste = lookup(c"gtk_snapshot_append_paste")?;
        Some(unsafe {
            Self {
                push_copy: std::mem::transmute::<*mut c_void, PushCopy>(push_copy),
                append_paste: std::mem::transmute::<*mut c_void, AppendPaste>(append_paste),
            }
        })
    }

    /// Appends a blur of what is pasted from a copy over `bounds`. Drawn before anything else in the window, the paste is
    /// empty, so GTK renders nothing and only sends the compositor the blur region.
    pub fn draw(&self, snapshot: &gtk4::Snapshot, bounds: &graphene::Rect) {
        let raw: *mut gtk4::ffi::GtkSnapshot = snapshot.to_glib_none().0;
        let rect: *const graphene::ffi::graphene_rect_t = bounds.to_glib_none().0;
        unsafe { (self.push_copy)(raw) };
        snapshot.push_blur(RADIUS);
        unsafe { (self.append_paste)(raw, rect, 0) };
        snapshot.pop();
        snapshot.pop();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn found(names: &'static [&'static str]) -> impl Fn(&CStr) -> Option<*mut c_void> {
        move |name| {
            names
                .contains(&name.to_str().unwrap())
                .then_some(std::ptr::NonNull::<c_void>::dangling().as_ptr())
        }
    }

    #[test]
    fn a_gtk_with_both_functions_asks_for_the_blur() {
        let both = found(&["gtk_snapshot_push_copy", "gtk_snapshot_append_paste"]);
        assert!(BlurRequest::resolve(both).is_some());
    }

    #[test]
    fn a_gtk_before_4_22_draws_no_blur() {
        assert!(BlurRequest::resolve(found(&[])).is_none());
        assert!(BlurRequest::resolve(found(&["gtk_snapshot_push_copy"])).is_none());
        assert!(BlurRequest::resolve(found(&["gtk_snapshot_append_paste"])).is_none());
    }

    #[test]
    fn the_running_gtk_matches_what_it_exports() {
        let exported = gtk4::check_version(4, 22, 0).is_none();
        assert_eq!(BlurRequest::running().is_some(), exported);
    }
}
