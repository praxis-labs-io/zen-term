use super::{
    css,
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
    pub store: std::sync::Arc<dyn LayoutStore + Send + Sync>,
    pub base: LayoutDocument,
    pub paths: XdgPaths,
    stack: gtk4::Stack,
    sidebar: gtk4::Box,
    bar: gtk4::Box,
    body: gtk4::Box,
    tools: gtk4::Box,
    provider: gtk4::CssProvider,
    scope: String,
}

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
        let ui = Self::build(app, Box::new(Preview), store, paths)?;
        if let Some(path) = smoke {
            super::smoke::start(ui.clone(), ui.window(), path, success);
            return Ok(());
        }
        success.set(true);
        ui.save_on_close();
        Ok(())
    }
    /// Opens a window whose panes `host` mounts and whose layout `store` keeps.
    pub fn open_with(
        app: &gtk4::Application,
        host: Box<dyn PaneHost>,
        store: std::sync::Arc<dyn LayoutStore + Send + Sync>,
        paths: XdgPaths,
    ) -> Result<Rc<Self>, String> {
        let ui = Self::build(app, host, store, paths)?;
        ui.save_on_close();
        Ok(ui)
    }
    fn build(
        app: &gtk4::Application,
        host: Box<dyn PaneHost>,
        store: std::sync::Arc<dyn LayoutStore + Send + Sync>,
        paths: XdgPaths,
    ) -> Result<Rc<Self>, String> {
        let base = store.initial(app.windows().is_empty());
        let shell = Shell::load(
            base.clone(),
            glib::home_dir().to_string_lossy().into_owned(),
        );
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
        let root = gtk4::Box::new(Horizontal, 0);
        window.set_child(Some(&root));
        let sidebar = gtk4::Box::new(Vertical, 4);
        sidebar.add_css_class("rail");
        sidebar.set_width_request(170);
        root.append(&sidebar);
        let body = gtk4::Box::new(Vertical, 4);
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
        let ui = Rc::new(Self {
            window: window.downgrade(),
            shell: RefCell::new(shell),
            views: RefCell::new(HashMap::new()),
            host,
            store,
            base,
            paths,
            stack,
            sidebar,
            bar,
            body,
            tools,
            provider,
            scope,
        });
        ui.toolbar();
        ui.keys(&window);
        ui.reload();
        ui.render()?;
        window.present();
        ui.grab();
        Ok(ui)
    }
    fn save_on_close(self: &Rc<Self>) {
        let ui = self.clone();
        let display = gtk4::prelude::WidgetExt::display(&self.window());
        self.window().connect_close_request(move |_| {
            gtk4::style_context_remove_provider_for_display(&display, &ui.provider);
            let doc = ui.shell.borrow().snapshot();
            let base = ui.base.clone();
            let store = ui.store.clone();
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
            .load_from_string(&css::stylesheet(&shell.theme, &self.scope));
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
    fn toolbar(self: &Rc<Self>) {
        self.tools
            .append(&self.command("☰", "Toggle sidebar", C::ToggleSidebar));
        self.tools.append(&scroll(&self.bar, true));
        for (label, tip, cmd) in [
            ("+", "New tab", C::NewTab),
            ("◧", "Toggle left drawer", C::ToggleBottomDrawer),
            ("◨", "Toggle right drawer", C::ToggleRightDrawer),
        ] {
            self.tools.append(&self.command(label, tip, cmd));
        }
        self.tools
            .append(&button(self, "Scratch", "Toggle Scratch", |ui| {
                ui.toggle(Slot::Scratch)
            }));
        self.tools
            .append(&self.command("⋯", "Commands", C::ToggleCommandPalette));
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
        if let Some(entry) = self.tools.first_child().and_downcast::<gtk4::Entry>() {
            self.tools.remove(&entry);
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
        drop(shell);
        entry.set_placeholder_text(Some(if workspace {
            "Workspace name"
        } else {
            "Tab name"
        }));
        self.tools.prepend(&entry);
        entry.grab_focus();
        let weak = Rc::downgrade(self);
        entry.connect_activate(move |entry| {
            if let Some(ui) = weak.upgrade() {
                ui.shell.borrow_mut().rename(workspace, &entry.text());
                ui.tools.remove(entry);
                ui.refresh()
            }
        });
        let controller = gtk4::EventControllerKey::new();
        let weak = Rc::downgrade(self);
        controller.connect_key_pressed(move |keys, key, _, _| {
            if key == gdk::Key::Escape
                && let Some(ui) = weak.upgrade()
            {
                ui.tools.remove(&keys.widget().unwrap());
                ui.grab();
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
        let list = gtk4::Box::new(Vertical, 2);
        self.sidebar
            .append(&self.command("+  New Workspace", "New workspace", C::NewWorkspace));
        self.sidebar.append(&scroll(&list, false));
        for (i, space) in s.spaces.iter().enumerate() {
            let ws = &space.workspace;
            let name = ws
                .pinned_name
                .clone()
                .or_else(|| ws.name.clone())
                .unwrap_or_else(|| format!("Workspace {}", i + 1));
            let label = format!("{}   {}", name, space.tabs.order().len());
            let row = button(self, &label, &name, move |ui| {
                ui.shell.borrow_mut().selected = i;
                ui.refresh()
            });
            if i == s.selected {
                row.add_css_class("current")
            }
            list.append(&row);
        }
        self.sidebar.append(&self.command(
            "Rename Workspace",
            "Rename workspace",
            C::RenameWorkspace,
        ));
        self.sidebar
            .append(&self.command("Close Workspace", "Close workspace", C::CloseWorkspace));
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
        let view = views.entry(s.space().active()).or_insert_with(|| {
            let view = SplitView::new(page);
            self.stack.add_child(&view.root);
            view
        });
        view.update(self, page, s.config.pane_headers)?;
        self.stack.set_visible_child(&view.root);
        drop(views);
        self.host.rendered(&s);
        Ok(())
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
    pub fn resize(self: &Rc<Self>, id: i64, delta: f64) {
        let rect = self.rect();
        let mut shell = self.shell.borrow_mut();
        shell.page_mut().resize(id, delta, rect);
        self.views.borrow()[&shell.space().active()].resize(shell.page());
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
            Slot::Left => Action::Command(C::ToggleBottomDrawer),
            Slot::Right => Action::Command(C::ToggleRightDrawer),
            Slot::Scratch => Action::ToggleFloat(SCRATCH_FLOAT_ID.into()),
        })
    }
    pub fn run(self: &Rc<Self>, action: Action) {
        let rect = self.rect();
        let effect = self.shell.borrow_mut().dispatch(action, rect);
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
            let action = lookup(keys, code, flags, &ui.shell.borrow().keymap);
            if let Some(action) = action {
                ui.run(action);
                glib::Propagation::Stop
            } else {
                glib::Propagation::Proceed
            }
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
    let key = match base.to_unicode() {
        Some(c) if !c.is_whitespace() && !c.is_control() => c.to_string(),
        _ => base.name()?.to_string(),
    };
    let modifiers = Modifiers {
        ctrl: flags.contains(M::CONTROL_MASK),
        shift: flags.contains(M::SHIFT_MASK),
        alt: flags.contains(M::ALT_MASK),
        super_key: flags.contains(M::SUPER_MASK),
    };
    let chord = KeyChord::new(modifiers, &key)?;
    if let Some(action) = keymap.lookup(&chord) {
        return Some(action.clone());
    }
    if key.is_ascii() {
        return None;
    }
    display
        .map_keycode(code)?
        .into_iter()
        .find_map(|(position, value)| {
            let c = value.to_unicode()?;
            if position.level() != 0 || !c.is_ascii_graphic() {
                return None;
            }
            keymap
                .lookup(&KeyChord::new(modifiers, &c.to_string())?)
                .cloned()
        })
}
