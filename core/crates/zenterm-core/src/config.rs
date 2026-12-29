//! The general config's `key = value` lines that the Linux app reads, ported from `GeneralConfigParser.swift`.

use crate::keymap::{AssembledKeymap, KeybindLine, Keymap};
use crate::theme::AccentSlot;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CursorStyle {
    Block,
    Bar,
    Underline,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TabBarPosition {
    Bottom,
    Top,
}

/// How a process chip paints when its program has no brand colors.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum IconStyle {
    Solid,
    Tinted,
    Neutral,
}

/// Whether the chrome animates: `System` follows the desktop's setting.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ReduceMotion {
    System,
    On,
    Off,
}

/// The settings a config file sets, each holding its default until a valid line replaces it.
#[derive(Debug, Clone, PartialEq)]
pub struct GeneralConfig {
    pub theme: Option<String>,
    pub accent_color: Option<AccentSlot>,
    pub font_family: String,
    pub font_size: f64,
    pub cursor_style: CursorStyle,
    pub cursor_blink: bool,
    pub cursor_thickness: u8,
    pub background_alpha: f64,
    /// The window shell's opacity over the desktop.
    pub backdrop_alpha: f64,
    /// Scales precise (touchpad) scrolling.
    pub scroll_multiplier: f64,
    /// Pixels between tiled panes, drawers, the sidebar and the tab bar.
    pub pane_gap: u32,
    pub window_chrome: bool,
    pub tab_bar_position: TabBarPosition,
    pub pane_headers: bool,
    /// The share of a tab's width the right drawer opens to.
    pub right_drawer_fraction: f64,
    /// Whether the sidebar shows a tile per machine.
    pub machine_tiles: bool,
    /// Whether each machine tile shows its machine's name.
    pub machine_tile_titles: bool,
    pub icon_style: IconStyle,
    pub reduce_motion: ReduceMotion,
    /// Every readable `keybind` line, in file order.
    pub keybinds: Vec<KeybindLine>,
}

pub const FONT_SIZE_RANGE: (f64, f64) = (6.0, 32.0);
pub const CURSOR_THICKNESS_RANGE: (f64, f64) = (1.0, 12.0);
pub const BACKGROUND_ALPHA_RANGE: (f64, f64) = (0.0, 1.0);
pub const BACKDROP_ALPHA_RANGE: (f64, f64) = (0.82, 1.0);
pub const SCROLL_MULTIPLIER_RANGE: (f64, f64) = (0.1, 10.0);
pub const PANE_GAP_RANGE: (f64, f64) = (8.0, 24.0);
pub const DRAWER_FRACTION_RANGE: (f64, f64) = (0.1, 0.9);
// 14pt on the Mac's 72 dpi; Ghostty sets Linux type at 96 dpi, so the same height is 10.5pt.
pub const LINUX_FONT_SIZE: f64 = 10.5;

impl Default for GeneralConfig {
    fn default() -> Self {
        Self {
            theme: None,
            accent_color: None,
            font_family: "JetBrainsMono Nerd Font Mono".to_string(),
            font_size: LINUX_FONT_SIZE,
            cursor_style: CursorStyle::Block,
            cursor_blink: true,
            cursor_thickness: 2,
            background_alpha: 1.0,
            backdrop_alpha: 0.82,
            scroll_multiplier: 1.5,
            pane_gap: 8,
            window_chrome: true,
            tab_bar_position: TabBarPosition::Bottom,
            pane_headers: true,
            right_drawer_fraction: 0.30,
            machine_tiles: true,
            machine_tile_titles: false,
            icon_style: IconStyle::Solid,
            reduce_motion: ReduceMotion::System,
            keybinds: Vec::new(),
        }
    }
}

/// Why a line did not take effect as written. A line with a diagnostic never stops the rest of the file.
#[derive(Debug, Clone, PartialEq)]
pub enum ConfigProblem {
    InvalidValue { got: String, expected: String },
    Clamped { value: f64, to: f64 },
    UnparseableKeybind { line: String },
}

#[derive(Debug, Clone, PartialEq)]
pub struct ConfigDiagnostic {
    pub key: String,
    pub problem: ConfigProblem,
}

/// A parsed config and what it reported.
#[derive(Debug, Clone, PartialEq)]
pub struct ParsedConfig {
    pub config: GeneralConfig,
    pub diagnostics: Vec<ConfigDiagnostic>,
}

