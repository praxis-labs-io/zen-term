//! Motion's durations, curves and pure path maths, ported from `Motion.swift`, its extensions and `Spinner.swift`.

use super::Spacing;
use std::time::Duration;

/// A cubic Bézier timing curve from (0, 0) to (1, 1) through two control points.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct CubicBezier {
    pub x1: f64,
    pub y1: f64,
    pub x2: f64,
    pub y2: f64,
}

impl CubicBezier {
    pub const fn new(x1: f64, y1: f64, x2: f64, y2: f64) -> Self {
        Self { x1, y1, x2, y2 }
    }

    /// `cubic-bezier(x1, y1, x2, y2)`, a CSS easing function.
    pub fn css(self) -> String {
        format!(
            "cubic-bezier({}, {}, {}, {})",
            self.x1, self.y1, self.x2, self.y2
        )
    }

    /// The curve's progress at `time` in 0 to 1, solved as `FramePath.landing` solves it.
    pub fn progress(self, time: f64) -> f64 {
        let [x1, y1, x2, y2] = [self.x1, self.y1, self.x2, self.y2].map(core_animation_point);
        let bezier = |s: f64, a: f64, b: f64| {
            3.0 * (1.0 - s) * (1.0 - s) * s * a + 3.0 * (1.0 - s) * s * s * b + s * s * s
        };
        let (mut low, mut high) = (0.0, 1.0);
        for _ in 0..24 {
            let middle = (low + high) / 2.0;
            if bezier(middle, x1, x2) < time {
                low = middle;
            } else {
                high = middle;
            }
        }
        if time >= 1.0 {
            1.0
        } else {
            bezier((low + high) / 2.0, y1, y2)
        }
    }
}

// Core Animation hands a curve's control points back as `Float`, so the Mac solves with them rounded to f32.
fn core_animation_point(value: f64) -> f64 {
    f64::from(value as f32)
}

/// An axis-aligned rectangle, origin at its minimum corner.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

impl Rect {
    pub const fn new(x: f64, y: f64, width: f64, height: f64) -> Self {
        Self {
            x,
            y,
            width,
            height,
        }
    }

    pub fn max_x(self) -> f64 {
        self.x + self.width
    }

    pub fn mid_x(self) -> f64 {
        self.x + self.width / 2.0
    }

    pub fn mid_y(self) -> f64 {
        self.y + self.height / 2.0
    }

    /// The rectangle shrunk by `dx` on its left and right and `dy` on its top and bottom.
    pub fn inset(self, dx: f64, dy: f64) -> Self {
        Self::new(
            self.x + dx,
            self.y + dy,
            self.width - 2.0 * dx,
            self.height - 2.0 * dy,
        )
    }
}

/// The durations, curves and scales every chrome animation takes.
pub struct Motion;

impl Motion {
    /// What travels: canvases, drawers opening, splits, folds, the tab pill.
    pub const PAGE_SLIDE: Duration = Duration::from_millis(200);
    /// What leaves: a drawer closing, a toast, a float minimizing.
    pub const LEAVE: Duration = Duration::from_millis(180);
    /// One sweep of a back-and-forth that repeats until cancelled.
    pub const LOOP: Duration = Duration::from_millis(900);
    /// Fades in and out, and the fade on a surface's entrance.
    pub const FADE: Duration = Duration::from_millis(120);
    /// The delay before a tooltip or hover card shows.
    pub const HOVER_INTENT: Duration = Duration::from_millis(450);
    /// How long after a tooltip closes the next one still shows at once.
    pub const HOVER_WARMTH: Duration = Duration::from_millis(300);
    pub const SETTINGS_NAV_SETTLE: Duration = Duration::from_millis(100);
    /// How long a dragged pane or tab is held over a tab chip or a workspace row before that tab or workspace shows.
    pub const DRAG_HOLD: Duration = Duration::from_millis(1000);
    /// The scale a spring-scale-fade surface grows from and shrinks to.
    pub const ENTRANCE_SCALE: f64 = 0.97;
    /// The share of a stretch that the trailing edge waits before it follows the leading edge.
    pub const STRETCH_LAG: f64 = 0.2;
    /// Everything that travels.
    pub const LANDING_TIMING: CubicBezier = CubicBezier::new(0.16, 1.0, 0.3, 1.0);
    /// Fades and eases: Core Animation's named `easeOut`.
    pub const EASE_OUT_TIMING: CubicBezier = CubicBezier::new(0.0, 0.0, 0.58, 1.0);
    /// `loop`'s sweep: Core Animation's named `easeInEaseOut`.
    pub const EASE_IN_EASE_OUT_TIMING: CubicBezier = CubicBezier::new(0.42, 0.0, 0.58, 1.0);
    /// The keyframes a sampled path takes, `FramePath` and `stretch` alike.
    pub const SAMPLES: usize = 24;

