// The Mac's `Spinner` on Linux: a ring of dots whose lit dot steps round, or a still dot under reduced motion.

use gtk4::{cairo, glib, prelude::*};
use std::{
    cell::{Cell, RefCell},
    f64::consts::PI,
    rc::Rc,
    time::Duration,
};
use zenterm_core::{config::ReduceMotion, tokens::motion::Spinner as Ring};

use super::css::DOT;

/// What a spinner reads from the window: whether the theme is dark, for its tail, and the `reduce-motion` setting.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Look {
    pub dark: bool,
    pub reduce_motion: ReduceMotion,
}

impl Default for Look {
    fn default() -> Self {
        Self {
            dark: true,
            reduce_motion: ReduceMotion::System,
        }
    }
}

/// A spinner drawn in its CSS color. It steps on the shared clock while it is mapped and `look` lets it animate.
pub fn spinner(look: Rc<Cell<Look>>) -> gtk4::DrawingArea {
    let area = gtk4::DrawingArea::new();
    area.add_css_class("spinner");
    let side = Ring::SIZE.ceil() as i32;
    area.set_content_width(side);
    area.set_content_height(side);
    area.set_halign(gtk4::Align::Center);
    area.set_valign(gtk4::Align::Center);
    let drawn = look.clone();
    area.set_draw_func(move |area, cairo, width, height| {
        let look = drawn.get();
        let still = !animates(area, look.reduce_motion);
        let step = CLOCK.with(|clock| clock.borrow_mut().drawn(&area.downgrade()));
        draw(cairo, area.color(), (width, height), step, look.dark, still);
    });
    area.connect_map(move |area| {
        let face = Face {
            area: area.downgrade(),
            look: look.clone(),
        };
        CLOCK.with(|clock| clock.borrow_mut().join(face))
    });
    area.connect_unmap(|area| {
        let gone = area.downgrade();
        CLOCK.with(|clock| clock.borrow_mut().leave(&gone))
    });
    area
}

/// Redraws every spinner on screen and starts or stops the shared clock, after the look changed.
pub fn refresh() {
    CLOCK.with(|clock| clock.borrow_mut().refresh())
}

thread_local! {
    static CLOCK: RefCell<Steps<Timer, Face>> = {
        if let Some(settings) = gtk4::Settings::default() {
            settings.connect_gtk_enable_animations_notify(|_| refresh());
        }
        RefCell::new(Steps::new(Timer(None)))
    };
}

// The Mac's `Spinner.clock`: one timer steps every spinner together, and runs only while one on screen moves. GTK
// draws nothing in a window the compositor hides, so a spinner whose last draw never landed stops counting as moving.
struct Steps<P, S> {
    pulse: P,
    faces: Vec<Shown<S>>,
    step: usize,
    running: bool,
}

struct Shown<S> {
    face: S,
    waiting: bool,
    stalled: bool,
}

trait Pulse {
    fn start(&mut self);
    fn stop(&mut self);
}

trait Spun {
    type Key;
    fn is(&self, key: &Self::Key) -> bool;
    fn gone(&self) -> bool;
    fn moving(&self) -> bool;
    fn show(&self);
}

impl<S: Spun> Shown<S> {
    fn show(&mut self) {
        self.face.show();
        self.waiting = true
    }
    fn moving(&self) -> bool {
        !self.stalled && self.face.moving()
    }
}

