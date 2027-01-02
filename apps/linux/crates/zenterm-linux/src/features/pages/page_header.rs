// A page's part of its pane header: Back and Reload, and the address that turns into a field to change it.

use super::{
    page_header_layout::{HeaderParts, PageHeaderLayout},
    page_surface::PageSurface,
};
use crate::chrome::{
    css::IconButtonSize,
    window::{Window, icon_button},
};
use gtk4::{gdk, glib, prelude::*};
use std::{
    cell::{Cell, RefCell},
    rc::Rc,
};
use zenterm_core::pages::{AddressBadge, AddressGlyph, AddressLabel, file_label, site_label};

pub struct PageHeader {
    pub back: gtk4::Button,
    pub reload: gtk4::Button,
    glyph: gtk4::Image,
    badge: gtk4::Label,
    entry: gtk4::Entry,
    pill: gtk4::Box,
    layout: RefCell<Option<PageHeaderLayout>>,
    editing: Cell<bool>,
    workspace: RefCell<Option<String>>,
}

impl PageHeader {
    /// Back and Reload for pane `id`'s `page`, and the address pill that takes `path`'s place in `header` and opens a
    /// field to change it.
    pub fn new(
        ui: &Rc<Window>,
        id: i64,
        page: &Rc<PageSurface>,
        header: &gtk4::Box,
        path: &gtk4::Label,
    ) -> Rc<Self> {
        let history = |icon, tip, act: fn(&Rc<PageSurface>)| {
            let page = Rc::downgrade(page);
            icon_button(
                ui,
                IconButtonSize::Xs,
                icon,
                tip,
                |_| None,
                move |ui| {
                    if let Some(page) = page.upgrade() {
                        ui.focus(id);
                        act(&page)
                    }
                },
            )
        };
        let back = history("zen-back-symbolic", "Back", |page| _ = page.back());
        let reload = history("zen-reload-symbolic", "Reload", PageSurface::reload);
        let glyph = gtk4::Image::new();
        glyph.add_css_class("glyph");
        let badge = gtk4::Label::new(None);
        badge.add_css_class("badge");
        let entry = gtk4::Entry::new();
        entry.add_css_class("address");
        entry.set_hexpand(true);
        entry.set_visible(false);
        path.set_ellipsize(gtk4::pango::EllipsizeMode::End);
        path.add_css_class("address");
        let pill = gtk4::Box::new(gtk4::Orientation::Horizontal, 0);
        pill.add_css_class("pill");
        header.insert_child_after(&pill, Some(path));
        header.remove(path);
        for part in [
            glyph.upcast_ref::<gtk4::Widget>(),
            path.upcast_ref(),
            badge.upcast_ref(),
            entry.upcast_ref(),
        ] {
            pill.append(part)
        }
        let shown = Rc::new(Self {
            back,
            reload,
            glyph,
            badge,
            entry,
            pill,
            layout: RefCell::default(),
            editing: Cell::new(false),
            workspace: RefCell::default(),
        });
        shown.listen(ui, id, page, path);
        shown
    }

    /// Lays out `header` by the core's row rule: it takes the controls out of `actions` so each can drop out, and
    /// every child but the chip, `name`, the pill and the controls takes no room.
    pub fn arrange(
        &self,
        header: &gtk4::Box,
        chip: &gtk4::Widget,
        name: &gtk4::Label,
        path: &gtk4::Label,
        actions: &gtk4::Box,
        close: &gtk4::Widget,
    ) {
        let controls: Vec<gtk4::Widget> =
            std::iter::successors(actions.first_child(), |child| child.next_sibling()).collect();
        header.remove(actions);
        for control in &controls {
            actions.remove(control);
            header.append(control);
        }
        let layout = PageHeaderLayout::new(HeaderParts {
            chip: chip.clone(),
            name: name.clone(),
            pill: self.pill.clone().upcast(),
            text: path.clone(),
            controls,
            close: close.clone(),
        });
        header.set_layout_manager(Some(layout.clone()));
        self.layout.replace(Some(layout));
    }

    pub fn editing(&self) -> bool {
        self.editing.get()
    }

    pub fn grab_focus(&self) {
        self.entry.grab_focus();
    }

    /// Opens the address field on the page's whole address, selected.
    pub fn edit(&self, page: &PageSurface, path: &gtk4::Label) {
        self.editing.set(true);
        self.pill.add_css_class("editing");
        for rest in [
            self.glyph.upcast_ref::<gtk4::Widget>(),
            path.upcast_ref(),
            self.badge.upcast_ref(),
        ] {
            rest.set_visible(false)
        }
        self.entry.set_text(&page.url().unwrap_or_default());
        self.entry.set_visible(true);
        self.entry.grab_focus();
        self.entry.select_region(0, -1);
    }

    fn end(&self, page: &PageSurface, path: &gtk4::Label) {
        if !self.editing.replace(false) {
            return;
        }
        self.pill.remove_css_class("editing");
        self.entry.set_visible(false);
        path.set_visible(true);
        self.refresh(page, None, path);
        page.grab_focus();
    }

