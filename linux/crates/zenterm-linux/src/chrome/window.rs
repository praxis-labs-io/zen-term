use super::{
    attention::{AgentState, AttentionTracker, Change, Signal, Update},
    css,
    dnd::{self, Payload},
    notify::{DesktopNotifier, NotificationSink, Recorder},
    pane_view::{PaneHost, Preview},
    split_view::SplitView,
    state::{Effect, Shell, Slot},
    store::{self, LayoutStore, LocalStore},
};
use gtk4::{
    Orientation::{Horizontal, Vertical},
    gdk, glib,
    prelude::*,
};
use std::{
    cell::{Cell, RefCell},
    collections::HashMap,
    rc::Rc,
};
use zenterm_core::{
    commands::CommandId as C,
    config::TabBarPosition,
    keymap::{KeyAction as Action, KeyChord, Modifiers, SCRATCH_FLOAT_ID},
    layout::LayoutDocument,
    panes::PaneRect,
    theme::{TerminalTheme, ZEN_INK_NAME, ZEN_PAPER_NAME},
    xdg::XdgPaths,
};

pub struct Window {
    window: glib::WeakRef<gtk4::ApplicationWindow>,
    pub shell: RefCell<Shell>,
    pub views: RefCell<HashMap<i64, SplitView>>,
    pub host: Box<dyn PaneHost>,
    /// `None` when the host keeps the layout itself.
    pub kept: Option<Kept>,
    pub paths: XdgPaths,
    stack: gtk4::Stack,
    root: gtk4::Box,
    sidebar: gtk4::Box,
    pub(super) rows: RefCell<Vec<gtk4::Button>>,
    pub(super) renaming: RefCell<Option<gtk4::Entry>>,
    body: gtk4::Box,
    tools: gtk4::Box,
    provider: gtk4::CssProvider,
    scope: String,
    pub attention: RefCell<AttentionTracker>,
    pub drag: Cell<Option<Payload>>,
    pub(super) bar: gtk4::Box,
    notifier: Rc<dyn NotificationSink>,
    dots: RefCell<Vec<(Scope, gtk4::Box)>>,
    seen_tab: Cell<Option<i64>>,
}

/// Where a window that saves on close keeps its layout, and the layout it opened with.
pub struct Kept {
    pub store: std::sync::Arc<dyn LayoutStore + Send + Sync>,
    pub base: LayoutDocument,
}

#[derive(Clone, Copy)]
enum Scope {
    Workspace(usize),
    Tab(i64),
}

pub fn dot() -> gtk4::Box {
    let dot = gtk4::Box::new(Horizontal, 0);
    dot.add_css_class("dot");
    dot.set_valign(gtk4::Align::Center);
    dot.set_visible(false);
    dot
}
fn paint(dot: &gtk4::Box, state: AgentState) {
    for role in AgentState::ROLES {
        dot.remove_css_class(role)
    }
    if let Some(role) = state.role() {
        dot.add_css_class(role)
    }
    dot.set_visible(state.role().is_some())
}
fn marked(button: &gtk4::Button, text: &str) -> gtk4::Box {
    let row = gtk4::Box::new(Horizontal, 6);
    let dot = dot();
    row.append(&dot);
    row.append(&gtk4::Label::new(Some(text)));
    button.set_child(Some(&row));
    dot
}
fn register_icons(display: &gdk::Display) {
    static RESOURCE: std::sync::Once = std::sync::Once::new();
    RESOURCE.call_once(|| {
        let bytes = include_bytes!(concat!(env!("OUT_DIR"), "/icons.gresource"));
        let resource = gtk4::gio::Resource::from_data(&glib::Bytes::from_static(bytes))
            .expect("bundled icons");
        gtk4::gio::resources_register(&resource);
    });
    let theme = gtk4::IconTheme::for_display(display);
    if !theme.resource_path().iter().any(|p| p == ICONS) {
        theme.add_resource_path(ICONS)
    }
}
const ICONS: &str = "/dev/zenterm/icons";

