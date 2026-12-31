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
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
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

    /// The slot's normal shade: a bright slot shares its hue family with its normal one.
    pub const fn family(self) -> AccentSlot {
        Self::ALL[self.ansi_index() % 8]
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

#[cfg_attr(feature = "ffi", uniffi::export)]
impl AccentSlot {
    /// The word a config or theme line names this with.
    pub fn token(&self) -> String {
        self.name().to_string()
    }
}

/// Reads an `accent-color` value from a config or a theme.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn accent_slot(value: &str) -> Option<AccentSlot> {
    AccentSlot::parse(value)
}

/// Whether the app's menus and pages are held light or follow the system's light or dark.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ThemeAppearance {
    Light,
    System,
}

/// A theme whose background `#rrggbb` reads as light holds menus and pages light, so a dark system never greys it. A dark
/// theme, or a background that is no color, follows the system.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn theme_appearance(background: &str) -> ThemeAppearance {
    match Rgb::from_hex(background) {
        Some(color) if !color.is_dark() => ThemeAppearance::Light,
        _ => ThemeAppearance::System,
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

/// A structural fill: an edge, a rule or a quiet group surface, outside the interactive tiers.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum StructuralFill {
    SettingsGroup,
    Hairline,
    Border,
    Divider,
    /// Heavier than `Border`: it has to contain an arbitrary color, and a black slot vanishes on the list card.
    SwatchRing,
}

impl StructuralFill {
    pub const fn alpha(self) -> f64 {
        match self {
            Self::SettingsGroup => 0.035,
            Self::Hairline => 0.08,
            Self::Border => 0.10,
            Self::Divider | Self::SwatchRing => 0.15,
        }
    }
}

/// A float's elevation, `FloatShadow.Tier` on the Mac.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum ShadowTier {
    Overlay,
    Float,
    Modal,
}

impl ShadowTier {
    pub const ALL: [ShadowTier; 3] = [Self::Overlay, Self::Float, Self::Modal];

    /// The L* step a dark theme's shadow darkens its background by.
    pub const fn darkening(self) -> f64 {
        match self {
            Self::Overlay => 7.0,
            Self::Float => 12.0,
            Self::Modal => 18.0,
        }
    }

    /// The L* step the tier's raised fill lifts above the window.
    pub const fn lightening(self) -> f64 {
        match self {
            Self::Overlay => 7.0,
            Self::Float => 5.0,
            Self::Modal => 3.0,
        }
    }

    /// The most a shadow's alpha takes: past it a dark theme shows a halo, and the 1px edge carries the depth.
    pub const fn max_alpha(self) -> f64 {
        match self {
            Self::Overlay => 0.18,
            Self::Float => 0.30,
            Self::Modal => 0.38,
        }
    }

    pub const fn blur(self) -> f64 {
        match self {
            Self::Overlay => 4.0,
            Self::Float => 8.0,
            Self::Modal => 12.0,
        }
    }

    /// How far the shadow falls below its card on a dark theme.
    pub const fn drop(self) -> f64 {
        match self {
            Self::Overlay => 2.0,
            Self::Float => 3.0,
            Self::Modal => 4.0,
        }
    }

    /// How far a dark theme's shadow paints past its card: a blur radius describes the falloff, not the extent.
    pub const fn reach(self) -> f64 {
        3.0 * self.blur()
    }

    /// The L* step a light theme's shadow darkens its background by.
    pub const fn light_darkening(self) -> f64 {
        match self {
            Self::Overlay => 11.0,
            Self::Float => 13.0,
            Self::Modal => 17.5,
        }
    }

    pub const fn light_blur(self) -> f64 {
        match self {
            Self::Overlay => 10.0,
            Self::Float => 20.0,
            Self::Modal => 30.0,
        }
    }

    pub const fn light_drop(self) -> f64 {
        match self {
            Self::Overlay => 4.0,
            Self::Float => 8.0,
            Self::Modal => 12.0,
        }
    }

    const fn index(self) -> usize {
        self as usize
    }
}

/// A float's cast shadow on one theme: black at a solved alpha, blurred and dropped below the card.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct FloatShadow {
    pub color: Rgba,
    pub blur: f64,
    pub drop: f64,
}

impl FloatShadow {
    // `CGContext` blur renders at half the `NSShadow` scale.
    pub const CONTEXT_BLUR_SCALE: f64 = 2.0;

