// The notices in a window: a pile folded behind its newest, or a list of them all, over the canvas's top corner.

use super::keycap;
use gtk4::{
    Orientation::{Horizontal, Vertical},
    glib,
    prelude::*,
};
use std::{
    cell::{Cell, RefCell},
    collections::{BTreeMap, HashMap},
    rc::{Rc, Weak},
    time::{Duration, Instant},
};
use zenterm_core::{
    keymap::KeyChord,
    notices::{Notice, NoticePile, NoticePileChange as Change, NoticeVariant, notice_repeats},
    theme::ChromeTheme,
    tokens::{
        Spacing, WindowMetrics,
        motion::{Linger, Motion},
    },
};

/// `ToastView.width` on the Mac.
pub(super) const WIDTH: i32 = 300;
/// How far a card travels between its place and the window's edge.
pub(super) const TRAVEL: i32 = WIDTH + INSET;
const INSET: i32 = WindowMetrics::WINDOW_GUTTER + Spacing::S12;
const PLATE_DROP: i32 = Spacing::S12;
const PLATE_INSET: i32 = Spacing::S10;
const LIST_GAP: i32 = Spacing::S8;
const ENTERED: &str = "in";
/// The icon of a card about an agent that waits.
pub const ASK_ICON: &str = "zen-notice-ask-symbolic";

/// The icon of a notice that is not an ask.
pub fn icon(variant: NoticeVariant) -> &'static str {
    match variant {
        NoticeVariant::Info => "zen-notice-info-symbolic",
        NoticeVariant::Positive => "zen-notice-positive-symbolic",
        NoticeVariant::Warning => "zen-notice-warning-symbolic",
        NoticeVariant::Destructive => "zen-notice-destructive-symbolic",
    }
}

/// The CSS class that colors a notice's icon.
pub(super) fn tone(variant: NoticeVariant) -> &'static str {
    match variant {
        NoticeVariant::Info => "info",
        NoticeVariant::Positive => "positive",
        NoticeVariant::Warning => "warning",
        NoticeVariant::Destructive => "destructive",
    }
}

pub struct NoticeButton {
    pub title: &'static str,
    pub run: Rc<dyn Fn()>,
}

impl NoticeButton {
    fn new(title: &'static str, run: impl Fn() + 'static) -> Self {
        let run = Rc::new(run);
        Self { title, run }
    }
}

/// A notice and how it leaves.
pub struct NoticeCard {
    pub notice: Notice,
    /// What follows the title and keeps its place when the title is cut.
    pub tail: Option<String>,
    pub icon: &'static str,
    pub shortcut: Option<KeyChord>,
    /// The answer the notice asks for comes last.
    pub buttons: Vec<NoticeButton>,
    pub counts_down: bool,
    /// What Dismiss Notice and Clear run, which takes the card down. None when only its buttons do.
    pub dismiss: Option<Rc<dyn Fn()>>,
}

struct Shown {
    card: gtk4::Box,
    title: gtk4::Label,
    has_buttons: bool,
    dismiss: Option<Rc<dyn Fn()>>,
}

pub struct Notices {
    me: Weak<Self>,
    scroll: gtk4::ScrolledWindow,
    viewport: gtk4::Viewport,
    layers: gtk4::Overlay,
    room: gtk4::Box,
    plates: Vec<gtk4::Box>,
    footer: gtk4::Box,
    toggle: gtk4::Button,
    pile: RefCell<NoticePile>,
    shown: RefCell<BTreeMap<i64, Shown>>,
    last_id: Cell<i64>,
    present: Cell<bool>,
    hovered: Cell<bool>,
    lasts: Cell<Duration>,
    countdown: RefCell<Option<(i64, glib::SourceId)>>,
    told: RefCell<HashMap<(String, String), Instant>>,
    readout: RefCell<Option<(i64, glib::SourceId)>>,
}

impl Notices {
    /// Builds an empty pile over `frame`, under what is added to `frame` later.
    pub fn over(frame: &gtk4::Overlay) -> Rc<Self> {
        let notices = Rc::new_cyclic(|me: &Weak<Self>| Self {
            me: me.clone(),
            scroll: gtk4::ScrolledWindow::builder()
                .hscrollbar_policy(gtk4::PolicyType::Never)
                .vscrollbar_policy(gtk4::PolicyType::External)
                .propagate_natural_height(true)
                .propagate_natural_width(true)
                .build(),
            viewport: gtk4::Viewport::builder().build(),
            layers: gtk4::Overlay::new(),
            room: gtk4::Box::new(Vertical, 0),
            plates: (1..=ChromeTheme::TOAST_RECESSION.len())
                .map(plate)
                .collect(),
            footer: gtk4::Box::new(Horizontal, Spacing::S12),
            toggle: link("Show More", false),
            pile: RefCell::default(),
            shown: RefCell::default(),
            last_id: Cell::new(0),
            present: Cell::new(false),
            hovered: Cell::new(false),
            lasts: Cell::default(),
            countdown: RefCell::default(),
            told: RefCell::default(),
            readout: RefCell::default(),
        });
        notices.build(frame);
        notices
    }

