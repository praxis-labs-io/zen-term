use super::{
    attention::Update,
    brand::{self, Brand},
    dnd::{self, Payload},
    state::{Page, Shell, Slot},
    window::{Window, dot, icon_button},
};
use gtk4::{Orientation::Horizontal, Orientation::Vertical, prelude::*};
use std::rc::Rc;
use zenterm_core::{commands::CommandId as C, keymap::KeyAction, layout::Terminal};
use zenterm_ghostty::{Event, GhosttyWidget};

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
    /// Runs as the window closes. The app stays open while `hold` lives, for work the close has to finish.
    fn closing(&self, _shell: &Shell, _hold: gtk4::gio::ApplicationHoldGuard) {}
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
    header: gtk4::Box,
    splits: [gtk4::Button; 2],
    hide: gtk4::Button,
    pub zoom: gtk4::Button,
}

// `ChromeMetrics.Spacing.s2` on the Mac, between a pane header's actions.
const ACTION_SPACING: i32 = 2;

/// An image for a brand's mark, at the size of the text beside it.
pub fn mark() -> gtk4::Image {
    let image = gtk4::Image::from_icon_name(&brand::SHELL.icon());
    image.add_css_class("mark");
    image
}
pub fn show_brand(image: &gtk4::Image, brand: Brand) {
    let icon = brand.icon();
    if image.icon_name().as_deref() != Some(icon.as_str()) {
        image.set_icon_name(Some(&icon));
        image.set_tooltip_text(Some(brand.name))
    }
}
impl PaneView {
    pub fn new(ui: &Rc<Window>, page: &Page, id: i64) -> Result<Self, String> {
        let terminal = &page.terminals[&id];
        let slot = page.slot(id);
        let card = gtk4::Box::new(Vertical, 0);
        card.add_css_class("pane");
        card.set_overflow(gtk4::Overflow::Hidden);
        card.set_widget_name(&id.to_string());
        if slot == Some(Slot::Scratch) {
            card.add_css_class("scratch")
        }
        let header = gtk4::Box::new(Horizontal, 4);
        header.add_css_class("header");
        dnd::source(ui, &header, Payload::Pane(id));
        let mark = mark();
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
            icon_button(ui, icon, tip, move |ui| {
                ui.pane_action(id, KeyAction::Command(cmd))
            })
        };
        header.append(&dot);
        let actions = gtk4::Box::new(Horizontal, ACTION_SPACING);
        let splits = [
            command(
                "zen-split-down-symbolic",
                "Split horizontally",
                C::SplitHorizontal,
            ),
            command(
                "zen-split-right-symbolic",
                "Split vertically",
                C::SplitVertical,
            ),
        ];
        let hide = icon_button(ui, "zen-hide-symbolic", "Hide", move |ui| ui.hide(id));
        let zoom = command(
            "zen-maximize-symbolic",
            "Toggle Focus Mode",
            C::ToggleFocusMode,
        );
        let close = command("zen-close-symbolic", "Close pane", C::ClosePane);
        for action in [&splits[0], &splits[1], &hide, &zoom, &close] {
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
            hide,
            zoom,
        })
    }
    /// The brand of the pane's program, or of the agent that reports as `agent` in it.
    pub fn brand(&self, agent: Option<&str>) -> Brand {
        Brand::of_pane(agent, &self.title.text())
    }
    pub fn update(&self, page: &Page, headers: bool) {
        let slot = page.slot(self.id);
        self.card.set_visible(page.visible(self.id));
        self.header.set_visible(headers);
        for split in &self.splits {
            split.set_visible(slot.is_none() && !page.zoom)
        }
        self.hide.set_visible(slot.is_some());
        self.zoom
            .set_visible(slot != Some(Slot::Scratch) && (page.zoom || page.shared()));
        self.zoom.set_icon_name(if page.zoom {
            "zen-minimize-symbolic"
        } else {
            "zen-maximize-symbolic"
        });
        if page.shared() && page.focus == self.id && slot != Some(Slot::Scratch) {
            self.card.add_css_class("focused")
        } else {
            self.card.remove_css_class("focused")
        }
    }
}