    /// The tier's blur and drop on `background`: a light window shows a shadow whole, so it casts wide and low.
    pub fn cast(tier: ShadowTier, background: Rgb) -> (f64, f64) {
        if background.is_dark() {
            (tier.blur(), tier.drop())
        } else {
            (tier.light_blur(), tier.light_drop())
        }
    }

    /// The room around a card that its shadow is drawn into on `background`.
    pub fn room(tier: ShadowTier, background: Rgb) -> f64 {
        if background.is_dark() {
            tier.reach()
        } else {
            tier.light_blur() * Self::CONTEXT_BLUR_SCALE + tier.light_drop()
        }
    }

    /// `0 {drop}px {blur}px rgba(...)`, a CSS `box-shadow`.
    pub fn css(self) -> String {
        format!("0 {}px {}px {}", self.drop, self.blur, self.color.css())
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
    pub overlay_shadow_alpha: f64,
    pub float_shadow_alpha: f64,
    pub modal_shadow_alpha: f64,
    pub overlay_raised: Rgb,
    pub float_raised: Rgb,
    pub modal_raised: Rgb,
    /// A process chip's neutral tile, a step above the floats.
    pub chip_raised: Rgb,
    /// Every ANSI slot by its index, as the terminal theme draws it.
    pub hues: [Rgb; 16],
    /// Every ANSI slot by its index, deepened for a solid chip's tile.
    pub deepened_hues: [Rgb; 16],
    pub deepened_warning: Rgb,
    pub faint_ink_alpha: f64,
    pub muted_ink_alpha: f64,
    pub subtle_ink_alpha: f64,
}

// L* a light window's shell sits below its panes, so a pane reads as a sheet lying on it.
const FRAME_SHADE: f64 = 3.0;
const LIGHT_STATE_FILL: f64 = 0.7;
// Ink is the foreground at an alpha, so a dark float lifts at most this share of the way toward it.
const INK_CLEARANCE: f64 = 0.5;
// A process chip with no brand stands a step above the floats, so it reads as an object on the bar.
const CHIP_LIGHTENING: f64 = 12.0;
// A fixed anchor, not the catalog's median, so adding a theme doesn't re-weight the others.
const REFERENCE_SEPARATION: f64 = 0.714;

impl ChromeTheme {
    /// Lifts fills and tints only; above `1 / INK_BOOST` a level clamps to opaque.
    pub const INK_BOOST: f64 = 1.15;
    /// WCAG contrast with the window shell past which a fill reads as a shape with no edge drawn.
    pub const UNEDGED_CONTRAST: f64 = 1.5;
    /// A Markdown page's paragraph ink, a step under its headings.
    pub const READING_INK_ALPHA: f64 = 0.85;
    pub const BADGE_TINT: f64 = 0.15;
    pub const CALLOUT_TINT: f64 = 0.10;
    pub const FLASH_TINT: f64 = 0.5;
    /// A layer opacity, not a fill: the pane's own background laid over it while a float is up.
    pub const PANE_VEIL: f64 = 0.5;
    /// The window background laid over each folded toast behind the front one, deepest last.
    pub const TOAST_RECESSION: [f64; 2] = [0.25, 0.55];
    /// Above the hover level: blended into an opaque accent, that level steps half as far as a neutral hover.
    pub const PRIMARY_HOVER_BLEND: f64 = 0.20;

