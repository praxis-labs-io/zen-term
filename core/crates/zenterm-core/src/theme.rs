//! Ghostty theme parsing and the chrome's color roles.

mod app;
mod file;
#[cfg(test)]
mod tests;

pub use app::{AppTheme, TerminalColors, ThemeReading, read_theme};
pub use file::{
    ThemeFile, ZEN_INK_NAME, ZEN_INK_SOURCE, ZEN_PAPER_NAME, ZEN_PAPER_SOURCE, nvim_colorscheme,
};

use crate::config_text::trim_inline_space;
use std::ops::{Deref, DerefMut};
use std::sync::LazyLock;

/// An opaque sRGB color.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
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

    /// Reads `#rrggbb`, `rrggbb`, `#rgb` or `rgb`. As in Swift's `UInt32(_:radix:)`, a sign counts as one of six digits.
    pub fn from_hex(text: &str) -> Option<Self> {
        let text = trim_inline_space(text);
        let digits = text.strip_prefix('#').unwrap_or(text);
        let six: String = match digits.len() {
            3 => digits.chars().flat_map(|c| [c, c]).collect(),
            6 => digits.to_string(),
            _ => return None,
        };
        let value = match six.strip_prefix('-') {
            Some(rest) => rest.bytes().all(|digit| digit == b'0').then_some(0),
            None => u32::from_str_radix(&six, 16).ok(),
        }?;
        Some(Self::new(
            ((value >> 16) & 0xFF) as u8,
            ((value >> 8) & 0xFF) as u8,
            (value & 0xFF) as u8,
        ))
    }

    pub fn with_alpha(self, alpha: f64) -> Rgba {
        Rgba { color: self, alpha }
    }
}

#[cfg_attr(feature = "ffi", uniffi::export)]
impl Rgb {
    /// `#rrggbb`.
    pub fn hex(&self) -> String {
        format!("#{:02x}{:02x}{:02x}", self.r, self.g, self.b)
    }

    /// W3C perceived luminance at or below 0.5, the test ghostty uses to tell light from dark.
    pub fn is_dark(&self) -> bool {
        perceived_luminance(*self) <= 0.5
    }
}

/// The 16 ANSI colors: 0 to 7 normal, 8 to 15 bright.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Palette(pub [Rgb; 16]);

impl Deref for Palette {
    type Target = [Rgb; 16];

    fn deref(&self) -> &Self::Target {
        &self.0
    }
}

impl DerefMut for Palette {
    fn deref_mut(&mut self) -> &mut Self::Target {
        &mut self.0
    }
}

impl From<Palette> for Vec<Rgb> {
    fn from(palette: Palette) -> Self {
        palette.0.to_vec()
    }
}

impl TryFrom<Vec<Rgb>> for Palette {
    type Error = std::array::TryFromSliceError;

    fn try_from(colors: Vec<Rgb>) -> Result<Self, Self::Error> {
        colors.as_slice().try_into().map(Self)
    }
}

#[cfg(feature = "ffi")]
uniffi::custom_type!(Palette, Vec<Rgb>);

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

/// A color and its alpha at full precision. The channels take any scale, as long as both layers share it.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct ColorLayer {
    pub red: f64,
    pub green: f64,
    pub blue: f64,
    pub alpha: f64,
}

#[cfg_attr(feature = "ffi", uniffi::export)]
impl ColorLayer {
    /// This layer laid over `base` as one color.
    pub fn over(&self, base: ColorLayer) -> ColorLayer {
        let alpha = self.alpha + base.alpha * (1.0 - self.alpha);
        if alpha <= 0.0 {
            return ColorLayer {
                red: 0.0,
                green: 0.0,
                blue: 0.0,
                alpha: 0.0,
            };
        }
        let channel = |top: f64, under: f64| {
            (top * self.alpha + under * base.alpha * (1.0 - self.alpha)) / alpha
        };
        ColorLayer {
            red: channel(self.red, base.red),
            green: channel(self.green, base.green),
            blue: channel(self.blue, base.blue),
            alpha,
        }
    }
}