    fn build(self: &Rc<Self>, frame: &gtk4::Overlay) {
        self.scroll.set_halign(gtk4::Align::End);
        self.scroll.set_valign(gtk4::Align::Start);
        self.scroll.set_visible(false);
        self.scroll.add_css_class("notices");
        self.viewport.set_child(Some(&self.layers));
        self.scroll.set_child(Some(&self.viewport));
        self.layers.set_child(Some(&self.room));
        self.footer.add_css_class("notice-footer");
        self.footer.set_halign(gtk4::Align::End);
        self.footer.set_valign(gtk4::Align::Start);
        let clear = link("Clear", false);
        let me = self.me.clone();
        clear.connect_clicked(move |_| with(&me, |notices| notices.dismiss_all()));
        let me = self.me.clone();
        self.toggle
            .connect_clicked(move |_| with(&me, |notices| notices.unfold(!notices.unfolded())));
        self.footer.append(&clear);
        self.footer.append(&self.toggle);
        self.layers.add_overlay(&self.footer);
        for plate in self.plates.iter().rev() {
            self.layers.add_overlay(plate);
            let me = self.me.clone();
            on_press(plate, move || with(&me, |notices| notices.unfold(true)))
        }
        let pointer = gtk4::EventControllerMotion::new();
        let me = self.me.clone();
        pointer.connect_contains_pointer_notify(move |pointer| {
            let inside = pointer.contains_pointer();
            with(&me, |notices| {
                notices.hovered.set(inside);
                notices.lay_out()
            })
        });
        self.layers.add_controller(pointer);
        frame.add_overlay(&self.scroll);
        let press = gtk4::GestureClick::new();
        press.set_button(0);
        press.set_propagation_phase(gtk4::PropagationPhase::Capture);
        let me = self.me.clone();
        press.connect_pressed(move |press, _, x, y| {
            with(&me, |notices| {
                let over = press
                    .widget()
                    .and_then(|frame| frame.pick(x, y, gtk4::PickFlags::DEFAULT))
                    .is_some_and(|hit| hit.is_ancestor(&notices.layers));
                if notices.unfolded() && !over {
                    notices.unfold(false)
                }
            })
        });
        frame.add_controller(press);
    }

    /// Shows `notice` for the time a notice lasts.
    pub fn tell(&self, notice: Notice) {
        self.present_plain(notice, true)
    }

    /// Shows `notice` with a Dismiss button, and keeps it until a person dismisses it. Returns its id.
    pub fn tell_until_dismissed(&self, notice: Notice) -> i64 {
        self.present_plain(notice, false);
        self.last_id.get()
    }

    /// Shows `notice` unless the same words showed moments ago, as a held shortcut repeats them.
    pub fn refuse(&self, notice: Notice) {
        let words = (notice.title.clone(), notice.message.clone());
        let now = Instant::now();
        let before = self.told.borrow().get(&words).copied();
        let since = before.map(|at| now.saturating_duration_since(at).as_secs_f64());
        if !since.is_some_and(|seconds| notice_repeats(true, seconds)) {
            self.told.borrow_mut().insert(words, now);
            self.tell(notice)
        }
    }

    fn present_plain(&self, notice: Notice, counts_down: bool) {
        let id = self.last_id.get() + 1;
        let me = self.me.clone();
        let dismiss: Rc<dyn Fn()> = Rc::new(move || with(&me, |notices| notices.dismiss(id)));
        let run = dismiss.clone();
        let button = NoticeButton::new("Dismiss", move || run());
        self.show(NoticeCard {
            icon: icon(notice.variant),
            notice,
            tail: None,
            shortcut: None,
            buttons: if counts_down { vec![] } else { vec![button] },
            counts_down,
            dismiss: Some(dismiss),
        });
    }