pub fn button(
    ui: &Rc<Window>,
    label: &str,
    tip: &str,
    action: impl Fn(&Rc<Window>) + 'static,
) -> gtk4::Button {
    let b = gtk4::Button::with_label(label);
    b.set_tooltip_text(Some(tip));
    b.set_focus_on_click(false);
    let weak = Rc::downgrade(ui);
    b.connect_clicked(move |_| {
        if let Some(ui) = weak.upgrade() {
            action(&ui)
        }
    });
    b
}
pub fn icon_button(
    ui: &Rc<Window>,
    icon: &str,
    tip: &str,
    action: impl Fn(&Rc<Window>) + 'static,
) -> gtk4::Button {
    let b = button(ui, "", tip, action);
    b.set_icon_name(icon);
    b.add_css_class("icon");
    b
}
fn clear(row: &gtk4::Box) {
    while let Some(child) = row.first_child() {
        row.remove(&child)
    }
}
fn scroll(child: &gtk4::Box, horizontal: bool) -> gtk4::ScrolledWindow {
    use gtk4::PolicyType::{Automatic, Never};
    gtk4::ScrolledWindow::builder()
        .child(child)
        .hexpand(horizontal)
        .vexpand(!horizontal)
        .hscrollbar_policy(if horizontal { Automatic } else { Never })
        .vscrollbar_policy(if horizontal { Never } else { Automatic })
        .build()
}

