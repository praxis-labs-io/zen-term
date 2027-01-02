// The card that asks before a close stops work or takes the window, as the Mac's `ConfirmCard` does.

use super::window::Window;
use crate::control::{
    closing::{Target, last_heard},
    ops::Terminals,
    scene::{At, Scene},
};
use crate::features::{
    palette::palette_frame::{FILL_FRACTION, float_area},
    tabs::names::Names,
};
use gtk4::{
    Orientation::{Horizontal, Vertical},
    gdk,
    prelude::*,
};
use std::{
    cell::{Cell, RefCell},
    collections::HashMap,
    rc::Rc,
};
use zenterm_core::{
    close_stakes::WarningText, commands::CommandId as C, keymap::KeyAction as Action,
    tokens::Spacing,
};

// `ConfirmCard.width` on the Mac.
const WIDTH: i32 = 300;

/// What a person asked to close, by an id that outlasts a move.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Subject {
    Pane(i64),
    Tab(i64),
    Workspace(String),
    Tool(i64),
}

pub struct Confirm {
    layer: gtk4::Box,
    card: gtk4::Box,
    title: gtk4::Label,
    message: gtk4::Label,
    cancel: gtk4::Button,
    confirm: gtk4::Button,
    asked: RefCell<Option<Subject>>,
    held_key: Cell<Option<u32>>,
}

fn label(class: &str) -> gtk4::Label {
    let label = gtk4::Label::new(None);
    label.add_css_class(class);
    label.set_xalign(0.);
    label.set_wrap(true);
    label
}

impl Confirm {
    /// A hidden card, and a backdrop that takes every press beside it, over `frame`, centered on `canvas`'s height.
    pub fn over(frame: &gtk4::Overlay, canvas: &gtk4::Stack) -> Self {
        let layer = gtk4::Box::new(Vertical, 0);
        let card = gtk4::Box::new(Vertical, Spacing::MODAL_SECTION_GAP);
        card.add_css_class("confirm");
        let (title, message) = (label("heading"), label("message"));
        let (cancel, confirm) = (gtk4::Button::new(), gtk4::Button::new());
        cancel.set_label("Cancel");
        confirm.add_css_class("destructive");
        let answers = gtk4::Box::new(Horizontal, Spacing::S8);
        answers.set_halign(gtk4::Align::End);
        answers.append(&cancel);
        answers.append(&confirm);
        card.append(&title);
        card.append(&message);
        card.append(&answers);
        frame.add_overlay(&layer);
        frame.add_overlay(&card);
        layer.set_visible(false);
        card.set_visible(false);
        let (placed, canvas) = (card.downgrade(), canvas.downgrade());
        frame.connect_get_child_position(move |frame, child| {
            placed.upgrade().filter(|card| card == child)?;
            let area = float_area(frame, &canvas.upgrade()?)?;
            let most = |length: i32| (f64::from(length) * FILL_FRACTION) as i32;
            let width = WIDTH.min(most(area.width()));
            let height = child.measure(Vertical, width).1.min(most(area.height()));
            Some(gdk::Rectangle::new(
                area.x() + (area.width() - width) / 2,
                area.y() + (area.height() - height) / 2,
                width,
                height,
            ))
        });
        Self {
            layer,
            card,
            title,
            message,
            cancel,
            confirm,
            asked: RefCell::default(),
            held_key: Cell::default(),
        }
    }

    /// Wires the buttons and the backdrop to `ui`.
    pub fn connect(ui: &Rc<Window>) {
        let card = &ui.confirm;
        let weak = Rc::downgrade(ui);
        let answers = move |confirmed: bool| {
            let weak = weak.clone();
            move || {
                if let Some(ui) = weak.upgrade() {
                    ui.answer(confirmed)
                }
            }
        };
        let (cancels, confirms, dismisses) = (answers(false), answers(true), answers(false));
        card.cancel.connect_clicked(move |_| cancels());
        card.confirm.connect_clicked(move |_| confirms());
        let press = gtk4::GestureClick::new();
        press.connect_pressed(move |_, _, _, _| dismisses());
        card.layer.add_controller(press);
    }

    fn show(&self, subject: Subject, text: &WarningText) {
        self.title.set_text(&text.title);
        self.message.set_text(&text.message);
        self.confirm.set_label(&text.confirm);
        self.asked.replace(Some(subject));
        self.layer.set_visible(true);
        self.card.set_visible(true);
        self.confirm.grab_focus();
    }

    fn hide(&self) -> Option<Subject> {
        self.layer.set_visible(false);
        self.card.set_visible(false);
        self.asked.take()
    }

    /// Keeps the keyboard on the card's button that has it, or on the one that confirms. Answers false with no card.
    pub fn grab(&self) -> bool {
        let shows = self.asked.borrow().is_some();
        if shows && !self.cancel.has_focus() {
            self.confirm.grab_focus();
        }
        shows
    }

    fn repeats(&self, code: u32) -> bool {
        self.held_key.replace(Some(code)) == Some(code)
    }

    pub fn released(&self, code: u32) {
        if self.held_key.get() == Some(code) {
            self.held_key.set(None)
        }
    }
}

