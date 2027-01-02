// A palette row: its chip, title and suffix, the words beside them, and its shortcut or agent state.

use super::palette::{Item, Target, activate};
use crate::chrome::{
    chip, keycap,
    window::{self, Window},
};
use crate::features::{agents::state_mark, sidebar::sidebar, sidebar::sidebar_view::NEST_STEP};
use gtk4::prelude::*;
use std::rc::Rc;
use zenterm_core::tokens::{IconBadgeSize, Spacing};

// `SelectableRowView`'s detail column on the Mac: it ends past this and yields to the title first.
const DETAIL_WIDTH: i32 = 220;

/// The palette's row for `item` at `at` in its list, with `detail` beside its title.
pub fn row(ui: &Rc<Window>, item: &Item, detail: &str, at: usize) -> gtk4::Button {
    let content = gtk4::Box::new(gtk4::Orientation::Horizontal, 0);
    if let Some(icon) = item.icon {
        let badge = chip::new(IconBadgeSize::Small);
        chip::show(&badge, IconBadgeSize::Small, icon);
        badge.set_margin_end(Spacing::S6);
        content.append(&badge)
    }
    let line = gtk4::Box::new(gtk4::Orientation::Horizontal, Spacing::S6);
    line.set_valign(gtk4::Align::Center);
    line.set_baseline_child(0);
    content.set_margin_start(NEST_STEP * item.level.min(sidebar::MAX_INDENT_LEVEL) as i32);
    let title = gtk4::Label::new(Some(&item.title));
    if item.level > 0 {
        title.add_css_class("nested")
    }
    title.set_xalign(0.);
    title.set_ellipsize(gtk4::pango::EllipsizeMode::End);
    title.set_valign(gtk4::Align::Center);
    line.append(&title);
    let suffix = item.suffix();
    if !suffix.is_empty() {
        let label = gtk4::Label::new(Some(&suffix));
        label.add_css_class("suffix");
        label.set_ellipsize(gtk4::pango::EllipsizeMode::End);
        label.set_valign(gtk4::Align::Baseline);
        line.append(&label);
    }
    content.append(&line);
    let spacer = gtk4::Box::new(gtk4::Orientation::Horizontal, 0);
    spacer.set_hexpand(true);
    content.append(&spacer);
    if !detail.is_empty() {
        let label = gtk4::Label::new(Some(detail));
        label.add_css_class("detail");
        label.set_xalign(1.);
        label.set_ellipsize(gtk4::pango::EllipsizeMode::End);
        label.set_margin_start(Spacing::S8);
        window::fit_width(&label, |_| DETAIL_WIDTH);
        content.append(&label);
    }
    if let Some(chord) = &item.shortcut {
        let cap = keycap::keycap(chord);
        cap.set_margin_start(Spacing::S6);
        content.append(&cap);
    }
    if matches!(item.target, Target::Pane(_)) {
        let (slot, dot) = state_mark::state_mark(ui.spin.clone());
        slot.set_margin_start(Spacing::S6);
        state_mark::show_agent(&dot, item.state);
        content.append(&slot);
    }
    let button = window::button(ui, "", &item.title, move |ui| {
        if let Some(session) = ui.palette.session.borrow_mut().as_mut() {
            session.selected = at
        }
        activate(ui)
    });
    button.set_child(Some(&content));
    button.add_css_class("item");
    if item.shortcut.is_some() {
        button.add_css_class("keyed")
    }
    button.set_focusable(false);
    button.set_has_tooltip(false);
    button
}