impl GeneralConfig {
    /// Reads `text` over `fallback`'s settings but not its keybinds; an unknown key is skipped and a bad value keeps the fallback's.
    pub fn parse(text: &str, fallback: &GeneralConfig) -> ParsedConfig {
        let mut config = GeneralConfig {
            keybinds: Vec::new(),
            ..fallback.clone()
        };
        let mut diagnostics = Vec::new();
        for raw in text.lines() {
            let Some((key, value)) = entry(raw) else {
                continue;
            };
            let mut report = Report {
                key,
                diagnostics: &mut diagnostics,
            };
            match key {
                "theme" if !value.is_empty() => config.theme = Some(value.to_string()),
                "accent-color" => {
                    if let Some(slot) = report.accent(value) {
                        config.accent_color = Some(slot);
                    }
                }
                "font-family" if !value.is_empty() => config.font_family = value.to_string(),
                "font-size" => {
                    if let Some(n) = report.number(value) {
                        config.font_size = report.clamp(n, FONT_SIZE_RANGE);
                    }
                }
                "cursor-style" => {
                    if let Some(style) = report.cursor_style(value) {
                        config.cursor_style = style;
                    }
                }
                "cursor-style-blink" => {
                    if let Some(b) = report.boolean(value) {
                        config.cursor_blink = b;
                    }
                }
                "cursor-thickness" => {
                    if let Some(n) = report.number(value) {
                        config.cursor_thickness = report.clamp(n, CURSOR_THICKNESS_RANGE) as u8;
                    }
                }
                "background-alpha" => {
                    if let Some(n) = report.number(value) {
                        config.background_alpha = report.clamp(n, BACKGROUND_ALPHA_RANGE);
                    }
                }
                "backdrop-alpha" => {
                    if let Some(n) = report.number(value) {
                        config.backdrop_alpha = report.clamp(n, BACKDROP_ALPHA_RANGE);
                    }
                }
                "scroll-multiplier" => {
                    if let Some(n) = report.number(value) {
                        config.scroll_multiplier = report.clamp(n, SCROLL_MULTIPLIER_RANGE);
                    }
                }
                "pane-gap" => {
                    if let Some(n) = report.number(value) {
                        config.pane_gap = report.clamp(n, PANE_GAP_RANGE).round() as u32;
                    }
                }
                "window-chrome" => {
                    if let Some(b) = report.boolean(value) {
                        config.window_chrome = b;
                    }
                }
                "tab-bar-position" => {
                    if let Some(position) = report.tab_bar_position(value) {
                        config.tab_bar_position = position;
                    }
                }
                "pane-headers" => {
                    if let Some(b) = report.boolean(value) {
                        config.pane_headers = b;
                    }
                }
                "right-drawer-fraction" => {
                    if let Some(n) = report.number(value) {
                        config.right_drawer_fraction = report.clamp(n, DRAWER_FRACTION_RANGE);
                    }
                }
                "machine-tiles" => {
                    if let Some(b) = report.boolean(value) {
                        config.machine_tiles = b;
                    }
                }
                "machine-tile-titles" => {
                    if let Some(b) = report.boolean(value) {
                        config.machine_tile_titles = b;
                    }
                }
                "icon-style" => {
                    if let Some(style) = report.icon_style(value) {
                        config.icon_style = style;
                    }
                }
                "reduce-motion" => {
                    if let Some(setting) = report.reduce_motion(value) {
                        config.reduce_motion = setting;
                    }
                }
                "keybind" => match KeybindLine::parse(value) {
                    Some(line) => config.keybinds.push(line),
                    None => report.push(ConfigProblem::UnparseableKeybind {
                        line: value.to_string(),
                    }),
                },
                _ => {}
            }
        }
        ParsedConfig {
            config,
            diagnostics,
        }
    }

    /// The Linux defaults with this config's `keybind` lines applied; `floats` names the configured floats.
    pub fn keymap(&self, floats: &[&str]) -> AssembledKeymap {
        Keymap::linux_defaults().assemble(&self.keybinds, floats)
    }
}

struct Report<'a> {
    key: &'a str,
    diagnostics: &'a mut Vec<ConfigDiagnostic>,
}

