//! Reads a config file into settings, and reports each line that did not take effect as written.

use super::accepted::{Words, battery_stop, config_range, expected};
use super::lists::{Agent, favorites, toolbar_buttons, words};
use super::{ConfigDiagnostic, ConfigProblem, GeneralConfig};
use crate::config_text;
use crate::keymap::{Platform, SCRATCH_FLOAT_ID, parse_keybind};
use crate::theme::AccentSlot;
use crate::tool_float::{FloatLine, KeyedFloat};

/// An action ZenTerm dropped from `keybind` lines when a tool float replaced it.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum RetiredAction {
    ToggleLazygit,
    DiffViewer,
}

/// A `keybind` line that binds a retired action, with the chord it wrote, if any.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RetiredKeybind {
    pub action: RetiredAction,
    pub chord: Option<String>,
}

/// A parsed config and what it reported, in the order an app shows it.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq)]
pub struct ParsedConfig {
    pub config: GeneralConfig,
    pub diagnostics: Vec<ConfigDiagnostic>,
    /// Lines the Mac advises on instead of reporting. On Linux each one is an unparseable line.
    pub retired_keybinds: Vec<RetiredKeybind>,
}

/// The shell a config's `shell` and `shell-args` lines pick.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct ConfiguredShell {
    /// None starts the account's own shell.
    pub program: Option<String>,
    pub arguments: Vec<String>,
}

/// Reads only the shell a config file names, for the machine that starts the panes.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn configured_shell(text: &str) -> ConfiguredShell {
    let mut shell = ConfiguredShell::default();
    for (key, value) in config_text::lines(text).filter_map(config_text::entry) {
        match key {
            "shell" if !value.is_empty() => shell.program = Some(value.to_string()),
            "shell-args" => shell.arguments = words(value),
            _ => {}
        }
    }
    shell
}