impl From<Rgba> for ColorLayer {
    fn from(Rgba { color, alpha }: Rgba) -> Self {
        Self {
            red: color.r.into(),
            green: color.g.into(),
            blue: color.b.into(),
            alpha,
        }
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
}

#[cfg_attr(feature = "ffi", uniffi::export)]
impl AccentSlot {
    /// The word a config or theme line names this with.
    pub fn token(&self) -> String {
        self.name().to_string()
    }

    /// The slot's normal shade: a bright slot shares its hue family with its normal one.
    pub fn family(&self) -> AccentSlot {
        Self::ALL[self.ansi_index() % 8]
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

/// A text weight, from quietest to full strength.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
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
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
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
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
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

/// A float's elevation.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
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

/// A float's cast shadow on one theme: black at `alpha`, blurred and dropped below the card.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct FloatShadow {
    pub alpha: f64,
    pub blur: f64,
    pub drop: f64,
    /// The room around the card that the shadow is drawn into.
    pub room: f64,
}

impl FloatShadow {
    /// `CGContext` blur renders at half the `NSShadow` scale.
    pub const CONTEXT_BLUR_SCALE: f64 = 2.0;

    // A light window shows a shadow whole, so it casts wide and low.
    fn cast(tier: ShadowTier, background: Rgb) -> Self {
        let alpha = shadow_alpha(background, tier);
        if background.is_dark() {
            Self {
                alpha,
                blur: tier.blur(),
                drop: tier.drop(),
                room: tier.reach(),
            }
        } else {
            Self {
                alpha,
                blur: tier.light_blur(),
                drop: tier.light_drop(),
                room: tier.light_blur() * Self::CONTEXT_BLUR_SCALE + tier.light_drop(),
            }
        }
    }

