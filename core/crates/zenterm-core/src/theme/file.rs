//! Reading a Ghostty theme file, as the Mac's Swift reads text: by `Character`, not by scalar.

use super::{AccentSlot, Palette, Rgb};
use crate::characters::{find, lowercased};
use crate::config_text::{lines, trim_inline_space};

/// The colors and accent a Ghostty theme file sets, with Zen Ink's where it sets none.
#[derive(Debug, Clone, PartialEq)]
pub struct ThemeFile {
    pub background: Rgb,
    pub foreground: Rgb,
    pub cursor: Rgb,
    pub selection_background: Rgb,
    pub selection_foreground: Option<Rgb>,
    pub search_foreground: Option<Rgb>,
    pub search_background: Option<Rgb>,
    pub search_selected_foreground: Option<Rgb>,
    pub search_selected_background: Option<Rgb>,
    pub palette: Palette,
    /// The theme's own `accent-color`, which the config's `accent-color` overrides.
    pub accent: Option<AccentSlot>,
    /// The `accent-color` value that names no slot.
    pub unknown_accent: Option<String>,
}

pub const ZEN_INK_NAME: &str = "zen-ink";
pub const ZEN_PAPER_NAME: &str = "zen-paper";

/// A copy of `apps/macos/Sources/ZenTerm/Themes/zen-ink.ghostty`, kept in step by `embedded_themes_match_the_app_bundle`.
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

/// A copy of `apps/macos/Sources/ZenTerm/Themes/zen-paper.ghostty`, kept in step by the same test.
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

impl ThemeFile {
    /// The default dark theme.
    pub fn zen_ink() -> Self {
        Self::read(ZEN_INK_SOURCE, Self::bare())
    }

    /// The default light theme.
    pub fn zen_paper() -> Self {
        Self::parse(ZEN_PAPER_SOURCE)
    }

    /// An embedded theme by its file name.
    pub fn embedded(name: &str) -> Option<Self> {
        match name {
            ZEN_INK_NAME => Some(Self::zen_ink()),
            ZEN_PAPER_NAME => Some(Self::zen_paper()),
            _ => None,
        }
    }

    /// Reads a theme file's text over Zen Ink: a line that reads as no color keeps the one before it.
    pub fn parse(text: &str) -> Self {
        let ink = Self::zen_ink();
        Self::read(
            text,
            Self {
                selection_foreground: None,
                accent: None,
                ..ink
            },
        )
    }

    fn read(text: &str, mut theme: Self) -> Self {
        for (key, value) in entries(text) {
            let color = || Rgb::from_hex(value);
            match key {
                "background" => theme.background = color().unwrap_or(theme.background),
                "foreground" => theme.foreground = color().unwrap_or(theme.foreground),
                "cursor-color" => theme.cursor = color().unwrap_or(theme.cursor),
                "selection-background" => {
                    theme.selection_background = color().unwrap_or(theme.selection_background)
                }
                "selection-foreground" => {
                    theme.selection_foreground = color().or(theme.selection_foreground)
                }
                "search-foreground" => {
                    theme.search_foreground = color().or(theme.search_foreground)
                }
                "search-background" => {
                    theme.search_background = color().or(theme.search_background)
                }
                "search-selected-foreground" => {
                    theme.search_selected_foreground = color().or(theme.search_selected_foreground)
                }
                "search-selected-background" => {
                    theme.search_selected_background = color().or(theme.search_selected_background)
                }
                "palette" => {
                    if let Some((index, color)) = palette_entry(value) {
                        theme.palette[index] = color;
                    }
                }
                "accent-color" => {
                    theme.accent = AccentSlot::parse(&lowercased(value));
                    theme.unknown_accent = theme.accent.is_none().then(|| value.to_string());
                }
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
            search_foreground: None,
            search_background: None,
            search_selected_foreground: None,
            search_selected_background: None,
            palette: Palette([Rgb::WHITE; 16]),
            accent: None,
            unknown_accent: None,
        }
    }
}

/// The colorscheme a theme file's first `nvim-colorscheme` line names. None when there is no such line or it is empty.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn nvim_colorscheme(text: &str) -> Option<String> {
    let (_, value) = entries(text).find(|(key, _)| *key == "nvim-colorscheme")?;
    (!value.is_empty()).then(|| value.to_string())
}

fn palette_entry(value: &str) -> Option<(usize, Rgb)> {
    let (index, color) = split_at_equals(value)?;
    let index = usize::try_from(index.parse::<i64>().ok()?).ok()?;
    (index < 16).then_some(())?;
    Some((index, Rgb::from_hex(color)?))
}

fn entries(text: &str) -> impl Iterator<Item = (&str, &str)> {
    lines(text).filter_map(|line| {
        let line = trim_inline_space(line);
        (!line.starts_with('#')).then(|| split_at_equals(line))?
    })
}

fn split_at_equals(text: &str) -> Option<(&str, &str)> {
    let equals = find(text, "=")?;
    let (key, value) = (&text[..equals], &text[equals + 1..]);
    Some((trim_inline_space(key), trim_inline_space(value)))
}