/// Reads a config over the app's defaults. An unknown key is skipped and a bad value keeps the one before it.
/// `composed` is `text` in Unicode's composed form, for an app that compares text by it; None compares as written.
/// `home` is the folder a float's `dir:~` names.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn parse_config(
    text: &str,
    composed: Option<String>,
    platform: Platform,
    home: &str,
) -> ParsedConfig {
    let defaults = GeneralConfig::defaults(platform);
    let mut starts_in_workspace: Option<bool> = None;
    let mut chooses_start_folder = false;
    let mut cursor_trail: Option<bool> = None;
    let mut former_cursor_shader = false;
    let mut agents = Vec::new();
    let mut former_agent = None;
    let mut floats: Vec<KeyedFloat> = Vec::new();
    let mut float_lines: i64 = 0;
    let mut retired_keybinds = Vec::new();
    let mut diagnostics = Vec::new();
    let mut config = defaults.clone();
    for entry in entries(text, composed.as_deref().unwrap_or(text)) {
        let Entry { key, value, .. } = entry;
        if platform == Platform::Linux && NOT_ON_LINUX.contains(&key) {
            continue;
        }
        let mut line = Line {
            entry,
            platform,
            diagnostics: &mut diagnostics,
        };
        match key {
            "theme" => set_some(&mut config.theme_name, line.text()),
            "accent-color" => set_some(&mut config.accent_color, line.accent()),
            "font-family" => set(&mut config.font_name, line.text()),
            "font-size" => set(&mut config.font_size, line.number()),
            "font-thicken" => set(&mut config.font_thicken, line.boolean()),
            "cursor-style" => set(&mut config.cursor_style, line.word()),
            "cursor-style-blink" => set(&mut config.cursor_blink, line.boolean()),
            "cursor-thickness" => set(
                &mut config.cursor_thickness,
                line.number().map(|thickness| thickness as u8),
            ),
            "macos-option-as-alt" => set(&mut config.option_as_alt, line.boolean()),
            "background-alpha" => set(&mut config.background_alpha, line.number()),
            "backdrop-alpha" => set(&mut config.backdrop_alpha, line.number()),
            "scroll-multiplier" => set(&mut config.scroll_multiplier, line.number()),
            "pane-gap" => set(
                &mut config.pane_gap,
                line.number().map(|gap| platform.pane_gap(gap)),
            ),
            "window-chrome" => set(&mut config.window_chrome, line.boolean()),
            "tab-bar-position" => set(&mut config.tab_bar_position, line.word()),
            "hide-toolbar-buttons" => {
                let (hidden, unknown) = toolbar_buttons(value);
                line.ignored(unknown, &expected::toolbar_button());
                config.hidden_toolbar_buttons = hidden;
            }
            "favorite-commands" => {
                let (favorites, unlisted) = favorites(value, entry.composed);
                line.ignored(unlisted, expected::PALETTE_ACTION);
                config.favorite_commands = favorites;
            }
            "pane-headers" => set(&mut config.pane_headers, line.boolean()),
            "bottom-drawer-fraction" => set(&mut config.bottom_drawer_fraction, line.number()),
            "right-drawer-fraction" => set(&mut config.right_drawer_fraction, line.number()),
            "drawer-resize-step" => set(&mut config.drawer_resize_step, line.number()),
            "max-drawer-fraction" => set(&mut config.max_drawer_fraction, line.number()),
            "machine-tiles" => set(&mut config.machine_tiles, line.boolean()),
            "machine-tile-titles" => set(&mut config.machine_tile_titles, line.boolean()),
            "agent-processes" => set(&mut config.agent_processes, line.boolean()),
            "icon-style" => set(&mut config.icon_style, line.word()),
            "cursor-trail" => set_some(&mut cursor_trail, line.boolean()),
            "cursor-shader" if !value.is_empty() => {
                former_cursor_shader = FORMER_CURSOR_SHADERS.contains(&value)
            }
            "reduce-motion" => set(&mut config.reduce_motion, line.word()),
            "agent-notifications" => set(&mut config.agent_notifications, line.boolean()),
            "attention-toast" => set(&mut config.attention_toast, line.word()),
            "completion-toast" => set(&mut config.completion_toast, line.word()),
            "toast-duration" => set(&mut config.toast_duration, line.number()),
            "automatic-update-checks" => set(&mut config.automatic_update_checks, line.boolean()),
            "menu-bar-with-windows" => set(&mut config.menu_bar_with_windows, line.boolean()),
            "keep-awake-display" => set(&mut config.keep_awake_display, line.boolean()),
            "keep-awake-battery-stop" => {
                set(&mut config.keep_awake_battery_stop, line.battery_stop())
            }
            "keep-awake-grace" => set(&mut config.keep_awake_grace, line.whole_number()),
            "debug" => set(&mut config.debug, line.boolean()),
            "shell" => set_some(&mut config.shell, line.text()),
            "shell-args" => config.shell_args = words(value),
            "tab-inherit-cwd" => {
                let inherits = line.boolean();
                chooses_start_folder |= inherits.is_some();
                set(&mut config.tab_inherit_cwd, inherits);
            }
            "tab-workspace-cwd" => set_some(&mut starts_in_workspace, line.boolean()),
            "ai" if !value.is_empty() => former_agent = Agent::launched_by(value, entry.composed),
            "agents" => agents = Agent::listed(value, entry.composed),
            "keybind" => match parse_keybind(entry.composed, platform) {
                Some(bind) => config.keybinds.push(bind),
                None => retired_keybinds.extend(line.unreadable_keybind()),
            },
            "float" => {
                floats.extend(line.float(float_lines, home));
                float_lines += 1;
            }
            _ => {}
        }
    }
    config.tab_starts_in_workspace =
        starts_in_workspace.unwrap_or(!chooses_start_folder && defaults.tab_starts_in_workspace);
    config.cursor_trail = cursor_trail.unwrap_or(former_cursor_shader);
    config.agents = Agent::names(agents.into_iter().chain(former_agent));
    config.floats = in_display_order(floats);
    ParsedConfig {
        config,
        diagnostics,
        retired_keybinds,
    }
}