    /// Shows `notice` until a person picks one of its two buttons, `choice` or the `answer` after it.
    pub fn ask(
        &self,
        notice: Notice,
        choice: (&'static str, impl Fn() + 'static),
        answer: (&'static str, impl Fn() + 'static),
    ) {
        let id = self.last_id.get() + 1;
        let gone = |run: Box<dyn Fn()>| {
            let me = self.me.clone();
            move || {
                with(&me, |notices| notices.dismiss(id));
                run()
            }
        };
        self.show(NoticeCard {
            icon: icon(notice.variant),
            notice,
            tail: None,
            shortcut: None,
            buttons: vec![
                NoticeButton::new(choice.0, gone(Box::new(choice.1))),
                NoticeButton::new(answer.0, gone(Box::new(answer.1))),
            ],
            counts_down: false,
            dismiss: None,
        });
    }

    /// Shows `card` in front of the others. Returns its id.
    pub fn show(&self, card: NoticeCard) -> i64 {
        let (dismissible, counts_down) = (card.dismiss.is_some(), card.counts_down);
        self.arrive(drawn(&card), dismissible, counts_down)
    }

    /// Shows `text` in a small card for a moment. A readout that is still up takes the new text and comes to the front.
    pub fn read_out(&self, text: &str) {
        let up = self.readout.take();
        let id = match up {
            Some((id, leaves)) => {
                leaves.remove();
                self.retitle(id, text);
                self.pile.borrow_mut().apply(Change::BringForward { id });
                self.lay_out();
                id
            }
            None => self.arrive(readout(text), false, false),
        };
        let me = self.me.clone();
        let leaves = glib::timeout_add_local_once(Linger::READOUT, move || {
            with(&me, |notices| {
                notices.readout.take();
                notices.dismiss(id)
            })
        });
        self.readout.replace(Some((id, leaves)));
    }

    fn arrive(&self, shown: Shown, dismissible: bool, counts_down: bool) -> i64 {
        let id = self.last_id.get() + 1;
        self.last_id.set(id);
        let me = self.me.clone();
        on_press(&shown.card, move || {
            with(&me, |notices| notices.pressed(id))
        });
        self.layers.add_overlay(&shown.card);
        self.shown.borrow_mut().insert(id, shown);
        self.pile.borrow_mut().apply(Change::Arrive {
            id,
            dismissible,
            counts_down,
        });
        self.lay_out();
        self.enter(id);
        id
    }

    /// Whether the notice `id` is still up.
    pub fn holds(&self, id: i64) -> bool {
        self.pile.borrow().view().order.contains(&id)
    }

    pub fn retitle(&self, id: i64, title: &str) {
        if let Some(shown) = self.shown.borrow().get(&id)
            && shown.title.text() != title
        {
            shown.title.set_text(title)
        }
    }

    /// Takes the notice `id` down, without what its own dismissal runs.
    pub fn dismiss(&self, id: i64) {
        if !self.holds(id) {
            return;
        }
        let was_in_view = self.in_view(id);
        self.pile.borrow_mut().apply(Change::Leave { id });
        let card = self.shown.borrow().get(&id).map(|shown| shown.card.clone());
        if let Some(card) = card.filter(|_| was_in_view) {
            card.set_can_target(false);
            card.remove_css_class(ENTERED);
            let me = self.me.clone();
            glib::timeout_add_local_once(Motion::LEAVE, move || {
                with(&me, |notices| notices.remove(id))
            });
            self.lay_out()
        } else {
            self.remove(id)
        }
    }

    pub fn dismiss_oldest(&self) {
        let oldest = self.pile.borrow().view().dismissible.first().copied();
        if let Some(id) = oldest {
            self.run_dismissal(id)
        }
    }

    pub fn dismiss_all(&self) {
        let all = self.pile.borrow().view().dismissible;
        for id in all {
            self.run_dismissal(id)
        }
    }

    /// Sets whether the person is at this window, which the countdown waits for.
    pub fn set_present(&self, present: bool) {
        self.present.set(present);
        self.count()
    }

    /// Sets how long a notice that leaves on its own stays, from the next one on.
    pub fn set_lasts(&self, lasts: Duration) {
        self.lasts.set(lasts)
    }

    fn run_dismissal(&self, id: i64) {
        let run = self.shown.borrow().get(&id).and_then(|s| s.dismiss.clone());
        if let Some(run) = run {
            run()
        }
    }

    fn remove(&self, id: i64) {
        self.pile.borrow_mut().apply(Change::Remove { id });
        if let Some(gone) = self.shown.borrow_mut().remove(&id) {
            self.layers.remove_overlay(&gone.card)
        }
        self.lay_out()
    }

