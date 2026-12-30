use super::{
    attention::Update,
    brand::Brand,
    chip,
    css::IconButtonSize,
    dnd::{self, Payload},
    state::{Page, Shell, Slot},
    tool_floats::{Launch, Ran},
    window::{Window, dot, icon_button, set_current},
};
use gtk4::{Orientation::Horizontal, Orientation::Vertical, prelude::*};
use std::rc::Rc;
use zenterm_core::{
    commands::CommandId as C,
    keymap::KeyAction,
    layout::Terminal,
    tokens::{IconBadgeSize, Spacing},
};
use zenterm_ghostty::{Event, GhosttyWidget};

/// What a probe hands back, or `None` when it could not run.
pub type ProbeDone = Box<dyn FnOnce(Option<Ran>)>;

pub trait PaneHost {
    fn mount(
        &self,
        id: i64,
        terminal: &Terminal,
        title: &gtk4::Label,
        status: Box<dyn Fn(Update)>,
    ) -> Result<GhosttyWidget, String>;
    fn action(&self, id: i64, widget: &GhosttyWidget, action: KeyAction);
    /// Runs after each render with the shell it drew, so the host can let go of panes it no longer shows.
    fn rendered(&self, _shell: &Shell) {}
    /// Runs when the shell's layout changed with nothing to draw, as when a pane's folder follows its terminal.
    fn layout_changed(&self, _shell: &Shell) {}
    /// Runs as the window closes. The app stays open while `hold` lives, for work the close has to finish.
    fn closing(&self, _shell: &Shell, _hold: gtk4::gio::ApplicationHoldGuard) {}
    /// Gives pane `id`, which shows nowhere yet, the size in logical pixels it will show at.
    fn attach_unshown(&self, _id: i64, _width: i32, _height: i32) {}
    /// Docks float pane `id` through its terminal's server, which answers later. False for a host with no server,
    /// whose window docks the float itself.
    fn dock(&self, _id: i64) -> bool {
        false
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
        title: &gtk4::Label,
        status: Box<dyn Fn(Update)>,
    ) -> Result<GhosttyWidget, String> {
        let title = title.clone();
        let widget = GhosttyWidget::new(move |event| {
            if let Some(update) = Update::surface(&event) {
                status(update)
            } else if let Event::Title(text) = event {
                title.set_text(&text)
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
        let title = gtk4::Label::new(None);
        self.mount(0, &super::state::terminal(""), &title, Box::new(|_| ()))
    }
    fn action(&self, _: i64, widget: &GhosttyWidget, action: KeyAction) {
        match action {
            KeyAction::CopyToClipboard => {
                if let Some(text) = widget.read_screen_text() {
                    widget.clipboard().set_text(&text)
                }
            }
            KeyAction::PasteFromClipboard => {
                let weak = widget.downgrade();
                widget.clipboard().read_text_async(
                    None::<&gtk4::gio::Cancellable>,
                    move |result| {
                        if let (Some(widget), Ok(Some(text))) = (weak.upgrade(), result) {
                            widget.feed_output(text.as_bytes())
                        }
                    },
                );
            }
            _ => eprintln!("No terminal host for {}", action.token()),
        }
    }
}

pub struct PaneView {
    pub id: i64,
    pub card: gtk4::Box,
    pub widget: GhosttyWidget,
    pub dot: gtk4::Box,
    pub mark: gtk4::Image,
    title: gtk4::Label,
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
        let title = gtk4::Label::new(Some("Terminal"));
        title.set_ellipsize(gtk4::pango::EllipsizeMode::End);
        title.add_css_class("title");
        let subtitle = gtk4::Label::new(terminal.cwd.as_deref());
        subtitle.set_ellipsize(gtk4::pango::EllipsizeMode::Start);
        subtitle.set_hexpand(true);
        subtitle.set_xalign(0.);
        header.append(&title);
        header.append(&subtitle);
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
        let widget = ui.host.mount(id, terminal, &title, Box::new(status))?;
        widget.set_vexpand(true);
        widget.set_hexpand(true);
        card.append(&widget);
        let click = gtk4::GestureClick::new();
        click.set_propagation_phase(gtk4::PropagationPhase::Capture);
        let weak = Rc::downgrade(ui);
        click.connect_pressed(move |_, _, _, _| {
            if let Some(ui) = weak.upgrade() {
                ui.focus(id)
            }
        });
        card.add_controller(click);
        let weak = Rc::downgrade(ui);
        title.connect_label_notify(move |_| {
            if let Some(ui) = weak.upgrade() {
                ui.brands()
            }
        });
        Ok(Self {
            id,
            card,
            widget,
            dot,
            mark,
            title,
            header,
            splits,
            dock,
            hide,
            zoom,
            close,
        })
    }
    /// The title the pane's program last set.
    pub fn title(&self) -> String {
        self.title.text().to_string()
    }
    /// The brand of the pane's program, or of the agent that reports as `agent` in it.
    pub fn brand(&self, agent: Option<&str>) -> Brand {
        Brand::of_pane(agent, &self.title.text())
    }
    pub fn update(&self, page: &Page, headers: bool) {
        let slot = page.slot(self.id);
        let float = page.is_float(self.id);
        let carded = page.in_float_slot(self.id);
        if carded {
            self.card.add_css_class("scratch")
        } else {
            self.card.remove_css_class("scratch")
        }
        self.card.set_visible(page.visible(self.id));
        self.header.set_visible(headers);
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
