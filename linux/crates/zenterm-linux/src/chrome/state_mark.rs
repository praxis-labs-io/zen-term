// The Mac's `AgentStateGlyph` on Linux: the slot a row's agent state shows in, a dot or a spinner while working.

use super::{
    attention::AgentState,
    spinner::{Look, spinner},
    window::{dot, paint},
};
use gtk4::{Orientation::Horizontal, prelude::*};
use std::{cell::Cell, rc::Rc};

// `AgentStateGlyph.size` on the Mac.
pub const SLOT: (i32, i32) = (14, 16);

/// A state slot and the dot in it, showing nothing until `show` gives it a state.
pub fn state_mark(look: Rc<Cell<Look>>) -> (gtk4::Box, gtk4::Box) {
    let slot = gtk4::Box::new(Horizontal, 0);
    slot.set_size_request(SLOT.0, SLOT.1);
    slot.set_halign(gtk4::Align::End);
    slot.set_valign(gtk4::Align::Center);
    let dot = dot();
    let spinning = spinner(look);
    spinning.add_css_class("working");
    spinning.set_visible(false);
    for mark in [dot.upcast_ref::<gtk4::Widget>(), spinning.upcast_ref()] {
        mark.set_halign(gtk4::Align::Center);
        mark.set_hexpand(true);
        slot.append(mark);
    }
    (slot, dot)
}

/// Shows `state` in the slot `dot` sits in: a spinner while working, else the dot in its role.
pub fn show(dot: &gtk4::Box, state: AgentState) {
    paint(dot, state);
    let working = state == AgentState::Working;
    if let Some(spinning) = dot.next_sibling() {
        spinning.set_visible(working);
        dot.set_visible(dot.is_visible() && !working)
    }
}
