//! Ghostty theme parsing and the chrome's color roles, ported from `ChromeThemeDeriver.swift`.

/// An opaque sRGB color.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct Rgb {
    pub r: u8,
    pub g: u8,
    pub b: u8,
}

impl Rgb {
    pub const BLACK: Rgb = Rgb::new(0, 0, 0);
    pub const WHITE: Rgb = Rgb::new(255, 255, 255);

    pub const fn new(r: u8, g: u8, b: u8) -> Self {
        Self { r, g, b }
    }

    /// Reads `#rrggbb`, `rrggbb`, `#rgb` or `rgb`.
    pub fn from_hex(text: &str) -> Option<Self> {
        let text = text.trim();
        let digits = text.strip_prefix('#').unwrap_or(text);
        if !digits.chars().all(|c| c.is_ascii_hexdigit()) {
            return None;
        }
        let six: String = match digits.len() {
            3 => digits.chars().flat_map(|c| [c, c]).collect(),
            6 => digits.to_string(),
            _ => return None,
        };
        let value = u32::from_str_radix(&six, 16).ok()?;
        Some(Self::new(
            ((value >> 16) & 0xFF) as u8,
            ((value >> 8) & 0xFF) as u8,
            (value & 0xFF) as u8,
        ))
    }

    /// `#rrggbb`.
    pub fn hex(self) -> String {
        format!("#{:02x}{:02x}{:02x}", self.r, self.g, self.b)
    }

    /// W3C perceived luminance at or below 0.5, the test ghostty uses to tell light from dark.
    pub fn is_dark(self) -> bool {
        perceived_luminance(self) <= 0.5
    }

    pub fn with_alpha(self, alpha: f64) -> Rgba {
        Rgba { color: self, alpha }
    }
}

/// An sRGB color at an alpha in 0 to 1.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Rgba {
    pub color: Rgb,
    pub alpha: f64,
}

impl Rgba {
    /// `rgba(r, g, b, a)` with the alpha to three places.
    pub fn css(self) -> String {
        format!(
            "rgba({}, {}, {}, {:.3})",
            self.color.r, self.color.g, self.color.b, self.alpha
        )
    }
}

/// An ANSI palette slot a theme or the config names as the accent.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum AccentSlot {
    Black,
    Red,
    Green,
    Yellow,
    Blue,
    Magenta,
    Cyan,
    White,
    BrightBlack,
    BrightRed,
    BrightGreen,
    BrightYellow,
    BrightBlue,
    BrightMagenta,
    BrightCyan,
    BrightWhite,
}

impl AccentSlot {
    pub const ALL: [AccentSlot; 16] = [
        Self::Black,
        Self::Red,
        Self::Green,
        Self::Yellow,
        Self::Blue,
        Self::Magenta,
        Self::Cyan,
        Self::White,
        Self::BrightBlack,
        Self::BrightRed,
        Self::BrightGreen,
        Self::BrightYellow,
        Self::BrightBlue,
        Self::BrightMagenta,
        Self::BrightCyan,
        Self::BrightWhite,
    ];

    pub const THEME_DEFAULT: AccentSlot = AccentSlot::Blue;

    pub const fn ansi_index(self) -> usize {
        self as usize
    }

    pub const fn name(self) -> &'static str {
        match self {
            Self::Black => "black",
            Self::Red => "red",
            Self::Green => "green",
            Self::Yellow => "yellow",
            Self::Blue => "blue",
            Self::Magenta => "magenta",
            Self::Cyan => "cyan",
            Self::White => "white",
            Self::BrightBlack => "bright-black",
            Self::BrightRed => "bright-red",
            Self::BrightGreen => "bright-green",
            Self::BrightYellow => "bright-yellow",
            Self::BrightBlue => "bright-blue",
            Self::BrightMagenta => "bright-magenta",
            Self::BrightCyan => "bright-cyan",
            Self::BrightWhite => "bright-white",
        }
    }

    /// Case-insensitive, as the config and theme files spell it.
    pub fn parse(value: &str) -> Option<Self> {
        let lowered = value.to_ascii_lowercase();
        Self::ALL.into_iter().find(|slot| slot.name() == lowered)
    }

    pub fn color(self, terminal: &TerminalTheme) -> Rgb {
        terminal.palette[self.ansi_index()]
    }
}