impl<P: Pulse, S: Spun> Steps<P, S> {
    fn new(pulse: P) -> Self {
        Self {
            pulse,
            faces: Vec::new(),
            step: 0,
            running: false,
        }
    }
    fn join(&mut self, face: S) {
        let mut shown = Shown {
            face,
            waiting: false,
            stalled: false,
        };
        shown.show();
        self.faces.push(shown);
        self.settle()
    }
    fn leave(&mut self, key: &S::Key) {
        self.faces.retain(|shown| !shown.face.is(key));
        self.settle()
    }
    fn refresh(&mut self) {
        for shown in &mut self.faces {
            shown.show()
        }
        self.settle()
    }
    fn tick(&mut self) {
        self.step = (self.step + 1) % Ring::DOT_COUNT;
        for shown in self.faces.iter_mut().filter(|shown| shown.moving()) {
            if shown.waiting {
                shown.stalled = true
            } else {
                shown.show()
            }
        }
        self.settle()
    }
    fn drawn(&mut self, key: &S::Key) -> usize {
        if let Some(shown) = self.faces.iter_mut().find(|shown| shown.face.is(key)) {
            shown.waiting = false;
            if std::mem::take(&mut shown.stalled) {
                self.settle()
            }
        }
        self.step
    }
    fn settle(&mut self) {
        self.faces.retain(|shown| !shown.face.gone());
        let needed = self.faces.iter().any(Shown::moving);
        if needed != self.running {
            self.running = needed;
            if needed {
                self.pulse.start()
            } else {
                self.pulse.stop()
            }
        }
    }
}

struct Timer(Option<glib::SourceId>);

impl Pulse for Timer {
    fn start(&mut self) {
        let period = Duration::from_secs_f64(1. / Ring::STEPS_PER_SECOND);
        self.0 = Some(glib::timeout_add_local(period, || {
            CLOCK.with(|clock| clock.borrow_mut().tick());
            glib::ControlFlow::Continue
        }));
    }
    fn stop(&mut self) {
        if let Some(id) = self.0.take() {
            id.remove()
        }
    }
}

struct Face {
    area: glib::WeakRef<gtk4::DrawingArea>,
    look: Rc<Cell<Look>>,
}

impl Spun for Face {
    type Key = glib::WeakRef<gtk4::DrawingArea>;
    fn is(&self, key: &Self::Key) -> bool {
        self.area
            .upgrade()
            .is_some_and(|area| key.upgrade().as_ref() == Some(&area))
    }
    fn gone(&self) -> bool {
        self.area.upgrade().is_none()
    }
    fn moving(&self) -> bool {
        self.area
            .upgrade()
            .is_some_and(|area| area.is_mapped() && animates(&area, self.look.get().reduce_motion))
    }
    fn show(&self) {
        if let Some(area) = self.area.upgrade() {
            area.queue_draw()
        }
    }
}

fn animates(area: &gtk4::DrawingArea, reduce_motion: ReduceMotion) -> bool {
    match reduce_motion {
        ReduceMotion::On => false,
        ReduceMotion::Off => true,
        ReduceMotion::System => area.settings().is_gtk_enable_animations(),
    }
}

