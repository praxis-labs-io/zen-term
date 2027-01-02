use super::identity::Running;
use crate::chrome::{
    chip,
    css::IconButtonSize,
    state::{Page, Shell, Slot},
    window::{Window, dot, icon_button, set_current},
};
use crate::features::{
    agents::reports::Update,
    nav_drag::dnd::{self, Payload},
    pages::page_header::PageHeader,
    pages::page_surface::PageSurface,
    pages::pages,
    tool_floats::tool_floats::{Launch, Ran},
};
use gtk4::{Orientation::Horizontal, Orientation::Vertical, prelude::*};
use std::{cell::RefCell, rc::Rc};
use zenterm_core::{
    commands::CommandId as C,
    keymap::KeyAction,
    layout::Terminal,
    naming::PaneHeaderText,
    tokens::{IconBadgeSize, Spacing},
};
use zenterm_ghostty::{Event, GhosttyWidget, SurfaceConfig};

/// What a probe hands back, or `None` when it could not run.
pub type ProbeDone = Box<dyn FnOnce(Option<Ran>)>;

pub trait PaneHost {
    /// Mounts pane `id` on `terminal`. `title` gets each title its program sets, `status` each status it reports.
    fn mount(
        &self,
        id: i64,
        terminal: &Terminal,
        title: Box<dyn Fn(&str)>,
        status: Box<dyn Fn(Update)>,
    ) -> Result<GhosttyWidget, String>;
    /// Runs after each render with the shell it drew, so the host can let go of panes it no longer shows.
    fn rendered(&self, _shell: &Shell) {}
    /// Runs when the shell's layout changed with nothing to draw, as when a pane's folder follows its terminal.
    fn layout_changed(&self, _shell: &Shell) {}
    /// Runs as the window closes. The app stays open while `hold` lives, for work the close has to finish.
    fn closing(&self, _shell: &Shell, _hold: gtk4::gio::ApplicationHoldGuard) {}
    /// Gives pane `id`, which shows nowhere yet, the size in logical pixels it will show at.
    fn attach_unshown(&self, _id: i64, _width: i32, _height: i32) {}
    /// Gives every terminal, shown or not, and each one mounted later the config `next` answers for the one they
    /// have, and returns its font size in points. None for a host with no terminals of its own.
    fn restyle(&self, _next: &dyn Fn(&SurfaceConfig) -> SurfaceConfig) -> Option<f64> {
        None
    }
    /// Docks float pane `id` through its terminal's server, which answers later. False for a host with no server,
    /// whose window docks the float itself.
    fn dock(&self, _id: i64) -> bool {
        false
    }
    /// What serves the folders of the files pages show, none for a host with no server.
    fn page_folders(&self) -> Option<Rc<crate::features::pages::page_folders::PageFolders>> {
        None
    }
    /// The pane token a page pane takes: `wanted` unless a pane in `held` has it, else a new one.
    fn claim_page_token(&self, wanted: Option<i64>, held: Vec<i64>) -> i64 {
        wanted
            .filter(|token| !held.contains(token))
            .unwrap_or_else(|| {
                held.iter()
                    .chain(wanted.as_ref())
                    .max()
                    .map_or(1, |top| top + 1)
            })
    }
    /// Starts tool float `pane`'s terminal from `launch` and mounts it. Its end reaches the window's `tool_ended`.
    fn mount_tool(&self, pane: i64, launch: &Launch) -> Result<GhosttyWidget, String>;
    /// Runs `argv` with no terminal in `cwd` on `machine`, `None` being this server's, then hands `done` its exit code
    /// and output. `done` gets `None` when it could not run, as from a host with no server.
    fn probe(
        &self,
        _argv: Vec<String>,
        _cwd: Option<String>,
        _machine: Option<String>,
        done: ProbeDone,
    ) {
        done(None)
    }
}

pub struct Preview;
impl PaneHost for Preview {
    fn mount(
        &self,
        _: i64,
        _: &Terminal,
        title: Box<dyn Fn(&str)>,
        status: Box<dyn Fn(Update)>,
    ) -> Result<GhosttyWidget, String> {
        let widget = GhosttyWidget::new(move |event| {
            if let Some(update) = Update::surface(&event) {
                status(update)
            } else if let Event::Title(text) = event {
                title(&text)
            }
        })?;
        widget.add_tick_callback(|w, _| {
            if w.width() < 1 {
                return gtk4::glib::ControlFlow::Continue;
            }
            w.feed_output(b"\x1b]2;ZenTerm\x07ZenTerm\r\n");
            gtk4::glib::ControlFlow::Break
        });
        Ok(widget)
    }
    fn mount_tool(&self, _: i64, _: &Launch) -> Result<GhosttyWidget, String> {
        let ignored = |_: &str| ();
        self.mount(
            0,
            &crate::chrome::state::terminal(""),
            Box::new(ignored),
            Box::new(|_| ()),
        )
    }
}