/// The colors a Ghostty theme file sets.
#[derive(Debug, Clone, PartialEq)]
pub struct TerminalTheme {
    pub background: Rgb,
    pub foreground: Rgb,
    pub cursor: Rgb,
    pub selection_background: Rgb,
    pub selection_foreground: Option<Rgb>,
    pub palette: [Rgb; 16],
    /// The theme's own `accent-color`, which the config's `accent-color` overrides.
    pub accent: Option<AccentSlot>,
}

pub const ZEN_INK_NAME: &str = "zen-ink";
pub const ZEN_PAPER_NAME: &str = "zen-paper";

// Copies of `Sources/ZenTerm/Themes/*.ghostty`, kept in step by `embedded_themes_match_the_app_bundle`.
pub const ZEN_INK_SOURCE: &str = "palette = 0=#161b26
palette = 1=#f2707a
palette = 2=#6ee6b8
palette = 3=#ebc17a
palette = 4=#6e9bff
palette = 5=#b58cff
palette = 6=#5cc8e0
palette = 7=#c3ccda
palette = 8=#4a5468
palette = 9=#ff8c94
palette = 10=#97f0cf
palette = 11=#f7d594
palette = 12=#93b4ff
palette = 13=#c9a8ff
palette = 14=#82d9ec
palette = 15=#f1f5fb
background = #0a0d14
foreground = #dce3ee
cursor-color = #6ee6b8
cursor-text = #0a0d14
selection-background = #1c2536
selection-foreground = #dce3ee
accent-color = green
nvim-colorscheme = zen-ink
";

pub const ZEN_PAPER_SOURCE: &str = "palette = 0=#e7e6e2
palette = 1=#b5344a
palette = 2=#0a7355
palette = 3=#d99000
palette = 4=#2f5dd3
palette = 5=#7a48c6
palette = 6=#087083
palette = 7=#565f73
palette = 8=#667083
palette = 9=#d02c4a
palette = 10=#04805e
palette = 11=#e8a000
palette = 12=#2f64f1
palette = 13=#8a4ae2
palette = 14=#047b8f
palette = 15=#0e1422
background = #f6f5f1
foreground = #1f2738
cursor-color = #2f5dd3
cursor-text = #f6f5f1
selection-background = #d6ddec
selection-foreground = #1f2738
nvim-colorscheme = zen-paper
";

impl TerminalTheme {
    /// The default dark theme.
    pub fn zen_ink() -> Self {
        Self::parse(ZEN_INK_SOURCE, &Self::bare())
    }

    /// The default light theme.
    pub fn zen_paper() -> Self {
        Self::parse(ZEN_PAPER_SOURCE, &Self::bare())
    }

    /// An embedded theme by its file name.
    pub fn embedded(name: &str) -> Option<Self> {
        match name {
            ZEN_INK_NAME => Some(Self::zen_ink()),
            ZEN_PAPER_NAME => Some(Self::zen_paper()),
            _ => None,
        }
    }

    /// Reads a Ghostty theme over `fallback`; a line it cannot read keeps the fallback's value.
    pub fn parse(text: &str, fallback: &TerminalTheme) -> Self {
        let mut theme = fallback.clone();
        theme.selection_foreground = None;
        theme.accent = None;
        for (key, value) in entries(text) {
            match key {
                "background" => set(&mut theme.background, value),
                "foreground" => set(&mut theme.foreground, value),
                "cursor-color" => set(&mut theme.cursor, value),
                "selection-background" => set(&mut theme.selection_background, value),
                "selection-foreground" => {
                    if let Some(color) = Rgb::from_hex(value) {
                        theme.selection_foreground = Some(color);
                    }
                }
                "palette" => {
                    if let Some((index, color)) = palette_entry(value) {
                        theme.palette[index] = color;
                    }
                }
                "accent-color" => theme.accent = AccentSlot::parse(value),
                _ => {}
            }
        }
        theme
    }

