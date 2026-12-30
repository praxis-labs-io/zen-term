// The Mac's `Spinner` on Linux: a ring of dots whose lit dot steps round, or a still dot under reduced motion.

use gtk4::{cairo, glib, prelude::*};
use std::{cell::Cell, f64::consts::PI, rc::Rc};
use zenterm_core::tokens::motion::Spinner as Ring;

use super::css::DOT;

/// A spinner drawn in its CSS color. It steps on the frame clock while it is mapped and animations are on, and
/// reads `dark` for the theme its tail fades against.
pub fn spinner(dark: Rc<Cell<bool>>) -> gtk4::DrawingArea {
    let area = gtk4::DrawingArea::new();
    area.add_css_class("spinner");
    let side = Ring::SIZE.ceil() as i32;
    area.set_content_width(side);
    area.set_content_height(side);
    area.set_halign(gtk4::Align::Center);
    area.set_valign(gtk4::Align::Center);
    let step = Rc::new(Cell::new(0));
    let shown = step.clone();
    area.set_draw_func(move |area, cairo, width, height| {
        let still = !animates(area);
        draw(
            cairo,
            area.color(),
            (width, height),
            shown.get(),
            dark.get(),
            still,
        );
    });
    let ticking = Rc::new(Cell::new(None::<gtk4::TickCallbackId>));
    let held = ticking.clone();
    area.connect_map(move |area| {
        if !animates(area) {
            return;
        }
        let step = step.clone();
        let id = area.add_tick_callback(move |area, clock| {
            let now = clock.frame_time() as f64 / 1_000_000.;
            let next = (now * Ring::STEPS_PER_SECOND) as usize % Ring::DOT_COUNT;
            if next != step.replace(next) {
                area.queue_draw()
            }
            glib::ControlFlow::Continue
        });
        if let Some(old) = held.replace(Some(id)) {
            old.remove()
        }
    });
    area.connect_unmap(move |_| {
        if let Some(id) = ticking.take() {
            id.remove()
        }
    });
    area
}

fn animates(area: &gtk4::DrawingArea) -> bool {
    area.settings().is_gtk_enable_animations()
}

fn draw(
    cairo: &cairo::Context,
    color: gtk4::gdk::RGBA,
    (width, height): (i32, i32),
    step: usize,
    dark: bool,
    still: bool,
) {
    let (cx, cy) = (f64::from(width / 2), f64::from(height / 2));
    let (r, g, b) = (
        f64::from(color.red()),
        f64::from(color.green()),
        f64::from(color.blue()),
    );
    if still {
        cairo.set_source_rgba(r, g, b, f64::from(color.alpha()));
        cairo.arc(cx, cy, f64::from(DOT) / 2., 0., 2. * PI);
        let _ = cairo.fill();
        return;
    }
    for index in 0..Ring::DOT_COUNT {
        let angle = PI / 2. - 2. * PI * index as f64 / Ring::DOT_COUNT as f64;
        let alpha = Ring::opacity(step, index, dark) * f64::from(color.alpha());
        cairo.set_source_rgba(r, g, b, alpha);
        let (x, y) = (
            cx + Ring::RING_RADIUS * angle.cos(),
            cy - Ring::RING_RADIUS * angle.sin(),
        );
        cairo.arc(x, y, Ring::DOT_DIAMETER / 2., 0., 2. * PI);
        let _ = cairo.fill();
    }
}