impl Window {
    pub fn open(
        app: &gtk4::Application,
        smoke: Option<String>,
        success: Rc<Cell<bool>>,
    ) -> Result<(), String> {
        let mut paths = store::paths();
        if smoke.is_some() {
            paths.state = glib::mkdtemp(std::env::temp_dir().join("zenterm-smoke-XXXXXX"))
                .ok_or("Cannot create smoke folder")?;
            paths.config = paths.state.join("config");
        }
        let store = std::sync::Arc::new(LocalStore(paths.state.clone()));
        let recorder = smoke.is_some().then(|| Rc::new(Recorder::default()));
        let base = store.initial(app.windows().is_empty());
        let shell = Shell::load(
            base.clone(),
            glib::home_dir().to_string_lossy().into_owned(),
        );
        let kept = Some(Kept { store, base });
        let ui = Self::build(app, Box::new(Preview), kept, shell, paths, recorder.clone())?;
        if let (Some(path), Some(recorder)) = (smoke, recorder) {
            super::smoke::start(ui.clone(), ui.window(), path, recorder, success);
            return Ok(());
        }
        success.set(true);
        ui.end_on_close();
        Ok(())
    }
    /// Opens a window on `shell` whose panes `host` mounts. The host keeps the layout: it hears each change in
    /// `rendered` and the close in `closing`.
    pub fn open_with(
        app: &gtk4::Application,
        host: Box<dyn PaneHost>,
        shell: Shell,
        paths: XdgPaths,
    ) -> Result<Rc<Self>, String> {
        let ui = Self::build(app, host, None, shell, paths, None)?;
        ui.end_on_close();
        Ok(ui)
    }
    fn build(
        app: &gtk4::Application,
        host: Box<dyn PaneHost>,
        kept: Option<Kept>,
        shell: Shell,
        paths: XdgPaths,
        recorder: Option<Rc<Recorder>>,
    ) -> Result<Rc<Self>, String> {
        let window = gtk4::ApplicationWindow::builder()
            .application(app)
            .title("ZenTerm")
            .default_width(1100)
            .default_height(720)
            .build();
        let scope = format!("zen-{}", glib::uuid_string_random());
        window.add_css_class(&scope);
        let provider = gtk4::CssProvider::new();
        let display = gtk4::prelude::WidgetExt::display(&window);
        gtk4::style_context_add_provider_for_display(
            &display,
            &provider,
            gtk4::STYLE_PROVIDER_PRIORITY_APPLICATION,
        );
        register_icons(&display);
        let root = gtk4::Box::new(Horizontal, 0);
        for set in [
            gtk4::Box::set_margin_top,
            gtk4::Box::set_margin_bottom,
            gtk4::Box::set_margin_start,
            gtk4::Box::set_margin_end,
        ] {
            set(&root, css::WINDOW_GUTTER)
        }
        window.set_child(Some(&root));
        let sidebar = gtk4::Box::new(Vertical, 2);
        sidebar.add_css_class("rail");
        sidebar.set_width_request(css::SIDEBAR_WIDTH);
        sidebar.set_hexpand(false);
        root.append(&sidebar);
        let body = gtk4::Box::new(Vertical, 0);
        root.append(&body);
        let stack = gtk4::Stack::new();
        stack.set_hhomogeneous(false);
        stack.set_vhomogeneous(false);
        stack.set_hexpand(true);
        stack.set_vexpand(true);
        body.append(&stack);
        let tools = gtk4::Box::new(Horizontal, 2);
        tools.add_css_class("bar");
        body.append(&tools);
        let bar = gtk4::Box::new(Horizontal, 2);
        let ui = Rc::new_cyclic(|weak: &std::rc::Weak<Self>| Self {
            window: window.downgrade(),
            shell: RefCell::new(shell),
            views: RefCell::new(HashMap::new()),
            host,
            kept,
            paths,
            stack,
            root,
            sidebar,
            rows: RefCell::default(),
            renaming: RefCell::default(),
            bar,
            body,
            tools,
            provider,
            scope,
            attention: RefCell::default(),
            drag: Cell::new(None),
            notifier: match &recorder {
                Some(recorder) => recorder.clone(),
                None => {
                    let weak = weak.clone();
                    Rc::new(DesktopNotifier::new(app.upcast_ref(), move |pane| {
                        if let Some(ui) = weak.upgrade() {
                            ui.reveal(pane)
                        }
                    }))
                }
            },
            dots: RefCell::default(),
            seen_tab: Cell::new(None),
        });
        let weak = Rc::downgrade(&ui);
        window.connect_is_active_notify(move |_| {
            if let Some(ui) = weak.upgrade() {
                ui.see()
            }
        });
        ui.toolbar();
        ui.keys(&window);
        ui.reload();
        ui.render()?;
        window.present();
        ui.grab();
        Ok(ui)
    }
    fn end_on_close(self: &Rc<Self>) {
        let ui = self.clone();
        let display = gtk4::prelude::WidgetExt::display(&self.window());
        self.window().connect_close_request(move |_| {
            gtk4::style_context_remove_provider_for_display(&display, &ui.provider);
            for pane in ui.attention.borrow_mut().retain(|_| false) {
                ui.notifier.close(pane)
            }
            let hold = ui.window().application().unwrap().hold();
            ui.host.closing(&ui.shell.borrow(), hold);
            let Some(kept) = &ui.kept else {
                return glib::Propagation::Proceed;
            };
            let doc = ui.shell.borrow().snapshot();
            let base = kept.base.clone();
            let store = kept.store.clone();
            let hold = ui.window().application().unwrap().hold();
            glib::spawn_future_local(async move {
                let _hold = hold;
                match gtk4::gio::spawn_blocking(move || store.save(&base, &doc)).await {
                    Ok(Ok(_)) => (),
                    other => eprintln!("Layout save failed: {other:?}"),
                }
            });
            glib::Propagation::Proceed
        });
    }
    pub fn present(&self) {
        self.window().present()
    }
    fn window(&self) -> gtk4::ApplicationWindow {
        self.window.upgrade().unwrap()
    }
    fn reload(&self) {
        match store::settings(&self.paths) {
            Ok((config, theme)) => self.shell.borrow_mut().configure(config, theme),
            Err(e) => eprintln!("Config: {e}"),
        };
        self.style()
    }
    fn style(&self) {
        let shell = self.shell.borrow();
        self.provider
            .load_from_string(&css::stylesheet(&shell.theme, &shell.config, &self.scope));
        let gap = shell.config.pane_gap as i32;
        self.root.set_spacing(gap);
        self.body.set_spacing(gap);
        self.body.reorder_child_after(
            &self.tools,
            if shell.config.tab_bar_position == TabBarPosition::Top {
                None
            } else {
                Some(&self.stack)
            },
        );
    }
    pub fn theme(&self, name: &str) {
        if let Some(theme) = TerminalTheme::embedded(name) {
            let mut shell = self.shell.borrow_mut();
            let mut config = shell.config.clone();
            config.theme = Some(name.into());
            shell.configure(config, theme);
        }
        self.style()
    }
    fn command(self: &Rc<Self>, label: &str, tip: &str, cmd: C) -> gtk4::Button {
        button(self, label, tip, move |ui| ui.run(Action::Command(cmd)))
    }
    fn icon_command(self: &Rc<Self>, icon: &str, tip: &str, cmd: C) -> gtk4::Button {
        icon_button(self, icon, tip, move |ui| ui.run(Action::Command(cmd)))
    }
    fn toolbar(self: &Rc<Self>) {
        self.tools.append(&self.icon_command(
            "zen-sidebar-symbolic",
            "Toggle sidebar",
            C::ToggleSidebar,
        ));
        self.tools.append(&scroll(&self.bar, true));
        dnd::bar_target(self, &self.bar);
        for (icon, tip, cmd) in [
            ("zen-plus-symbolic", "New tab", C::NewTab),
            (
                "zen-drawer-bottom-symbolic",
                "Toggle bottom drawer",
                C::ToggleBottomDrawer,
            ),
            (
                "zen-drawer-right-symbolic",
                "Toggle right drawer",
                C::ToggleRightDrawer,
            ),
        ] {
            self.tools.append(&self.icon_command(icon, tip, cmd));
        }
        self.tools.append(&icon_button(
            self,
            "zen-float-symbolic",
            "Toggle Scratch",
            |ui| ui.toggle(Slot::Scratch),
        ));
        self.tools.append(&self.icon_command(
            "zen-more-symbolic",
            "Commands",
            C::ToggleCommandPalette,
        ));
    }
    pub(super) fn workspace_menu(
        self: &Rc<Self>,
        row: &gtk4::Button,
        index: usize,
    ) -> gtk4::Popover {
        let list = gtk4::Box::new(Vertical, 0);
        let menu = gtk4::Popover::new();
        menu.set_has_arrow(false);
        menu.set_child(Some(&list));
        menu.set_parent(row);
        for (label, cmd) in [
            ("Rename Workspace", C::RenameWorkspace),
            ("Close Workspace", C::CloseWorkspace),
        ] {
            let weak = menu.downgrade();
            let item = button(self, label, label, move |ui| {
                if let Some(m) = weak.upgrade() {
                    m.popdown()
                }
                ui.shell.borrow_mut().selected = index;
                ui.refresh();
                ui.run(Action::Command(cmd))
            });
            item.set_halign(gtk4::Align::Fill);
            if let Some(text) = item.child().and_downcast::<gtk4::Label>() {
                text.set_xalign(0.)
            }
            list.append(&item);
        }
        menu.connect_closed(|m| m.unparent());
        menu.popup();
        menu
    }
    fn palette(self: &Rc<Self>) {
        let list = gtk4::Box::new(Vertical, 2);
        for (label, cmd) in [
            ("Rename Tab", C::RenameTab),
            ("Move Tab Left", C::MoveTabLeft),
            ("Move Tab Right", C::MoveTabRight),
            ("Close Tab", C::CloseTab),
            ("Split Vertically", C::SplitVertical),
            ("Split Horizontally", C::SplitHorizontal),
            ("Equalize Panes", C::EqualizeAllPanes),
            ("Flip Vertically", C::FlipVertical),
            ("Flip Horizontally", C::FlipHorizontal),
            ("Focus Mode", C::ToggleFocusMode),
            ("Reload Config", C::ReloadConfig),
        ] {
            list.append(&self.command(label, label, cmd))
        }
        list.append(&button(self, "Pane Headers", "Toggle pane headers", |ui| {
            let mut s = ui.shell.borrow_mut();
            s.config.pane_headers = !s.config.pane_headers;
            drop(s);
            ui.refresh()
        }));
        for (name, key) in [("Zen Ink", ZEN_INK_NAME), ("Zen Paper", ZEN_PAPER_NAME)] {
            list.append(&button(self, name, name, move |ui| ui.theme(key)))
        }
        let menu = gtk4::Popover::new();
        let area = scroll(&list, false);
        area.set_min_content_height(300);
        menu.set_child(Some(&area));
        menu.set_parent(&self.tools.last_child().unwrap());
        let mut child = list.first_child();
        while let Some(row) = child {
            child = row.next_sibling();
            let weak = menu.downgrade();
            row.downcast::<gtk4::Button>()
                .unwrap()
                .connect_clicked(move |_| {
                    if let Some(m) = weak.upgrade() {
                        m.popdown()
                    }
                });
        }
        menu.connect_closed(|m| m.unparent());
        menu.popup();
    }
    fn cancel_rename(&self) {
        if let Some(entry) = self.renaming.take() {
            entry.unparent();
        }
    }
    fn rename(self: &Rc<Self>, workspace: bool) {
        self.cancel_rename();
        let entry = gtk4::Entry::new();
        let shell = self.shell.borrow();
        let current = if workspace {
            shell.space().workspace.pinned_name.as_ref()
        } else {
            shell.page().tab.name.as_ref()
        };
        if let Some(name) = current {
            entry.set_text(name);
            entry.select_region(0, -1)
        }
        let row = (workspace && shell.sidebar)
            .then(|| self.rows.borrow().get(shell.selected).cloned())
            .flatten();
        drop(shell);
        entry.set_placeholder_text(Some(if workspace {
            "Workspace name"
        } else {
            "Tab name"
        }));
        match row.and_then(|row| Some((row.parent().and_downcast::<gtk4::Box>()?, row))) {
            Some((list, row)) => {
                list.insert_child_after(&entry, Some(&row));
                row.set_visible(false)
            }
            None => self.tools.prepend(&entry),
        }
        self.renaming.replace(Some(entry.clone()));
        entry.grab_focus();
        let weak = Rc::downgrade(self);
        entry.connect_activate(move |entry| {
            if let Some(ui) = weak.upgrade() {
                ui.shell.borrow_mut().rename(workspace, &entry.text());
                ui.refresh()
            }
        });
        let controller = gtk4::EventControllerKey::new();
        let weak = Rc::downgrade(self);
        controller.connect_key_pressed(move |_, key, _, _| {
            if key == gdk::Key::Escape
                && let Some(ui) = weak.upgrade()
            {
                ui.refresh();
                return glib::Propagation::Stop;
            }
            glib::Propagation::Proceed
        });
        entry.add_controller(controller)
    }
    fn nav(self: &Rc<Self>, s: &Shell) {
        self.sidebar.set_visible(s.sidebar);
        clear(&self.sidebar);
        clear(&self.bar);
        let mut dots = self.dots.borrow_mut();
        dots.clear();
        let header = gtk4::Box::new(Horizontal, 0);
        let title = gtk4::Label::new(Some("Workspaces"));
        title.add_css_class("section");
        title.set_hexpand(true);
        title.set_xalign(0.);
        header.append(&title);
        header.append(&self.icon_command("zen-plus-symbolic", "New workspace", C::NewWorkspace));
        self.sidebar.append(&header);
        let list = gtk4::Box::new(Vertical, 2);
        self.sidebar.append(&scroll(&list, false));
        let mut rows = self.rows.borrow_mut();
        rows.clear();
        let peers = s.spaces.iter().any(|space| space.machine.is_some());
        let mut section = None;
        for (i, space) in s.spaces.iter().enumerate() {
            let machine = space.machine.as_ref().map(|m| m.name.as_str());
            if peers && (i == 0 || section != Some(machine)) {
                let caption = gtk4::Label::new(Some(machine.unwrap_or("This Machine")));
                caption.add_css_class("section");
                caption.add_css_class("machine");
                caption.set_xalign(0.);
                list.append(&caption);
            }
            section = Some(machine);
            let ws = &space.workspace;
            let name = ws
                .pinned_name
                .clone()
                .or_else(|| ws.name.clone())
                .unwrap_or_else(|| format!("Workspace {}", i + 1));
            let row = button(self, "", &name, move |ui| {
                ui.shell.borrow_mut().selected = i;
                ui.refresh()
            });
            row.add_css_class("row");
            let content = gtk4::Box::new(Horizontal, 8);
            content.append(&gtk4::Image::from_icon_name("zen-folder-symbolic"));
            let label = gtk4::Label::new(Some(&name));
            label.set_ellipsize(gtk4::pango::EllipsizeMode::End);
            label.set_hexpand(true);
            label.set_xalign(0.);
            content.append(&label);
            let dot = dot();
            content.append(&dot);
            let count = gtk4::Label::new(Some(&space.tabs.order().len().to_string()));
            count.add_css_class("count");
            content.append(&count);
            row.set_child(Some(&content));
            dots.push((Scope::Workspace(i), dot));
            if i == s.selected {
                row.add_css_class("current")
            }
            let menu = gtk4::GestureClick::new();
            menu.set_button(gdk::BUTTON_SECONDARY);
            let weak = Rc::downgrade(self);
            menu.connect_pressed(move |gesture, _, _, _| {
                if let (Some(ui), Some(row)) = (
                    weak.upgrade(),
                    gesture.widget().and_downcast::<gtk4::Button>(),
                ) {
                    ui.workspace_menu(&row, i);
                }
            });
            row.add_controller(menu);
            rows.push(row.clone());
            list.append(&row);
        }
        let space = s.space();
        for (i, &id) in space.tabs.order().iter().enumerate() {
            let name = space.pages[&id]
                .tab
                .name
                .clone()
                .unwrap_or_else(|| format!("Tab {}", i + 1));
            let tab = button(self, &name, &name, move |ui| {
                let mut s = ui.shell.borrow_mut();
                let index = s.selected;
                s.spaces[index].tabs.select(id);
                drop(s);
                ui.refresh()
            });
            if id == space.active() {
                tab.add_css_class("current")
            }
            tab.set_widget_name(&id.to_string());
            dots.push((Scope::Tab(id), marked(&tab, &name)));
            dnd::source(self, &tab, Payload::Tab(id));
            self.bar.append(&tab);
        }
    }
    fn render(self: &Rc<Self>) -> Result<(), String> {
        self.cancel_rename();
        let s = self.shell.borrow();
        self.nav(&s);
        let mut views = self.views.borrow_mut();
        views.retain(|id, view| {
            let keep = s.spaces.iter().any(|ws| ws.pages.contains_key(id));
            if !keep {
                self.stack.remove(&view.root)
            }
            keep
        });
        let page = s.page();
        let view = self.view(&mut views, s.space().active(), page);
        view.update(self, page, s.config.pane_headers)?;
        self.stack.set_visible_child(&view.root);
        drop(views);
        self.host.rendered(&s);
        drop(s);
        let stale = match self.drag.get() {
            Some(Payload::Pane(pane)) => !self.shell.borrow().page().draggable(pane),
            Some(Payload::Tab(_)) => true,
            None => false,
        };
        if stale {
            self.end_drag()
        }
        self.see();
        Ok(())
    }
    pub(super) fn view<'a>(
        self: &Rc<Self>,
        views: &'a mut HashMap<i64, SplitView>,
        tab: i64,
        page: &super::state::Page,
    ) -> &'a mut SplitView {
        views.entry(tab).or_insert_with(|| {
            let view = SplitView::new(self, page);
            self.stack.add_child(&view.root);
            view
        })
    }
    fn signal(&self, change: Change) {
        match change.signal {
            Some(Signal::Notify(notice)) => self.notifier.notify(&notice),
            Some(Signal::Close(pane)) => self.notifier.close(pane),
            None => (),
        }
    }
    fn see(&self) {
        let shell = self.shell.borrow();
        let mut attention = self.attention.borrow_mut();
        for pane in attention.retain(|pane| shell.holds(pane)) {
            self.notifier.close(pane)
        }
        if self.window.upgrade().is_some_and(|w| w.is_active()) {
            let tab = shell.space().active();
            let page = shell.page();
            let arrived = self.seen_tab.replace(Some(tab)) != Some(tab);
            for &pane in page.terminals.keys() {
                if pane == page.focus || (arrived && page.visible(pane)) {
                    self.signal(attention.see(pane))
                }
            }
        }
        drop((attention, shell));
        self.marks()
    }
    fn marks(&self) {
        let shell = self.shell.borrow();
        let attention = self.attention.borrow();
        for (scope, dot) in self.dots.borrow().iter() {
            let pages = match *scope {
                Scope::Workspace(index) => {
                    shell.spaces.get(index).map(|s| s.pages.values().collect())
                }
                Scope::Tab(tab) => shell.space().pages.get(&tab).map(|page| vec![page]),
            };
            let panes = pages
                .into_iter()
                .flatten()
                .flat_map(|page| page.terminals.keys().copied());
            paint(dot, attention.aggregate(panes))
        }
        for view in self.views.borrow().values() {
            for pane in view.panes.values() {
                paint(&pane.dot, attention.shown(pane.id));
                pane.dot
                    .set_tooltip_text(attention.caption(pane.id).as_deref())
            }
        }
    }
    pub fn dot_of(&self, tab: Option<i64>) -> Option<gtk4::Box> {
        let selected = self.shell.borrow().selected;
        let dots = self.dots.borrow();
        let mut dots = dots.iter();
        dots.find_map(|(scope, dot)| match (*scope, tab) {
            (Scope::Tab(id), Some(tab)) if id == tab => Some(dot.clone()),
            (Scope::Workspace(index), None) if index == selected => Some(dot.clone()),
            _ => None,
        })
    }
    pub fn status(&self, pane: i64, update: Update) {
        let active = self.window.upgrade().is_some_and(|w| w.is_active());
        let watched = active && self.shell.borrow().page().focus == pane;
        let change = self.attention.borrow_mut().ingest(pane, update, watched);
        let shown = change.shown;
        self.signal(change);
        if shown {
            return self.marks();
        }
        let caption = self.attention.borrow().caption(pane);
        for view in self.views.borrow().values() {
            if let Some(view) = view.panes.get(&pane) {
                view.dot.set_tooltip_text(caption.as_deref())
            }
        }
    }
    pub fn server_status(&self, address: &str, update: Update) {
        let pane = self.shell.borrow().pane_at(address);
        if let Some(pane) = pane {
            self.status(pane, update)
        }
    }
    pub fn reveal(self: &Rc<Self>, pane: i64) {
        if !self.shell.borrow_mut().reveal(pane) {
            return;
        }
        self.window().present();
        let change = self.attention.borrow_mut().see(pane);
        self.signal(change);
        self.refresh()
    }
    pub fn hide(self: &Rc<Self>, pane: i64) {
        let slot = self.shell.borrow().page().slot(pane);
        if let Some(slot) = slot {
            self.toggle(slot)
        }
    }
    fn grab(&self) {
        let s = self.shell.borrow();
        let views = self.views.borrow();
        if let Some(p) = views[&s.space().active()].panes.get(&s.page().focus) {
            p.widget.grab_focus();
        }
    }
    pub fn refresh(self: &Rc<Self>) {
        match self.render() {
            Ok(()) => self.grab(),
            Err(e) => eprintln!("{e}"),
        }
    }
    pub fn rect(&self) -> PaneRect {
        self.views.borrow()[&self.shell.borrow().space().active()].canvas()
    }
    pub fn resize_bottom(self: &Rc<Self>, delta: f64) {
        let tab = self.shell.borrow().space().active();
        let height = self.views.borrow()[&tab].size().height;
        let mut shell = self.shell.borrow_mut();
        shell.page_mut().resize_bottom(delta, height);
        self.views.borrow()[&tab].resize(shell.page());
    }
    pub fn resize(self: &Rc<Self>, id: i64, delta: f64) {
        let rect = self.rect();
        let mut shell = self.shell.borrow_mut();
        shell.page_mut().resize(id, delta, rect);
        self.views.borrow()[&shell.space().active()].resize(shell.page());
        self.host.rendered(&shell);
    }
    pub fn focus(self: &Rc<Self>, id: i64) {
        if self.shell.borrow().page().focus != id {
            self.shell.borrow_mut().page_mut().focus(id);
            self.refresh()
        }
    }
    pub fn pane_action(self: &Rc<Self>, id: i64, action: Action) {
        self.shell.borrow_mut().page_mut().focus(id);
        self.run(action)
    }
    pub fn toggle(self: &Rc<Self>, slot: Slot) {
        self.run(match slot {
            Slot::Bottom => Action::Command(C::ToggleBottomDrawer),
            Slot::Right => Action::Command(C::ToggleRightDrawer),
            Slot::Scratch => Action::ToggleFloat(SCRATCH_FLOAT_ID.into()),
        })
    }
    pub fn run(self: &Rc<Self>, action: Action) {
        let rect = self.rect();
        let effect = self.shell.borrow_mut().dispatch(action, rect);
        self.apply(effect)
    }
    fn apply(self: &Rc<Self>, effect: Effect) {
        match effect {
            Effect::Render => self.refresh(),
            Effect::Reload => {
                self.reload();
                self.refresh()
            }
            Effect::Host(action) => {
                let s = self.shell.borrow();
                let id = s.page().focus;
                let views = self.views.borrow();
                self.host
                    .action(id, &views[&s.space().active()].panes[&id].widget, action)
            }
            Effect::Window(cmd) => match cmd {
                C::CloseWindow => self.window().close(),
                C::NewWindow => self.window().application().unwrap().activate(),
                C::ToggleCommandPalette => self.palette(),
                C::FillScreen => {
                    let w = self.window();
                    w.set_fullscreened(!w.is_fullscreen())
                }
                _ => self.rename(cmd == C::RenameWorkspace),
            },
        }
    }
    fn keys(self: &Rc<Self>, window: &gtk4::ApplicationWindow) {
        let keys = gtk4::EventControllerKey::new();
        keys.set_propagation_phase(gtk4::PropagationPhase::Capture);
        let weak = Rc::downgrade(self);
        keys.connect_key_pressed(move |keys, _, code, flags| {
            let Some(ui) = weak.upgrade() else {
                return glib::Propagation::Proceed;
            };
            let Some(action) = lookup(keys, code, flags, &ui.shell.borrow().keymap) else {
                return glib::Propagation::Proceed;
            };
            let clipboard = matches!(action, Action::CopyToClipboard | Action::PasteFromClipboard);
            if clipboard && RootExt::focus(&ui.window()).is_some_and(|w| w.is::<gtk4::Editable>()) {
                return glib::Propagation::Proceed;
            }
            let rect = ui.rect();
            let effect = ui.shell.borrow_mut().dispatch(action, rect);
            if effect.unhandled() {
                return glib::Propagation::Proceed;
            }
            ui.apply(effect);
            glib::Propagation::Stop
        });
        window.add_controller(keys)
    }
}
fn lookup(
    keys: &gtk4::EventControllerKey,
    code: u32,
    flags: gdk::ModifierType,
    keymap: &zenterm_core::keymap::Keymap,
) -> Option<Action> {
    use gdk::ModifierType as M;
    let event = keys.current_event()?.downcast::<gdk::KeyEvent>().ok()?;
    let display = keys.widget()?.display();
    let (base, _, _, _) = display.translate_key(code, M::empty(), event.layout() as i32)?;
    let modifiers = Modifiers {
        ctrl: flags.contains(M::CONTROL_MASK),
        shift: flags.contains(M::SHIFT_MASK),
        alt: flags.contains(M::ALT_MASK),
        super_key: flags.contains(M::SUPER_MASK),
    };
    let level0 = || {
        display
            .map_keycode(code)
            .unwrap_or_default()
            .into_iter()
            .filter(|(position, _)| position.level() == 0)
            .map(|(_, value)| value)
    };
    resolve(keymap, modifiers, base, level0)
}

/// The action for a key whose unshifted keyval is `base`; a non-ASCII base retries with the key's other level-0
/// keyvals, so a non-US layout still reaches the US chords.
pub(super) fn resolve<I: IntoIterator<Item = gdk::Key>>(
    keymap: &zenterm_core::keymap::Keymap,
    modifiers: Modifiers,
    base: gdk::Key,
    level0: impl FnOnce() -> I,
) -> Option<Action> {
    let key = match base.to_unicode() {
        Some(c) if !c.is_whitespace() && !c.is_control() => c.to_string(),
        _ => base.name()?.to_string(),
    };
    if let Some(action) = keymap.lookup(&KeyChord::new(modifiers, &key)?) {
        return Some(action.clone());
    }
    if key.is_ascii() {
        return None;
    }
    level0().into_iter().find_map(|value| {
        let c = value.to_unicode()?;
        if !c.is_ascii_graphic() {
            return None;
        }
        keymap
            .lookup(&KeyChord::new(modifiers, &c.to_string())?)
            .cloned()
    })
}