    /// The left and right edges of a pill stretching from `start` to `target` at `time`: the leading edge keeps pace with the canvas, and the trailing edge follows a beat behind.
    pub fn stretch(start: Rect, target: Rect, time: f64) -> (f64, f64) {
        let moving_right = target.mid_x() >= start.mid_x();
        let lead = FramePath::landing(time);
        let trail =
            FramePath::landing(((time - Self::STRETCH_LAG) / (1.0 - Self::STRETCH_LAG)).max(0.0));
        let (left, right) = if moving_right {
            (trail, lead)
        } else {
            (lead, trail)
        };
        (
            FramePath::lerp(start.x, target.x, left),
            FramePath::lerp(start.max_x(), target.max_x(), right),
        )
    }

    /// The times of a sampled path's keyframes, 0 to 1 in [`Motion::SAMPLES`] steps.
    pub fn keyframe_times() -> [f64; Self::SAMPLES + 1] {
        std::array::from_fn(|sample| sample as f64 / Self::SAMPLES as f64)
    }
}

/// How long a confirmation, a readout, a notice and a toast stay on screen.
pub struct Linger;

impl Linger {
    pub const ACK: Duration = Duration::from_millis(700);
    pub const READOUT: Duration = Duration::from_millis(1200);
    pub const NOTICE: Duration = Duration::from_millis(2500);
    pub const TOAST: Duration = Duration::from_millis(4000);
}

/// The spring a modal, popover or page float scales in on.
pub struct Spring;

impl Spring {
    pub const MASS: f64 = 1.0;
    pub const STIFFNESS: f64 = 1400.0;
    pub const DAMPING: f64 = 48.0;
    /// How close to rest the spring counts as settled, as a share of its travel.
    pub const SETTLED: f64 = 0.001;

    /// The share of its travel a spring released at rest with no velocity has covered at `seconds`.
    pub fn position(seconds: f64) -> f64 {
        let decay = Self::DAMPING / (2.0 * Self::MASS);
        let natural = (Self::STIFFNESS / Self::MASS).sqrt();
        let t = seconds.max(0.0);
        if decay < natural {
            let damped = (natural * natural - decay * decay).sqrt();
            1.0 - (-decay * t).exp() * ((damped * t).cos() + decay / damped * (damped * t).sin())
        } else if decay == natural {
            1.0 - (-decay * t).exp() * (1.0 + decay * t)
        } else {
            let root = (decay * decay - natural * natural).sqrt();
            let (fast, slow) = (-decay - root, -decay + root);
            1.0 - (slow * (fast * t).exp() - fast * (slow * t).exp()) / (slow - fast)
        }
    }

    /// The first millisecond after which the spring stays within [`Spring::SETTLED`] of rest.
    pub fn settling_duration() -> Duration {
        let horizon: u32 = 10_000;
        let last_out = (0..=horizon)
            .rev()
            .find(|&ms| (1.0 - Self::position(f64::from(ms) / 1000.0)).abs() > Self::SETTLED)
            .map_or(0, |ms| ms + 1);
        Duration::from_millis(u64::from(last_out))
    }
}

/// A card's path between two frames, sampled into keyframes.
pub struct FramePath;

/// The translation and scale that carry a rest frame onto another, about an anchor in the rest frame's unit square.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct FrameTransform {
    pub dx: f64,
    pub dy: f64,
    pub sx: f64,
    pub sy: f64,
}

impl FrameTransform {
    pub const IDENTITY: FrameTransform = FrameTransform {
        dx: 0.0,
        dy: 0.0,
        sx: 1.0,
        sy: 1.0,
    };
}

impl FramePath {
    /// The swell a moving pane passes above its neighbors at.
    pub const OVERSHOOT: f64 = 1.012;
    /// A card moving between two places: a pane move, docking, Focus Mode.
    pub const CARD: Duration = Duration::from_millis(250);
    /// A float opening, its touchdown included.
    pub const FLOAT: Duration = Duration::from_millis(320);
    pub const FLOAT_OVERSHOOT: f64 = 1.025;

