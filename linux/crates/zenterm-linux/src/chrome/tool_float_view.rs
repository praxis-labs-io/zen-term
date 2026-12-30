// A tool float's card over the tab in front, the same card a float pane shows on, and the window's part in toggling
// one: its checks, its refusals and its end.

use super::{
    brand::{self, Brand},
    chip,
    css::IconButtonSize,
    notify::Notice,
    split_view,
    tool_floats::{self, Live, Opened, Repo, Settled, Step},
    window::{Window, icon_button, set_current},
};
use gtk4::{Orientation::Horizontal, Orientation::Vertical, gdk, glib, prelude::*};
use std::rc::Rc;
use zenterm_core::{
    commands::CommandId as C,
    keymap::KeyAction,
    panes::PaneSize,
    tokens::{IconBadgeSize, Spacing},
    tool_float::FloatPersistence,
};
use zenterm_ghostty::GhosttyWidget;

const BACKDROP: &str = "tool-backdrop";

pub struct ToolCard {
    pub pane: i64,
    pub card: gtk4::Box,
    pub widget: GhosttyWidget,
    mark: gtk4::Image,
    title: gtk4::Label,
    program: gtk4::Label,
    minimize: gtk4::Button,
}

impl ToolCard {
    fn new(ui: &Rc<Window>, live: &Live, launch: &tool_floats::Launch) -> Result<Self, String> {
        let pane = live.pane;
        let card = gtk4::Box::new(Vertical, 0);
        card.add_css_class("pane");
        card.add_css_class("scratch");
        card.set_overflow(gtk4::Overflow::Hidden);
        card.set_widget_name(&format!("tool-{pane}"));
        let header = gtk4::Box::new(Horizontal, Spacing::S8);
        header.add_css_class("header");
        let mark = chip::new(IconBadgeSize::Small);
        header.append(&mark);
        let title = gtk4::Label::new(Some(&live.float.title));
        title.set_ellipsize(gtk4::pango::EllipsizeMode::End);
        title.add_css_class("title");
        header.append(&title);
        let folder = launch
            .cwd
            .as_deref()
            .filter(|_| live.float.command.is_empty());
        let subtitle = gtk4::Label::new(folder);
        subtitle.set_ellipsize(gtk4::pango::EllipsizeMode::Start);
        subtitle.set_hexpand(true);
        subtitle.set_xalign(0.);
        header.append(&subtitle);
        let actions = gtk4::Box::new(Horizontal, Spacing::S2);
        let minimize = icon_button(
            ui,
            IconButtonSize::Xs,
            "zen-hide-symbolic",
            "Minimize",
            |_| Some(KeyAction::Command(C::ClosePane)),
            |ui| ui.hide_tool(),
        );
        let close = icon_button(
            ui,
            IconButtonSize::Xs,
            "zen-close-symbolic",
            "Close",
            |_| None,
            move |ui| ui.end_tool(pane),
        );
        actions.append(&minimize);
        actions.append(&close);
        header.append(&actions);
        card.append(&header);
        let program = gtk4::Label::new(None);
        let widget = ui.host.mount_tool(pane, launch, &program)?;
        widget.set_vexpand(true);
        widget.set_hexpand(true);
        card.append(&widget);
        let weak = Rc::downgrade(ui);
        program.connect_label_notify(move |_| {
            if let Some(ui) = weak.upgrade() {
                ui.show_tool_cards()
            }
        });
        Ok(Self {
            pane,
            card,
            widget,
            mark,
            title,
            program,
            minimize,
        })
    }

    // Named by the float, its chip the program in front, else the program its command starts, else its own icon.
    fn update(&self, live: &Live, headers: bool) {
        let running = Brand::of_pane(None, &self.program.text());
        let launching = tool_floats::program(&live.float.command).and_then(Brand::of_program);
        let shown = [Some(running).filter(|b| *b != brand::SHELL), launching]
            .into_iter()
            .flatten()
            .next()
            .or_else(|| Brand::of_tool_icon(&live.float.icon))
            .unwrap_or(brand::TOOL);
        chip::show(&self.mark, IconBadgeSize::Small, shown);
        self.title.set_text(&live.float.title);
        if let Some(header) = self.card.first_child() {
            header.set_visible(headers)
        }
        self.minimize
            .set_visible(live.float.persist != FloatPersistence::Ephemeral);
    }
}

