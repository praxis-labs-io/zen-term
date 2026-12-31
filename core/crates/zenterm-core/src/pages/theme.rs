//! The `--zen-*` variables a served page or a rendered Markdown file takes its colors, type and measures from.

use std::collections::{BTreeMap, HashMap};

use crate::theme::{
    AccentSlot, ChromeTheme, FillLevel, InkLevel, Rgb, Rgba, StructuralFill, TerminalTheme, blend,
    callout_fill, legible,
};
use crate::tokens::{Border, Icon, Radius, Reading, Spacing, TypeRole, Weight};

/// The theme facts a page's variables are made from, as an app that derives its own chrome theme holds them.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq)]
pub struct PageThemeFacts {
    /// `#rrggbb`.
    pub background: String,
    /// `#rrggbb`.
    pub foreground: String,
    /// The 16 ANSI colors as `#rrggbb`, 0 to 7 normal, 8 to 15 bright.
    pub palette: Vec<String>,
    pub accent: AccentSlot,
    pub font_name: String,
    pub font_size: f64,
}

const CALLOUT_HUES: [(&str, AccentSlot); 5] = [
    ("note", AccentSlot::Blue),
    ("tip", AccentSlot::Green),
    ("important", AccentSlot::Magenta),
    ("warning", AccentSlot::Yellow),
    ("caution", AccentSlot::Red),
];

const SPACING: [i32; 10] = [
    Spacing::S2,
    Spacing::S4,
    Spacing::S6,
    Spacing::S8,
    Spacing::S10,
    Spacing::S12,
    Spacing::S16,
    Spacing::S20,
    Spacing::S24,
    Spacing::S32,
];

/// The variables a page takes for `facts`, deriving the chrome theme as the core does. None when a color is not
/// `#rrggbb` or the palette does not hold 16 colors.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn page_theme(facts: PageThemeFacts) -> Option<HashMap<String, String>> {
    let colors: Vec<Rgb> = facts
        .palette
        .iter()
        .map(|hex| Rgb::from_hex(hex))
        .collect::<Option<_>>()?;
    let terminal = TerminalTheme {
        background: Rgb::from_hex(&facts.background)?,
        foreground: Rgb::from_hex(&facts.foreground)?,
        palette: colors.try_into().ok()?,
        ..TerminalTheme::zen_ink()
    };
    let chrome = ChromeTheme::derive(&terminal, Some(facts.accent));
    Some(
        page_theme_variables(&chrome, &facts.font_name, facts.font_size)
            .into_iter()
            .collect(),
    )
}