impl Report<'_> {
    fn push(&mut self, problem: ConfigProblem) {
        self.diagnostics.push(ConfigDiagnostic {
            key: self.key.to_string(),
            problem,
        });
    }

    fn invalid<T>(&mut self, got: &str, expected: &str) -> Option<T> {
        self.push(ConfigProblem::InvalidValue {
            got: got.to_string(),
            expected: expected.to_string(),
        });
        None
    }

    fn boolean(&mut self, value: &str) -> Option<bool> {
        match value.to_ascii_lowercase().as_str() {
            "true" => Some(true),
            "false" => Some(false),
            _ => self.invalid(value, "true or false"),
        }
    }

    // Rejects `nan` and `inf`, which `f64::from_str` accepts.
    fn number(&mut self, value: &str) -> Option<f64> {
        match value.parse::<f64>() {
            Ok(n) if n.is_finite() => Some(n),
            _ => self.invalid(value, "a number"),
        }
    }

    fn clamp(&mut self, value: f64, (lower, upper): (f64, f64)) -> f64 {
        let clamped = value.clamp(lower, upper);
        if clamped != value {
            self.push(ConfigProblem::Clamped { value, to: clamped });
        }
        clamped
    }

    fn accent(&mut self, value: &str) -> Option<AccentSlot> {
        AccentSlot::parse(value).or_else(|| {
            let expected: Vec<&str> = AccentSlot::ALL.iter().map(|s| s.name()).collect();
            self.invalid(value, &expected.join(", "))
        })
    }

    fn cursor_style(&mut self, value: &str) -> Option<CursorStyle> {
        match value.to_ascii_lowercase().as_str() {
            "block" => Some(CursorStyle::Block),
            "bar" => Some(CursorStyle::Bar),
            "underline" => Some(CursorStyle::Underline),
            _ => self.invalid(value, "block, bar, or underline"),
        }
    }

    fn tab_bar_position(&mut self, value: &str) -> Option<TabBarPosition> {
        match value.to_ascii_lowercase().as_str() {
            "bottom" => Some(TabBarPosition::Bottom),
            "top" => Some(TabBarPosition::Top),
            _ => self.invalid(value, "bottom or top"),
        }
    }

    fn icon_style(&mut self, value: &str) -> Option<IconStyle> {
        match value.to_ascii_lowercase().as_str() {
            "solid" => Some(IconStyle::Solid),
            "tinted" => Some(IconStyle::Tinted),
            "neutral" => Some(IconStyle::Neutral),
            _ => self.invalid(value, "solid, tinted, or neutral"),
        }
    }

    fn reduce_motion(&mut self, value: &str) -> Option<ReduceMotion> {
        match value.to_ascii_lowercase().as_str() {
            "system" => Some(ReduceMotion::System),
            "on" => Some(ReduceMotion::On),
            "off" => Some(ReduceMotion::Off),
            _ => self.invalid(value, "system, on, or off"),
        }
    }
}

/// A `key = value` line's trimmed key and value with its comment cut; nil for a blank line or one with no `=`.
pub fn entry(line: &str) -> Option<(&str, &str)> {
    let line = strip_comment(line).trim();
    if line.is_empty() {
        return None;
    }
    let (key, value) = line.split_once('=')?;
    Some((key.trim(), value.trim()))
}