    /// Shows the page's address at rest, as the Mac's `PaneHeader` does, and its title on `name` when it says more
    /// than the address.
    pub fn refresh(&self, page: &PageSurface, name: Option<&gtk4::Label>, path: &gtk4::Label) {
        self.back.set_visible(page.can_go_back());
        let url = page.url();
        let file = url.as_deref().and_then(local_file);
        let workspace = self.workspace.borrow().clone();
        let label = match &file {
            Some(file) => file_label(file, workspace, &glib::home_dir().to_string_lossy()),
            None => url.as_deref().map(address_label).unwrap_or_default(),
        };
        if let Some(name) = name {
            let title = page.title();
            let host = url.as_deref().and_then(host_of);
            let repeats = match file {
                Some(_) => title.starts_with(&label.name),
                None => title == label.name || Some(&title) == host.as_ref(),
            };
            name.set_text(if repeats { "" } else { &title });
        }
        if self.editing.get() {
            return;
        }
        match self.layout.borrow().as_ref() {
            Some(layout) => layout.show(label.clone()),
            None => path.set_text(&label.shown()),
        }
        path.set_tooltip_text(
            Some(&label.full)
                .filter(|full| !full.is_empty())
                .map(|s| s.as_str()),
        );
        let glyph = label.glyph.map(|glyph| match glyph {
            AddressGlyph::Secure => "zen-symbol-lock-symbolic",
            AddressGlyph::Loopback => "zen-machine-server-symbolic",
        });
        self.glyph.set_icon_name(glyph);
        self.glyph.set_visible(glyph.is_some());
        let badge = label.badge.map(|badge| AddressBadge::word(&badge));
        self.badge.set_text(badge.as_deref().unwrap_or_default());
        self.badge.set_visible(badge.is_some());
    }

    /// Names files under `folder`, the folder of the workspace that holds the page, by their place in it. Answers
    /// whether the folder changed.
    pub fn set_workspace(&self, folder: &str) -> bool {
        let old = self.workspace.replace(Some(folder.to_string()));
        old.as_deref() != Some(folder)
    }

    fn listen(
        self: &Rc<Self>,
        ui: &Rc<Window>,
        id: i64,
        page: &Rc<PageSurface>,
        path: &gtk4::Label,
    ) {
        let click = gtk4::GestureClick::new();
        let (weak, surface, at) = (Rc::downgrade(self), Rc::downgrade(page), path.downgrade());
        let window = Rc::downgrade(ui);
        click.connect_released(move |_, _, _, _| {
            if let (Some(header), Some(page), Some(path), Some(ui)) = (
                weak.upgrade(),
                surface.upgrade(),
                at.upgrade(),
                window.upgrade(),
            ) {
                ui.focus(id);
                header.edit(&page, &path)
            }
        });
        self.pill.add_controller(click);
        let (weak, surface, at) = (Rc::downgrade(self), Rc::downgrade(page), path.downgrade());
        self.entry.connect_activate(move |entry| {
            let (Some(header), Some(page), Some(path)) =
                (weak.upgrade(), surface.upgrade(), at.upgrade())
            else {
                return;
            };
            match page.load(&entry.text()) {
                Ok(()) => header.end(&page, &path),
                Err(why) => entry.set_tooltip_text(Some(&why)),
            }
        });
        let keys = gtk4::EventControllerKey::new();
        let (weak, surface, at) = (Rc::downgrade(self), Rc::downgrade(page), path.downgrade());
        keys.connect_key_pressed(move |_, key, _, _| {
            if key != gdk::Key::Escape {
                return glib::Propagation::Proceed;
            }
            if let (Some(header), Some(page), Some(path)) =
                (weak.upgrade(), surface.upgrade(), at.upgrade())
            {
                header.end(&page, &path)
            }
            glib::Propagation::Stop
        });
        self.entry.add_controller(keys);
        let left = gtk4::EventControllerFocus::new();
        let (weak, surface, at) = (Rc::downgrade(self), Rc::downgrade(page), path.downgrade());
        left.connect_leave(move |left| {
            let (Some(header), Some(page), Some(path)) =
                (weak.upgrade(), surface.upgrade(), at.upgrade())
            else {
                return;
            };
            let window = left
                .widget()
                .and_then(|entry| entry.root())
                .and_downcast::<gtk4::Window>();
            if window.is_some_and(|window| !window.is_active()) {
                return;
            }
            if header.editing() {
                header.editing.set(false);
                header.pill.remove_css_class("editing");
                header.entry.set_visible(false);
                path.set_visible(true);
                header.refresh(&page, None, &path)
            }
        });
        self.entry.add_controller(left);
    }
}

fn local_file(address: &str) -> Option<String> {
    let (path, _) = glib::filename_from_uri(address).ok()?;
    Some(path.to_string_lossy().into_owned())
}

fn host_of(address: &str) -> Option<String> {
    let uri = glib::Uri::parse(address, glib::UriFlags::NONE).ok()?;
    uri.host().map(String::from)
}

/// How `address` reads at rest, from the parts GLib's URL parser reads in it.
pub fn address_label(address: &str) -> AddressLabel {
    let Ok(uri) = glib::Uri::parse(address, glib::UriFlags::NONE) else {
        return site_label(address, "", None, None);
    };
    let port = (uri.port() > 0).then(|| i64::from(uri.port()));
    site_label(address, &uri.scheme(), uri.host().map(String::from), port)
}