    /// `0 {drop}px {blur}px rgba(...)`, a CSS `box-shadow`.
    pub fn css(self) -> String {
        let color = Rgb::BLACK.with_alpha(self.alpha);
        format!("0 {}px {}px {}", self.drop, self.blur, color.css())
    }
}

/// The chrome's color roles for one terminal theme and accent.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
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
    /// The foreground's alpha at each fill, solved for the theme.
    pub rest_fill_alpha: f64,
    pub hover_fill_alpha: f64,
    pub active_fill_alpha: f64,
    pub settings_group_alpha: f64,
    pub hairline_alpha: f64,
    pub border_alpha: f64,
    pub divider_alpha: f64,
    pub swatch_ring_alpha: f64,
    pub overlay_shadow: FloatShadow,
    pub float_shadow: FloatShadow,
    pub modal_shadow: FloatShadow,
    pub overlay_raised: Rgb,
    pub float_raised: Rgb,
    pub modal_raised: Rgb,
    /// A process chip's neutral tile, a step above the floats.
    pub chip_raised: Rgb,
    /// Every ANSI slot by its index, as the terminal theme draws it.
    pub hues: Palette,
    /// Every ANSI slot by its index, deepened for a solid chip's tile.
    pub deepened_hues: Palette,
    pub deepened_warning: Rgb,
    /// A Showcase action's label: the accent, lifted toward the foreground until it reads on the action's face.
    pub showcase_ink: Rgb,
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
    pub fn derive(terminal: &ThemeFile, accent: Option<AccentSlot>) -> Self {
        let accent_slot = accent.unwrap_or(AccentSlot::THEME_DEFAULT);
        let hue = |slot: AccentSlot| terminal.palette[slot.ansi_index()];
        let accent = hue(accent_slot);
        let warning = hue(AccentSlot::Yellow);
        let frame = frame(terminal);
        let is_dark = terminal.background.is_dark();
        let fill_scale = fill_scale(terminal);
        let fill = |alpha: f64| (alpha * Self::INK_BOOST * fill_scale).min(1.0);
        let state_scale = if is_dark { 1.0 } else { LIGHT_STATE_FILL };
        let state_fill = |level: FillLevel| fill(level.alpha() * state_scale);
        let structural = |edge: StructuralFill| fill(edge.alpha());
        let shadow = |tier| FloatShadow::cast(tier, terminal.background);
        let raised = |tier: ShadowTier| raised_fill(terminal, tier.lightening());
        Self {
            background: terminal.background,
            frame,
            foreground: terminal.foreground,
            info: hue(AccentSlot::Blue),
            warning,
            destructive: hue(AccentSlot::Red),
            positive: hue(AccentSlot::Green),
            accent,
            accent_slot,
            on_accent: on_accent(accent, terminal),
            working: hue(AccentSlot::Yellow),
            done: hue(AccentSlot::Blue),
            blocked: hue(AccentSlot::Red),
            cursor: accent,
            is_dark,
            rest_fill_alpha: state_fill(FillLevel::Rest),
            hover_fill_alpha: state_fill(FillLevel::Hover),
            active_fill_alpha: state_fill(FillLevel::Active),
            settings_group_alpha: structural(StructuralFill::SettingsGroup),
            hairline_alpha: structural(StructuralFill::Hairline),
            border_alpha: structural(StructuralFill::Border),
            divider_alpha: structural(StructuralFill::Divider),
            swatch_ring_alpha: structural(StructuralFill::SwatchRing),
            overlay_shadow: shadow(ShadowTier::Overlay),
            float_shadow: shadow(ShadowTier::Float),
            modal_shadow: shadow(ShadowTier::Modal),
            overlay_raised: raised(ShadowTier::Overlay),
            float_raised: raised(ShadowTier::Float),
            modal_raised: raised(ShadowTier::Modal),
            chip_raised: raised_fill(terminal, CHIP_LIGHTENING),
            hues: terminal.palette,
            deepened_hues: Palette(terminal.palette.map(deepened)),
            deepened_warning: deepened(warning),
            showcase_ink: showcase_ink(terminal, accent),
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
        self.foreground.with_alpha(match level {
            FillLevel::Rest => self.rest_fill_alpha,
            FillLevel::Hover => self.hover_fill_alpha,
            FillLevel::Active => self.active_fill_alpha,
        })
    }

    /// `level` laid over `base` as one fill, as a focused current row takes hover over active.
    pub fn fill_over(&self, level: FillLevel, base: FillLevel) -> Rgba {
        let (top, base) = (self.fill(level), self.fill(base));
        self.foreground
            .with_alpha(ColorLayer::from(top).over(base.into()).alpha)
    }

    pub fn structural(&self, fill: StructuralFill) -> Rgba {
        self.foreground.with_alpha(match fill {
            StructuralFill::SettingsGroup => self.settings_group_alpha,
            StructuralFill::Hairline => self.hairline_alpha,
            StructuralFill::Border => self.border_alpha,
            StructuralFill::Divider => self.divider_alpha,
            StructuralFill::SwatchRing => self.swatch_ring_alpha,
        })
    }

    /// `role` at `alpha` behind text, outside the fill scale: never beside a sibling [`ChromeTheme::fill`].
    pub fn tint(&self, role: Rgb, alpha: f64) -> Rgba {
        role.with_alpha(tint_alpha(alpha))
    }

    /// `tint` laid over `base` as one color, for a surface whose own base may be see-through.
    pub fn surface(tint: Rgba, base: Rgba) -> Rgba {
        let laid = ColorLayer::from(tint).over(base.into());
        let [r, g, b] = [laid.red, laid.green, laid.blue].map(|channel| channel.round() as u8);
        Rgb::new(r, g, b).with_alpha(laid.alpha)
    }

    pub fn raised(&self, tier: ShadowTier) -> Rgb {
        [self.overlay_raised, self.float_raised, self.modal_raised][tier.index()]
    }

    pub fn shadow(&self, tier: ShadowTier) -> FloatShadow {
        [self.overlay_shadow, self.float_shadow, self.modal_shadow][tier.index()]
    }

    pub fn hue(&self, slot: AccentSlot) -> Rgb {
        self.hues[slot.ansi_index()]
    }

    /// A solid chip's tile for `slot`: its hue deepened until [`WHITE_GLYPH`] holds [`SOLID_GLYPH_CONTRAST`].
    pub fn deepened(&self, slot: AccentSlot) -> Rgb {
        self.deepened_hues[slot.ansi_index()]
    }
}

/// The alpha a tint of strength `alpha` paints at.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn tint_alpha(alpha: f64) -> f64 {
    (alpha * ChromeTheme::INK_BOOST).min(1.0)
}

/// Whether `fill` holds [`ChromeTheme::UNEDGED_CONTRAST`] against the window shell, `frame`, so it needs no edge.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn stands_off_shell(fill: Rgb, frame: Rgb) -> bool {
    contrast_ratio(fill, frame) >= ChromeTheme::UNEDGED_CONTRAST
}