// A `#` starts a comment only at the line's start or after a space, and never inside quotes, as `ConfigText` reads it.
fn strip_comment(line: &str) -> &str {
    let mut in_quotes = false;
    let mut previous_was_space = true;
    for (index, character) in line.char_indices() {
        if character == '"' {
            in_quotes = !in_quotes;
        }
        if character == '#' && !in_quotes && previous_was_space {
            return &line[..index];
        }
        previous_was_space = character.is_whitespace();
    }
    line
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::keymap::{KeyAction, KeyChord};

    fn parse(text: &str) -> ParsedConfig {
        GeneralConfig::parse(text, &GeneralConfig::default())
    }

    fn invalid(key: &str, got: &str, expected: &str) -> ConfigDiagnostic {
        ConfigDiagnostic {
            key: key.to_string(),
            problem: ConfigProblem::InvalidValue {
                got: got.to_string(),
                expected: expected.to_string(),
            },
        }
    }

    #[test]
    fn reads_every_phase_two_key() {
        let parsed = parse(
            "theme = zen-paper\naccent-color = Magenta\nfont-family = Iosevka Term\nfont-size = 15.5\n\
             cursor-style = BAR\ncursor-style-blink = false\ncursor-thickness = 3\nbackground-alpha = 0.9\n\
             backdrop-alpha = 0.9\nscroll-multiplier = 3\npane-gap = 12\n\
             window-chrome = false\ntab-bar-position = top\npane-headers = false\n\
             right-drawer-fraction = 0.4\nkeybind = new_tab=alt+shift+t\n",
        );
        assert!(parsed.diagnostics.is_empty(), "{:?}", parsed.diagnostics);
        let config = parsed.config;
        assert_eq!(config.theme.as_deref(), Some("zen-paper"));
        assert_eq!(config.accent_color, Some(AccentSlot::Magenta));
        assert_eq!(config.font_family, "Iosevka Term");
        assert_eq!(config.font_size, 15.5);
        assert_eq!(config.cursor_style, CursorStyle::Bar);
        assert!(!config.cursor_blink);
        assert_eq!(config.cursor_thickness, 3);
        assert_eq!(config.background_alpha, 0.9);
        assert_eq!(config.backdrop_alpha, 0.9);
        assert_eq!(config.scroll_multiplier, 3.0);
        assert_eq!(config.pane_gap, 12);
        assert!(!config.window_chrome);
        assert_eq!(config.tab_bar_position, TabBarPosition::Top);
        assert!(!config.pane_headers);
        assert_eq!(config.right_drawer_fraction, 0.4);
        let keymap = config.keymap(&[]).keymap;
        assert_eq!(
            keymap.lookup(&KeyChord::parse("alt+shift+t").unwrap()),
            Some(&KeyAction::parse("new_tab").unwrap())
        );
    }

    #[test]
    fn an_empty_file_keeps_the_defaults() {
        let parsed = parse("");
        assert_eq!(parsed.config, GeneralConfig::default());
        assert!(parsed.diagnostics.is_empty());
        let defaults = GeneralConfig::default();
        assert_eq!(defaults.font_size, 10.5);
        assert_eq!(defaults.background_alpha, 1.0);
        assert_eq!(defaults.backdrop_alpha, 0.82);
        assert_eq!(defaults.scroll_multiplier, 1.5);
        assert_eq!(defaults.pane_gap, 8);
        assert_eq!(defaults.right_drawer_fraction, 0.30);
    }

    #[test]
    fn out_of_range_numbers_clamp_and_say_so() {
        let parsed = parse(
            "font-size = 99\ncursor-thickness = 0\nbackground-alpha = -1\nbackdrop-alpha = 0.5\n\
             scroll-multiplier = 20\npane-gap = 2\n",
        );
        assert_eq!(parsed.config.font_size, 32.0);
        assert_eq!(parsed.config.cursor_thickness, 1);
        assert_eq!(parsed.config.background_alpha, 0.0);
        assert_eq!(parsed.config.backdrop_alpha, 0.82);
        assert_eq!(parsed.config.scroll_multiplier, 10.0);
        assert_eq!(parsed.config.pane_gap, 8);
        let clamps: Vec<(&str, f64, f64)> = parsed
            .diagnostics
            .iter()
            .map(|d| match d.problem {
                ConfigProblem::Clamped { value, to } => (d.key.as_str(), value, to),
                _ => panic!("expected a clamp, got {d:?}"),
            })
            .collect();
        assert_eq!(
            clamps,
            vec![
                ("font-size", 99.0, 32.0),
                ("cursor-thickness", 0.0, 1.0),
                ("background-alpha", -1.0, 0.0),
                ("backdrop-alpha", 0.5, 0.82),
                ("scroll-multiplier", 20.0, 10.0),
                ("pane-gap", 2.0, 8.0)
            ]
        );
        assert_eq!(parse("cursor-thickness = 4.9").config.cursor_thickness, 4);
        assert_eq!(parse("pane-gap = 9.6").config.pane_gap, 10);
        assert_eq!(parse("scroll-multiplier = 0").config.scroll_multiplier, 0.1);
        let fraction = |text| parse(text).config.right_drawer_fraction;
        assert_eq!(fraction("right-drawer-fraction = 0.95"), 0.9);
        assert_eq!(fraction("right-drawer-fraction = 0"), 0.1);
    }

    #[test]
    fn bad_values_keep_the_fallback_and_report_what_was_expected() {
        let parsed = parse(
            "font-size = big\nbackground-alpha = nan\ncursor-style = beam\ncursor-style-blink = yes\n\
             tab-bar-position = left\naccent-color = teal\n",
        );
        assert_eq!(parsed.config, GeneralConfig::default());
        assert_eq!(
            parsed.diagnostics[..5],
            [
                invalid("font-size", "big", "a number"),
                invalid("background-alpha", "nan", "a number"),
                invalid("cursor-style", "beam", "block, bar, or underline"),
                invalid("cursor-style-blink", "yes", "true or false"),
                invalid("tab-bar-position", "left", "bottom or top"),
            ]
        );
        let ConfigProblem::InvalidValue { expected, .. } = &parsed.diagnostics[5].problem else {
            panic!("accent-color should be invalid");
        };
        assert!(expected.starts_with("black, red, green") && expected.ends_with("bright-white"));
    }

    #[test]
    fn unknown_keys_comments_and_blank_lines_are_skipped() {
        let parsed = parse(
            "# a comment\n\nmacos-option-as-alt = true\nno equals here\nfont-size = 16 # trailing\n\
             font-family = \"Mono #1\"\ntheme =\n",
        );
        assert!(parsed.diagnostics.is_empty(), "{:?}", parsed.diagnostics);
        assert_eq!(parsed.config.font_size, 16.0);
        assert_eq!(parsed.config.font_family, "\"Mono #1\"");
        assert_eq!(parsed.config.theme, None);
        assert_eq!(entry("color = #fff"), Some(("color", "")));
        assert_eq!(entry("color = a#b"), Some(("color", "a#b")));
    }

    #[test]
    fn a_later_line_wins_and_keybinds_accumulate_in_order() {
        let parsed = parse(
            "font-size = 12\nfont-size = 18\nkeybind = new_tab=none\nkeybind = bogus=ctrl+shift+t\n\
             keybind = new_tab=ctrl+shift+y\n",
        );
        assert_eq!(parsed.config.font_size, 18.0);
        assert_eq!(parsed.config.keybinds.len(), 2);
        assert_eq!(
            parsed.diagnostics,
            vec![ConfigDiagnostic {
                key: "keybind".to_string(),
                problem: ConfigProblem::UnparseableKeybind {
                    line: "bogus=ctrl+shift+t".to_string()
                },
            }]
        );
        let assembled = parsed.config.keymap(&[]);
        assert!(assembled.unbound.is_empty());
        assert_eq!(
            assembled
                .keymap
                .chords(&KeyAction::parse("new_tab").unwrap()),
            vec![&KeyChord::parse("ctrl+shift+y").unwrap()]
        );
    }

    #[test]
    fn reads_the_chip_tile_and_motion_keys() {
        let defaults = GeneralConfig::default();
        assert!(defaults.machine_tiles);
        assert!(!defaults.machine_tile_titles);
        assert_eq!(defaults.icon_style, IconStyle::Solid);
        assert_eq!(defaults.reduce_motion, ReduceMotion::System);
        let parsed = parse(
            "machine-tiles = FALSE\nmachine-tile-titles = true\nicon-style = Tinted\nreduce-motion = ON\n",
        );
        assert!(parsed.diagnostics.is_empty(), "{:?}", parsed.diagnostics);
        assert!(!parsed.config.machine_tiles);
        assert!(parsed.config.machine_tile_titles);
        assert_eq!(parsed.config.icon_style, IconStyle::Tinted);
        assert_eq!(parsed.config.reduce_motion, ReduceMotion::On);
        let style = |text| parse(text).config.icon_style;
        assert_eq!(style("icon-style = neutral"), IconStyle::Neutral);
        assert_eq!(style("icon-style = solid"), IconStyle::Solid);
        let motion = |text| parse(text).config.reduce_motion;
        assert_eq!(motion("reduce-motion = off"), ReduceMotion::Off);
        assert_eq!(motion("reduce-motion = system"), ReduceMotion::System);
    }

    #[test]
    fn a_bad_chip_tile_or_motion_value_keeps_the_fallback() {
        let parsed = parse(
            "machine-tiles = yes\nmachine-tile-titles = 1\nicon-style = flat\nreduce-motion = auto\n",
        );
        assert_eq!(parsed.config, GeneralConfig::default());
        assert_eq!(
            parsed.diagnostics,
            [
                invalid("machine-tiles", "yes", "true or false"),
                invalid("machine-tile-titles", "1", "true or false"),
                invalid("icon-style", "flat", "solid, tinted, or neutral"),
                invalid("reduce-motion", "auto", "system, on, or off"),
            ]
        );
    }

    #[test]
    fn parsing_over_a_fallback_keeps_its_values() {
        let fallback = parse("font-size = 20\ntheme = zen-paper").config;
        let parsed = GeneralConfig::parse("cursor-style = underline", &fallback);
        assert_eq!(parsed.config.font_size, 20.0);
        assert_eq!(parsed.config.theme.as_deref(), Some("zen-paper"));
        assert_eq!(parsed.config.cursor_style, CursorStyle::Underline);
    }
}