/// The variables a page takes from `chrome` and the terminal's font.
pub fn page_theme_variables(
    chrome: &ChromeTheme,
    font_name: &str,
    font_size: f64,
) -> BTreeMap<String, String> {
    let mut values: BTreeMap<String, String> = [
        (
            "--zen-color-scheme",
            if chrome.background.is_dark() {
                "dark"
            } else {
                "light"
            }
            .to_string(),
        ),
        ("--zen-background", chrome.background.hex()),
        ("--zen-ink-normal", css(chrome.ink(InkLevel::Normal))),
        ("--zen-ink-subtle", css(chrome.ink(InkLevel::Subtle))),
        ("--zen-ink-muted", css(chrome.ink(InkLevel::Muted))),
        ("--zen-ink-faint", css(chrome.ink(InkLevel::Faint))),
        ("--zen-ink-reading", css(chrome.reading_ink())),
        ("--zen-fill-rest", css(chrome.fill(FillLevel::Rest))),
        ("--zen-fill-hover", css(chrome.fill(FillLevel::Hover))),
        ("--zen-fill-active", css(chrome.fill(FillLevel::Active))),
        (
            "--zen-hairline",
            css(chrome.structural(StructuralFill::Hairline)),
        ),
        (
            "--zen-border",
            css(chrome.structural(StructuralFill::Border)),
        ),
        (
            "--zen-divider",
            css(chrome.structural(StructuralFill::Divider)),
        ),
        ("--zen-accent", chrome.accent.hex()),
        ("--zen-on-accent", chrome.on_accent.hex()),
        (
            "--zen-selection",
            css(chrome.tint(chrome.accent, ChromeTheme::BADGE_TINT)),
        ),
        ("--zen-terminal-background", chrome.background.hex()),
        ("--zen-terminal-foreground", chrome.foreground.hex()),
        (
            "--zen-font-text",
            "-apple-system, system-ui, sans-serif".to_string(),
        ),
        (
            "--zen-font-mono",
            format!("{}, ui-monospace, monospace", css_string(font_name)),
        ),
        ("--zen-size-code", px(font_size)),
        ("--zen-size-reading-heading", px(Reading::HEADING)),
        ("--zen-size-reading-subheading", px(Reading::SUBHEADING)),
        ("--zen-size-reading-table", px(Reading::TABLE)),
        (
            "--zen-tracking-reading",
            format!("{:?}em", Reading::TRACKING),
        ),
        ("--zen-weight-regular", Weight::Regular.css().to_string()),
        ("--zen-weight-medium", Weight::Medium.css().to_string()),
        ("--zen-weight-semibold", Weight::Semibold.css().to_string()),
        ("--zen-radius-inline", px(Radius::INLINE)),
        ("--zen-radius-control", px(Radius::CONTROL)),
        ("--zen-radius-surface", px(Radius::SURFACE)),
        ("--zen-border-width", px(Border::WIDTH)),
        ("--zen-icon-md", px(Icon::MD)),
        ("--zen-reading-column", px(Reading::COLUMN)),
        ("--zen-reading-diagram", px(Reading::DIAGRAM)),
        ("--zen-reading-section-gap", px(Reading::SECTION_GAP)),
        ("--zen-reading-cell", px(Reading::CELL)),
    ]
    .into_iter()
    .map(|(name, value)| (name.to_string(), value))
    .collect();
    for (index, color) in chrome.hues.iter().enumerate() {
        values.insert(format!("--zen-ansi-{index}"), color.hex());
    }
    let mut link_surfaces = vec![chrome.background];
    for (kind, slot) in CALLOUT_HUES {
        let hue = chrome.hue(slot);
        let fill = callout_fill(hue, chrome.background);
        values.insert(format!("--zen-callout-{kind}"), legible(hue, &[fill]).hex());
        values.insert(format!("--zen-callout-{kind}-fill"), fill.hex());
        link_surfaces.push(fill);
    }
    values.insert(
        "--zen-link".into(),
        legible(chrome.accent, &link_surfaces).hex(),
    );
    let chip_alpha = css_alpha(chrome.fill(FillLevel::Rest));
    let chips: Vec<Rgb> = link_surfaces
        .iter()
        .map(|surface| blend(chrome.foreground, *surface, chip_alpha))
        .collect();
    values.insert(
        "--zen-link-code".into(),
        legible(chrome.accent, &chips).hex(),
    );
    for role in TypeRole::ALL {
        values.insert(format!("--zen-size-{}", role_name(role)), px(role.size()));
    }
    for step in SPACING {
        values.insert(format!("--zen-space-{step}"), px(step));
    }
    values
}

fn role_name(role: TypeRole) -> &'static str {
    match role {
        TypeRole::Display => "display",
        TypeRole::Title => "title",
        TypeRole::Body => "body",
        TypeRole::Small => "small",
        TypeRole::Caption => "caption",
    }
}

// A whole number keeps its `.0`, as the Mac's first copy wrote it, so a page sees the same text on both apps.
fn px(points: impl Into<f64>) -> String {
    format!("{:?}px", points.into())
}

fn css(color: Rgba) -> String {
    let Rgb { r, g, b } = color.color;
    format!("rgb({r} {g} {b} / {:?})", css_alpha(color))
}

// The alpha a page is given. A color solved against a fill uses it too, or the page's fill is a shade off the one solved
// for.
fn css_alpha(color: Rgba) -> f64 {
    (color.alpha * 1000.0).round() / 1000.0
}

fn css_string(text: &str) -> String {
    format!("\"{}\"", text.replace('\\', "\\\\").replace('"', "\\\""))
}