    fn unfolded(&self) -> bool {
        self.pile.borrow().unfolded
    }

    fn unfold(&self, unfold: bool) {
        self.pile
            .borrow_mut()
            .apply(if unfold { Change::Unfold } else { Change::Fold });
        self.lay_out()
    }

    fn in_view(&self, id: i64) -> bool {
        self.unfolded() || self.pile.borrow().view().order.first() == Some(&id)
    }

    // A press on a folded pile unfolds it. Otherwise it dismisses a notice that has no buttons.
    fn pressed(&self, id: i64) {
        let folded_over = !self.unfolded() && self.pile.borrow().view().depth > 0;
        if folded_over {
            return self.unfold(true);
        }
        let plain = self.shown.borrow().get(&id).is_some_and(|s| !s.has_buttons);
        if plain {
            self.run_dismissal(id)
        }
    }

    fn enter(&self, id: i64) {
        let Some(card) = self.shown.borrow().get(&id).map(|s| s.card.clone()) else {
            return;
        };
        let drawn_once = Cell::new(false);
        card.add_tick_callback(move |card, _| {
            if !drawn_once.replace(true) {
                return glib::ControlFlow::Continue;
            }
            card.add_css_class(ENTERED);
            glib::ControlFlow::Break
        });
    }

    fn lay_out(&self) {
        let (view, unfolded) = (self.pile.borrow().view(), self.unfolded());
        let shown = self.shown.borrow();
        self.scroll.set_visible(!shown.is_empty());
        let depth = if unfolded { 0 } else { view.depth as i32 };
        let (mut below, mut front_width, mut front_height) = (0, 0, 0);
        for (at, id) in view.order.iter().enumerate() {
            let card = &shown[id].card;
            card.set_visible(unfolded || at == 0);
            if !card.get_visible() {
                continue;
            }
            let height = card.measure(Vertical, WIDTH).1 - card.margin_top();
            card.set_margin_top(below);
            below += height + LIST_GAP;
            if at == 0 {
                front_width = card.measure(Horizontal, -1).1.min(WIDTH);
                front_height = height
            }
        }
        if let Some(front) = view.order.first().map(|id| &shown[id].card) {
            front.insert_before(&self.layers, None::<&gtk4::Widget>)
        }
        for (plate, step) in self.plates.iter().zip(1..) {
            plate.set_visible(step <= depth);
            if step > depth {
                continue;
            }
            plate.set_margin_top(PLATE_DROP * step);
            plate.set_size_request(front_width - 2 * PLATE_INSET * step, front_height)
        }
        let stacked = (below - LIST_GAP).max(0) + PLATE_DROP * depth;
        let footed = unfolded || (depth > 0 && self.hovered.get());
        self.toggle
            .set_label(if unfolded { "Show Less" } else { "Show More" });
        self.footer.set_margin_top(stacked + LIST_GAP);
        self.footer.set_can_target(footed);
        if footed {
            self.footer.add_css_class(ENTERED)
        } else {
            self.footer.remove_css_class(ENTERED)
        }
        let foot = if footed {
            self.footer.measure(Vertical, -1).1 - stacked
        } else {
            0
        };
        self.room.set_size_request(WIDTH, stacked + foot);
        let pointer = (depth > 0).then_some("pointer");
        self.layers.set_cursor_from_name(pointer);
        drop(shown);
        self.house(stacked + foot);
        self.count()
    }

    // Only a list taller than the window scrolls and clips. One that fits leaves the presses around it to the window.
    fn house(&self, height: i32) {
        let window = self.scroll.root().map_or(0, |root| root.height());
        let tall = self.unfolded() && height + 2 * INSET > window;
        let (around, within, overflow) = if tall {
            (0, INSET, gtk4::Overflow::Hidden)
        } else {
            (INSET, 0, gtk4::Overflow::Visible)
        };
        let room = if tall { Spacing::S20 } else { 0 };
        self.scroll.set_margin_top(around);
        self.scroll.set_margin_end(around);
        self.layers.set_margin_top(within);
        self.layers.set_margin_end(within);
        self.layers.set_margin_start(room);
        self.layers.set_margin_bottom(room);
        self.scroll.set_overflow(overflow);
        self.viewport.set_overflow(overflow);
    }