    fn bare() -> Self {
        Self {
            background: Rgb::BLACK,
            foreground: Rgb::WHITE,
            cursor: Rgb::WHITE,
            selection_background: Rgb::BLACK,
            selection_foreground: None,
            palette: [Rgb::WHITE; 16],
            accent: None,
        }
    }
}

fn set(slot: &mut Rgb, value: &str) {
    if let Some(color) = Rgb::from_hex(value) {
        *slot = color;
    }
}

fn palette_entry(value: &str) -> Option<(usize, Rgb)> {
    let (index, color) = value.split_once('=')?;
    let index: usize = index.trim().parse().ok()?;
    (index < 16).then_some(())?;
    Some((index, Rgb::from_hex(color)?))
}

fn entries(text: &str) -> impl Iterator<Item = (&str, &str)> {
    text.lines().filter_map(|line| {
        let line = line.trim();
        if line.is_empty() || line.starts_with('#') {
            return None;
        }
        let (key, value) = line.split_once('=')?;
        Some((key.trim(), value.trim()))
    })
}

/// A text weight, from quietest to full strength.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum InkLevel {
    Faint,
    Muted,
    Subtle,
    Normal,
}

impl InkLevel {
    pub const ALL: [InkLevel; 4] = [Self::Faint, Self::Muted, Self::Subtle, Self::Normal];

    /// A dark theme's alpha, and the least a light theme takes.
    pub const fn alpha(self) -> f64 {
        match self {
            Self::Faint => 0.41,
            Self::Muted => 0.53,
            Self::Subtle => 0.725,
            Self::Normal => 1.0,
        }
    }

    fn contrast_floor(self) -> f64 {
        match self {
            Self::Faint => 3.0,
            Self::Muted => 4.5,
            Self::Subtle => 7.0,
            Self::Normal => 1.0,
        }
    }

    fn above(self) -> Self {
        match self {
            Self::Faint => Self::Muted,
            Self::Muted => Self::Subtle,
            Self::Subtle | Self::Normal => Self::Normal,
        }
    }
}

/// A control's interactive state fill.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum FillLevel {
    Rest,
    Hover,
    Active,
}

impl FillLevel {
    pub const ALL: [FillLevel; 3] = [Self::Rest, Self::Hover, Self::Active];

    pub const fn alpha(self) -> f64 {
        match self {
            Self::Rest => 0.06,
            Self::Hover => 0.09,
            Self::Active => 0.12,
        }
    }
}

/// A structural fill: an edge or a rule, outside the interactive tiers.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum StructuralFill {
    Hairline,
    Border,
    Divider,
}

impl StructuralFill {
    pub const fn alpha(self) -> f64 {
        match self {
            Self::Hairline => 0.08,
            Self::Border => 0.10,
            Self::Divider => 0.15,
        }
    }
}

/// The chrome's color roles for one terminal theme and accent.
#[derive(Debug, Clone, PartialEq)]
pub struct ChromeTheme {
    pub background: Rgb,
    /// The window shell behind the panes.
    pub frame: Rgb,
    pub foreground: Rgb,
    pub info: Rgb,
    pub warning: Rgb,
    pub destructive: Rgb,
    pub positive: Rgb,
    pub accent: Rgb,
    pub accent_slot: AccentSlot,
    pub on_accent: Rgb,
    pub working: Rgb,
    pub done: Rgb,
    pub blocked: Rgb,
    pub cursor: Rgb,
    pub is_dark: bool,
    pub fill_scale: f64,
    pub state_fill_scale: f64,
    pub faint_ink_alpha: f64,
    pub muted_ink_alpha: f64,
    pub subtle_ink_alpha: f64,
}

// Lifts fills only; above `1 / INK_BOOST` a level clamps to opaque.
const INK_BOOST: f64 = 1.15;
// L* a light window's shell sits below its panes, so a pane reads as a sheet lying on it.
const FRAME_SHADE: f64 = 3.0;
const LIGHT_STATE_FILL: f64 = 0.7;
// The Mac's `FloatShadow.Tier.float` lift, darkening and alpha cap, and `ChromeThemeDeriver.inkClearance`.
const FLOAT_LIFT: f64 = 5.0;
const FLOAT_DARKENING: f64 = 12.0;
const FLOAT_LIGHT_DARKENING: f64 = 13.0;
const FLOAT_SHADOW_CAP: f64 = 0.30;
const INK_CLEARANCE: f64 = 0.5;
// A fixed anchor, not the catalog's median, so adding a theme doesn't re-weight the others.
const REFERENCE_SEPARATION: f64 = 0.714;

