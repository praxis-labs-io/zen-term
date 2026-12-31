// Puts GTK on its GL renderer, which shows Ghostty's frames directly, without leaving that choice to child processes.
use gtk4::{gdk, glib, gsk, prelude::*};
use std::ffi::OsStr;

const RENDERER_VAR: &str = "GSK_RENDERER";

// GTK's Vulkan renderer copies a GL frame's dmabuf through the CPU, as its modifier is implicit. GL falls back to Vulkan.
const PREFERRED: &str = "gl";

fn override_for(person_set: Option<&OsStr>) -> Option<&'static str> {
    match person_set {
        Some(_) => None,
        None => Some(PREFERRED),
    }
}

/// Initializes GTK. Unless the person chose a renderer, GTK draws with GL, and the variable that chose it is gone
/// from the environment before this returns. Call before any other thread starts.
pub fn init() -> Result<(), glib::BoolError> {
    let Some(renderer) = override_for(std::env::var_os(RENDERER_VAR).as_deref()) else {
        return gtk4::init();
    };
    unsafe { std::env::set_var(RENDERER_VAR, renderer) };
    let chosen = gtk4::init().map(|()| {
        if let Some(display) = gdk::Display::default() {
            let probe = gdk::Surface::new_toplevel(&display);
            if let Some(renderer) = gsk::Renderer::for_surface(&probe) {
                renderer.unrealize();
            }
            probe.destroy();
        }
    });
    unsafe { std::env::remove_var(RENDERER_VAR) };
    chosen
}

#[test]
fn a_renderer_the_person_chose_is_kept() {
    assert_eq!(override_for(Some(OsStr::new("vulkan"))), None);
    assert_eq!(override_for(Some(OsStr::new(""))), None);
    assert_eq!(override_for(None), Some("gl"));
}