    /// [`Motion::LANDING_TIMING`]'s progress at `time`, for a path that bends or swells on the way.
    pub fn landing(time: f64) -> f64 {
        Motion::LANDING_TIMING.progress(time)
    }

    pub fn lerp(a: f64, b: f64, progress: f64) -> f64 {
        a + (b - a) * progress
    }

    /// What draws `rest` at `destination`; the identity for an empty rest frame.
    pub fn transform(rest: Rect, destination: Rect, anchor: (f64, f64)) -> FrameTransform {
        if rest.width <= 0.0 || rest.height <= 0.0 {
            return FrameTransform::IDENTITY;
        }
        FrameTransform {
            dx: destination.mid_x() - rest.mid_x()
                + (anchor.0 - 0.5) * (destination.width - rest.width),
            dy: destination.mid_y() - rest.mid_y()
                + (anchor.1 - 0.5) * (destination.height - rest.height),
            sx: destination.width / rest.width,
            sy: destination.height / rest.height,
        }
    }

    /// A card's frame at `time` on its way from `start` to `end`, swelling by [`FramePath::OVERSHOOT`] mid-flight.
    pub fn card(start: Rect, end: Rect, time: f64) -> Rect {
        Self::swollen(
            start,
            end,
            Self::landing(time),
            1.0 + (Self::OVERSHOOT - 1.0) * (std::f64::consts::PI * time).sin(),
        )
    }

    /// A float's frame at `time`: it reaches its place a little large, then sets down, so the landing shows once the travel is over.
    pub fn touchdown(start: Rect, end: Rect, time: f64) -> Rect {
        let travel = Motion::PAGE_SLIDE.as_secs_f64() / Self::FLOAT.as_secs_f64();
        let progress = Self::landing((time / travel).min(1.0));
        let height = (std::f64::consts::PI * time.powf(0.75)).sin();
        Self::swollen(
            start,
            end,
            progress,
            1.0 + (Self::FLOAT_OVERSHOOT - 1.0) * height * height,
        )
    }

    fn swollen(start: Rect, end: Rect, progress: f64, swell: f64) -> Rect {
        let width = Self::lerp(start.width, end.width, progress) * swell;
        let height = Self::lerp(start.height, end.height, progress) * swell;
        Rect::new(
            Self::lerp(start.mid_x(), end.mid_x(), progress) - width / 2.0,
            Self::lerp(start.mid_y(), end.mid_y(), progress) - height / 2.0,
            width,
            height,
        )
    }
}

/// A window float appearing, minimizing or swapping with another.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum FloatFlight {
    Show,
    Hide,
    SwapIn,
    SwapOut,
}

impl FloatFlight {
    /// The opacity an arriving float starts at.
    pub const ENTRANCE_OPACITY: f64 = 0.8;
    pub const ENTRANCE_FADE: Duration = Duration::from_millis(70);
    /// The fade that ends a minimizing float's flight.
    pub const EXIT_FADE: Duration = Duration::from_millis(35);
    /// The scale an outgoing float recedes to in place during a swap.
    pub const RECESSION: f64 = 0.96;
    /// A minimizing float's bend, as a share of the distance it travels.
    pub const BEND_FRACTION: f64 = 0.07;
    /// The widest a minimizing float's path bends.
    pub const LONGEST_BEND: f64 = Spacing::S24 as f64;

    pub fn is_arrival(self) -> bool {
        matches!(self, Self::Show | Self::SwapIn)
    }

    pub fn duration(self) -> Duration {
        match self {
            Self::Show | Self::SwapIn => FramePath::FLOAT,
            Self::Hide => Motion::LEAVE,
            Self::SwapOut => Motion::FADE,
        }
    }

    /// Where an outgoing float recedes to from `start` during a swap.
    pub fn receded(start: Rect) -> Rect {
        let inset = (1.0 - Self::RECESSION) / 2.0;
        start.inset(start.width * inset, start.height * inset)
    }