// The shaders `cursor-shader` could name before the trail replaced them.
const FORMER_CURSOR_SHADERS: [&str; 2] = ["cursor_warp", "cursor_tail"];

// Settings the Linux app does not read yet. It says nothing about a line that sets one, even to a bad value.
const NOT_ON_LINUX: [&str; 26] = [
    "macos-option-as-alt",
    "font-thicken",
    "cursor-shader",
    "cursor-trail",
    "agent-processes",
    "bottom-drawer-fraction",
    "drawer-resize-step",
    "max-drawer-fraction",
    "hide-toolbar-buttons",
    "favorite-commands",
    "agent-notifications",
    "attention-toast",
    "completion-toast",
    "toast-duration",
    "keep-awake-display",
    "keep-awake-battery-stop",
    "keep-awake-grace",
    "automatic-update-checks",
    "menu-bar-with-windows",
    "debug",
    "shell",
    "shell-args",
    "tab-inherit-cwd",
    "tab-workspace-cwd",
    "ai",
    "agents",
];

fn set<T>(setting: &mut T, value: Option<T>) {
    if let Some(value) = value {
        *setting = value
    }
}

fn set_some<T>(setting: &mut Option<T>, value: Option<T>) {
    if value.is_some() {
        *setting = value
    }
}

#[derive(Debug, Clone, Copy)]
struct Entry<'a> {
    key: &'a str,
    value: &'a str,
    composed: &'a str,
}

// Composing text moves no line break, `=`, `#` or quote, so the two texts split into the same lines and entries.
fn entries<'a>(text: &'a str, composed: &'a str) -> impl Iterator<Item = Entry<'a>> {
    config_text::lines(text)
        .zip(config_text::lines(composed))
        .filter_map(|(line, composed)| {
            let (key, value) = config_text::entry(line)?;
            let (_, composed) = config_text::entry(composed)?;
            Some(Entry {
                key,
                value,
                composed,
            })
        })
}

// A repeated id keeps only its last line, at that line's place, and ties in `order` keep line order.
fn in_display_order(floats: Vec<KeyedFloat>) -> Vec<KeyedFloat> {
    let mut kept: Vec<KeyedFloat> = Vec::new();
    for keyed in floats {
        kept.retain(|earlier| earlier.float.id != keyed.float.id);
        kept.push(keyed);
    }
    kept.sort_by_key(|keyed| keyed.float.order);
    kept
}

struct Line<'a> {
    entry: Entry<'a>,
    platform: Platform,
    diagnostics: &'a mut Vec<ConfigDiagnostic>,
}