/// What a pane shows: a terminal, or a web page under its own part of the header.
pub enum Content {
    Terminal(GhosttyWidget),
    Page(Rc<PageSurface>, Rc<PageHeader>),
}

pub struct PaneView {
    pub id: i64,
    pub card: gtk4::Box,
    pub content: Content,
    pub dot: gtk4::Box,
    pub mark: gtk4::Image,
    title: Rc<RefCell<String>>,
    pub(crate) name: gtk4::Label,
    pub(crate) path: gtk4::Label,
    pub(super) header: gtk4::Box,
    splits: [gtk4::Button; 2],
    dock: gtk4::Button,
    hide: gtk4::Button,
    pub zoom: gtk4::Button,
    close: gtk4::Button,
}

type Tip = (&'static str, Option<KeyAction>);

/// The hide button's tooltip for pane `id`, in the Mac's words: a float minimizes, Scratch and a drawer hide.
pub fn hide_tip(page: &Page, id: i64) -> Tip {
    match page.slot(id) {
        _ if page.is_float(id) => ("Minimize", Some(KeyAction::Command(C::ClosePane))),
        Some(Slot::Scratch) => ("Hide Scratch", Some(Slot::Scratch.toggle_action())),
        Some(slot) => ("Hide Drawer", Some(slot.toggle_action())),
        None => ("", None),
    }
}
/// The close button's tooltip for pane `id`, in the Mac's words: a float or Scratch ends with no shortcut.
pub fn close_tip(page: &Page, id: i64) -> Tip {
    if page.is_float(id) || page.slot(id) == Some(Slot::Scratch) {
        ("Close", None)
    } else {
        ("Close Pane", Some(KeyAction::Command(C::ClosePane)))
    }
}

impl PaneView {
    pub fn new(ui: &Rc<Window>, page: &Page, id: i64) -> Result<Self, String> {
        let terminal = &page.terminals[&id];
        let card = gtk4::Box::new(Vertical, 0);
        card.add_css_class("pane");
        card.set_overflow(gtk4::Overflow::Hidden);
        card.set_widget_name(&id.to_string());
        let header = gtk4::Box::new(Horizontal, Spacing::S8);
        header.add_css_class("header");
        dnd::source(ui, &header, Payload::Pane(id));
        let mark = chip::new(IconBadgeSize::Small);
        header.append(&mark);
        let dot = dot();
        let name = gtk4::Label::new(None);
        name.set_ellipsize(gtk4::pango::EllipsizeMode::End);
        name.add_css_class("name");
        let path = gtk4::Label::new(None);
        path.set_ellipsize(gtk4::pango::EllipsizeMode::Start);
        path.set_hexpand(true);
        path.set_xalign(0.);
        header.append(&name);
        header.append(&path);
        let command = |icon, tip, cmd| {
            icon_button(
                ui,
                IconButtonSize::Xs,
                icon,
                tip,
                move |_| Some(KeyAction::Command(cmd)),
                move |ui| ui.pane_action(id, KeyAction::Command(cmd)),
            )
        };
        let tipped = |icon, tip: fn(&Page, i64) -> Tip, action: fn(&Rc<Window>, i64)| {
            icon_button(
                ui,
                IconButtonSize::Xs,
                icon,
                "",
                move |ui| tip(ui.shell.borrow().page(), id).1,
                move |ui| action(ui, id),
            )
        };
        header.append(&dot);
        let actions = gtk4::Box::new(Horizontal, Spacing::S2);
        let splits = [
            command(
                "zen-split-down-symbolic",
                "Split Horizontally",
                C::SplitHorizontal,
            ),
            command(
                "zen-split-right-symbolic",
                "Split Vertically",
                C::SplitVertical,
            ),
        ];
        let dock = icon_button(
            ui,
            IconButtonSize::Xs,
            "zen-dock-symbolic",
            "Dock Float",
            |_| Some(KeyAction::Command(C::DockFloat)),
            move |ui| ui.dock(id),
        );
        let hide = tipped("zen-hide-symbolic", hide_tip, |ui, id| ui.hide(id));
        let zoom = command("zen-maximize-symbolic", "Focus Mode", C::ToggleFocusMode);
        let close = tipped("zen-close-symbolic", close_tip, |ui, id| {
            ui.close_from_header(id)
        });
        for action in [&splits[0], &splits[1], &dock, &hide, &zoom, &close] {
            actions.append(action)
        }
        header.append(&actions);
        card.append(&header);
        let weak = Rc::downgrade(ui);
        let status = move |update| {
            if let Some(ui) = weak.upgrade() {
                ui.status(id, update)
            }
        };
        let title = Rc::new(RefCell::new(String::new()));
        let titled = Rc::downgrade(&title);
        let retitle = move |text: &str| {
            if let Some(title) = titled.upgrade() {
                text.clone_into(&mut title.borrow_mut())
            }
        };
        let content = match &terminal.page {
            Some(_) => {
                let page = pages::mount(ui, id, terminal);
                let shown = PageHeader::new(ui, id, &page, &header, &path);
                actions.prepend(&shown.reload);
                actions.prepend(&shown.back);
                shown.arrange(
                    &header,
                    mark.upcast_ref(),
                    &name,
                    &path,
                    &actions,
                    close.upcast_ref(),
                );
                card.append(page.widget());
                Content::Page(page, shown)
            }
            None => {
                let widget = ui
                    .host
                    .mount(id, terminal, Box::new(retitle), Box::new(status))?;
                widget.set_vexpand(true);
                widget.set_hexpand(true);
                card.append(&widget);
                Content::Terminal(widget)
            }
        };
        let click = gtk4::GestureClick::new();
        click.set_propagation_phase(gtk4::PropagationPhase::Capture);
        let weak = Rc::downgrade(ui);
        click.connect_pressed(move |_, _, _, _| {
            if let Some(ui) = weak.upgrade() {
                ui.focus(id)
            }
        });
        card.add_controller(click);
        let view = Self {
            id,
            card,
            content,
            dot,
            mark,
            title,
            name,
            path,
            header,
            splits,
            dock,
            hide,
            zoom,
            close,
        };
        view.follow_page(ui);
        Ok(view)
    }
    fn follow_page(&self, ui: &Rc<Window>) {
        let Content::Page(page, shown) = &self.content else {
            return;
        };
        let (id, ui) = (self.id, Rc::downgrade(ui));
        let (weak, header) = (Rc::downgrade(page), Rc::downgrade(shown));
        let (name, path) = (self.name.downgrade(), self.path.downgrade());
        page.on_change(move || {
            let (Some(ui), Some(page), Some(header), Some(name), Some(path)) = (
                ui.upgrade(),
                weak.upgrade(),
                header.upgrade(),
                name.upgrade(),
                path.upgrade(),
            ) else {
                return;
            };
            header.refresh(&page, Some(&name), &path);
            pages::keep_address(&ui, id, &page);
            ui.show_names();
        });
        shown.refresh(page, Some(&self.name), &self.path);
        chip::show(
            &self.mark,
            IconBadgeSize::Small,
            crate::features::pages::page_surface::WEB,
        );
    }
    /// The terminal the pane shows, `None` for a page.
    pub fn terminal(&self) -> Option<&GhosttyWidget> {
        match &self.content {
            Content::Terminal(widget) => Some(widget),
            Content::Page(..) => None,
        }
    }
    /// Gives the keyboard to the pane: its terminal, its page, or its open address field.
    pub fn grab_focus(&self) {
        match &self.content {
            Content::Terminal(widget) => _ = widget.grab_focus(),
            Content::Page(_, header) if header.editing() => header.grab_focus(),
            Content::Page(page, _) => page.grab_focus(),
        }
    }
    /// Opens a page's address field. A terminal has none.
    pub fn edit_address(&self) {
        if let Content::Page(page, header) = &self.content {
            header.edit(page, &self.path)
        }
    }
    /// The title the pane's program or page last set.
    pub fn title(&self) -> String {
        match &self.content {
            Content::Page(page, _) => page.title(),
            Content::Terminal(_) => self.title.borrow().clone(),
        }
    }
    /// Shows what runs in the pane and where, as the Mac's `PaneHeader` does.
    pub fn show(&self, running: &Running, header: &PaneHeaderText) {
        if matches!(self.content, Content::Page(..)) {
            return;
        }
        chip::show(&self.mark, IconBadgeSize::Small, running.brand);
        if self.name.text() != header.name {
            self.name.set_text(&header.name)
        }
        let path = header.path.as_deref().unwrap_or_default();
        if self.path.text() != path {
            self.path.set_text(path)
        }
    }
    pub fn update(&self, page: &Page, headers: bool, workspace: &str) {
        if let Content::Page(shown, header) = &self.content
            && header.set_workspace(workspace)
        {
            header.refresh(shown, Some(&self.name), &self.path)
        }
        let slot = page.slot(self.id);
        let float = page.is_float(self.id);
        let carded = page.in_float_slot(self.id);
        if carded {
            self.card.add_css_class("scratch")
        } else {
            self.card.remove_css_class("scratch")
        }
        self.card.set_visible(page.visible(self.id));
        self.header
            .set_visible(headers || matches!(self.content, Content::Page(..)));
        for split in &self.splits {
            split.set_visible(slot.is_none() && !float && !page.zoom)
        }
        self.dock.set_visible(float);
        self.hide.set_visible(slot.is_some() || float);
        self.hide.set_tooltip_text(Some(hide_tip(page, self.id).0));
        self.hide.set_icon_name(match slot {
            Some(slot) if !float => slot.icon(),
            _ => "zen-hide-symbolic",
        });
        self.close
            .set_tooltip_text(Some(close_tip(page, self.id).0));
        self.zoom
            .set_visible(!carded && (page.zoom || page.shared()));
        set_current(&self.zoom, page.zoom);
        if page.shared() && page.focus == self.id && !carded {
            self.card.add_css_class("focused")
        } else {
            self.card.remove_css_class("focused")
        }
    }
}