impl ChromeTheme {
    /// Derives every role from `terminal`; `accent` defaults to [`AccentSlot::THEME_DEFAULT`].
    pub fn derive(terminal: &TerminalTheme, accent: Option<AccentSlot>) -> Self {
        let accent_slot = accent.unwrap_or(AccentSlot::THEME_DEFAULT);
        let accent = accent_slot.color(terminal);
        let frame = frame(terminal);
        let is_dark = terminal.background.is_dark();
        Self {
            background: terminal.background,
            frame,
            foreground: terminal.foreground,
            info: AccentSlot::Blue.color(terminal),
            warning: AccentSlot::Yellow.color(terminal),
            destructive: AccentSlot::Red.color(terminal),
            positive: AccentSlot::Green.color(terminal),
            accent,
            accent_slot,
            on_accent: on_accent(accent, terminal),
            working: AccentSlot::Yellow.color(terminal),
            done: AccentSlot::Blue.color(terminal),
            blocked: AccentSlot::Red.color(terminal),
            cursor: accent,
            is_dark,
            fill_scale: fill_scale(terminal),
            state_fill_scale: if is_dark { 1.0 } else { LIGHT_STATE_FILL },
            faint_ink_alpha: ink_alpha(InkLevel::Faint, terminal, frame),
            muted_ink_alpha: ink_alpha(InkLevel::Muted, terminal, frame),
            subtle_ink_alpha: ink_alpha(InkLevel::Subtle, terminal, frame),
        }
    }

    pub fn ink_alpha(&self, level: InkLevel) -> f64 {
        match level {
            InkLevel::Faint => self.faint_ink_alpha,
            InkLevel::Muted => self.muted_ink_alpha,
            InkLevel::Subtle => self.subtle_ink_alpha,
            InkLevel::Normal => level.alpha(),
        }
    }

    pub fn ink(&self, level: InkLevel) -> Rgba {
        self.foreground.with_alpha(self.ink_alpha(level))
    }

    pub fn fill(&self, level: FillLevel) -> Rgba {
        self.fill_alpha(level.alpha() * self.state_fill_scale)
    }

    pub fn structural(&self, fill: StructuralFill) -> Rgba {
        self.fill_alpha(fill.alpha())
    }

    /// The fill of a float card, `FloatShadow.Tier.float` on the Mac: the background lifted toward the foreground on a dark theme and toward white on a light one.
    pub fn float_raised(&self) -> Rgb {
        let background = self.background;
        let toward = if self.is_dark {
            self.foreground
        } else {
            Rgb::WHITE
        };
        let base = lightness(background);
        let available = lightness(toward) - base;
        if available <= 0.0 {
            return background;
        }
        let ceiling = if self.is_dark {
            available * INK_CLEARANCE
        } else {
            available
        };
        let goal = FLOAT_LIFT.min(ceiling);
        if available <= goal {
            return toward;
        }
        let (mut low, mut high) = (0.0, 1.0);
        for _ in 0..40 {
            let mid = (low + high) / 2.0;
            if lightness(blend(toward, background, mid)) - base < goal {
                low = mid;
            } else {
                high = mid;
            }
        }
        blend(toward, background, high)
    }

    /// The black shadow's alpha under a float card, solved so it darkens the background by a fixed L* step.
    pub fn float_shadow_alpha(&self) -> f64 {
        let goal = if self.is_dark {
            FLOAT_DARKENING
        } else {
            FLOAT_LIGHT_DARKENING
        };
        let base = lightness(self.background);
        let darkening =
            |alpha: f64| base - luminance_lightness(shaded_luminance(self.background, 1.0 - alpha));
        if darkening(FLOAT_SHADOW_CAP) < goal {
            return FLOAT_SHADOW_CAP;
        }
        let (mut low, mut high) = (0.0, FLOAT_SHADOW_CAP);
        for _ in 0..60 {
            let mid = (low + high) / 2.0;
            if darkening(mid) < goal {
                low = mid;
            } else {
                high = mid;
            }
        }
        high
    }