    /// The float's frame at `time` on its way from `start` to `end`: an arrival touches down, and a hide bends along a shallow curve.
    pub fn frame(self, start: Rect, end: Rect, time: f64) -> Rect {
        if self.is_arrival() {
            return FramePath::touchdown(start, end, time);
        }
        let (dx, dy) = (end.mid_x() - start.mid_x(), end.mid_y() - start.mid_y());
        let distance = dx.hypot(dy);
        let bend = if self == Self::Hide {
            (distance * Self::BEND_FRACTION).min(Self::LONGEST_BEND)
        } else {
            0.0
        };
        let (bend_x, bend_y) = if distance > 0.0 {
            (-dy / distance * bend, dx / distance * bend)
        } else {
            (0.0, 0.0)
        };
        let progress = FramePath::landing(time);
        let offset = (std::f64::consts::PI * progress).sin();
        Rect::new(
            FramePath::lerp(start.x, end.x, progress) + bend_x * offset,
            FramePath::lerp(start.y, end.y, progress) + bend_y * offset,
            FramePath::lerp(start.width, end.width, progress),
            FramePath::lerp(start.height, end.height, progress),
        )
    }
}

/// The workspace, agent and command pickers' visible rows rising in one after another as the card opens.
pub struct Palette;

impl Palette {
    pub const STAGGER: Duration = Duration::from_millis(10);
    pub const LONGEST_DELAY: Duration = Duration::from_millis(60);
    pub const ARRIVAL: Duration = Motion::PAGE_SLIDE;
    /// Where a row starts: left of its place, and below it.
    pub const ARRIVAL_OFFSET: (i32, i32) = (-Spacing::S6, Spacing::S8);

    /// How long the row at `order` waits before it rises in.
    pub fn delay(order: u32) -> Duration {
        (Self::STAGGER * order).min(Self::LONGEST_DELAY)
    }
}

/// The onboarding pickers' rows rising in after their card opens.
pub struct Pickers;

impl Pickers {
    pub const OPENING: Duration = Duration::from_millis(180);
    pub const STAGGER: Duration = Duration::from_millis(54);
    pub const ARRIVAL: Duration = Duration::from_millis(380);
    /// How far below its place a row starts.
    pub const RISE: i32 = Spacing::S8;

    /// How long the row at `order` waits once `after` has passed.
    pub fn delay(order: u32, after: Duration) -> Duration {
        after + Self::STAGGER * order
    }
}

/// A machine emblem's choreography: its rain, and the settle into its answer.
pub struct MachineConnect;

impl MachineConnect {
    pub const RAIN_SEGMENT: Duration = Duration::from_millis(2000);
    pub const FRAMES_PER_SECOND: f64 = 30.0;
    pub const LET_GO_WINDOW: Duration = Duration::from_millis(850);
    pub const DROP_GAP: (Duration, Duration) =
        (Duration::from_millis(55), Duration::from_millis(195));
    pub const DROP_RISE: Duration = Duration::from_millis(200);
    pub const CELL_FADE: (Duration, Duration) =
        (Duration::from_millis(650), Duration::from_millis(1450));
    pub const COLOR_CYCLE: Duration = Duration::from_millis(1350);
    pub const CLAIM_SPAN: Duration = Duration::from_millis(650);
    pub const SETTLE_UP: Duration = Duration::from_millis(200);
    pub const SETTLE_DOWN_LONGEST: Duration = Duration::from_millis(900);
    pub const COLOR_SETTLE: Duration = Duration::from_millis(320);
    pub const REDUCED_CROSSFADE: Duration = Duration::from_millis(200);
}

/// The loading ring: eight dots, one lit and a fading tail behind it, stepping on one shared clock.
pub struct Spinner;

impl Spinner {
    pub const SIZE: f64 = 13.0;
    pub const RING_RADIUS: f64 = 5.0;
    pub const DOT_DIAMETER: f64 = 2.25;
    pub const DOT_COUNT: usize = 8;
    /// The lit dot, then its fading tail; every other dot rests at the last value.
    pub const TAIL_OPACITIES: [f64; 4] = [1.0, 0.7, 0.45, 0.2];
    /// Dark dots on a light window fade out sooner than light dots on a dark one, so a light theme's tail holds more.
    pub const LIGHT_TAIL_OPACITIES: [f64; 4] = [1.0, 0.78, 0.56, 0.32];
    pub const STEPS_PER_SECOND: f64 = 10.0;

