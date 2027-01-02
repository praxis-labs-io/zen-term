use super::{
    confirm::{self, Confirm},
    css::{self, IconButtonSize},
    keycap,
    notices::Notices,
    notify::{DesktopNotifier, NotificationSink, Recorder},
    refusals::refusal,
    state::{Effect, Page, Shell, Slot},
    store::{self, LayoutStore, LocalStore},
    terminals::{self, Fact, Status, TerminalReports},
};
use crate::control::scene::{Binding, Scene};
use crate::features::machines::machine_appearance::{self, MachineAppearances};
use crate::features::{
    agents::attention::{AgentState, AttentionTracker},
    agents::attention_cards::AttentionCards,
    agents::lineage::LiveAgents,
    agents::reports::Update,
    nav_drag::dnd::{self, Payload},
    pages::pages,
    palette::palette::{self, Kind, Palette},
    palette::palette_input,
    panes::floats::LineageKeys,
    panes::identity::{self, Running},
    panes::pane_view::{Content, PaneHost, Preview},
    panes::split_view::{self, SplitView},
    sidebar::sidebar::{self, AgentRow, Key, MachineFilter},
    tabs::names::Names,
};
use crate::terminal_host::surface_config;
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
use zenterm_core::tokens::{ControlWidth, Height, IconBadgeSize, Spacing, WindowMetrics};
use zenterm_core::{
    commands::CommandId as C,
    config::{
        ConfigDiagnostic, GeneralConfig, TabBarPosition, config_range, font_size_after_reload,
    },
    keymap::{KeyAction as Action, KeyChord, Modifiers},
    layout::LayoutDocument,
    naming::pane_header,
    notices::{Notice, NoticeVariant, notice_font_size},
    panes::PaneRect,
    theme::ThemeFile,
    xdg::XdgPaths,
};
use zenterm_ghostty::{ScreenFilePath, Scroll, SurfaceConfig};

/// A menu item's label and what picking it runs.
pub(crate) type MenuItem = (String, Box<dyn Fn(&Rc<Window>)>);

pub struct Window {
    window: glib::WeakRef<gtk4::ApplicationWindow>,
    pub shell: RefCell<Shell>,
    pub views: RefCell<HashMap<i64, SplitView>>,
    pub host: Box<dyn PaneHost>,
    /// `None` when the host keeps the layout itself.
    pub kept: Option<Kept>,
    pub paths: XdgPaths,
    stack: gtk4::Stack,
    pub(crate) layer: gtk4::Overlay,
    pub(crate) backdrop: gtk4::Box,
    pub(crate) tool_cards:
        RefCell<HashMap<i64, crate::features::tool_floats::tool_float_view::ToolCard>>,
    pub(crate) tool_rule: gtk4::Box,
    pub(crate) tool_bar: gtk4::Box,
    pub(crate) tool_buttons:
        RefCell<Vec<crate::features::tool_floats::tool_float_view::ToolButton>>,
    pub(crate) built_floats: RefCell<Vec<zenterm_core::tool_float::ConfigFloat>>,
    pub(crate) scratch_dot: gtk4::Box,
    root: gtk4::Box,
    desktop_blur: super::desktop_blur::DesktopBlur,
    sidebar: gtk4::Box,
    pub(crate) rail: gtk4::Box,
    pub(super) footer: gtk4::Box,
    /// The sidebar toggle that stays at the window's bottom left corner while the sidebar is collapsed.
    pub(super) reopen: gtk4::Button,
    pub(crate) agent_list: gtk4::Box,
    pub(crate) agents: RefCell<Vec<AgentRow>>,
    pub(crate) agent_rows: RefCell<Vec<gtk4::Button>>,
    pub(crate) tiles: RefCell<Vec<gtk4::Button>>,
    chips: RefCell<Vec<(i64, gtk4::Image)>>,
    config_watch: RefCell<Option<gtk4::gio::FileMonitor>>,
    saved: RefCell<Option<(GeneralConfig, ThemeFile)>>,
    announced: RefCell<Vec<ConfigDiagnostic>>,
    tab_names: RefCell<Vec<(i64, gtk4::Button, gtk4::Label)>>,
    pub(crate) row_names: RefCell<Vec<(usize, gtk4::Button, gtk4::Label)>>,
    pub(crate) rows: RefCell<Vec<gtk4::Button>>,
    pub(crate) renaming: RefCell<Option<gtk4::Entry>>,
    body: gtk4::Box,
    tools: gtk4::Box,
    style: css::Style,
    pub attention: RefCell<AttentionTracker>,
    pub live_agents: RefCell<LiveAgents>,
    pub(crate) lineage_keys: RefCell<LineageKeys>,
    pub terminals: RefCell<TerminalReports>,
    pub drag: Cell<Option<Payload>>,
    pub(crate) bar: gtk4::Box,
    pub(crate) notifier: Rc<dyn NotificationSink>,
    pub(crate) notices: Rc<Notices>,
    pub(crate) cards: RefCell<AttentionCards>,
    config_notice: Cell<Option<i64>>,
    dots: RefCell<Vec<(Scope, gtk4::Box)>>,
    pub(crate) spin: Rc<Cell<super::spinner::Look>>,
    seen_tab: Cell<Option<i64>>,
    pub(crate) palette: Palette,
    pub(super) confirm: Confirm,
    toggles: RefCell<Vec<(Toggle, gtk4::Button)>>,
}

#[derive(Clone, Copy)]
enum Toggle {
    Slot(Slot),
    CommandPalette,
}

/// Where a window that saves on close keeps its layout, and the layout it opened with.
pub struct Kept {
    pub store: std::sync::Arc<dyn LayoutStore + Send + Sync>,
    pub base: LayoutDocument,
}

