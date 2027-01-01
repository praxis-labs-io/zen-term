// Puts GTK on its GL renderer, which shows Ghostty's frames directly, unless the person chose a renderer.
use gtk4::{gdk, glib::gobject_ffi, prelude::*};
use std::ffi::CStr;

// GTK reads this display key before GSK_RENDERER, in every version from 4.14, so no child inherits the choice.
const RENDERER_KEY: &CStr = c"gsk-renderer";

// GTK's Vulkan renderer copies a GL frame's dmabuf through the CPU, as its modifier is implicit. Until 4.18, "gl"
// names GTK's old GL renderer and "ngl" the current one. If GL fails, GTK goes on to its default.
fn gl_renderer(gtk_minor: u32) -> &'static CStr {
    if gtk_minor <= 18 { c"ngl" } else { c"gl" }
}

fn choice(person_chose: bool, gtk_minor: u32) -> Option<&'static CStr> {
    (!person_chose).then(|| gl_renderer(gtk_minor))
}

/// Has GTK draw `display`'s windows with its GL renderer, unless GSK_RENDERER is set. Call before its first window.
pub fn prefer_gl(display: &gdk::Display) {
    let Some(name) = choice(
        std::env::var_os("GSK_RENDERER").is_some(),
        gtk4::minor_version(),
    ) else {
        return;
    };
    unsafe {
        gobject_ffi::g_object_set_data(
            display.as_ptr().cast(),
            RENDERER_KEY.as_ptr(),
            name.as_ptr().cast_mut().cast(),
        );
    }
}

#[test]
fn a_renderer_the_person_chose_is_kept() {
    assert_eq!(choice(true, 24), None);
    assert_eq!(choice(false, 14), Some(c"ngl"));
    assert_eq!(choice(false, 16), Some(c"ngl"));
    assert_eq!(choice(false, 18), Some(c"ngl"));
    assert_eq!(choice(false, 24), Some(c"gl"));
}
