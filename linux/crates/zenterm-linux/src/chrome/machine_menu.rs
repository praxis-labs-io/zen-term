// The right-click menu a machine's tile and its heading share, and the field that edits its display name.

use super::{
    sidebar::MachineFilter,
    state::Effect,
    window::{MenuItem, Window},
};
use crate::machine_appearance::{self, MachineAppearances, default_title};
use gtk4::{gdk, prelude::*};
use std::rc::Rc;

impl Window {
    /// Opens what `open` builds when `widget` is right-clicked.
    pub(super) fn on_right_click(
        self: &Rc<Self>,
        widget: &impl IsA<gtk4::Widget>,
        open: impl Fn(&Rc<Self>, &gtk4::Widget) + 'static,
    ) {
        let menu = gtk4::GestureClick::new();
        menu.set_button(gdk::BUTTON_SECONDARY);
        let weak = Rc::downgrade(self);
        menu.connect_pressed(move |gesture, _, _, _| {
            if let (Some(ui), Some(widget)) = (weak.upgrade(), gesture.widget()) {
                open(&ui, &widget)
            }
        });
        widget.add_controller(menu)
    }

    /// The menu of the machine `filter` picks: New Workspace while it opens one, and Edit Display Name.
    pub(super) fn machine_menu(
        self: &Rc<Self>,
        anchor: &gtk4::Widget,
        filter: &MachineFilter,
    ) -> Option<gtk4::Popover> {
        let id = match filter {
            MachineFilter::All => return None,
            MachineFilter::Local => None,
            MachineFilter::Peer(id) => Some(id.clone()),
        };
        let sections = self.shell.borrow().sections();
        let section = sections.iter().find(|s| s.id() == id.as_deref())?;
        let mut items: Vec<MenuItem> = vec![];
        if section.opens {
            let machine = id.clone();
            items.push((
                "New Workspace".into(),
                Box::new(move |ui: &Rc<Self>| {
                    let opened = ui.shell.borrow_mut().open_workspace(machine.as_deref());
                    ui.apply(opened.map_or_else(Effect::Refused, |()| Effect::Render))
                }),
            ));
        }
        let filter = filter.clone();
        items.push((
            "Edit Display Name".into(),
            Box::new(move |ui: &Rc<Self>| ui.edit_display_name(&filter)),
        ));
        Some(self.menu(anchor, Some(section.name()), items))
    }

    /// Shows the display name field in place of the machine tiles. Its placeholder is the name the machine shows without
    /// one, and an empty field brings that name back. It saves over the file as it stands, so a name another window or
    /// process saved since this one read the file stays.
    pub(super) fn edit_display_name(self: &Rc<Self>, filter: &MachineFilter) {
        let shell = self.shell.borrow();
        let id = match filter {
            MachineFilter::Peer(id) => Some(id.clone()),
            _ => None,
        };
        let Some(section) = shell
            .sections()
            .into_iter()
            .find(|s| s.id() == id.as_deref())
        else {
            return;
        };
        let current = shell.appearances.name(id.as_deref()).to_string();
        let placeholder =
            default_title(section.machine.as_ref().map(|m| m.name.as_str())).to_string();
        let at = shell.tiles().iter().position(|tile| tile.filter == *filter);
        drop(shell);
        let tile = at.and_then(|at| self.tiles.borrow().get(at).cloned());
        let strip = tile.and_then(|tile| tile.ancestor(gtk4::ScrolledWindow::static_type()));
        self.edit_in_place(&current, &placeholder, strip, move |ui, text| {
            let file = machine_appearance::file(&ui.paths.state);
            let mut appearances = MachineAppearances::load(&file);
            appearances.set_name(id.as_deref(), text);
            if let Err(error) = appearances.save(&file) {
                eprintln!("Machine names not saved to {}: {error}", file.display())
            }
            ui.shell.borrow_mut().appearances = appearances;
        });
        if let Some(entry) = self.renaming.borrow().as_ref() {
            entry.update_property(&[gtk4::accessible::Property::Label("Display Name")])
        }
    }
}