fn draw(
    cairo: &cairo::Context,
    color: gtk4::gdk::RGBA,
    (width, height): (i32, i32),
    step: usize,
    dark: bool,
    still: bool,
) {
    let (cx, cy) = (f64::from(width / 2), f64::from(height / 2));
    let (r, g, b) = (
        f64::from(color.red()),
        f64::from(color.green()),
        f64::from(color.blue()),
    );
    if still {
        cairo.set_source_rgba(r, g, b, f64::from(color.alpha()));
        cairo.arc(cx, cy, f64::from(DOT) / 2., 0., 2. * PI);
        let _ = cairo.fill();
        return;
    }
    for index in 0..Ring::DOT_COUNT {
        let angle = PI / 2. - 2. * PI * index as f64 / Ring::DOT_COUNT as f64;
        let alpha = Ring::opacity(step, index, dark) * f64::from(color.alpha());
        cairo.set_source_rgba(r, g, b, alpha);
        let (x, y) = (
            cx + Ring::RING_RADIUS * angle.cos(),
            cy - Ring::RING_RADIUS * angle.sin(),
        );
        cairo.arc(x, y, Ring::DOT_DIAMETER / 2., 0., 2. * PI);
        let _ = cairo.fill();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[derive(Default)]
    struct Pulses {
        starts: usize,
        stops: usize,
    }

    impl Pulse for Rc<RefCell<Pulses>> {
        fn start(&mut self) {
            self.borrow_mut().starts += 1
        }
        fn stop(&mut self) {
            self.borrow_mut().stops += 1
        }
    }

    #[derive(Clone)]
    struct Fake {
        id: usize,
        moving: Rc<Cell<bool>>,
        shown: Rc<Cell<usize>>,
    }

    impl Fake {
        fn new(id: usize) -> Self {
            Self {
                id,
                moving: Rc::new(Cell::new(true)),
                shown: Rc::default(),
            }
        }
    }

    impl Spun for Fake {
        type Key = usize;
        fn is(&self, key: &usize) -> bool {
            self.id == *key
        }
        fn gone(&self) -> bool {
            false
        }
        fn moving(&self) -> bool {
            self.moving.get()
        }
        fn show(&self) {
            self.shown.set(self.shown.get() + 1)
        }
    }

    fn clock() -> (Steps<Rc<RefCell<Pulses>>, Fake>, Rc<RefCell<Pulses>>) {
        let pulses = Rc::new(RefCell::new(Pulses::default()));
        (Steps::new(pulses.clone()), pulses)
    }

    fn counts(pulses: &Rc<RefCell<Pulses>>) -> (usize, usize) {
        let pulses = pulses.borrow();
        (pulses.starts, pulses.stops)
    }

    #[test]
    fn one_timer_runs_while_any_spinner_moves_and_stops_when_none_is_left() {
        let (mut clock, pulses) = clock();
        assert_eq!(counts(&pulses), (0, 0));
        clock.join(Fake::new(1));
        clock.join(Fake::new(2));
        clock.join(Fake::new(3));
        assert_eq!(counts(&pulses), (1, 0));
        clock.leave(&1);
        clock.leave(&2);
        assert_eq!(counts(&pulses), (1, 0));
        clock.leave(&3);
        assert_eq!(counts(&pulses), (1, 1));
        clock.join(Fake::new(4));
        assert_eq!(counts(&pulses), (2, 1));
    }

    #[test]
    fn a_tick_moves_every_moving_spinner_to_the_same_next_step() {
        let (mut clock, pulses) = clock();
        let (first, second, still) = (Fake::new(1), Fake::new(2), Fake::new(3));
        still.moving.set(false);
        for face in [&first, &second, &still] {
            clock.join(face.clone());
        }
        let before = [&first, &second, &still].map(|face| face.shown.get());
        for _ in 0..Ring::DOT_COUNT + 2 {
            let steps = [1, 2, 3].map(|id| clock.drawn(&id));
            assert!(steps.iter().all(|step| *step == clock.step));
            clock.tick();
        }
        assert_eq!(clock.step, 2);
        let after = [&first, &second, &still].map(|face| face.shown.get());
        assert_eq!(after[0] - before[0], Ring::DOT_COUNT + 2);
        assert_eq!(after[1] - before[1], Ring::DOT_COUNT + 2);
        assert_eq!(after[2], before[2]);
        assert_eq!(counts(&pulses), (1, 0));
    }

    #[test]
    fn reduced_motion_stops_the_timer_and_a_refresh_restarts_it() {
        let (mut clock, pulses) = clock();
        let face = Fake::new(1);
        clock.join(face.clone());
        assert_eq!(counts(&pulses), (1, 0));
        face.moving.set(false);
        clock.refresh();
        assert_eq!(counts(&pulses), (1, 1));
        clock.refresh();
        assert_eq!(counts(&pulses), (1, 1));
        face.moving.set(true);
        clock.refresh();
        assert_eq!(counts(&pulses), (2, 1));
    }

    #[test]
    fn a_spinner_whose_draw_never_lands_stops_the_timer_until_it_draws() {
        let (mut clock, pulses) = clock();
        let (hidden, shown) = (Fake::new(1), Fake::new(2));
        clock.join(hidden.clone());
        clock.join(shown.clone());
        clock.drawn(&2);
        clock.tick();
        assert_eq!(counts(&pulses), (1, 0));
        assert_eq!(hidden.shown.get(), 1);
        clock.leave(&2);
        assert_eq!(counts(&pulses), (1, 1));
        clock.drawn(&1);
        assert_eq!(counts(&pulses), (2, 1));
        clock.drawn(&1);
        assert_eq!(counts(&pulses), (2, 1));
    }
}