    /// The foreground at `alpha`, scaled by the theme's separation and clamped to opaque.
    pub fn fill_alpha(&self, alpha: f64) -> Rgba {
        self.foreground
            .with_alpha((alpha * INK_BOOST * self.fill_scale).min(1.0))
    }
}

fn frame(terminal: &TerminalTheme) -> Rgb {
    let background = terminal.background;
    if background.is_dark() {
        return background;
    }
    let base = lightness(background);
    let (mut low, mut high) = (0.0, 1.0);
    for _ in 0..40 {
        let mid = (low + high) / 2.0;
        if base - lightness(blend(Rgb::BLACK, background, mid)) < FRAME_SHADE {
            low = mid;
        } else {
            high = mid;
        }
    }
    blend(Rgb::BLACK, background, high)
}

fn on_accent(accent: Rgb, terminal: &TerminalTheme) -> Rgb {
    if contrast_ratio(terminal.background, accent) >= contrast_ratio(terminal.foreground, accent) {
        terminal.background
    } else {
        terminal.foreground
    }
}

fn fill_scale(terminal: &TerminalTheme) -> f64 {
    let separation =
        (perceived_luminance(terminal.foreground) - perceived_luminance(terminal.background)).abs();
    if separation <= 0.01 {
        return 1.8;
    }
    (REFERENCE_SEPARATION / separation).clamp(1.0, 1.8)
}

// Each level's contrast on Zen Ink, as a power of the full ink's: the share a light theme's level takes of its own.
fn ink_contrast_share(level: InkLevel) -> f64 {
    let reference = TerminalTheme::zen_ink();
    let ink = blend(reference.foreground, reference.background, level.alpha());
    contrast_ratio(ink, reference.background).ln()
        / contrast_ratio(reference.foreground, reference.background).ln()
}

fn ink_contrast_goal(level: InkLevel, full: f64) -> f64 {
    let share = ink_contrast_share(level);
    let ceiling = full.powf((share + ink_contrast_share(level.above())) / 2.0);
    full.powf(share).max(level.contrast_floor()).min(ceiling)
}

fn ink_alpha(level: InkLevel, terminal: &TerminalTheme, ground: Rgb) -> f64 {
    if terminal.background.is_dark() || level == InkLevel::Normal {
        return level.alpha();
    }
    let goal = ink_contrast_goal(level, contrast_ratio(terminal.foreground, ground));
    let (mut low, mut high) = (level.alpha(), 1.0);
    if contrast_ratio(blend(terminal.foreground, ground, low), ground) >= goal {
        return level.alpha();
    }
    for _ in 0..40 {
        let mid = (low + high) / 2.0;
        if contrast_ratio(blend(terminal.foreground, ground, mid), ground) < goal {
            low = mid;
        } else {
            high = mid;
        }
    }
    high
}

/// WCAG 2 contrast ratio between two opaque colors, 1 to 21.
pub fn contrast_ratio(first: Rgb, second: Rgb) -> f64 {
    let (a, b) = (relative_luminance(first), relative_luminance(second));
    (a.max(b) + 0.05) / (a.min(b) + 0.05)
}

/// `a` laid over `b` at `t`, rounded to whole channel values.
pub fn blend(a: Rgb, b: Rgb, t: f64) -> Rgb {
    let mix = |ca: u8, cb: u8| (f64::from(ca) * t + f64::from(cb) * (1.0 - t)).round() as u8;
    Rgb::new(mix(a.r, b.r), mix(a.g, b.g), mix(a.b, b.b))
}

/// CIE L*, 0 to 100.
pub fn lightness(color: Rgb) -> f64 {
    luminance_lightness(relative_luminance(color))
}

fn luminance_lightness(luminance: f64) -> f64 {
    let f = if luminance > 216.0 / 24389.0 {
        luminance.cbrt()
    } else {
        (24389.0 / 27.0 * luminance + 16.0) / 116.0
    };
    116.0 * f - 16.0
}

