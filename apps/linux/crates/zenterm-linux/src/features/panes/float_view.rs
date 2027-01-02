// What the window does with the float slot: hiding, docking and closing float panes, and their lifetime.

use super::{
    floats::Ending,
    split_view::{self, SplitView},
};
use crate::chrome::{
    brand::Brand,
    confirm::Subject,
    refusals::OpenFloat,
    state::{Effect, Page, Slot},
    window::Window,
};
use gtk4::{Orientation::Vertical, prelude::*};
use std::rc::Rc;
use zenterm_core::{
    commands::CommandId as C,
    keymap::KeyAction as Action,
    notices::{Notice, NoticeVariant, notice_terminal_failed},
};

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
        let refused = shell.dock(place, pane, rect, true).err();
        drop(shell);
        self.refresh();
        if let Some(refusal) = refused {
            self.dock_refused(refusal.message())
        }
    }

    /// Tells the user the Dock button did not dock, as the Mac's Dock Float toast does.
    pub fn dock_refused(&self, message: String) {
        self.notices.tell(Notice {
            variant: NoticeVariant::Warning,
            title: "Dock Float".into(),
            message,
        })
    }

    /// The float that covers the panes of the tab showing: a tool, Scratch or a float pane.
    pub(crate) fn open_float(&self) -> Option<OpenFloat> {
        let shell = self.shell.borrow();
        if let Some(tool) = shell.tools.shown() {
            let name = shell.tools.live(tool.pane)?.float.title.clone();
            return Some(OpenFloat { pane: false, name });
        }
        let page = shell.page();
        let pane = page.floating?;
        let scratch = page.slot(pane) == Some(Slot::Scratch);
        drop(shell);
        let named = (!scratch).then(|| self.float_row(pane).1).flatten();
        Some(OpenFloat {
            pane: !scratch,
            name: named.unwrap_or_else(|| "Scratch".into()),
        })
    }

    /// Tells the user the terminal of `pane` did not start: a drawer or Scratch runs `close` now, and a pane waits for
    /// its card's Close Pane or Retry.
    pub(crate) fn pane_failed(
        &self,
        pane: i64,
        close: impl Fn() + 'static,
        retry: impl Fn() + 'static,
    ) {
        let shell = self.shell.borrow();
        let slot = shell
            .place_of(pane)
            .and_then(|(space, tab)| shell.spaces[space].pages[&tab].slot(pane));
        drop(shell);
        if let Some(slot) = slot {
            let name = match slot {
                Slot::Bottom => "The bottom drawer",
                Slot::Right => "The right drawer",
                Slot::Scratch => "This tool float",
            };
            self.notices.tell(notice_terminal_failed(Some(name.into())));
            return close();
        }
        self.notices.ask(
            notice_terminal_failed(None),
            ("Close Pane", close),
            ("Retry", retry),
        )
    }

    /// The header's close: a float pane's ends its program, and any other pane's runs Close Pane.
    pub(super) fn close_from_header(self: &Rc<Self>, pane: i64) {
        let float = self.shell.borrow().page().is_float(pane);
        if !float {
            return self.pane_action(pane, Action::Command(C::ClosePane));
        }
        if self.float_refused(pane) || self.asks_to_close(Subject::Pane(pane)) {
            return;
        }
        self.end_float(pane)
    }

    /// Ends the program in float pane `pane` unless its machine is offline.
    pub(crate) fn end_float(self: &Rc<Self>, pane: i64) {
        if self.float_refused(pane) {
            return;
        }
        self.shell.borrow_mut().close_floats(&[pane]);
        self.refresh()
    }

    fn float_refused(self: &Rc<Self>, pane: i64) -> bool {
        let space = self.shell.borrow().place_of(pane).map(|(space, _)| space);
        let gated = crate::features::machines::offline_gate::OfflineAction::CloseFloat;
        let refused = space.and_then(|space| self.shell.borrow().offline_refusal(space, gated));
        let keeps = refused.is_some();
        if let Some(refusal) = refused {
            self.apply(Effect::Refused(refusal))
        }
        keeps
    }

    /// The program at `address` left the front: when an agent ran in its pane, closes the floats it leaves with no
    /// agent above.
    pub fn program_exited(self: &Rc<Self>, address: &str) {
        let pane = self.shell.borrow().pane_at(address);
        let Some(pane) = pane.filter(|&pane| self.live_agents.borrow_mut().exited(pane)) else {
            return;
        };
        self.lineage_keys
            .borrow_mut()
            .refresh(&self.shell.borrow(), |a| self.label(a));
        let ended = self.lineage_keys.borrow().get(pane).cloned();
        if let Some(ended) = ended {
            self.close_floats_without_agents(Ending::Agent(&ended))
        }
    }

    /// The `zen.pane` label zen-server reports for the terminal at `address`.
    pub(crate) fn label(&self, address: &str) -> Option<i64> {
        self.terminals.borrow().label(address)
    }

    /// Closes the floats under the panes that left the shell with the last render, once no open pane carries their key.
    pub(crate) fn close_floats_under_closed_panes(self: &Rc<Self>) {
        let closing = self
            .lineage_keys
            .borrow_mut()
            .settle(&self.shell.borrow(), |a| self.label(a));
        if !closing.is_empty() {
            let ui = self.clone();
            gtk4::glib::idle_add_local_once(move || {
                ui.close_floats_without_agents(Ending::Closed(&closing))
            });
        }
    }

    /// Closes each float pane `ending` leaves with no agent at or above its parent.
    pub fn close_floats_without_agents(self: &Rc<Self>, ending: Ending) {
        let Ok(shell) = self.shell.try_borrow() else {
            return;
        };
        let mut keys = self.lineage_keys.borrow_mut();
        keys.refresh(&shell, |a| self.label(a));
        let still_closed = match ending {
            Ending::Closed(closing) => Some(keys.uncarried(closing.clone())),
            Ending::Agent(_) => None,
        };
        let ending = still_closed.as_ref().map_or(ending, Ending::Closed);
        let attention = self.attention.borrow();
        let live = self.live_agents.borrow();
        let runs = |pane| live.runs(pane) || attention.report(pane).is_some();
        let terminals = self.terminals.borrow();
        let parents = |a: &str| terminals.parent_label(a);
        let gone = shell.floats_without_agents(ending, runs, &keys, parents);
        drop((terminals, live, attention, keys, shell));
        if gone.is_empty() {
            return;
        }
        self.shell.borrow_mut().close_floats(&gone);
        self.refresh()
    }

    /// The brand and title a float pane's Agents row shows: its program's, as its header reads them.
    pub(crate) fn float_row(&self, pane: i64) -> (Brand, Option<String>) {
        let views = self.views.borrow();
        let mut panes = views.values().filter_map(|view| view.panes.get(&pane));
        let shown = panes.next();
        let address = self.shell.borrow().place_of(pane).and_then(|(space, tab)| {
            let shell = self.shell.borrow();
            shell.spaces[space].pages[&tab].terminals[&pane]
                .terminal
                .clone()
        });
        let reported = address.and_then(|a| Some(self.terminals.borrow().get(&a)?.title.clone()));
        let title = reported
            .or_else(|| shown.map(|view| view.title()))
            .filter(|t| !t.is_empty());
        let agent = self.attention.borrow().report(pane).map(|r| r.app.clone());
        let brand = self.brand_of(pane, agent.as_deref());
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
    pub(crate) fn size_unshown(&self, page: &Page, view: &SplitView) {
        let size = view.size();
        if size.width < 1. || size.height < 1. {
            return;
        }
        let card = split_view::float_card(size, split_view::PANE_FLOAT_SHARE);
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