impl Line<'_> {
    fn report(&mut self, problem: ConfigProblem) {
        self.diagnostics.push(ConfigDiagnostic {
            key: self.entry.key.to_string(),
            problem,
        });
    }

    fn or_invalid<T>(&mut self, value: Option<T>, expected: impl FnOnce() -> String) -> Option<T> {
        if value.is_none() {
            self.report(ConfigProblem::InvalidValue {
                got: self.entry.value.to_string(),
                expected: expected(),
            });
        }
        value
    }

    fn ignored(&mut self, items: Vec<String>, expected: &str) {
        for got in items {
            self.report(ConfigProblem::IgnoredListItem {
                got,
                expected: expected.to_string(),
            });
        }
    }

    fn lowercased(&self) -> String {
        self.platform.lowercased(self.entry.value)
    }

    fn text(&self) -> Option<String> {
        let value = self.entry.value;
        (!value.is_empty()).then(|| value.to_string())
    }

    fn boolean(&mut self) -> Option<bool> {
        let value = match self.lowercased().as_str() {
            "true" => Some(true),
            "false" => Some(false),
            _ => None,
        };
        self.or_invalid(value, expected::boolean)
    }

    fn word<W: Words>(&mut self) -> Option<W> {
        let value = W::named(&self.lowercased());
        self.or_invalid(value, expected::word::<W>)
    }

    fn accent(&mut self) -> Option<AccentSlot> {
        let value = AccentSlot::parse(&self.lowercased());
        self.or_invalid(value, expected::accent_slot)
    }

    fn battery_stop(&mut self) -> Option<Option<u8>> {
        let value = battery_stop(&self.lowercased());
        self.or_invalid(value, expected::battery_stop)
    }

    fn number(&mut self) -> Option<f64> {
        let value = self.finite_number()?;
        Some(self.clamped(value))
    }

    fn whole_number(&mut self) -> Option<f64> {
        let value = self.finite_number()?;
        Some(self.clamped(value.round()))
    }

    fn finite_number(&mut self) -> Option<f64> {
        let value = self.platform.number(self.entry.value);
        self.or_invalid(value, || expected::NUMBER.to_string())
    }

    fn clamped(&mut self, value: f64) -> f64 {
        let Some(range) = config_range(self.entry.key) else {
            return value;
        };
        let to = if value <= range.min {
            range.min
        } else {
            value.min(range.max)
        };
        if to != value {
            self.report(ConfigProblem::Clamped { value, to });
        }
        to
    }

    // A float with a reserved name still reports its fields, after the name.
    fn float(&mut self, place: i64, home: &str) -> Option<KeyedFloat> {
        let line = FloatLine::read(self.entry.value, place, home);
        let (keyed, problems) = match line.keyed(self.entry.composed, self.platform) {
            Ok(read) => read,
            Err(drop) => {
                self.report(ConfigProblem::FloatDropped(drop));
                return None;
            }
        };
        let (id, title) = (&keyed.float.id, &keyed.float.title);
        let reserved = id == SCRATCH_FLOAT_ID;
        if reserved {
            self.report(ConfigProblem::FloatReserved {
                id: id.clone(),
                title: title.clone(),
            });
        }
        for problem in problems {
            self.report(ConfigProblem::FloatField {
                id: id.clone(),
                title: title.clone(),
                problem,
            });
        }
        (!reserved).then_some(keyed)
    }

    fn unreadable_keybind(&mut self) -> Option<RetiredKeybind> {
        let retired = match self.platform {
            Platform::Mac => retired_keybind(self.entry.value),
            Platform::Linux => None,
        };
        if retired.is_none() {
            self.report(ConfigProblem::UnparseableKeybind {
                line: self.entry.value.to_string(),
            });
        }
        retired
    }
}

fn retired_keybind(value: &str) -> Option<RetiredKeybind> {
    let mac = Platform::Mac;
    let (action, chord) = mac.split_once(value, "=").unwrap_or((value, ""));
    let action = match mac.trim(action) {
        "toggle_lazygit" => RetiredAction::ToggleLazygit,
        "diff_viewer" => RetiredAction::DiffViewer,
        _ => return None,
    };
    let chord = mac.trim(chord);
    Some(RetiredKeybind {
        action,
        chord: (!chord.is_empty()).then(|| chord.to_string()),
    })
}

impl Platform {
    fn lowercased(self, text: &str) -> String {
        match self {
            Self::Mac => crate::characters::lowercased(text),
            Self::Linux => text.to_ascii_lowercase(),
        }
    }

    // Swift's `Double` reads hexadecimal too.
    fn number(self, text: &str) -> Option<f64> {
        match self {
            Self::Mac => config_text::finite_number(text),
            Self::Linux => text.parse().ok().filter(|number: &f64| number.is_finite()),
        }
    }

    fn pane_gap(self, gap: f64) -> f64 {
        match self {
            Self::Mac => gap,
            Self::Linux => gap.round(),
        }
    }
}