    /// Derives every role from `terminal`; `accent` defaults to [`AccentSlot::THEME_DEFAULT`].
    pub fn derive(terminal: &TerminalTheme, accent: Option<AccentSlot>) -> Self {
        let accent_slot = accent.unwrap_or(AccentSlot::THEME_DEFAULT);
        let accent = accent_slot.color(terminal);
        let warning = AccentSlot::Yellow.color(terminal);
        let frame = frame(terminal);
        let is_dark = terminal.background.is_dark();
        let shadow = |tier| shadow_alpha(terminal.background, tier);
        let raised = |tier: ShadowTier| raised_fill(terminal, tier.lightening());
        Self {
            background: terminal.background,
            frame,
            foreground: terminal.foreground,
            info: AccentSlot::Blue.color(terminal),
            warning,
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
            overlay_shadow_alpha: shadow(ShadowTier::Overlay),
            float_shadow_alpha: shadow(ShadowTier::Float),
            modal_shadow_alpha: shadow(ShadowTier::Modal),
            overlay_raised: raised(ShadowTier::Overlay),
            float_raised: raised(ShadowTier::Float),
            modal_raised: raised(ShadowTier::Modal),
            chip_raised: raised_fill(terminal, CHIP_LIGHTENING),
            hues: terminal.palette,
            deepened_hues: terminal.palette.map(deepened),
            deepened_warning: deepened(warning),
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

    pub fn reading_ink(&self) -> Rgba {
        self.foreground.with_alpha(Self::READING_INK_ALPHA)
    }

    /// The neutral ring a focused control or field wears.
    pub fn focus_ring(&self) -> Rgba {
        self.ink(InkLevel::Muted)
    }

    pub fn fill(&self, level: FillLevel) -> Rgba {
        self.fill_alpha(level.alpha() * self.state_fill_scale)
    }

    /// `level` laid over `base` as one fill, as a focused current row takes hover over active.
    pub fn fill_over(&self, level: FillLevel, base: FillLevel) -> Rgba {
        let top = self.fill(level).alpha;
        self.foreground
            .with_alpha(top + self.fill(base).alpha * (1.0 - top))
    }

    pub fn structural(&self, fill: StructuralFill) -> Rgba {
        self.fill_alpha(fill.alpha())
    }

    /// The foreground at `alpha`, scaled by the theme's separation and clamped to opaque.
    pub fn fill_alpha(&self, alpha: f64) -> Rgba {
        self.foreground
            .with_alpha((alpha * Self::INK_BOOST * self.fill_scale).min(1.0))
    }

    /// `role` at `alpha` behind text, outside the fill scale: never beside a sibling [`ChromeTheme::fill`].
    pub fn tint(&self, role: Rgb, alpha: f64) -> Rgba {
        role.with_alpha((alpha * Self::INK_BOOST).min(1.0))
    }

    /// `tint` laid over `base` as one color, for a surface whose own base may be see-through.
    pub fn surface(tint: Rgba, base: Rgba) -> Rgba {
        let (ta, ba) = (tint.alpha, base.alpha);
        let alpha = ta + ba * (1.0 - ta);
        if alpha <= 0.0 {
            return Rgb::BLACK.with_alpha(0.0);
        }
        let channel = |t: u8, b: u8| {
            ((f64::from(t) * ta + f64::from(b) * ba * (1.0 - ta)) / alpha).round() as u8
        };
        let (t, b) = (tint.color, base.color);
        Rgb::new(channel(t.r, b.r), channel(t.g, b.g), channel(t.b, b.b)).with_alpha(alpha)
    }

    pub fn raised(&self, tier: ShadowTier) -> Rgb {
        [self.overlay_raised, self.float_raised, self.modal_raised][tier.index()]
    }

    pub fn shadow_alpha(&self, tier: ShadowTier) -> f64 {
        [
            self.overlay_shadow_alpha,
            self.float_shadow_alpha,
            self.modal_shadow_alpha,
        ][tier.index()]
    }

    pub fn shadow(&self, tier: ShadowTier) -> FloatShadow {
        let (blur, drop) = FloatShadow::cast(tier, self.background);
        FloatShadow {
            color: Rgb::BLACK.with_alpha(self.shadow_alpha(tier)),
            blur,
            drop,
        }
    }

    pub fn hue(&self, slot: AccentSlot) -> Rgb {
        self.hues[slot.ansi_index()]
    }

    /// A solid chip's tile for `slot`: its hue deepened until [`WHITE_GLYPH`] holds [`SOLID_GLYPH_CONTRAST`].
    pub fn deepened(&self, slot: AccentSlot) -> Rgb {
        self.deepened_hues[slot.ansi_index()]
    }

    /// Whether `fill` holds [`ChromeTheme::UNEDGED_CONTRAST`] against the window shell, so it needs no edge.
    pub fn stands_off_shell(&self, fill: Rgb) -> bool {
        contrast_ratio(fill, self.frame) >= Self::UNEDGED_CONTRAST
    }
}

/// The solid icon style's glyph, the same on every theme.
pub const WHITE_GLYPH: Rgb = Rgb::WHITE;
/// WCAG AA's floor for body text: a solid chip's white icon holds it against its tile.
pub const SOLID_GLYPH_CONTRAST: f64 = 4.5;

/// `hue` blended toward black in 1% steps until [`WHITE_GLYPH`] reaches [`SOLID_GLYPH_CONTRAST`] on it.
pub fn deepened(hue: Rgb) -> Rgb {
    shifted(hue, Rgb::BLACK, &[WHITE_GLYPH])
}

/// A callout's fill: its `hue` at [`ChromeTheme::CALLOUT_TINT`] over `background`.
pub fn callout_fill(hue: Rgb, background: Rgb) -> Rgb {
    blend(hue, background, ChromeTheme::CALLOUT_TINT)
}

/// `hue` shifted toward black or white until it holds [`SOLID_GLYPH_CONTRAST`] on every one of `surfaces`.
pub fn legible(hue: Rgb, surfaces: &[Rgb]) -> Rgb {
    let pole = if lowest_contrast(Rgb::BLACK, surfaces) > lowest_contrast(WHITE_GLYPH, surfaces) {
        Rgb::BLACK
    } else {
        WHITE_GLYPH
    };
    shifted(hue, pole, surfaces)
}

fn lowest_contrast(color: Rgb, surfaces: &[Rgb]) -> f64 {
    surfaces
        .iter()
        .map(|surface| contrast_ratio(color, *surface))
        .fold(f64::INFINITY, f64::min)
}

fn shifted(hue: Rgb, pole: Rgb, surfaces: &[Rgb]) -> Rgb {
    if lowest_contrast(hue, surfaces) >= SOLID_GLYPH_CONTRAST {
        return hue;
    }
    let (mut low, mut high) = (1, 100);
    while low < high {
        let mid = (low + high) / 2;
        if lowest_contrast(blend(pole, hue, f64::from(mid) / 100.0), surfaces)
            < SOLID_GLYPH_CONTRAST
        {
            low = mid + 1;
        } else {
            high = mid;
        }
    }
    blend(pole, hue, f64::from(low) / 100.0)
}

fn raised_fill(terminal: &TerminalTheme, steps: f64) -> Rgb {
    let background = terminal.background;
    let dark = background.is_dark();
    let toward = if dark {
        terminal.foreground
    } else {
        Rgb::WHITE
    };
    let base = lightness(background);
    let available = lightness(toward) - base;
    if available <= 0.0 {
        return background;
    }
    let ceiling = if dark {
        available * INK_CLEARANCE
    } else {
        available
    };
    let goal = steps.min(ceiling);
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

// The black shadow's alpha under a card, solved so it darkens the background by the tier's L* step.
fn shadow_alpha(background: Rgb, tier: ShadowTier) -> f64 {
    let cap = tier.max_alpha();
    let goal = if background.is_dark() {
        tier.darkening()
    } else {
        tier.light_darkening()
    };
    let base = lightness(background);
    let darkening =
        |alpha: f64| base - luminance_lightness(shaded_luminance(background, 1.0 - alpha));
    if darkening(cap) < goal {
        return cap;
    }
    let (mut low, mut high) = (0.0, cap);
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
    fn a_light_theme_holds_menus_and_pages_light_and_a_dark_one_follows_the_system() {
        let paper = TerminalTheme::zen_paper().background.hex();
        let ink = TerminalTheme::zen_ink().background.hex();
        assert_eq!(theme_appearance(&paper), ThemeAppearance::Light);
        assert_eq!(theme_appearance(&ink), ThemeAppearance::System);
        assert_eq!(theme_appearance("#7f7f7f"), ThemeAppearance::System);
        assert_eq!(theme_appearance("#808080"), ThemeAppearance::Light);
        assert_eq!(theme_appearance("not a color"), ThemeAppearance::System);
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
    fn a_bright_slot_shares_its_normal_slots_family_and_hue_reads_the_palette() {
        assert_eq!(AccentSlot::BrightCyan.family(), AccentSlot::Cyan);
        assert_eq!(AccentSlot::Blue.family(), AccentSlot::Blue);
        assert_eq!(AccentSlot::BrightBlack.family(), AccentSlot::Black);
        let ink = TerminalTheme::zen_ink();
        let chrome = ChromeTheme::derive(&ink, None);
        for slot in AccentSlot::ALL {
            assert_eq!(chrome.hue(slot), slot.color(&ink));
        }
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
        let expected = FillLevel::Hover.alpha() * ChromeTheme::INK_BOOST * ink.fill_scale;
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
    fn the_shadow_solve_matches_the_mac_calibration() {
        for (background, overlay, float, modal) in [
            ("#faf4ed", 0.1276, 0.1505, 0.2015),
            ("#8c8fa1", 0.18, 0.2303, 0.3074),
            ("#2e3440", 0.18, 0.30, 0.38),
            ("#080808", 0.18, 0.30, 0.38),
        ] {
            let mut theme = TerminalTheme::zen_ink();
            theme.background = hex(background);
            let chrome = ChromeTheme::derive(&theme, None);
            for (tier, alpha) in ShadowTier::ALL.into_iter().zip([overlay, float, modal]) {
                let solved = chrome.shadow_alpha(tier);
                assert!(
                    (solved - alpha).abs() < 0.0005,
                    "{background} {tier:?}: {solved}"
                );
            }
        }
    }

    #[test]
    fn the_raised_fills_and_shadows_match_the_mac_on_both_zen_themes() {
        let ink = ChromeTheme::derive(&TerminalTheme::zen_ink(), None);
        let paper = ChromeTheme::derive(&TerminalTheme::zen_paper(), None);
        let raised = |chrome: &ChromeTheme| ShadowTier::ALL.map(|tier| chrome.raised(tier).hex());
        assert_eq!(raised(&ink), ["#191d24", "#151920", "#11151c"]);
        assert_eq!(raised(&paper), ["#ffffff", "#ffffff", "#fefefd"]);
        assert_eq!(ink.chip_raised, hex("#24272f"));
        assert_eq!(paper.chip_raised, hex("#ffffff"));
        assert_eq!(paper.frame, hex("#edece9"));
        let alphas = |chrome: &ChromeTheme| ShadowTier::ALL.map(|tier| chrome.shadow_alpha(tier));
        assert_eq!(alphas(&ink), [0.18, 0.30, 0.38]);
        for (solved, mac) in alphas(&paper)
            .into_iter()
            .zip([0.127587, 0.150426, 0.201393])
        {
            assert!((solved - mac).abs() < 1e-6, "{solved}");
        }
    }

    #[test]
    fn a_shadow_casts_by_the_side_of_dark_its_theme_is_on() {
        let ink = ChromeTheme::derive(&TerminalTheme::zen_ink(), None);
        let paper = ChromeTheme::derive(&TerminalTheme::zen_paper(), None);
        assert_eq!(
            ShadowTier::ALL.map(|tier| FloatShadow::cast(tier, ink.background)),
            [(4.0, 2.0), (8.0, 3.0), (12.0, 4.0)]
        );
        assert_eq!(
            ShadowTier::ALL.map(|tier| FloatShadow::cast(tier, paper.background)),
            [(10.0, 4.0), (20.0, 8.0), (30.0, 12.0)]
        );
        assert_eq!(
            ShadowTier::ALL.map(|tier| FloatShadow::room(tier, ink.background)),
            [12.0, 24.0, 36.0]
        );
        assert_eq!(
            ShadowTier::ALL.map(|tier| FloatShadow::room(tier, paper.background)),
            [24.0, 48.0, 72.0]
        );
        assert_eq!(
            ink.shadow(ShadowTier::Float).css(),
            "0 3px 8px rgba(0, 0, 0, 0.300)"
        );
        assert_eq!(
            paper.shadow(ShadowTier::Float).css(),
            "0 8px 20px rgba(0, 0, 0, 0.150)"
        );
    }

    #[test]
    fn deepened_tiles_match_the_mac_and_hold_a_white_glyph() {
        let ink = ChromeTheme::derive(&TerminalTheme::zen_ink(), None);
        let paper = ChromeTheme::derive(&TerminalTheme::zen_paper(), None);
        let tiles = |chrome: &ChromeTheme| AccentSlot::ALL.map(|slot| chrome.deepened(slot).hex());
        assert_eq!(
            tiles(&ink),
            [
                "#161b26", "#ba565e", "#3f8369", "#8b7248", "#5374bf", "#8466ba", "#3a7e8d",
                "#71767e", "#4a5468", "#ad5f65", "#507f6e", "#857350", "#6075a6", "#816ca3",
                "#4b7e89", "#747678"
            ]
        );
        assert_eq!(
            tiles(&paper),
            [
                "#767573", "#b5344a", "#0a7355", "#a16b00", "#2f5dd3", "#7a48c6", "#087083",
                "#565f73", "#667083", "#d02c4a", "#04805e", "#9e6d00", "#2f64f1", "#8a4ae2",
                "#047b8f", "#0e1422"
            ]
        );
        assert_eq!(ink.deepened_warning, hex("#8b7248"));
        assert_eq!(paper.deepened_warning, hex("#a16b00"));
        for chrome in [&ink, &paper] {
            for tile in chrome
                .deepened_hues
                .iter()
                .chain([&chrome.deepened_warning])
            {
                assert!(contrast_ratio(WHITE_GLYPH, *tile) >= SOLID_GLYPH_CONTRAST);
            }
        }
    }

    #[test]
    fn a_hue_that_holds_a_white_glyph_is_kept_and_a_pale_one_darkens_no_further_than_it_must() {
        let navy = Rgb::new(20, 40, 120);
        assert_eq!(deepened(navy), navy);
        let pale = Rgb::new(240, 200, 120);
        let tile = deepened(pale);
        assert!(contrast_ratio(WHITE_GLYPH, tile) >= SOLID_GLYPH_CONTRAST);
        let step = (0..=100)
            .find(|&n| blend(Rgb::BLACK, pale, f64::from(n) / 100.0) == tile)
            .unwrap();
        let lighter = blend(Rgb::BLACK, pale, f64::from(step - 1) / 100.0);
        assert!(contrast_ratio(WHITE_GLYPH, lighter) < SOLID_GLYPH_CONTRAST);
    }

    #[test]
    fn on_zen_paper_a_brand_hue_stands_off_the_shell_and_a_white_tile_does_not() {
        let paper = ChromeTheme::derive(&TerminalTheme::zen_paper(), None);
        assert!(paper.stands_off_shell(hex("#D97757")));
        assert!(!paper.stands_off_shell(Rgb::WHITE));
    }

    #[test]
    fn a_raised_fill_lifts_on_the_same_side_of_dark_and_clamps_at_white() {
        for palette in [TerminalTheme::zen_ink(), TerminalTheme::zen_paper()] {
            let chrome = ChromeTheme::derive(&palette, None);
            for tier in ShadowTier::ALL {
                let raised = chrome.raised(tier);
                assert_eq!(raised.is_dark(), chrome.background.is_dark());
                let lift = lightness(raised) - lightness(chrome.background);
                assert!(
                    lift > 0.0 && lift < tier.lightening() + 0.5,
                    "{tier:?} {lift}"
                );
            }
        }
        let mut white = TerminalTheme::zen_paper();
        white.background = Rgb::WHITE;
        let chrome = ChromeTheme::derive(&white, None);
        assert_eq!(chrome.float_raised, Rgb::WHITE);
        assert_eq!(chrome.chip_raised, Rgb::WHITE);
    }

    #[test]
    fn focus_rings_tints_and_stacked_fills_follow_the_mac_formulas() {
        for palette in [TerminalTheme::zen_ink(), TerminalTheme::zen_paper()] {
            let chrome = ChromeTheme::derive(&palette, None);
            assert_eq!(chrome.focus_ring(), chrome.ink(InkLevel::Muted));
            let badge = chrome.tint(chrome.accent, ChromeTheme::BADGE_TINT);
            assert_eq!(badge.color, chrome.accent);
            assert!((badge.alpha - 0.15 * 1.15).abs() < 1e-12);
            assert_eq!(chrome.tint(chrome.accent, 0.9).alpha, 1.0);
            let (hover, active) = (
                chrome.fill(FillLevel::Hover),
                chrome.fill(FillLevel::Active),
            );
            let stacked = chrome.fill_over(FillLevel::Hover, FillLevel::Active);
            assert_eq!(stacked.color, chrome.foreground);
            let expected = hover.alpha + active.alpha * (1.0 - hover.alpha);
            assert!((stacked.alpha - expected).abs() < 1e-12);
            assert!(stacked.alpha > active.alpha);
        }
        let structural = [
            StructuralFill::SettingsGroup,
            StructuralFill::Hairline,
            StructuralFill::Border,
            StructuralFill::Divider,
            StructuralFill::SwatchRing,
        ]
        .map(StructuralFill::alpha);
        assert_eq!(structural, [0.035, 0.08, 0.10, 0.15, 0.15]);
    }

    #[test]
    fn a_surface_lays_a_tint_over_its_base() {
        let base = Rgb::WHITE.with_alpha(1.0);
        let tint = Rgb::new(0, 0, 255).with_alpha(0.5);
        assert_eq!(
            ChromeTheme::surface(tint, base),
            Rgb::new(128, 128, 255).with_alpha(1.0)
        );
        let clear = Rgb::BLACK.with_alpha(0.0);
        assert_eq!(ChromeTheme::surface(clear, clear).alpha, 0.0);
        let half = ChromeTheme::surface(tint, Rgb::WHITE.with_alpha(0.5));
        assert!((half.alpha - 0.75).abs() < 1e-12);
    }
}