/// Runs `key` in the card, which takes every key while it shows. Answers false with no card.
pub fn key(ui: &Rc<Window>, key: gdk::Key, code: u32) -> bool {
    use gdk::Key as K;
    let card = &ui.confirm;
    let repeats = card.repeats(code);
    if card.asked.borrow().is_none() {
        return false;
    }
    let cancels = card.cancel.has_focus();
    match key {
        K::Escape => ui.answer(false),
        K::Return | K::KP_Enter | K::ISO_Enter if !repeats => ui.answer(!cancels),
        K::space if cancels && !repeats => ui.answer(false),
        K::Left | K::KP_Left => _ = card.cancel.grab_focus(),
        K::Right | K::KP_Right => _ = card.confirm.grab_focus(),
        K::Tab | K::ISO_Left_Tab | K::KP_Tab if cancels => _ = card.confirm.grab_focus(),
        K::Tab | K::ISO_Left_Tab | K::KP_Tab => _ = card.cancel.grab_focus(),
        _ => (),
    }
    true
}

impl Window {
    fn closed_by(&self, action: &Action) -> Option<Subject> {
        let shell = self.shell.borrow();
        let (page, space) = (shell.page(), shell.space());
        let hides = shell.tools.shown().is_some() || page.is_float(page.focus);
        let subject = match action {
            Action::Command(C::ClosePane) if !hides => Subject::Pane(page.focus),
            Action::Command(C::CloseTab) => Subject::Tab(space.active()),
            Action::Command(C::CloseWorkspace) => {
                Subject::Workspace(space.workspace.key.to_string())
            }
            _ => return None,
        };
        shell.offline_refuses(action).is_none().then_some(subject)
    }

    fn read_close<R>(&self, read: impl FnOnce(&Scene, &Terminals) -> R) -> R {
        let mut shell = self.shell.borrow_mut();
        let (terminals, attention) = (self.terminals.borrow(), self.attention.borrow());
        let facts = last_heard(&shell, &terminals);
        let scene = Scene {
            shell: &mut shell,
            bound: &HashMap::new(),
            names: Names::new(&terminals, &attention),
            size: (0., 0.),
            changes: vec![],
        };
        read(&scene, &facts)
    }

    fn close_target(&self, subject: &Subject) -> Option<Target> {
        let shell = self.shell.borrow();
        let mut spaces = shell.spaces.iter();
        match *subject {
            Subject::Pane(pane) => {
                let (space, tab) = shell.place_of(pane)?;
                Some(Target::Pane(At { space, tab, pane }))
            }
            Subject::Tab(tab) => {
                let space = spaces.position(|space| space.pages.contains_key(&tab))?;
                Some(Target::Tab { space, tab })
            }
            Subject::Workspace(ref key) => {
                let space = spaces.position(|space| space.workspace.key.to_string() == *key)?;
                Some(Target::Workspace(space))
            }
            Subject::Tool(_) => None,
        }
    }

    /// Shows the card when `action` closes something that needs an answer first, and says whether it did.
    pub(super) fn asks_before(self: &Rc<Self>, action: &Action) -> bool {
        let subject = self.closed_by(action);
        subject.is_some_and(|subject| self.asks_to_close(subject))
    }

    fn close_warning(&self, subject: &Subject) -> Option<WarningText> {
        let target = self.close_target(subject);
        self.read_close(|scene, facts| match subject {
            Subject::Tool(pane) => scene.tool_warning(*pane, facts),
            _ => scene.close_warning(target?, facts),
        })
    }

    /// Shows the card when closing `subject` needs an answer, and says whether it did.
    pub(crate) fn asks_to_close(self: &Rc<Self>, subject: Subject) -> bool {
        let Some(text) = self.close_warning(&subject) else {
            return false;
        };
        crate::features::palette::palette::close(self);
        self.confirm.show(subject, &text);
        true
    }

    /// Takes the card away once what it asks about left the tab that shows.
    pub(super) fn settle_confirm(&self) {
        let shell = self.shell.borrow();
        let shows = |subject: &Subject| match subject {
            Subject::Pane(pane) => shell.page().terminals.contains_key(pane),
            Subject::Tab(tab) => shell.space().active() == *tab,
            Subject::Workspace(key) => shell.space().workspace.key.to_string() == *key,
            Subject::Tool(pane) => shell.tools.live(*pane).is_some(),
        };
        let asked = self.confirm.asked.borrow().clone();
        if asked.is_some_and(|subject| !shows(&subject)) {
            self.confirm.hide();
        }
    }

    fn answer(self: &Rc<Self>, confirmed: bool) {
        let subject = self.confirm.hide();
        self.grab();
        if let Some(subject) = subject.filter(|_| confirmed) {
            self.close_confirmed(subject)
        }
    }

    fn close_confirmed(self: &Rc<Self>, subject: Subject) {
        let target = self.close_target(&subject);
        let closes_window = target.is_some_and(|target| {
            self.read_close(|scene, facts| scene.closes_window(target, facts))
        });
        let command = match subject {
            Subject::Tool(pane) => return self.end_tool(pane),
            Subject::Pane(pane) if self.shell.borrow().page().is_float(pane) => {
                return self.end_float(pane);
            }
            Subject::Pane(pane) => {
                self.shell.borrow_mut().page_mut().focus(pane);
                C::ClosePane
            }
            Subject::Tab(_) => C::CloseTab,
            Subject::Workspace(_) => C::CloseWorkspace,
        };
        let action = Action::Command(command);
        if closes_window && self.shell.borrow().offline_refuses(&action).is_none() {
            self.shell.borrow_mut().start_over();
            return self.window().close();
        }
        let rect = self.rect();
        let effect = self.shell.borrow_mut().dispatch(action, rect);
        self.apply(effect)
    }
}