/// Readies the layer over the tab stack that holds the tool float cards, and its backdrop, which a press beside a
/// card lands on.
pub(super) fn layer(ui: &Rc<Window>) {
    let (layer, backdrop) = (&ui.layer, &ui.backdrop);
    backdrop.set_widget_name(BACKDROP);
    backdrop.set_visible(false);
    let press = gtk4::GestureClick::new();
    let weak = Rc::downgrade(ui);
    press.connect_pressed(move |gesture, _, _, _| {
        if let Some(ui) = weak.upgrade() {
            gesture.set_state(gtk4::EventSequenceState::Claimed);
            ui.hide_tool()
        }
    });
    backdrop.add_controller(press);
    layer.add_overlay(backdrop);
    let weak = Rc::downgrade(ui);
    layer.connect_get_child_position(move |layer, child| {
        let size = PaneSize {
            width: layer.width() as f64,
            height: layer.height() as f64,
        };
        let name = child.widget_name();
        let rect = if name == BACKDROP {
            zenterm_core::panes::PaneRect::new(0., 0., size.width, size.height)
        } else {
            let pane: i64 = name.strip_prefix("tool-")?.parse().ok()?;
            let ui = weak.upgrade()?;
            let shell = ui.shell.try_borrow().ok()?;
            let float = &shell.tools.live(pane)?.float;
            split_view::float_card(size, (float.width_fraction, float.height_fraction))
        };
        Some(gdk::Rectangle::new(
            rect.x.round() as i32,
            rect.y.round() as i32,
            rect.width.round() as i32,
            rect.height.round() as i32,
        ))
    });
}

/// A tool float's toolbar button, in its holder that lays the live dot over its corner.
pub struct ToolButton {
    id: String,
    holder: gtk4::Overlay,
    button: gtk4::Button,
    dot: gtk4::Box,
    in_toolbar: bool,
}

/// Lays a live dot over `button`'s top trailing corner, as the Mac's `IconButton` insets its activity dot by
/// `StateDot.diameter / 2 + Spacing.s4` from that corner to its center.
pub(super) fn with_live_dot(button: &gtk4::Button, dot: &gtk4::Box) -> gtk4::Overlay {
    let holder = gtk4::Overlay::new();
    holder.set_child(Some(button));
    holder.set_valign(gtk4::Align::Center);
    dot.add_css_class("live");
    dot.set_halign(gtk4::Align::End);
    dot.set_valign(gtk4::Align::Start);
    dot.set_margin_top(Spacing::S4);
    dot.set_margin_end(Spacing::S4);
    dot.set_can_target(false);
    holder.add_overlay(dot);
    holder
}

impl Window {
    /// Builds a toolbar button for each of the config's tool floats, once the floats differ from the ones built.
    pub(super) fn build_tool_buttons(self: &Rc<Self>) {
        let floats: Vec<_> = {
            let shell = self.shell.borrow();
            shell
                .config
                .floats
                .iter()
                .map(|keyed| keyed.float.clone())
                .collect()
        };
        if *self.built_floats.borrow() == floats {
            return;
        }
        super::window::clear(&self.tool_bar);
        let mut buttons = self.tool_buttons.borrow_mut();
        buttons.clear();
        for float in &floats {
            let (shortcut, toggled) = (float.id.clone(), float.id.clone());
            let button = icon_button(
                self,
                IconButtonSize::Sm,
                &super::symbols::tool_mark(&float.icon),
                &float.title,
                move |_| Some(KeyAction::ToggleFloat(shortcut.clone())),
                move |ui| ui.toggle_tool(&toggled),
            );
            let dot = super::window::dot();
            let holder = with_live_dot(&button, &dot);
            self.tool_bar.append(&holder);
            buttons.push(ToolButton {
                id: float.id.clone(),
                holder,
                button,
                dot,
                in_toolbar: float.shows_in_toolbar,
            });
        }
        self.built_floats.replace(floats);
    }