    /// The opacity of the dot at `index` while the ring shows `step`, on a dark or a light theme.
    pub fn opacity(step: usize, index: usize, dark: bool) -> f64 {
        let tail = if dark {
            Self::TAIL_OPACITIES
        } else {
            Self::LIGHT_TAIL_OPACITIES
        };
        let behind =
            (step % Self::DOT_COUNT + Self::DOT_COUNT - index % Self::DOT_COUNT) % Self::DOT_COUNT;
        tail[behind.min(tail.len() - 1)]
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn close(a: f64, b: f64) -> bool {
        (a - b).abs() < 1e-9
    }

    fn ms(duration: Duration) -> u128 {
        duration.as_millis()
    }

    #[test]
    fn durations_match_motion() {
        assert_eq!(
            [
                Motion::PAGE_SLIDE,
                Motion::LEAVE,
                Motion::LOOP,
                Motion::FADE,
                Motion::HOVER_INTENT,
                Motion::HOVER_WARMTH,
                Motion::SETTINGS_NAV_SETTLE,
                Motion::DRAG_HOLD
            ]
            .map(ms),
            [200, 180, 900, 120, 450, 300, 100, 1000]
        );
        assert_eq!(
            [Linger::ACK, Linger::READOUT, Linger::NOTICE, Linger::TOAST].map(ms),
            [700, 1200, 2500, 4000]
        );
        assert_eq!([FramePath::CARD, FramePath::FLOAT].map(ms), [250, 320]);
        assert_eq!(
            [Palette::STAGGER, Palette::LONGEST_DELAY, Palette::ARRIVAL].map(ms),
            [10, 60, 200]
        );
        assert_eq!(
            [Pickers::OPENING, Pickers::STAGGER, Pickers::ARRIVAL].map(ms),
            [180, 54, 380]
        );
        assert_eq!(
            [FloatFlight::ENTRANCE_FADE, FloatFlight::EXIT_FADE].map(ms),
            [70, 35]
        );
        assert_eq!(
            [
                MachineConnect::RAIN_SEGMENT,
                MachineConnect::LET_GO_WINDOW,
                MachineConnect::DROP_GAP.0,
                MachineConnect::DROP_GAP.1,
                MachineConnect::DROP_RISE,
                MachineConnect::CELL_FADE.0,
                MachineConnect::CELL_FADE.1,
                MachineConnect::COLOR_CYCLE,
                MachineConnect::CLAIM_SPAN,
                MachineConnect::SETTLE_UP,
                MachineConnect::SETTLE_DOWN_LONGEST,
                MachineConnect::COLOR_SETTLE,
                MachineConnect::REDUCED_CROSSFADE
            ]
            .map(ms),
            [
                2000, 850, 55, 195, 200, 650, 1450, 1350, 650, 200, 900, 320, 200
            ]
        );
        assert_eq!(MachineConnect::FRAMES_PER_SECOND, 30.0);
    }

    #[test]
    fn curves_are_the_mac_control_points() {
        assert_eq!(
            Motion::LANDING_TIMING.css(),
            "cubic-bezier(0.16, 1, 0.3, 1)"
        );
        assert_eq!(Motion::EASE_OUT_TIMING.css(), "cubic-bezier(0, 0, 0.58, 1)");
        assert_eq!(
            Motion::EASE_IN_EASE_OUT_TIMING.css(),
            "cubic-bezier(0.42, 0, 0.58, 1)"
        );
    }

    #[test]
    fn landing_starts_at_rest_ends_at_one_and_front_loads_its_travel() {
        assert!(FramePath::landing(0.0).abs() < 1e-6);
        assert_eq!(FramePath::landing(1.0), 1.0);
        assert_eq!(FramePath::landing(1.5), 1.0);
        let samples = Motion::keyframe_times().map(FramePath::landing);
        assert!(samples.windows(2).all(|w| w[0] <= w[1]), "{samples:?}");
        assert!(FramePath::landing(0.25) > 0.75);
    }

    #[test]
    fn landing_matches_the_bezier_it_solves() {
        let (x1, y1, x2, y2) = (
            f64::from(0.16f32),
            f64::from(1.0f32),
            f64::from(0.3f32),
            f64::from(1.0f32),
        );
        for s in [0.1, 0.3, 0.5, 0.8] {
            let x = 3.0 * (1.0 - s) * (1.0 - s) * s * x1 + 3.0 * (1.0 - s) * s * s * x2 + s * s * s;
            let y = 3.0 * (1.0 - s) * (1.0 - s) * s * y1 + 3.0 * (1.0 - s) * s * s * y2 + s * s * s;
            assert!((FramePath::landing(x) - y).abs() < 1e-6, "{s}");
        }
        let ease = Motion::EASE_IN_EASE_OUT_TIMING;
        assert!((ease.progress(0.5) - 0.5).abs() < 1e-6);
    }

    #[test]
    fn lerp_and_transform_carry_a_frame_onto_another() {
        assert_eq!(FramePath::lerp(10.0, 20.0, 0.25), 12.5);
        let rest = Rect::new(0.0, 0.0, 100.0, 50.0);
        let destination = Rect::new(20.0, 10.0, 50.0, 100.0);
        let centered = FramePath::transform(rest, destination, (0.5, 0.5));
        assert_eq!(
            centered,
            FrameTransform {
                dx: -5.0,
                dy: 35.0,
                sx: 0.5,
                sy: 2.0
            }
        );
        let cornered = FramePath::transform(rest, destination, (0.0, 0.0));
        assert_eq!((cornered.dx, cornered.dy), (20.0, 10.0));
        let empty = Rect::new(0.0, 0.0, 0.0, 10.0);
        assert_eq!(
            FramePath::transform(empty, destination, (0.5, 0.5)),
            FrameTransform::IDENTITY
        );
    }

    #[test]
    fn a_card_swells_mid_flight_and_lands_on_its_end() {
        let start = Rect::new(0.0, 0.0, 100.0, 100.0);
        let end = Rect::new(200.0, 0.0, 100.0, 100.0);
        assert_eq!(FramePath::card(start, end, 0.0).width, 100.0);
        let landed = FramePath::card(start, end, 1.0);
        assert!(
            close(landed.x, end.x) && close(landed.width, end.width),
            "{landed:?}"
        );
        let middle = FramePath::card(start, end, 0.5);
        let progress = FramePath::landing(0.5);
        assert!(close(middle.width, 100.0 * FramePath::OVERSHOOT));
        assert!(close(middle.mid_x(), 50.0 + 200.0 * progress));
    }

    #[test]
    fn a_float_arrives_large_then_sets_down() {
        let start = Rect::new(0.0, 0.0, 40.0, 40.0);
        let end = Rect::new(100.0, 100.0, 200.0, 100.0);
        let travel = 200.0 / 320.0;
        let arrived = FramePath::touchdown(start, end, travel);
        let swell = (std::f64::consts::PI * travel.powf(0.75)).sin().powi(2);
        let expected = 1.0 + (FramePath::FLOAT_OVERSHOOT - 1.0) * swell;
        assert!(close(arrived.width, 200.0 * expected), "{arrived:?}");
        assert!(close(arrived.mid_x(), end.mid_x()));
        let landed = FramePath::touchdown(start, end, 1.0);
        assert!(
            close(landed.width, 200.0) && close(landed.x, 100.0),
            "{landed:?}"
        );
    }

    #[test]
    fn a_stretch_leads_with_the_edge_it_moves_toward() {
        let start = Rect::new(0.0, 0.0, 50.0, 20.0);
        let right = Rect::new(100.0, 0.0, 50.0, 20.0);
        let (left_edge, right_edge) = Motion::stretch(start, right, 0.2);
        assert!(close(left_edge, 100.0 * FramePath::landing(0.0)));
        assert!(close(right_edge, 50.0 + 100.0 * FramePath::landing(0.2)));
        let (left_edge, right_edge) = Motion::stretch(right, start, 0.2);
        assert!(close(left_edge, 100.0 - 100.0 * FramePath::landing(0.2)));
        assert!(close(right_edge, 150.0 - 100.0 * FramePath::landing(0.0)));
        let trail = FramePath::landing((0.6 - 0.2) / 0.8);
        let (left_edge, _) = Motion::stretch(start, right, 0.6);
        assert!(close(left_edge, 100.0 * trail));
        assert_eq!(Motion::stretch(start, right, 1.0), (100.0, 150.0));
    }

    #[test]
    fn a_hiding_float_bends_off_its_line_and_a_swap_recedes_in_place() {
        let start = Rect::new(0.0, 0.0, 10.0, 10.0);
        let end = Rect::new(1000.0, 0.0, 10.0, 10.0);
        let middle = FloatFlight::Hide.frame(start, end, 0.5);
        let progress = FramePath::landing(0.5);
        let bend = FloatFlight::LONGEST_BEND * (std::f64::consts::PI * progress).sin();
        assert!(close(middle.y, bend), "{middle:?}");
        let near = Rect::new(100.0, 0.0, 10.0, 10.0);
        let short = FloatFlight::Hide.frame(start, near, 0.5);
        let distance = near.mid_x() - start.mid_x();
        let short_bend =
            distance * FloatFlight::BEND_FRACTION * (std::f64::consts::PI * progress).sin();
        assert!(close(short.y, short_bend), "{short:?}");
        assert_eq!(FloatFlight::SwapOut.frame(start, end, 0.5).y, 0.0);
        let receded = FloatFlight::receded(Rect::new(0.0, 0.0, 100.0, 100.0));
        assert!(
            close(receded.x, 2.0) && close(receded.width, 96.0),
            "{receded:?}"
        );
        assert_eq!(
            FloatFlight::Show.frame(start, end, 0.3),
            FramePath::touchdown(start, end, 0.3)
        );
        assert_eq!(
            [
                FloatFlight::Show,
                FloatFlight::Hide,
                FloatFlight::SwapIn,
                FloatFlight::SwapOut
            ]
            .map(|f| ms(f.duration())),
            [320, 180, 320, 120]
        );
        assert!(FloatFlight::SwapIn.is_arrival() && !FloatFlight::Hide.is_arrival());
        assert_eq!(FloatFlight::ENTRANCE_OPACITY, 0.8);
    }

    #[test]
    fn palette_rows_stagger_up_to_a_ceiling_and_pickers_do_not() {
        assert_eq!(
            [0, 1, 3, 6, 9].map(|row| ms(Palette::delay(row))),
            [0, 10, 30, 60, 60]
        );
        assert_eq!(Palette::ARRIVAL_OFFSET, (-6, 8));
        let opened = Pickers::OPENING;
        assert_eq!(ms(Pickers::delay(3, opened)), 180 + 3 * 54);
        assert_eq!(Pickers::RISE, 8);
    }

    #[test]
    fn the_spring_rises_overshoots_once_and_settles() {
        assert_eq!(Spring::position(0.0), 0.0);
        let decay = 24.0;
        let damped = (1400.0f64 - decay * decay).sqrt();
        let t = 0.1;
        let expected =
            1.0 - (-decay * t).exp() * ((damped * t).cos() + decay / damped * (damped * t).sin());
        assert!(close(Spring::position(t), expected));
        let peak = std::f64::consts::PI / damped;
        let overshoot = (-decay * peak).exp();
        assert!(close(Spring::position(peak), 1.0 + overshoot));
        let settled = Spring::settling_duration();
        let at = settled.as_secs_f64();
        assert!((1.0 - Spring::position(at)).abs() <= Spring::SETTLED);
        assert!((1.0 - Spring::position(at - 0.001)).abs() > Spring::SETTLED);
        let envelope = (1400.0f64.sqrt() / damped / Spring::SETTLED).ln() / decay;
        assert!(
            at <= envelope + 0.001,
            "{at} past the envelope's {envelope}"
        );
    }

    #[test]
    fn the_spinner_lights_one_dot_and_fades_its_tail_by_theme() {
        let dark: Vec<f64> = (0..8).map(|dot| Spinner::opacity(3, dot, true)).collect();
        assert_eq!(dark, [0.2, 0.45, 0.7, 1.0, 0.2, 0.2, 0.2, 0.2]);
        let light: Vec<f64> = (0..8).map(|dot| Spinner::opacity(0, dot, false)).collect();
        assert_eq!(light, [1.0, 0.32, 0.32, 0.32, 0.32, 0.32, 0.56, 0.78]);
        assert_eq!(
            (
                Spinner::SIZE,
                Spinner::RING_RADIUS,
                Spinner::DOT_DIAMETER,
                Spinner::DOT_COUNT
            ),
            (13.0, 5.0, 2.25, 8)
        );
        assert_eq!(Spinner::STEPS_PER_SECOND, 10.0);
    }

    #[test]
    fn scales_match_motion() {
        assert_eq!(Motion::ENTRANCE_SCALE, 0.97);
        assert_eq!(Motion::STRETCH_LAG, 0.2);
        assert_eq!(
            (Spring::MASS, Spring::STIFFNESS, Spring::DAMPING),
            (1.0, 1400.0, 48.0)
        );
        assert_eq!(
            (FramePath::OVERSHOOT, FramePath::FLOAT_OVERSHOOT),
            (1.012, 1.025)
        );
        assert_eq!(
            (FloatFlight::RECESSION, FloatFlight::BEND_FRACTION),
            (0.96, 0.07)
        );
        assert_eq!(Motion::keyframe_times()[24], 1.0);
    }
}