/// The chrome's strengths and the glyph color that no theme changes.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq)]
pub struct ChromeTokens {
    pub white_glyph: Rgb,
    pub rest_fill: f64,
    pub hairline: f64,
    pub border: f64,
    pub badge_tint: f64,
    pub flash_tint: f64,
    pub pane_veil: f64,
    pub toast_recession: Vec<f64>,
    pub primary_hover_blend: f64,
    pub context_blur_scale: f64,
}

/// The chrome's tokens, for an app to read once and paint with.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn chrome_tokens() -> ChromeTokens {
    ChromeTokens {
        white_glyph: WHITE_GLYPH,
        rest_fill: FillLevel::Rest.alpha(),
        hairline: StructuralFill::Hairline.alpha(),
        border: StructuralFill::Border.alpha(),
        badge_tint: ChromeTheme::BADGE_TINT,
        flash_tint: ChromeTheme::FLASH_TINT,
        pane_veil: ChromeTheme::PANE_VEIL,
        toast_recession: ChromeTheme::TOAST_RECESSION.to_vec(),
        primary_hover_blend: ChromeTheme::PRIMARY_HOVER_BLEND,
        context_blur_scale: FloatShadow::CONTEXT_BLUR_SCALE,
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

// The action's face is brightest beneath its label.
fn showcase_ink(terminal: &ThemeFile, accent: Rgb) -> Rgb {
    let (foreground, background) = (terminal.foreground, terminal.background);
    let top = blend(foreground, background, StructuralFill::Hairline.alpha());
    let face = blend(accent, top, FillLevel::Active.alpha());
    (0..100)
        .map(|step| blend(foreground, accent, f64::from(step) / 100.0))
        .find(|ink| contrast_ratio(*ink, face) >= SOLID_GLYPH_CONTRAST)
        .unwrap_or(foreground)
}

fn raised_fill(terminal: &ThemeFile, steps: f64) -> Rgb {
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

fn frame(terminal: &ThemeFile) -> Rgb {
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

fn on_accent(accent: Rgb, terminal: &ThemeFile) -> Rgb {
    if contrast_ratio(terminal.background, accent) >= contrast_ratio(terminal.foreground, accent) {
        terminal.background
    } else {
        terminal.foreground
    }
}

fn fill_scale(terminal: &ThemeFile) -> f64 {
    let separation =
        (perceived_luminance(terminal.foreground) - perceived_luminance(terminal.background)).abs();
    if separation <= 0.01 {
        return 1.8;
    }
    (REFERENCE_SEPARATION / separation).clamp(1.0, 1.8)
}

// Each level's contrast on Zen Ink, as a power of the full ink's: the share a light theme's level takes of its own.
static INK_CONTRAST_SHARES: LazyLock<[f64; 4]> = LazyLock::new(|| {
    let reference = ThemeFile::zen_ink();
    let (foreground, background) = (reference.foreground, reference.background);
    InkLevel::ALL.map(|level| {
        let ink = blend(foreground, background, level.alpha());
        contrast_ratio(ink, background).ln() / contrast_ratio(foreground, background).ln()
    })
});

fn ink_contrast_share(level: InkLevel) -> f64 {
    INK_CONTRAST_SHARES[level as usize]
}

fn ink_contrast_goal(level: InkLevel, full: f64) -> f64 {
    let share = ink_contrast_share(level);
    let ceiling = full.powf((share + ink_contrast_share(level.above())) / 2.0);
    full.powf(share).max(level.contrast_floor()).min(ceiling)
}

fn ink_alpha(level: InkLevel, terminal: &ThemeFile, ground: Rgb) -> f64 {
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
#[cfg_attr(feature = "ffi", uniffi::export)]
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
