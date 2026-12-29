// What the window does with the float slot: hiding, docking and closing float panes, and their lifetime.

use super::{
    brand::{self, Brand},
    floats::TokenOn,
    split_view::{self, SplitView},
    state::{Page, Slot},
    window::Window,
};
use gtk4::{Orientation::Vertical, prelude::*};
use std::{collections::HashSet, rc::Rc};
use zenterm_core::{commands::CommandId as C, keymap::KeyAction as Action};

// The Mac's `SidebarAgentItem.unnamedProcess`, for a float whose program has set no title.
const UNNAMED: &str = "process";

impl Window {
    /// Hides pane `pane` when the float slot of the tab showing holds it.
    pub fn hide_float(self: &Rc<Self>, pane: i64) {
        let mut shell = self.shell.borrow_mut();
        let page = shell.page_mut();
        if page.floating != Some(pane) {
            return;
        }
        page.hide(pane);
        drop(shell);
        self.refresh()
    }

    /// Hides whatever the float slot of the tab showing holds.
    pub fn hide_floating(self: &Rc<Self>) {
        let floating = self.shell.borrow().page().floating;
        if let Some(pane) = floating {
            self.hide_float(pane)
        }
    }

    /// An Agents row's click: hides the float it shows, else jumps to its pane.
    pub fn toggle_row(self: &Rc<Self>, pane: i64) {
        let shell = self.shell.borrow();
        let shown = shell.page().is_float(pane) && shell.page().floating == Some(pane);
        drop(shell);
        if shown {
            self.hide_float(pane)
        } else {
            self.reveal(pane)
        }
    }

    /// The Dock button: turns float pane `pane` into a tiled pane of its tab.
    pub fn dock(self: &Rc<Self>, pane: i64) {
        if self.host.dock(pane) {
            return;
        }
        let rect = self.rect();
        let mut shell = self.shell.borrow_mut();
        let Some(place) = shell.place_of(pane) else {
            return;
        };
        if let Err(refusal) = shell.dock(place, pane, rect, true) {
            eprintln!("pane {pane} did not dock: {refusal:?}")
        }
        drop(shell);
        self.refresh()
    }

    /// The header's close: a float pane's ends its program, and any other pane's runs Close Pane.
    pub(super) fn close_from_header(self: &Rc<Self>, pane: i64) {
        let float = self.shell.borrow().page().is_float(pane);
        if !float {
            return self.pane_action(pane, Action::Command(C::ClosePane));
        }
        self.shell.borrow_mut().close_floats(&[pane]);
        self.refresh()
    }

    /// Closes each float pane left with no agent at or above its parent. With `closing`, the panes that just closed
    /// by token, only the floats whose climb reaches one of them.
    pub fn close_floats_without_agents(self: &Rc<Self>, closing: Option<&HashSet<TokenOn>>) {
        let Ok(shell) = self.shell.try_borrow() else {
            return;
        };
        let attention = self.attention.borrow();
        let gone = shell.floats_without_agents(closing, |pane| attention.report(pane).is_some());
        drop((attention, shell));
        if gone.is_empty() {
            return;
        }
        self.shell.borrow_mut().close_floats(&gone);
        self.refresh()
    }

    /// The brand and title a float pane's Agents row shows: its program's, as its header reads them.
    pub(super) fn float_row(&self, pane: i64) -> (Brand, Option<String>) {
        let views = self.views.borrow();
        let mut panes = views.values().filter_map(|view| view.panes.get(&pane));
        let shown = panes.next();
        let title = shown.map(|view| view.title()).filter(|t| !t.is_empty());
        let brand = shown.map_or(brand::SHELL, |view| view.brand(None));
        (brand, Some(title.unwrap_or_else(|| UNNAMED.to_string())))
    }

    /// Sizes the hidden float-slot panes of the tab showing to its view's size now.
    pub(super) fn size_unshown_now(&self) {
        let shell = self.shell.borrow();
        let views = self.views.borrow();
        if let Some(view) = views.get(&shell.space().active()) {
            self.size_unshown(shell.page(), view)
        }
    }

    /// Sizes each hidden pane of the float slot to the card it will show on, so its terminal runs at that size.
    pub(super) fn size_unshown(&self, page: &Page, view: &SplitView) {
        let size = view.size();
        if size.width < 1. || size.height < 1. {
            return;
        }
        let card = split_view::float_card(size);
        let scratch = page.panels[Slot::Scratch as usize];
        for id in page.float_panes().chain(scratch) {
            let Some(pane) = view.panes.get(&id).filter(|_| !page.visible(id)) else {
                continue;
            };
            let width = card.width.round() as i32;
            let header = if pane.header.is_visible() {
                pane.header.measure(Vertical, width).1
            } else {
                0
            };
            let height = card.height.round() as i32 - header;
            self.host.attach_unshown(id, width, height)
        }
    }
}