    /// Shows each tool float button by the Mac's `ToggleDock` rules: hidden for `toolbar:false` unless its float shows
    /// or runs, filled while its float shows, and dotted while it runs hidden. The rule before them shows with them.
    pub(super) fn show_tool_buttons(&self) {
        let shell = self.shell.borrow();
        let mut any = false;
        for tool in self.tool_buttons.borrow().iter() {
            let (shows, hidden) = (
                shell.tools.shows(&tool.id),
                shell.tools.runs_hidden(&tool.id),
            );
            let visible = tool.in_toolbar || shows || hidden;
            tool.holder.set_visible(visible);
            set_current(&tool.button, shows);
            tool.dot.set_visible(hidden);
            any |= visible;
        }
        self.tool_rule.set_visible(any);
        let page = shell.page();
        let scratch = page.panels[super::state::Slot::Scratch as usize].is_some();
        self.scratch_dot
            .set_visible(scratch && !page.toggled(super::state::Slot::Scratch));
    }

    /// Shows or hides the config's tool float `id` over the tab in front.
    pub(super) fn toggle_tool(self: &Rc<Self>, id: &str) {
        let cwd = self.focused_cwd();
        let step = self.shell.borrow_mut().toggle_tool(id, cwd);
        match step {
            None | Some(Step::Cancelled | Step::Hid(_)) => self.refresh(),
            Some(Step::Opened(opened)) => self.opened(*opened),
            Some(Step::Probe(probe)) => {
                self.refresh();
                let generation = probe.generation;
                let (cwd, machine) = (probe.cwd.clone(), probe.machine.clone());
                if !probe.git {
                    return self.look_up(generation, Repo::Unknown, cwd, machine);
                }
                let argv = ["git", "rev-parse", "--show-toplevel"]
                    .map(String::from)
                    .to_vec();
                let weak = Rc::downgrade(self);
                let (folder, on) = (cwd.clone(), machine.clone());
                self.host.probe(
                    argv,
                    cwd,
                    machine,
                    Box::new(move |answer| {
                        let repo = match answer {
                            Some((0, root)) => Repo::Root(root.trim().to_string()),
                            Some((128, _)) => Repo::Outside,
                            _ => Repo::Unknown,
                        };
                        if let Some(ui) = weak.upgrade() {
                            ui.look_up(generation, repo, folder, on)
                        }
                    }),
                );
            }
        }
    }

    fn look_up(
        self: &Rc<Self>,
        generation: u64,
        repo: Repo,
        cwd: Option<String>,
        machine: Option<String>,
    ) {
        let lookup = self.shell.borrow().tools.lookup(generation, &repo);
        let Some(argv) = lookup else {
            return self.settle_tool(generation, repo, None);
        };
        let weak = Rc::downgrade(self);
        self.host.probe(
            argv,
            cwd,
            machine,
            Box::new(move |answer| {
                if let Some(ui) = weak.upgrade() {
                    ui.settle_tool(generation, repo, answer.map(|(code, _)| code == 0))
                }
            }),
        );
    }

    fn settle_tool(self: &Rc<Self>, generation: u64, repo: Repo, installed: Option<bool>) {
        let settled = self
            .shell
            .borrow_mut()
            .settle_tool(generation, repo, installed);
        match settled {
            Settled::Stale => (),
            Settled::Opened(opened) => self.opened(*opened),
            Settled::Refused(refusal) => self.notifier.notify(&Notice {
                pane: None,
                summary: refusal.title,
                body: refusal.message,
            }),
        }
    }

    fn opened(self: &Rc<Self>, opened: Opened) {
        if let Some(launch) = &opened.launch {
            let live = self.shell.borrow().tools.live(opened.pane).cloned();
            let made = live.map(|live| ToolCard::new(self, &live, launch));
            match made {
                Some(Ok(card)) => {
                    self.layer.add_overlay(&card.card);
                    self.tool_cards.borrow_mut().insert(card.pane, card);
                }
                Some(Err(e)) => {
                    eprintln!("tool float {}: {e}", launch.id);
                    self.shell.borrow_mut().tools.end(opened.pane);
                }
                None => (),
            }
        }
        self.refresh()
    }

