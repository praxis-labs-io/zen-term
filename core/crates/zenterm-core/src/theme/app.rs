//! A theme as an app uses it: the terminal's colors and the chrome's, for the accent in use.

use super::{AccentSlot, ChromeTheme, Palette, Rgb, ThemeFile, blend};

/// The colors a terminal draws in, each resolved for the accent in use.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq)]
pub struct TerminalColors {
    pub background: Rgb,
    pub foreground: Rgb,
    pub cursor: Rgb,
    pub selection_background: Rgb,
    pub selection_foreground: Rgb,
    pub search_foreground: Rgb,
    pub search_background: Rgb,
    /// The selected match's colors.
    pub search_selected_foreground: Rgb,
    pub search_selected_background: Rgb,
    /// The 16 ANSI colors: 0 to 7 normal, 8 to 15 bright.
    pub palette: Palette,
}

/// A theme file's colors with the accent in use laid over them.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq)]
pub struct AppTheme {
    pub terminal: TerminalColors,
    pub chrome: ChromeTheme,
    /// The accent the theme itself takes, before the config's.
    pub theme_accent: AccentSlot,
}

// How much of the accent a search match takes over the background.
const SEARCH_TINT: f64 = 0.35;

impl AppTheme {
    /// `accent` is the config's, and overrides the theme's. The cursor takes the accent in use, whatever the file says.
    pub fn new(file: &ThemeFile, accent: Option<AccentSlot>) -> Self {
        let theme_accent = file.accent.unwrap_or(AccentSlot::THEME_DEFAULT);
        let chrome = ChromeTheme::derive(file, accent.or(file.accent));
        let (background, foreground) = (file.background, file.foreground);
        let terminal = TerminalColors {
            background,
            foreground,
            cursor: chrome.cursor,
            selection_background: file.selection_background,
            selection_foreground: file.selection_foreground.unwrap_or(foreground),
            search_foreground: file.search_foreground.unwrap_or(foreground),
            search_background: file
                .search_background
                .unwrap_or_else(|| blend(chrome.accent, background, SEARCH_TINT)),
            search_selected_foreground: file.search_selected_foreground.unwrap_or(background),
            search_selected_background: file.search_selected_background.unwrap_or(chrome.accent),
            palette: file.palette,
        };
        Self {
            terminal,
            chrome,
            theme_accent,
        }
    }
}

/// A theme file as an app uses it, and what its `accent-color` said when that names no slot.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq)]
pub struct ThemeReading {
    pub theme: AppTheme,
    pub unknown_accent: Option<String>,
}

/// Reads a theme file's `text` over Zen Ink, or Zen Ink itself for no text. `accent` is the config's `accent-color`.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn read_theme(text: Option<String>, accent: Option<AccentSlot>) -> ThemeReading {
    let file = text.map_or_else(ThemeFile::zen_ink, |text| ThemeFile::parse(&text));
    ThemeReading {
        theme: AppTheme::new(&file, accent),
        unknown_accent: file.unknown_accent,
    }
}
