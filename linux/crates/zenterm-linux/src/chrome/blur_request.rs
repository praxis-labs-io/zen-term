// The render nodes that ask the compositor to blur behind the window, drawn through GTK functions looked up at run time.

use gtk4::{glib::translate::ToGlibPtr, graphene, prelude::*};
use std::{
    ffi::{CStr, c_char, c_void},
    sync::OnceLock,
};

// GTK asks the compositor for blur under a blur node of radius 20 or more; the compositor's own settings decide its strength.
const RADIUS: f64 = 20.0;

type PushCopy = unsafe extern "C" fn(*mut gtk4::ffi::GtkSnapshot);
type AppendPaste =
    unsafe extern "C" fn(*mut gtk4::ffi::GtkSnapshot, *const graphene::ffi::graphene_rect_t, usize);
type QueryRegistry = unsafe extern "C" fn(*mut gtk4::gdk::ffi::GdkDisplay, *const c_char) -> i32;

/// GTK's copy and paste snapshot functions, present when GTK is 4.22 or newer and the compositor can blur.
// Looked up at run time instead of linked, so the app still starts on a GTK before 4.22, which cannot ask for the blur anyway.
#[derive(Clone, Copy, Debug)]
pub struct BlurRequest {
    push_copy: PushCopy,
    append_paste: AppendPaste,
}

impl BlurRequest {
    /// The running GTK's functions, or `None` when it is older than 4.22 or the display offers no background blur.
    pub fn running() -> Option<Self> {
        static FOUND: OnceLock<Option<BlurRequest>> = OnceLock::new();
        *FOUND.get_or_init(|| Self::resolve(exported, display_offers_blur))
    }

    // Private because it trusts `lookup` to return GTK's functions.
    fn resolve(
        lookup: impl Fn(&CStr) -> Option<*mut c_void>,
        offers_blur: impl FnOnce(QueryRegistry) -> bool,
    ) -> Option<Self> {
        let push_copy = lookup(c"gtk_snapshot_push_copy")?;
        let append_paste = lookup(c"gtk_snapshot_append_paste")?;
        let query = lookup(c"gdk_wayland_display_query_registry")?;
        let query = unsafe { std::mem::transmute::<*mut c_void, QueryRegistry>(query) };
        offers_blur(query).then(|| unsafe {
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

fn exported(name: &CStr) -> Option<*mut c_void> {
    let symbol = unsafe { libc::dlsym(libc::RTLD_DEFAULT, name.as_ptr()) };
    (!symbol.is_null()).then_some(symbol)
}

// Without the compositor's blur, GTK would still render the blur request's nodes on every frame for nothing.
fn display_offers_blur(query: QueryRegistry) -> bool {
    let Some(display) = gtk4::gdk::Display::default() else {
        return false;
    };
    if display.type_().name() != "GdkWaylandDisplay" {
        return false;
    }
    let raw: *mut gtk4::gdk::ffi::GdkDisplay = display.to_glib_none().0;
    unsafe { query(raw, c"ext_background_effect_manager_v1".as_ptr()) != 0 }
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

    const ALL: &[&str] = &[
        "gtk_snapshot_push_copy",
        "gtk_snapshot_append_paste",
        "gdk_wayland_display_query_registry",
    ];

    #[test]
    fn a_gtk_with_the_functions_on_a_compositor_that_blurs_asks_for_the_blur() {
        assert!(BlurRequest::resolve(found(ALL), |_| true).is_some());
    }

    #[test]
    fn a_compositor_without_background_blur_gets_no_request() {
        assert!(BlurRequest::resolve(found(ALL), |_| false).is_none());
    }

    #[test]
    fn a_gtk_before_4_22_draws_no_blur() {
        assert!(BlurRequest::resolve(found(&[]), |_| true).is_none());
        for missing in ALL {
            let rest: Vec<&str> = ALL.iter().copied().filter(|n| n != missing).collect();
            let rest: &'static [&'static str] = Vec::leak(rest);
            assert!(
                BlurRequest::resolve(found(rest), |_| true).is_none(),
                "{missing}"
            );
        }
    }

    #[test]
    fn the_running_gtk_exports_the_functions_from_4_22() {
        let new_enough = gtk4::check_version(4, 22, 0).is_none();
        assert_eq!(
            BlurRequest::resolve(exported, |_| true).is_some(),
            new_enough
        );
    }
}