    fn count(&self) {
        let watched = self.present.get() && !self.hovered.get();
        let counting = self.pile.borrow().counting(watched);
        if self.countdown.borrow().as_ref().map(|(id, _)| *id) == counting {
            return;
        }
        if let Some((_, timer)) = self.countdown.take() {
            timer.remove()
        }
        let started = counting.map(|id| {
            let me = self.me.clone();
            let timer = glib::timeout_add_local_once(self.lasts.get(), move || {
                with(&me, |notices| {
                    notices.countdown.take();
                    notices.dismiss(id)
                })
            });
            (id, timer)
        });
        self.countdown.replace(started);
    }
}

fn with(notices: &Weak<Notices>, run: impl FnOnce(&Notices)) {
    if let Some(notices) = notices.upgrade() {
        run(&notices)
    }
}

// Claiming a press cancels it for the button under it, so a press on one of the card's buttons is left to that button.
fn on_press(widget: &gtk4::Box, run: impl Fn() + 'static) {
    let press = gtk4::GestureClick::new();
    press.connect_pressed(move |press, _, x, y| {
        let button = press
            .widget()
            .and_then(|card| card.pick(x, y, gtk4::PickFlags::DEFAULT))
            .and_then(|hit| hit.ancestor(gtk4::Button::static_type()));
        if button.is_some() {
            return;
        }
        press.set_state(gtk4::EventSequenceState::Claimed);
        run()
    });
    widget.add_controller(press)
}

// A card behind the front one, which shows its edge alone.
fn plate(step: usize) -> gtk4::Box {
    let plate = gtk4::Box::new(Vertical, 0);
    for class in ["notice-plate", &format!("step-{step}")] {
        plate.add_css_class(class)
    }
    plate.set_halign(gtk4::Align::End);
    plate.set_margin_end(PLATE_INSET * step as i32);
    plate.set_valign(gtk4::Align::Start);
    plate
}

// A notice never takes a key from the terminal, so its buttons never take focus.
fn link(title: &str, answer: bool) -> gtk4::Button {
    let button = gtk4::Button::with_label(title);
    button.add_css_class("link");
    if answer {
        button.add_css_class("answer")
    }
    button.set_focusable(false);
    button
}

fn readout(text: &str) -> Shown {
    let card = gtk4::Box::new(Vertical, 0);
    for class in ["notice", "readout"] {
        card.add_css_class(class)
    }
    card.set_halign(gtk4::Align::End);
    card.set_valign(gtk4::Align::Start);
    let title = gtk4::Label::new(Some(text));
    card.append(&title);
    Shown {
        card,
        title,
        has_buttons: false,
        dismiss: None,
    }
}

fn drawn(card: &NoticeCard) -> Shown {
    let body = gtk4::Box::new(Vertical, 0);
    body.add_css_class("notice");
    body.add_css_class(tone(card.notice.variant));
    body.set_size_request(WIDTH, -1);
    body.set_halign(gtk4::Align::End);
    body.set_valign(gtk4::Align::Start);
    let header = gtk4::Box::new(Horizontal, Spacing::S10);
    header.add_css_class("heading");
    let glyph = gtk4::Image::from_icon_name(card.icon);
    glyph.add_css_class("glyph");
    header.append(&glyph);
    let named = gtk4::Box::new(Horizontal, 0);
    named.set_hexpand(true);
    let title = gtk4::Label::new(Some(&card.notice.title));
    title.set_ellipsize(gtk4::pango::EllipsizeMode::End);
    named.append(&title);
    if let Some(tail) = &card.tail {
        let tail = gtk4::Label::new(Some(tail));
        tail.set_ellipsize(gtk4::pango::EllipsizeMode::Middle);
        named.append(&tail)
    }
    header.append(&named);
    if let Some(chord) = &card.shortcut {
        header.append(&keycap::keycap(chord))
    }
    body.append(&header);
    let message = gtk4::Label::new(Some(&card.notice.message));
    message.add_css_class("message");
    message.set_wrap(true);
    message.set_wrap_mode(gtk4::pango::WrapMode::WordChar);
    message.set_width_chars(1);
    message.set_max_width_chars(1);
    message.set_xalign(0.);
    body.append(&message);
    if !card.buttons.is_empty() {
        body.add_css_class("asks");
        let row = gtk4::Box::new(Horizontal, 0);
        row.add_css_class("answers");
        for (at, button) in card.buttons.iter().enumerate() {
            let answer = at > 0 && at + 1 == card.buttons.len();
            let link = link(button.title, answer);
            let run = button.run.clone();
            link.connect_clicked(move |_| run());
            row.append(&link)
        }
        body.append(&row)
    }
    Shown {
        card: body,
        title,
        has_buttons: !card.buttons.is_empty(),
        dismiss: card.dismiss.clone(),
    }
}