    /// Takes the tool float off the screen; one that persists for nothing ends.
    pub(super) fn hide_tool(self: &Rc<Self>) {
        if self.shell.borrow_mut().tools.hide().is_some() {
            self.refresh()
        }
    }

    /// Ends the tool float in `pane`, shown or hidden, as its header's Close does.
    pub(super) fn end_tool(self: &Rc<Self>, pane: i64) {
        if self.shell.borrow_mut().tools.end(pane).is_some() {
            self.refresh()
        }
    }

    /// Notes the terminal tool float `pane` started in, so a window that closes can end it.
    pub fn tool_started(&self, pane: i64, address: String) {
        self.shell.borrow_mut().tools.started(pane, address);
    }

    /// Drops tool float `pane`, whose terminal did not start, in the Mac's words.
    pub fn tool_failed(self: &Rc<Self>, pane: i64) {
        self.notifier.notify(&Notice {
            pane: None,
            summary: "Terminal Didn't Start".into(),
            body: "This tool float failed to launch. Open it again to retry.".into(),
        });
        self.tool_ended(pane, None)
    }

    /// Drops the tool float in `pane` once its program ended with `exit`, as `exit` in its shell does. A float here
    /// whose shell could not find its program says so, once a lookup agrees.
    pub fn tool_ended(self: &Rc<Self>, pane: i64, exit: Option<i32>) {
        let Ok(mut shell) = self.shell.try_borrow_mut() else {
            let ui = self.clone();
            glib::idle_add_local_once(move || ui.tool_ended(pane, exit));
            return;
        };
        let ended = shell.tools.end(pane);
        let machine = shell.machine_title(None);
        drop(shell);
        let Some(live) = ended else {
            return;
        };
        self.refresh();
        let Some(argv) = tool_floats::exit_lookup(&live, exit) else {
            return;
        };
        let weak = Rc::downgrade(self);
        self.host.probe(
            argv,
            None,
            None,
            Box::new(move |answer| {
                let refusal = tool_floats::missing_refusal(&live.float.command, &machine);
                if let (Some(ui), true, Some(refusal)) = (
                    weak.upgrade(),
                    tool_floats::says_missing(answer.as_ref()),
                    refusal,
                ) {
                    ui.notifier.notify(&Notice {
                        pane: None,
                        summary: refusal.title,
                        body: refusal.message,
                    })
                }
            }),
        );
    }

    /// Shows the shown tool float's card with the backdrop under it, keeps each hidden one's card off the screen,
    /// and drops the card of each float that ended.
    pub(super) fn show_tool_cards(&self) {
        let (Ok(shell), Ok(mut cards)) =
            (self.shell.try_borrow(), self.tool_cards.try_borrow_mut())
        else {
            return;
        };
        let shown = shell.tools.shown().map(|shown| shown.pane);
        cards.retain(|&pane, card| {
            let Some(live) = shell.tools.live(pane) else {
                self.layer.remove_overlay(&card.card);
                return false;
            };
            card.update(live, shell.config.pane_headers);
            card.card.set_visible(shown == Some(pane));
            true
        });
        self.backdrop.set_visible(shown.is_some());
        if let Some(card) = shown.and_then(|pane| cards.get(&pane)) {
            card.card.insert_before(&self.layer, None::<&gtk4::Widget>);
        }
        self.layer.queue_allocate();
    }

    /// The shown tool float's terminal, which takes the keyboard while it shows.
    pub(super) fn shown_tool(&self) -> Option<(i64, GhosttyWidget)> {
        let pane = self.shell.borrow().tools.shown()?.pane;
        let cards = self.tool_cards.borrow();
        Some((pane, cards.get(&pane)?.widget.clone()))
    }

    fn focused_cwd(&self) -> Option<String> {
        let shell = self.shell.borrow();
        let page = shell.page();
        let address = page.terminals.get(&page.focus)?.terminal.clone()?;
        let reports = self.terminals.borrow();
        let foreground = reports.get(&address)?.foreground.as_ref()?;
        Some(foreground.cwd.clone()).filter(|cwd| !cwd.is_empty())
    }
}