fn perceived_luminance(color: Rgb) -> f64 {
    0.299 * f64::from(color.r) / 255.0
        + 0.587 * f64::from(color.g) / 255.0
        + 0.114 * f64::from(color.b) / 255.0
}

fn relative_luminance(color: Rgb) -> f64 {
    shaded_luminance(color, 1.0)
}

// Black at `1 - transmission` laid over `color`.
fn shaded_luminance(color: Rgb, transmission: f64) -> f64 {
    let channel = |value: u8| linear_channel(f64::from(value) * transmission);
    0.2126 * channel(color.r) + 0.7152 * channel(color.g) + 0.0722 * channel(color.b)
}

fn linear_channel(value: f64) -> f64 {
    let c = value / 255.0;
    if c <= 0.04045 {
        c / 12.92
    } else {
        ((c + 0.055) / 1.055).powf(2.4)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn hex(text: &str) -> Rgb {
        Rgb::from_hex(text).unwrap()
    }

    #[test]
    fn embedded_themes_match_the_app_bundle() {
        let themes = concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/../../../Sources/ZenTerm/Themes"
        );
        for (name, embedded) in [("zen-ink", ZEN_INK_SOURCE), ("zen-paper", ZEN_PAPER_SOURCE)] {
            let bundled = std::fs::read_to_string(format!("{themes}/{name}.ghostty")).unwrap();
            assert_eq!(
                embedded, bundled,
                "{name} drifted from the app's theme file"
            );
        }
    }

    #[test]
    fn hex_reads_six_and_three_digits_with_or_without_a_hash() {
        assert_eq!(Rgb::from_hex("#0a0d14"), Some(Rgb::new(10, 13, 20)));
        assert_eq!(Rgb::from_hex("0a0d14"), Some(Rgb::new(10, 13, 20)));
        assert_eq!(Rgb::from_hex(" #fa0 "), Some(Rgb::new(255, 170, 0)));
        assert_eq!(Rgb::from_hex("#12345"), None);
        assert_eq!(Rgb::from_hex("#gg0000"), None);
        assert_eq!(Rgb::from_hex("#+12345"), None);
        assert_eq!(hex("#dce3ee").hex(), "#dce3ee");
    }

    #[test]
    fn parses_every_key_zen_ink_sets() {
        let ink = TerminalTheme::zen_ink();
        assert_eq!(ink.background, hex("#0a0d14"));
        assert_eq!(ink.foreground, hex("#dce3ee"));
        assert_eq!(ink.cursor, hex("#6ee6b8"));
        assert_eq!(ink.selection_background, hex("#1c2536"));
        assert_eq!(ink.selection_foreground, Some(hex("#dce3ee")));
        assert_eq!(ink.palette[0], hex("#161b26"));
        assert_eq!(ink.palette[15], hex("#f1f5fb"));
        assert_eq!(ink.accent, Some(AccentSlot::Green));
        assert_eq!(TerminalTheme::zen_paper().accent, None);
        assert_eq!(
            TerminalTheme::embedded("zen-paper"),
            Some(TerminalTheme::zen_paper())
        );
        assert_eq!(TerminalTheme::embedded("dracula"), None);
    }

    #[test]
    fn unreadable_lines_keep_the_fallback() {
        let ink = TerminalTheme::zen_ink();
        let text = "# a comment\nbackground = nope\npalette = 16=#ffffff\npalette = x=#ffffff\n\
                    palette = 3=#010203\nforeground=#ABCDEF\naccent-color = Bright-Cyan\nnoise\n";
        let theme = TerminalTheme::parse(text, &ink);
        assert_eq!(theme.background, ink.background);
        assert_eq!(theme.foreground, hex("#abcdef"));
        assert_eq!(theme.palette[3], hex("#010203"));
        assert_eq!(theme.palette[15], ink.palette[15]);
        assert_eq!(theme.accent, Some(AccentSlot::BrightCyan));
        assert_eq!(theme.selection_foreground, None);
        let unknown = TerminalTheme::parse("accent-color = teal", &ink);
        assert_eq!(unknown.accent, None);
    }

    #[test]
    fn light_and_dark_follow_perceived_luminance() {
        assert!(TerminalTheme::zen_ink().background.is_dark());
        assert!(!TerminalTheme::zen_paper().background.is_dark());
        assert!(ChromeTheme::derive(&TerminalTheme::zen_ink(), None).is_dark);
        assert!(!ChromeTheme::derive(&TerminalTheme::zen_paper(), None).is_dark);
    }

    #[test]
    fn zen_ink_roles_read_their_palette_slots() {
        let chrome = ChromeTheme::derive(&TerminalTheme::zen_ink(), None);
        assert_eq!(chrome.background, hex("#0a0d14"));
        assert_eq!(chrome.frame, chrome.background);
        assert_eq!(chrome.foreground, hex("#dce3ee"));
        assert_eq!(chrome.info, hex("#6e9bff"));
        assert_eq!(chrome.warning, hex("#ebc17a"));
        assert_eq!(chrome.destructive, hex("#f2707a"));
        assert_eq!(chrome.positive, hex("#6ee6b8"));
        assert_eq!(chrome.accent, hex("#6e9bff"));
        assert_eq!(chrome.accent_slot, AccentSlot::Blue);
        assert_eq!(chrome.working, hex("#ebc17a"));
        assert_eq!(chrome.done, hex("#6e9bff"));
        assert_eq!(chrome.blocked, hex("#f2707a"));
        assert_eq!(chrome.cursor, chrome.accent);
        assert_eq!(chrome.on_accent, chrome.background);
    }

    #[test]
    fn the_theme_accent_and_an_override_move_only_accent_and_cursor() {
        let ink = TerminalTheme::zen_ink();
        let base = ChromeTheme::derive(&ink, None);
        let themed = ChromeTheme::derive(&ink, ink.accent);
        assert_eq!(themed.accent, hex("#6ee6b8"));
        let magenta = ChromeTheme::derive(&ink, Some(AccentSlot::Magenta));
        assert_eq!(magenta.accent, hex("#b58cff"));
        assert_eq!(magenta.cursor, magenta.accent);
        for chrome in [&themed, &magenta] {
            assert_eq!(chrome.info, base.info);
            assert_eq!(chrome.working, base.working);
            assert_eq!(chrome.done, base.done);
            assert_eq!(chrome.blocked, base.blocked);
            assert_eq!(chrome.positive, base.positive);
            assert_eq!(chrome.background, base.background);
        }
        for slot in AccentSlot::ALL {
            assert_eq!(
                ChromeTheme::derive(&ink, Some(slot)).accent,
                ink.palette[slot.ansi_index()]
            );
        }
    }

    #[test]
    fn zen_paper_roles_and_a_frame_three_lightness_steps_below() {
        let paper = TerminalTheme::zen_paper();
        let chrome = ChromeTheme::derive(&paper, None);
        assert_eq!(chrome.accent, hex("#2f5dd3"));
        assert_eq!(chrome.working, hex("#d99000"));
        assert_eq!(chrome.done, hex("#2f5dd3"));
        assert_eq!(chrome.blocked, hex("#b5344a"));
        assert_eq!(chrome.positive, hex("#0a7355"));
        assert_eq!(chrome.on_accent, chrome.background);
        let drop = lightness(chrome.background) - lightness(chrome.frame);
        assert!(
            (FRAME_SHADE..FRAME_SHADE + 1.0).contains(&drop),
            "frame drop {drop}"
        );
        assert_eq!(chrome.state_fill_scale, LIGHT_STATE_FILL);
    }

    #[test]
    fn dark_ink_keeps_the_level_alphas() {
        let chrome = ChromeTheme::derive(&TerminalTheme::zen_ink(), None);
        for level in InkLevel::ALL {
            assert_eq!(chrome.ink_alpha(level), level.alpha());
            assert_eq!(
                chrome.ink(level),
                chrome.foreground.with_alpha(level.alpha())
            );
        }
    }

    #[test]
    fn light_ink_rises_to_hold_contrast_and_stays_ordered() {
        let paper = TerminalTheme::zen_paper();
        let chrome = ChromeTheme::derive(&paper, None);
        let alphas: Vec<f64> = InkLevel::ALL.iter().map(|&l| chrome.ink_alpha(l)).collect();
        assert!(alphas.windows(2).all(|w| w[0] < w[1]), "{alphas:?}");
        assert_eq!(alphas[3], 1.0);
        for level in [InkLevel::Faint, InkLevel::Muted, InkLevel::Subtle] {
            let alpha = chrome.ink_alpha(level);
            assert!(
                alpha >= level.alpha(),
                "{level:?} fell below its dark alpha"
            );
            let ink = blend(chrome.foreground, chrome.frame, alpha);
            let full = contrast_ratio(chrome.foreground, chrome.frame);
            let floor = level.contrast_floor().min(full);
            assert!(
                contrast_ratio(ink, chrome.frame) >= floor - 0.01,
                "{level:?} under its floor"
            );
        }
    }

    #[test]
    fn fills_scale_by_tier_and_clamp_to_opaque() {
        for theme in [TerminalTheme::zen_ink(), TerminalTheme::zen_paper()] {
            let chrome = ChromeTheme::derive(&theme, None);
            assert!((1.0..=1.8).contains(&chrome.fill_scale));
            let fills: Vec<f64> = FillLevel::ALL
                .iter()
                .map(|&l| chrome.fill(l).alpha)
                .collect();
            assert!(fills.windows(2).all(|w| w[0] < w[1]), "{fills:?}");
            let structural: Vec<f64> = [
                StructuralFill::Hairline,
                StructuralFill::Border,
                StructuralFill::Divider,
            ]
            .iter()
            .map(|&s| chrome.structural(s).alpha)
            .collect();
            assert!(structural.windows(2).all(|w| w[0] < w[1]), "{structural:?}");
            assert_eq!(chrome.fill_alpha(5.0).alpha, 1.0);
            assert_eq!(chrome.fill(FillLevel::Rest).color, chrome.foreground);
        }
        let ink = ChromeTheme::derive(&TerminalTheme::zen_ink(), None);
        let expected = FillLevel::Hover.alpha() * INK_BOOST * ink.fill_scale;
        assert!((ink.fill(FillLevel::Hover).alpha - expected).abs() < 1e-12);
    }

    #[test]
    fn a_flat_theme_takes_the_widest_fill_scale() {
        let mut flat = TerminalTheme::zen_ink();
        flat.foreground = flat.background;
        assert_eq!(ChromeTheme::derive(&flat, None).fill_scale, 1.8);
    }

    #[test]
    fn on_accent_picks_the_side_that_contrasts_more() {
        let mut theme = TerminalTheme::zen_ink();
        theme.palette[AccentSlot::Blue.ansi_index()] = hex("#101010");
        let chrome = ChromeTheme::derive(&theme, None);
        assert_eq!(chrome.on_accent, chrome.foreground);
    }

    #[test]
    fn rgba_css_writes_three_decimals() {
        assert_eq!(
            hex("#0a0d14").with_alpha(0.5).css(),
            "rgba(10, 13, 20, 0.500)"
        );
    }

    #[test]
    fn the_float_shadow_solve_matches_the_mac_calibration() {
        for (background, alpha) in [
            ("#faf4ed", 0.1505),
            ("#8c8fa1", 0.2303),
            ("#2e3440", 0.30),
            ("#080808", 0.30),
        ] {
            let mut theme = TerminalTheme::zen_ink();
            theme.background = hex(background);
            let solved = ChromeTheme::derive(&theme, None).float_shadow_alpha();
            assert!((solved - alpha).abs() < 0.0005, "{background}: {solved}");
        }
    }

    #[test]
    fn a_float_lifts_off_its_background_on_the_same_side_of_dark() {
        for palette in [TerminalTheme::zen_ink(), TerminalTheme::zen_paper()] {
            let chrome = ChromeTheme::derive(&palette, None);
            let raised = chrome.float_raised();
            assert_eq!(raised.is_dark(), chrome.background.is_dark());
            let lift = lightness(raised) - lightness(chrome.background);
            assert!(lift > 0.0 && lift < FLOAT_LIFT + 0.5, "{lift}");
        }
        let mut white = TerminalTheme::zen_paper();
        white.background = Rgb::WHITE;
        let chrome = ChromeTheme::derive(&white, None);
        assert_eq!(chrome.float_raised(), Rgb::WHITE);
    }
}