#[derive(Clone)]
pub(crate) enum Scope {
    Machine(MachineFilter),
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
pub(crate) fn paint(dot: &gtk4::Box, state: AgentState) {
    for role in AgentState::ROLES {
        dot.remove_css_class(role)
    }
    if let Some(role) = state.role() {
        dot.add_css_class(role)
    }
    dot.set_visible(state.role().is_some())
}
fn chip(
    button: &gtk4::Button,
    text: &str,
    look: Rc<Cell<super::spinner::Look>>,
) -> (gtk4::Image, gtk4::Label, gtk4::Box) {
    let row = gtk4::Box::new(Horizontal, Spacing::S4);
    let mark = super::chip::new(IconBadgeSize::Small);
    row.append(&mark);
    let label = gtk4::Label::new(Some(text));
    label.set_ellipsize(gtk4::pango::EllipsizeMode::End);
    fit_width(&label, |label| {
        let around = label
            .ancestor(gtk4::Button::static_type())
            .map(|chip| chip.measure(Horizontal, -1).1 - label.measure(Horizontal, -1).1);
        ControlWidth::TAB_TITLE_MAX - around.unwrap_or_default()
    });
    row.append(&label);
    let (slot, dot) = crate::features::agents::state_mark::state_mark(look);
    slot.set_hexpand(false);
    row.append(&slot);
    button.set_child(Some(&row));
    (mark, label, dot)
}
/// Caps `label` near the width `room` gives it once realized, in its font's average character width.
pub(crate) fn fit_width(label: &gtk4::Label, room: impl Fn(&gtk4::Label) -> i32 + 'static) {
    label.connect_realize(move |label| {
        let metrics = label.pango_context().metrics(None, None);
        let char_width = metrics
            .approximate_char_width()
            .max(metrics.approximate_digit_width());
        label.set_max_width_chars(room(label) * gtk4::pango::SCALE / char_width.max(1))
    });
}
/// Whether the window runs `cmd` itself, because it needs the window or a view the shell does not hold.
pub(super) fn runs_in_window(cmd: C) -> bool {
    pages::runs(cmd)
        || runs_in_terminal(cmd)
        || matches!(
            cmd,
            C::NewWindow
                | C::CloseWindow
                | C::RenameTab
                | C::RenameWorkspace
                | C::FillScreen
                | C::DismissToast
                | C::DismissAllToasts
                | C::ToggleCommandPalette
                | C::ToggleWorkspacePicker
                | C::ToggleAgentPicker
                | C::NextWaitingAgent
                | C::IncreaseFontSize
                | C::DecreaseFontSize
                | C::ResetFontSize
                | C::ReportIssue
        )
}
fn runs_in_terminal(cmd: C) -> bool {
    matches!(
        cmd,
        C::ScrollToTop
            | C::ScrollToBottom
            | C::ScrollPageUp
            | C::ScrollPageDown
            | C::ScrollToSelection
            | C::JumpToPreviousPrompt
            | C::JumpToNextPrompt
            | C::ClearScreen
            | C::SelectAll
            | C::PasteSelection
            | C::WriteScreenFile
            | C::WriteScreenFileCopy
            | C::WriteScreenFileOpen
    )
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
    for path in [ICONS, BRANDS] {
        if !theme.resource_path().iter().any(|p| p == path) {
            theme.add_resource_path(path)
        }
    }
}
// The Mac's `SidebarView.width` of 240 counts its padding on both sides, which the window gutter and pane gap give here.
const SIDEBAR_WIDTH: i32 = 240 - 2 * Spacing::S8;
const ICONS: &str = "/dev/zenterm/icons";
const BRANDS: &str = "/dev/zenterm/Linux/brands";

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
/// An icon-only button of `size` that runs `action`. Its tooltip is `tip`, then the shortcut the keymap binds to the
/// action `shortcut` names when the tooltip shows, as the Mac's `IconButton` reads it.
pub fn icon_button(
    ui: &Rc<Window>,
    size: IconButtonSize,
    icon: &str,
    tip: &str,
    shortcut: impl Fn(&Window) -> Option<Action> + 'static,
    action: impl Fn(&Rc<Window>) + 'static,
) -> gtk4::Button {
    let b = button(ui, "", tip, action);
    b.set_icon_name(icon);
    b.set_valign(gtk4::Align::Center);
    dress_icon_button(ui, &b, size, shortcut);
    b
}
fn dress_icon_button(
    ui: &Rc<Window>,
    b: &gtk4::Button,
    size: IconButtonSize,
    shortcut: impl Fn(&Window) -> Option<Action> + 'static,
) {
    b.add_css_class("icon");
    b.add_css_class(size.class());
    shortcut_tooltip(ui, b, shortcut);
}
/// Shows `b`'s tooltip text beside a keycap of the first chord bound to `shortcut`, read each time the tip opens.
pub(crate) fn shortcut_tooltip(
    ui: &Rc<Window>,
    b: &gtk4::Button,
    shortcut: impl Fn(&Window) -> Option<Action> + 'static,
) {
    let weak = Rc::downgrade(ui);
    b.connect_query_tooltip(move |b, _, _, _, tooltip| {
        let (Some(ui), Some(tip)) = (weak.upgrade(), b.tooltip_text()) else {
            return false;
        };
        let chord = shortcut(&ui).and_then(|action| {
            ui.shell
                .borrow()
                .keymap
                .chords(&action)
                .first()
                .map(|&chord| chord.clone())
        });
        let Some(chord) = chord else {
            return false;
        };
        let row = gtk4::Box::new(Horizontal, 0);
        let label = gtk4::Label::new(Some(&tip));
        label.add_css_class("tip");
        row.append(&label);
        row.append(&keycap::keycap(&chord));
        tooltip.set_custom(Some(&row));
        true
    });
}
pub(crate) fn set_current(widget: &impl IsA<gtk4::Widget>, current: bool) {
    if current {
        widget.add_css_class("current")
    } else {
        widget.remove_css_class("current")
    }
}
pub(crate) fn clear(row: &gtk4::Box) {
    while let Some(child) = row.first_child() {
        row.remove(&child)
    }
}
pub(crate) fn scroll(child: &gtk4::Box, horizontal: bool) -> gtk4::ScrolledWindow {
    use gtk4::PolicyType::{Automatic, Never};
    gtk4::ScrolledWindow::builder()
        .child(child)
        .hexpand(horizontal)
        .vexpand(!horizontal)
        .hscrollbar_policy(if horizontal { Automatic } else { Never })
        .vscrollbar_policy(if horizontal { Never } else { Automatic })
        .build()
}

// What runs in `pane` of `page`, by its terminal's last report and the agent `agent` that reports in it.
fn running(page: &Page, pane: i64, agent: Option<&str>, reports: &TerminalReports) -> Running {
    let address = page
        .terminals
        .get(&pane)
        .and_then(|t| t.terminal.as_deref());
    let front = address.and_then(|address| reports.get(address)?.foreground.as_ref());
    identity::running(agent, front)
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
        mut shell: Shell,
        paths: XdgPaths,
        recorder: Option<Rc<Recorder>>,
    ) -> Result<Rc<Self>, String> {
        shell.appearances = MachineAppearances::load(&machine_appearance::file(&paths.state));
        let window = gtk4::ApplicationWindow::builder()
            .application(app)
            .title("ZenTerm")
            .default_width(1100)
            .default_height(720)
            .build();
        let scope = format!("zen-{}", glib::uuid_string_random());
        window.add_css_class(&scope);
        let display = gtk4::prelude::WidgetExt::display(&window);
        register_icons(&display);
        let root = gtk4::Box::new(Horizontal, 0);
        for set in [
            gtk4::Box::set_margin_top,
            gtk4::Box::set_margin_bottom,
            gtk4::Box::set_margin_start,
            gtk4::Box::set_margin_end,
        ] {
            set(&root, WindowMetrics::WINDOW_GUTTER)
        }
        let frame = gtk4::Overlay::new();
        frame.set_child(Some(&root));
        frame.add_css_class("shell");
        let desktop_blur = super::desktop_blur::DesktopBlur::new(&frame);
        window.set_child(Some(&desktop_blur));
        let sidebar = gtk4::Box::new(Vertical, 0);
        let palette = Palette::new();
        sidebar.add_css_class("rail");
        sidebar.set_width_request(SIDEBAR_WIDTH);
        sidebar.set_hexpand(false);
        root.append(&sidebar);
        let rail = gtk4::Box::new(Vertical, 0);
        rail.set_vexpand(true);
        sidebar.append(&rail);
        let footer = gtk4::Box::new(Horizontal, Spacing::S4);
        footer.add_css_class("bar");
        sidebar.append(&footer);
        let reopen = gtk4::Button::new();
        reopen.set_halign(gtk4::Align::Start);
        reopen.set_valign(gtk4::Align::End);
        reopen.set_margin_start(WindowMetrics::WINDOW_GUTTER);
        reopen.set_margin_bottom(
            WindowMetrics::WINDOW_GUTTER + (Height::CONTROL - IconButtonSize::Sm.side()) / 2,
        );
        frame.add_overlay(&reopen);
        let body = gtk4::Box::new(Vertical, 0);
        root.append(&body);
        let stack = gtk4::Stack::new();
        stack.set_hhomogeneous(false);
        stack.set_vhomogeneous(false);
        stack.set_hexpand(true);
        stack.set_vexpand(true);
        let layer = gtk4::Overlay::new();
        layer.set_child(Some(&stack));
        body.append(&layer);
        let notices = Notices::over(&frame);
        palette.mount(&frame, &stack);
        let confirm = Confirm::over(&frame, &stack);
        let tools = gtk4::Box::new(Horizontal, Spacing::S4);
        tools.add_css_class("bar");
        body.append(&tools);
        let bar = gtk4::Box::new(Horizontal, Spacing::S2);
        let ui = Rc::new_cyclic(|weak: &std::rc::Weak<Self>| Self {
            window: window.downgrade(),
            shell: RefCell::new(shell),
            views: RefCell::new(HashMap::new()),
            host,
            kept,
            paths,
            stack,
            layer,
            backdrop: gtk4::Box::new(Horizontal, 0),
            tool_cards: RefCell::default(),
            tool_rule: gtk4::Box::new(Horizontal, 0),
            tool_bar: gtk4::Box::new(Horizontal, Spacing::S4),
            tool_buttons: RefCell::default(),
            built_floats: RefCell::default(),
            scratch_dot: dot(),
            root,
            desktop_blur,
            sidebar,
            rail,
            footer,
            reopen,
            agent_list: gtk4::Box::new(Vertical, Spacing::S2),
            agents: RefCell::default(),
            agent_rows: RefCell::default(),
            tiles: RefCell::default(),
            chips: RefCell::default(),
            config_watch: RefCell::default(),
            saved: RefCell::default(),
            announced: RefCell::default(),
            tab_names: RefCell::default(),
            row_names: RefCell::default(),
            rows: RefCell::default(),
            renaming: RefCell::default(),
            bar,
            body,
            tools,
            style: css::Style::install(&display, scope),
            attention: RefCell::default(),
            live_agents: RefCell::default(),
            lineage_keys: RefCell::default(),
            terminals: RefCell::default(),
            drag: Cell::new(None),
            notices,
            cards: RefCell::default(),
            config_notice: Cell::new(None),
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
            spin: Rc::default(),
            seen_tab: Cell::new(None),
            palette,
            confirm,
            toggles: RefCell::default(),
        });
        let weak = Rc::downgrade(&ui);
        window.connect_is_active_notify(move |_| {
            if let Some(ui) = weak.upgrade() {
                ui.notices.set_present(ui.is_active());
                ui.see()
            }
        });
        crate::features::tool_floats::tool_float_view::layer(&ui);
        ui.toolbar();
        palette_input::connect(&ui);
        Confirm::connect(&ui);
        ui.keys(&window);
        ui.watch_config();
        ui.reload(true);
        ui.render()?;
        window.present();
        ui.grab();
        Ok(ui)
    }
    fn end_on_close(self: &Rc<Self>) {
        let ui = self.clone();
        let display = gtk4::prelude::WidgetExt::display(&self.window());
        self.window().connect_close_request(move |_| {
            ui.style.uninstall(&display);
            for pane in ui.attention.borrow_mut().retain(|_| false) {
                ui.notifier.close(pane)
            }
            if let Some(folders) = ui.host.page_folders() {
                let hold = ui.window().application().unwrap().hold();
                folders.end(move || drop(hold));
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
    pub(crate) fn window(&self) -> gtk4::ApplicationWindow {
        self.window.upgrade().unwrap()
    }
    // The Mac applies a config when Settings saves it; with no Settings here, saving the file is that save.
    fn watch_config(self: &Rc<Self>) {
        use gtk4::gio::{self, prelude::FileExt};
        let folder = gio::File::for_path(&self.paths.config);
        let flags = gio::FileMonitorFlags::WATCH_MOVES;
        let monitor = match folder.monitor_directory(flags, gio::Cancellable::NONE) {
            Ok(monitor) => monitor,
            Err(e) => return eprintln!("Config watch: {e}"),
        };
        let weak = Rc::downgrade(self);
        monitor.connect_changed(move |_, file, other, event| {
            let Some(ui) = weak.upgrade() else { return };
            let (file, other) = (file.path(), other.and_then(|o| o.path()));
            let Some(file) = file else { return };
            if store::saves_config(&ui.paths, event, &file, other.as_deref()) && ui.reload(false) {
                ui.refresh()
            }
        });
        self.config_watch.replace(Some(monitor));
    }
    // Like the Mac's `AppConfig.reload(force:)`, a save that leaves the file's settings as they were applies nothing.
    fn reload(&self, force: bool) -> bool {
        let (config, theme, problems) = match store::settings(&self.paths) {
            Ok(settings) => settings,
            Err(e) => {
                eprintln!("Config: {e}");
                return false;
            }
        };
        if super::config_problems::changed(&problems, &self.announced.borrow()) {
            if let Some(last) = self.config_notice.take() {
                self.notices.dismiss(last)
            }
            let notice = super::config_problems::notice(&problems);
            self.config_notice
                .set(notice.map(|notice| self.notices.tell_until_dismissed(notice)));
            self.announced.replace(problems);
        }
        let settings = (config, theme);
        if !force && self.saved.borrow().as_ref() == Some(&settings) {
            return false;
        }
        self.saved.replace(Some(settings.clone()));
        let (config, theme) = settings;
        let (was, now) = (self.shell.borrow().config.font_size, config.font_size);
        let terminal = surface_config(&theme, &config);
        self.shell.borrow_mut().configure(config, theme);
        self.style();
        self.host.restyle(&|shown| SurfaceConfig {
            font_size: shown
                .font_size
                .map(|size| font_size_after_reload(size, was, now)),
            ..terminal.clone()
        });
        true
    }
    fn style(&self) {
        let shell = self.shell.borrow();
        let requests_blur = super::css::requests_blur(
            &shell.config,
            super::blur_request::BlurRequest::running().is_some(),
        );
        self.style.apply(&shell.theme, &shell.config, requests_blur);
        self.desktop_blur.set_blur(requests_blur);
        crate::features::pages::pages::restyle(&shell);
        self.spin.set(super::spinner::Look {
            dark: shell.theme.is_dark,
            reduce_motion: shell.config.reduce_motion,
        });
        super::spinner::refresh();
        self.notices.set_lasts(std::time::Duration::from_secs_f64(
            shell.config.toast_duration,
        ));
        let gap = shell.config.pane_gap as i32;
        self.root.set_spacing(gap);
        self.body.set_spacing(gap);
        self.body.reorder_child_after(
            &self.tools,
            if shell.config.tab_bar_position == TabBarPosition::Top {
                None
            } else {
                Some(&self.layer)
            },
        );
    }
    // A tab bar at the bottom starts past the collapsed sidebar's toggle, which sits in its row.
    fn collapse(&self, s: &Shell) {
        self.sidebar.set_visible(s.sidebar);
        self.reopen.set_visible(!s.sidebar);
        let beside = !s.sidebar && s.config.tab_bar_position == TabBarPosition::Bottom;
        self.tools.set_margin_start(if beside {
            IconButtonSize::Sm.side() + Spacing::S4
        } else {
            0
        });
    }
    pub fn theme(&self, name: &str) {
        if let Some(theme) = ThemeFile::embedded(name) {
            let mut shell = self.shell.borrow_mut();
            let mut config = shell.config.clone();
            config.theme_name = Some(name.into());
            shell.configure(config, theme);
        }
        self.style()
    }
    pub(super) fn icon_command(self: &Rc<Self>, icon: &str, tip: &str, cmd: C) -> gtk4::Button {
        let action = Action::Command(cmd);
        let shortcut = action.clone();
        icon_button(
            self,
            IconButtonSize::Sm,
            icon,
            tip,
            move |_| Some(shortcut.clone()),
            move |ui| ui.run(action.clone()),
        )
    }
    fn toolbar(self: &Rc<Self>) {
        self.footer.append(&self.icon_command(
            "zen-sidebar-symbolic",
            "Toggle sidebar",
            C::ToggleSidebar,
        ));
        let palette = self.icon_command(
            "zen-command-symbolic",
            "Command palette",
            C::ToggleCommandPalette,
        );
        self.footer.append(&palette);
        self.toggles
            .borrow_mut()
            .push((Toggle::CommandPalette, palette));
        let weak = Rc::downgrade(self);
        self.palette.layer.connect_visible_notify(move |_| {
            if let Some(ui) = weak.upgrade() {
                ui.show_toggles()
            }
        });
        self.reopen.set_icon_name("zen-sidebar-symbolic");
        self.reopen.set_tooltip_text(Some("Toggle sidebar"));
        self.reopen.set_focus_on_click(false);
        dress_icon_button(self, &self.reopen, IconButtonSize::Sm, |_| {
            Some(Action::Command(C::ToggleSidebar))
        });
        self.reopen.add_css_class("reopen");
        let weak = Rc::downgrade(self);
        self.reopen.connect_clicked(move |_| {
            if let Some(ui) = weak.upgrade() {
                ui.run(Action::Command(C::ToggleSidebar))
            }
        });
        self.tools.append(&scroll(&self.bar, true));
        dnd::bar_target(self, &self.bar);
        self.tools
            .append(&self.icon_command("zen-plus-symbolic", "New tab", C::NewTab));
        let rule = gtk4::Box::new(Horizontal, 0);
        rule.add_css_class("rule");
        rule.set_valign(gtk4::Align::Center);
        self.tools.append(&rule);
        for (tip, slot) in [
            ("Toggle bottom drawer", Slot::Bottom),
            ("Toggle right drawer", Slot::Right),
            ("Scratch", Slot::Scratch),
        ] {
            let toggle = icon_button(
                self,
                IconButtonSize::Sm,
                slot.icon(),
                tip,
                move |_| Some(slot.toggle_action()),
                move |ui| ui.toggle(slot),
            );
            if slot == Slot::Scratch {
                let holder = crate::features::tool_floats::tool_float_view::with_live_dot(
                    &toggle,
                    &self.scratch_dot,
                );
                self.tools.append(&holder);
            } else {
                self.tools.append(&toggle);
            }
            self.toggles.borrow_mut().push((Toggle::Slot(slot), toggle));
        }
        self.tool_rule.add_css_class("rule");
        self.tool_rule.set_valign(gtk4::Align::Center);
        self.tools.append(&self.tool_rule);
        self.tools.append(&self.tool_bar);
    }
    fn show_toggles(&self) {
        self.show_tool_buttons();
        let shell = self.shell.borrow();
        let page = shell.page();
        let palette_open = self.palette.kind() == Some(Kind::Commands);
        for (toggle, button) in self.toggles.borrow().iter() {
            set_current(
                button,
                match *toggle {
                    Toggle::Slot(slot) => page.toggled(slot),
                    Toggle::CommandPalette => palette_open,
                },
            )
        }
    }
    pub(crate) fn workspace_menu(
        self: &Rc<Self>,
        row: &gtk4::Button,
        index: usize,
    ) -> gtk4::Popover {
        let items = [
            ("Rename Workspace", C::RenameWorkspace),
            ("Close Workspace", C::CloseWorkspace),
        ]
        .map(|(label, cmd)| -> MenuItem {
            (
                label.into(),
                Box::new(move |ui: &Rc<Self>| {
                    ui.shell.borrow_mut().selected = index;
                    ui.refresh();
                    ui.run(Action::Command(cmd))
                }),
            )
        });
        self.menu(row, None, items.into())
    }
    /// Pops a menu of `items` up under `anchor`, headed by `title` when there is one. Picking an item closes the
    /// menu, then runs it.
    pub(crate) fn menu(
        self: &Rc<Self>,
        anchor: &impl IsA<gtk4::Widget>,
        title: Option<&str>,
        items: Vec<MenuItem>,
    ) -> gtk4::Popover {
        let list = gtk4::Box::new(Vertical, 0);
        if let Some(title) = title {
            let heading = gtk4::Label::new(Some(title));
            heading.add_css_class("menu-title");
            heading.set_xalign(0.);
            list.append(&heading);
        }
        let menu = gtk4::Popover::new();
        menu.set_has_arrow(false);
        menu.set_child(Some(&list));
        menu.set_parent(anchor);
        for (label, run) in items {
            let weak = menu.downgrade();
            let item = button(self, &label, &label, move |ui| {
                if let Some(m) = weak.upgrade() {
                    m.popdown()
                }
                run(ui)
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
    fn cancel_rename(&self) {
        if let Some(entry) = self.renaming.take() {
            entry.unparent();
        }
    }
    fn rename(self: &Rc<Self>, workspace: bool) {
        let shell = self.shell.borrow();
        let (shown, live) = self.named(|names| {
            if workspace {
                (
                    names.workspace(shell.space()),
                    names.unpinned_workspace(shell.space()),
                )
            } else {
                (names.tab(shell.page()), names.live_tab(shell.page()))
            }
        });
        let listed = shell.visible().iter().position(|&i| i == shell.selected);
        let row = listed
            .filter(|_| workspace && shell.sidebar)
            .and_then(|at| self.rows.borrow().get(at).cloned());
        drop(shell);
        self.edit_in_place(
            &shown,
            &live,
            row.map(gtk4::Button::upcast),
            move |ui, text| {
                let renamed = ui.shell.borrow_mut().rename(workspace, text);
                if let Err(refusal) = renamed {
                    ui.apply(Effect::Refused(refusal))
                }
            },
        )
    }
    /// Shows a field holding `text` in place of `over`, or in the toolbar without one. Enter hands its text to
    /// `submit` and redraws; Escape redraws, which drops the field.
    pub(crate) fn edit_in_place(
        self: &Rc<Self>,
        text: &str,
        placeholder: &str,
        over: Option<gtk4::Widget>,
        submit: impl Fn(&Rc<Self>, &str) + 'static,
    ) {
        self.cancel_rename();
        let entry = gtk4::Entry::new();
        if !text.is_empty() {
            entry.set_text(text);
            entry.select_region(0, -1)
        }
        entry.set_placeholder_text(Some(placeholder));
        match over.and_then(|row| Some((row.parent().and_downcast::<gtk4::Box>()?, row))) {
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
                submit(&ui, &entry.text());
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
        self.collapse(s);
        clear(&self.bar);
        let mut dots = self.dots.borrow_mut();
        dots.clear();
        self.rail(s, &mut dots);
        let mut chips = self.chips.borrow_mut();
        chips.clear();
        let mut tab_names = self.tab_names.borrow_mut();
        tab_names.clear();
        let space = s.space();
        for &id in space.tabs.order() {
            let name = self.named(|names| names.tab(&space.pages[&id]));
            let tab = button(self, &name, &name, move |ui| {
                let mut s = ui.shell.borrow_mut();
                let index = s.selected;
                s.sidebar_cursor = None;
                s.spaces[index].tabs.select(id);
                drop(s);
                ui.refresh()
            });
            if id == space.active() {
                tab.add_css_class("current")
            }
            tab.set_widget_name(&id.to_string());
            tab.add_css_class("tab");
            let (mark, label, dot) = chip(&tab, &name, self.spin.clone());
            chips.push((id, mark));
            tab_names.push((id, tab.clone(), label));
            dots.push((Scope::Tab(id), dot));
            dnd::source(self, &tab, Payload::Tab(id));
            self.bar.append(&tab);
        }
    }
    fn render(self: &Rc<Self>) -> Result<(), String> {
        self.cancel_rename();
        let mut shell = self.shell.borrow_mut();
        shell.show_selected();
        shell.size_new_drawers();
        shell.settle_tool_float();
        pages::claim_unshown(&mut shell, &*self.host);
        drop(shell);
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
        view.update(
            self,
            page,
            s.config.pane_headers,
            &s.space().workspace.folder,
        )?;
        self.size_unshown(page, view);
        self.stack.set_visible_child(&view.root);
        for (tab, page, workspace) in pages::awaited(&s) {
            self.view(&mut views, tab, page).update(
                self,
                page,
                s.config.pane_headers,
                workspace,
            )?;
        }
        drop(views);
        self.host.rendered(&s);
        drop(s);
        self.settle_confirm();
        self.show_tool_cards();
        self.build_tool_buttons();
        self.show_toggles();
        self.close_floats_under_closed_panes();
        let stale = match self.drag.get() {
            Some(Payload::Pane(pane)) => !self.shell.borrow().page().draggable(pane),
            Some(Payload::Tab(_)) => true,
            None => false,
        };
        if stale {
            self.end_drag()
        }
        self.adopt_kept_statuses();
        self.follow_folders();
        self.brands();
        self.see();
        Ok(())
    }
    pub(crate) fn view<'a>(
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
    pub(crate) fn is_active(&self) -> bool {
        self.window.upgrade().is_some_and(|w| w.is_active())
    }
    fn see(self: &Rc<Self>) {
        let shell = self.shell.borrow();
        let mut attention = self.attention.borrow_mut();
        for pane in attention.retain(|pane| shell.holds(pane)) {
            self.notifier.close(pane)
        }
        if self.is_active() {
            let tab = shell.space().active();
            let page = shell.page();
            let arrived = self.seen_tab.replace(Some(tab)) != Some(tab);
            for &pane in page.terminals.keys() {
                if pane == page.focus || (arrived && page.visible(pane)) {
                    self.signal(attention.see(pane).signal)
                }
            }
        }
        drop((attention, shell));
        self.settle_cards();
        self.marks()
    }
    pub(crate) fn marks(self: &Rc<Self>) {
        let shell = self.shell.borrow();
        let attention = self.attention.borrow();
        for (scope, dot) in self.dots.borrow().iter() {
            let pages = match scope {
                Scope::Machine(filter) => {
                    let spaces = shell.spaces.iter().filter(|space| filter.shows(space));
                    Some(spaces.flat_map(|space| space.pages.values()).collect())
                }
                Scope::Workspace(index) => {
                    shell.spaces.get(*index).map(|s| s.pages.values().collect())
                }
                Scope::Tab(tab) => shell.space().pages.get(tab).map(|page| vec![page]),
            };
            let panes = pages
                .into_iter()
                .flatten()
                .flat_map(|page| page.terminals.keys().copied());
            match scope {
                Scope::Machine(_) => paint(dot, attention.corner(panes)),
                Scope::Workspace(_) => {
                    crate::features::agents::state_mark::show(dot, attention.corner(panes))
                }
                Scope::Tab(_) => {
                    let state = attention.tab(panes);
                    crate::features::agents::state_mark::show(dot, state);
                    if let Some(slot) = dot.parent() {
                        slot.set_visible(state != AgentState::Idle)
                    }
                }
            }
        }
        for view in self.views.borrow().values() {
            for pane in view.panes.values() {
                paint(&pane.dot, attention.shown(pane.id));
                pane.dot
                    .set_tooltip_text(attention.caption(pane.id).as_deref())
            }
        }
        drop((attention, shell));
        self.brands();
        self.list_agents()
    }
    /// Shows what runs in each pane and where in its header, and what runs in each tab's focused pane in its chip.
    pub(super) fn brands(&self) {
        let (Ok(shell), Ok(views)) = (self.shell.try_borrow(), self.views.try_borrow()) else {
            return;
        };
        let (attention, reports) = (self.attention.borrow(), self.terminals.borrow());
        let names = Names::new(&reports, &attention);
        let agent = |pane: i64| attention.report(pane).map(|report| report.app.as_str());
        for space in &shell.spaces {
            let home = shell.home(space.machine.as_ref().map(|m| m.id.as_str()));
            for (tab, page) in &space.pages {
                let Some(view) = views.get(tab) else {
                    continue;
                };
                for pane in view.panes.values() {
                    let Some(terminal) = page.terminals.get(&pane.id) else {
                        continue;
                    };
                    let shown = running(page, pane.id, agent(pane.id), &reports);
                    let named = terminal.record.as_ref().and_then(|r| r.name.clone());
                    let facts = names.facts(pane.id, terminal, terminal.cwd.clone());
                    let header = pane_header(named, shown.name.clone(), &facts, home.clone());
                    pane.show(&shown, &header)
                }
            }
        }
        for (tab, mark) in self.chips.borrow().iter() {
            let Some(page) = shell.space().pages.get(tab) else {
                continue;
            };
            let brand = match page.terminals.get(&page.focus) {
                Some(focused) if focused.page.is_some() => {
                    crate::features::pages::page_surface::WEB
                }
                _ => running(page, page.focus, agent(page.focus), &reports).brand,
            };
            super::chip::show(mark, IconBadgeSize::Small, brand)
        }
    }
    /// The brand the pane `pane` shows, `agent` being the agent that reports in it.
    pub(crate) fn brand_of(&self, pane: i64, agent: Option<&str>) -> super::brand::Brand {
        let shell = self.shell.borrow();
        let Some((space, tab)) = shell.place_of(pane) else {
            return identity::running(agent, None).brand;
        };
        let page = &shell.spaces[space].pages[&tab];
        running(page, pane, agent, &self.terminals.borrow()).brand
    }
    pub fn dot_of(&self, tab: Option<i64>) -> Option<gtk4::Box> {
        let selected = self.shell.borrow().selected;
        let dots = self.dots.borrow();
        let mut dots = dots.iter();
        dots.find_map(|(scope, dot)| match (scope, tab) {
            (Scope::Tab(id), Some(tab)) if *id == tab => Some(dot.clone()),
            (Scope::Workspace(index), None) if *index == selected => Some(dot.clone()),
            _ => None,
        })
    }
    pub fn status(self: &Rc<Self>, pane: i64, update: Update) {
        self.take_status(pane, update, false)
    }
    fn take_status(self: &Rc<Self>, pane: i64, update: Update, kept: bool) {
        let watched = self.is_active() && self.shell.borrow().page().focus == pane;
        if matches!(update, Update::Report(_)) {
            self.live_agents.borrow_mut().reported(pane)
        }
        let update = self.named(|names| names.shown(&self.shell.borrow(), pane, update));
        let mut attention = self.attention.borrow_mut();
        let change = if kept {
            attention.adopt(pane, update, watched)
        } else {
            attention.ingest(pane, update, watched)
        };
        drop(attention);
        self.show_names();
        let shown = change.shown;
        self.signal(change.signal);
        if shown {
            return self.marks();
        }
        self.brands();
        self.list_agents();
        let caption = self.attention.borrow().caption(pane);
        for view in self.views.borrow().values() {
            if let Some(view) = view.panes.get(&pane) {
                view.dot.set_tooltip_text(caption.as_deref())
            }
        }
    }
    /// Keeps what zen-server reported, and shows each status on the pane that holds its terminal, if one does.
    pub fn server_facts(self: &Rc<Self>, facts: Vec<Fact>) {
        let applied = self.terminals.borrow_mut().apply(facts);
        self.follow_folders();
        if applied.renamed {
            self.show_names();
            self.show_tool_cards()
        }
        for Status {
            address,
            update,
            kept,
        } in applied.statuses
        {
            let pane = self.shell.borrow().pane_at(&address);
            if let Some(pane) = pane {
                self.take_status(pane, update, kept)
            }
        }
        for address in applied.exits {
            self.program_exited(&address)
        }
    }
    /// Runs `read` with the names of what each terminal reports now.
    pub(crate) fn named<R>(&self, read: impl FnOnce(&Names) -> R) -> R {
        let (terminals, attention) = (self.terminals.borrow(), self.attention.borrow());
        read(&Names::new(&terminals, &attention))
    }
    /// Runs `work` on the shell, with what the app last heard of each terminal and agent. `bound` has the token and
    /// terminal of each mounted pane.
    pub(crate) fn with_scene<R>(
        &self,
        bound: &HashMap<i64, Binding>,
        work: impl FnOnce(&mut Scene) -> R,
    ) -> R {
        let rect = self.rect();
        let drawn = rect.width > 0. && rect.height > 0.;
        let (terminals, attention) = (self.terminals.borrow(), self.attention.borrow());
        work(&mut Scene {
            shell: &mut self.shell.borrow_mut(),
            bound,
            names: Names::new(&terminals, &attention),
            agents: &self.live_agents.borrow(),
            size: match drawn {
                true => (rect.width, rect.height),
                false => (1100., 720.),
            },
            changes: vec![],
        })
    }
    // A title can change many times a second, so each label changes in place and nothing is rebuilt.
    pub(crate) fn show_names(self: &Rc<Self>) {
        let Ok(shell) = self.shell.try_borrow() else {
            return;
        };
        let space = shell.space();
        let named = |button: &gtk4::Button, label: &gtk4::Label, name: String| {
            if label.text() != name {
                label.set_text(&name);
                button.set_tooltip_text(Some(&name))
            }
        };
        self.named(|names| {
            for (tab, button, label) in self.tab_names.borrow().iter() {
                if let Some(page) = space.pages.get(tab) {
                    named(button, label, names.tab(page))
                }
            }
            for (index, button, label) in self.row_names.borrow().iter() {
                if let Some(space) = shell.spaces.get(*index) {
                    named(button, label, names.workspace(space))
                }
            }
            self.name_cards(&shell, names)
        });
        drop(shell);
        self.brands();
        self.list_agents()
    }
    // A pane that appears for a terminal that already reported, as another machine's do at launch, takes its folder.
    fn follow_folders(&self) {
        let moved =
            terminals::follow_folders(&mut self.shell.borrow_mut(), &self.terminals.borrow());
        if moved {
            self.host.layout_changed(&self.shell.borrow())
        }
    }
    // A pane that appears for a terminal that already reported, as another machine's do at launch, starts from it.
    fn adopt_kept_statuses(self: &Rc<Self>) {
        let kept = terminals::unshown(
            &self.shell.borrow(),
            &self.terminals.borrow(),
            &self.attention.borrow(),
        );
        for (pane, update) in kept {
            self.take_status(pane, update, true)
        }
    }
    pub fn reveal(self: &Rc<Self>, pane: i64) {
        if !self.shell.borrow_mut().reveal(pane) {
            return;
        }
        self.window().present();
        let change = self.attention.borrow_mut().see(pane);
        self.signal(change.signal);
        self.refresh()
    }
    pub fn hide(self: &Rc<Self>, pane: i64) {
        let slot = self.shell.borrow().page().slot(pane);
        match slot {
            Some(slot) => self.toggle(slot),
            None => self.hide_float(pane),
        }
    }
    pub(crate) fn grab(&self) {
        if self.confirm.grab() {
            return;
        }
        if self.palette.kind().is_some() {
            self.palette.entry().grab_focus();
            return;
        }
        if let Some((_, widget)) = self.shown_tool() {
            widget.grab_focus();
            return;
        }
        let s = self.shell.borrow();
        if let Some(cursor) = s.sidebar_cursor {
            let rows = self.rows.borrow();
            let agents = self.agent_rows.borrow();
            let mut listed = rows.iter().chain(agents.iter());
            if let Some(row) = listed.nth(cursor.min((rows.len() + agents.len()).max(1) - 1)) {
                row.grab_focus();
                return;
            }
        }
        let views = self.views.borrow();
        if let Some(p) = views[&s.space().active()].panes.get(&s.page().focus) {
            p.grab_focus();
        }
    }
    /// Whether a rename field is open, which a redraw would close.
    pub fn renaming(&self) -> bool {
        self.renaming.borrow().is_some()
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
    pub fn resize_right(self: &Rc<Self>, delta: f64) {
        let tab = self.shell.borrow().space().active();
        let width = self.views.borrow()[&tab].size().width;
        let mut shell = self.shell.borrow_mut();
        shell.page_mut().resize_right(delta, width);
        self.views.borrow()[&tab].resize(shell.page());
        self.host.rendered(&shell);
    }
    /// Hides Scratch for a press at `x`, `y` of the tab that lands beside it, and says whether it did.
    pub fn dismiss_scratch(self: &Rc<Self>, x: f64, y: f64) -> bool {
        let shell = self.shell.borrow();
        let size = self.views.borrow()[&shell.space().active()].size();
        let beside = split_view::dismisses_scratch(shell.page(), x, y, size);
        drop(shell);
        if beside {
            self.hide_floating()
        }
        beside
    }
    /// Moves the sidebar's keyboard cursor, or activates the row it is on.
    pub fn sidebar_key(self: &Rc<Self>, key: Key) {
        let entries = sidebar::entries(&self.shell.borrow(), &self.agents.borrow());
        self.shell.borrow_mut().sidebar_key(key, &entries);
        self.refresh()
    }
    pub fn resize(self: &Rc<Self>, id: i64, delta: f64) {
        let rect = self.rect();
        let mut shell = self.shell.borrow_mut();
        shell.page_mut().resize(id, delta, rect);
        self.views.borrow()[&shell.space().active()].resize(shell.page());
        self.host.rendered(&shell);
    }
    pub fn focus(self: &Rc<Self>, id: i64) {
        let shell = self.shell.borrow();
        let moved = shell.page().focus != id || shell.sidebar_cursor.is_some();
        drop(shell);
        if moved {
            let mut shell = self.shell.borrow_mut();
            shell.sidebar_cursor = None;
            shell.page_mut().focus(id);
            drop(shell);
            self.refresh()
        }
    }
    pub fn pane_action(self: &Rc<Self>, id: i64, action: Action) {
        self.shell.borrow_mut().page_mut().focus(id);
        self.run(action)
    }
    pub fn toggle(self: &Rc<Self>, slot: Slot) {
        self.run(slot.toggle_action())
    }
    fn toggle_palette(self: &Rc<Self>, kind: Kind) {
        palette::toggle(self, kind);
        self.show_toggles()
    }
    pub fn run(self: &Rc<Self>, action: Action) {
        let effect = self.dispatch(action);
        self.apply(effect)
    }
    fn focused_content(&self) -> Option<Content> {
        if let Some((_, widget)) = self.shown_tool() {
            return Some(Content::Terminal(widget));
        }
        let s = self.shell.borrow();
        let views = self.views.borrow();
        let pane = views[&s.space().active()].panes.get(&s.page().focus)?;
        Some(match &pane.content {
            Content::Terminal(widget) => Content::Terminal(widget.clone()),
            Content::Page(page, header) => Content::Page(page.clone(), header.clone()),
        })
    }
    fn run_in_terminal(&self, cmd: C) {
        let Some(Content::Terminal(widget)) = self.focused_content() else {
            return;
        };
        _ = match cmd {
            C::ScrollToTop => widget.scroll(Scroll::Top),
            C::ScrollToBottom => widget.scroll(Scroll::Bottom),
            C::ScrollPageUp => widget.scroll(Scroll::PageUp),
            C::ScrollPageDown => widget.scroll(Scroll::PageDown),
            C::ScrollToSelection => widget.scroll(Scroll::Selection),
            C::JumpToPreviousPrompt => widget.scroll(Scroll::PreviousPrompt),
            C::JumpToNextPrompt => widget.scroll(Scroll::NextPrompt),
            C::ClearScreen => widget.clear_screen(),
            C::SelectAll => widget.select_all(),
            C::PasteSelection => widget.paste_selection(),
            C::WriteScreenFile => widget.write_screen_file(ScreenFilePath::Paste),
            C::WriteScreenFileCopy => widget.write_screen_file(ScreenFilePath::Copy),
            C::WriteScreenFileOpen => widget.write_screen_file(ScreenFilePath::Open),
            _ => false,
        }
    }
    fn step_font_size(&self, points: f64) {
        let range = config_range("font-size").expect("font-size has a range");
        self.resize_font(&|size| (size + points).clamp(range.min, range.max))
    }
    fn reset_font_size(&self) {
        let size = self.shell.borrow().config.font_size;
        self.resize_font(&|_| size)
    }
    fn resize_font(&self, resize: &dyn Fn(f64) -> f64) {
        let resized = self.host.restyle(&|shown| SurfaceConfig {
            font_size: shown.font_size.map(resize),
            ..shown.clone()
        });
        if let Some(size) = resized {
            self.notices.read_out(&notice_font_size(size))
        }
    }
    fn dispatch(self: &Rc<Self>, action: Action) -> Effect {
        let (rect, float) = (self.rect(), self.open_float());
        let refused = refusal(&self.shell.borrow(), &action, rect, float);
        match refused {
            Some(notice) => Effect::Refused(notice),
            None if self.asks_before(&action) => Effect::Render,
            None => self.shell.borrow_mut().dispatch(action, rect),
        }
    }
    fn report_issue(&self) {
        let address = zenterm_core::new_issue_address();
        let notices = self.notices.clone();
        gtk4::UriLauncher::new(&address).launch(
            Some(&self.window()),
            gtk4::gio::Cancellable::NONE,
            move |opened| match opened {
                Err(error) if !error.matches(gtk4::DialogError::Dismissed) => {
                    notices.tell_until_dismissed(Notice {
                        variant: NoticeVariant::Warning,
                        title: "Can't Open Your Browser".to_string(),
                        message: format!("Report the issue at {address}"),
                    });
                }
                _ => {}
            },
        )
    }
    pub(crate) fn apply(self: &Rc<Self>, effect: Effect) {
        match effect {
            Effect::Render => self.refresh(),
            Effect::Refused(notice) => self.notices.refuse(notice),
            Effect::Reload => {
                self.reload(true);
                self.refresh()
            }
            Effect::ToolFloat(id) => self.toggle_tool(&id),
            Effect::Host(action) => match (action, self.focused_content()) {
                (Action::CopyToClipboard, Some(Content::Terminal(widget))) => {
                    _ = widget.copy_selection()
                }
                (Action::PasteFromClipboard, Some(Content::Terminal(widget))) => {
                    _ = widget.paste_clipboard()
                }
                (Action::CopyToClipboard, Some(Content::Page(page, _))) => page.copy(),
                (Action::PasteFromClipboard, Some(Content::Page(page, _))) => page.paste(),
                (action, _) => eprintln!("No terminal host for {}", action.token()),
            },
            Effect::Window(cmd) => match cmd {
                C::CloseWindow => self.window().close(),
                C::NewWindow => self.window().application().unwrap().activate(),
                C::ToggleCommandPalette => self.toggle_palette(Kind::Commands),
                C::ToggleWorkspacePicker => self.toggle_palette(Kind::Workspaces),
                C::ToggleAgentPicker => self.toggle_palette(Kind::Agents),
                C::NextWaitingAgent => self.jump_to_waiting(),
                C::DismissToast => self.notices.dismiss_oldest(),
                C::DismissAllToasts => self.notices.dismiss_all(),
                cmd if pages::runs(cmd) => pages::run(self, cmd),
                cmd if runs_in_terminal(cmd) => self.run_in_terminal(cmd),
                C::IncreaseFontSize => self.step_font_size(1.0),
                C::DecreaseFontSize => self.step_font_size(-1.0),
                C::ResetFontSize => self.reset_font_size(),
                C::ReportIssue => self.report_issue(),
                C::FillScreen => {
                    let w = self.window();
                    w.set_fullscreened(!w.is_fullscreen())
                }
                _ => self.rename(cmd == C::RenameWorkspace),
            },
        }
    }
    // A text field and a page use some terminal shortcuts themselves, such as Shift+Home.
    fn leaves_to_field_or_page(&self, action: &Action, editing: bool) -> bool {
        matches!(action, Action::Command(cmd) if runs_in_terminal(*cmd))
            && (editing || matches!(self.focused_content(), Some(Content::Page(..))))
    }
    fn keys(self: &Rc<Self>, window: &gtk4::ApplicationWindow) {
        let keys = gtk4::EventControllerKey::new();
        keys.set_propagation_phase(gtk4::PropagationPhase::Capture);
        let weak = Rc::downgrade(self);
        keys.connect_key_pressed(move |keys, key, code, flags| {
            let Some(ui) = weak.upgrade() else {
                return glib::Propagation::Proceed;
            };
            if confirm::key(&ui, key, code) || palette::key(&ui, key, flags) {
                return glib::Propagation::Stop;
            }
            let field = RootExt::focus(&ui.window()).filter(|w| w.is::<gtk4::Editable>());
            let editing = field.is_some();
            let listed = ui.rows.borrow().len() + ui.agent_rows.borrow().len() > 0;
            let in_sidebar = ui.shell.borrow().sidebar_cursor.is_some() && listed && !editing;
            let action = lookup(keys, code, flags, &ui.shell.borrow().keymap);
            let bare = (flags & gtk4::accelerator_get_default_mod_mask()).is_empty();
            if let Some(key) =
                sidebar_key(keys.current_event(), bare, action.as_ref()).filter(|_| in_sidebar)
            {
                ui.sidebar_key(key);
                return glib::Propagation::Stop;
            }
            let Some(action) = action else {
                return glib::Propagation::Proceed;
            };
            let field_action = match action {
                Action::CopyToClipboard => Some("clipboard.copy"),
                Action::PasteFromClipboard => Some("clipboard.paste"),
                _ => None,
            };
            if let (Some(field), Some(name)) = (&field, field_action) {
                _ = field.activate_action(name, None);
                return glib::Propagation::Stop;
            }
            if ui.palette.kind().is_some() && !palette::passes(&action)
                || pages::passes(&ui, &action)
                || ui.leaves_to_field_or_page(&action, editing)
            {
                return glib::Propagation::Proceed;
            }
            let effect = ui.dispatch(action);
            if effect.unhandled() {
                return glib::Propagation::Proceed;
            }
            ui.apply(effect);
            glib::Propagation::Stop
        });
        let weak = Rc::downgrade(self);
        keys.connect_key_released(move |_, _, code, _| {
            if let Some(ui) = weak.upgrade() {
                ui.confirm.released(code)
            }
        });
        window.add_controller(keys)
    }
}
// The sidebar's own keys while it has the keyboard: bare j, k, the arrows, Enter and Escape, and the pane
// navigation chords.
fn sidebar_key(event: Option<gdk::Event>, bare: bool, action: Option<&Action>) -> Option<Key> {
    match action {
        Some(Action::Command(C::NavUp)) => return Some(Key::Up),
        Some(Action::Command(C::NavDown)) => return Some(Key::Down),
        _ => (),
    }
    let key = event?.downcast::<gdk::KeyEvent>().ok()?.keyval();
    match key {
        gdk::Key::j | gdk::Key::Down if bare => Some(Key::Down),
        gdk::Key::k | gdk::Key::Up if bare => Some(Key::Up),
        gdk::Key::Return | gdk::Key::KP_Enter if bare => Some(Key::Activate),
        gdk::Key::Escape if bare => Some(Key::Leave),
        _ => None,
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
    if let Some(action) = keymap.lookup(&KeyChord::pressed(modifiers, &key)?) {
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
            .lookup(&KeyChord::pressed(modifiers, &c.to_string())?)
            .cloned()
    })
}
