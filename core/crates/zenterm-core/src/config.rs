//! The general config: every setting, its default on each system, the range or words it takes, and the reader.

mod accepted;
mod lists;
mod problems;
mod read;
#[cfg(test)]
mod settings_tests;
#[cfg(test)]
mod tests;

use std::collections::HashSet;

use crate::keymap::{
    AssembledKeymap, FloatShortcut, KeyAction, KeybindLine, Platform, RefusedChords,
    assemble_keymap,
};
use crate::theme::AccentSlot;
use crate::tokens::motion::Linger;
use crate::tool_float::KeyedFloat;

pub use accepted::{
    ConfigRange, CursorStyle, IconStyle, ReduceMotion, TabBarPosition, ToastDismissal,
    ToolbarButton, config_range, keep_awake_battery_stops,
};
pub use lists::favorite_commands;
pub use problems::{ConfigDiagnostic, ConfigProblem, ProblemWords};
pub use read::{
    ConfiguredShell, ParsedConfig, RetiredAction, RetiredKeybind, configured_shell, parse_config,
};

/// The settings a config file sets, each holding its default until a valid line replaces it. The Linux app does not
/// use every one yet: `parse_config` leaves those at their default and says nothing about their lines.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq)]
pub struct GeneralConfig {
    pub theme_name: Option<String>,
    pub accent_color: Option<AccentSlot>,
    pub font_name: String,
    pub font_size: f64,
    pub font_thicken: bool,
    pub cursor_style: CursorStyle,
    pub cursor_blink: bool,
    pub cursor_thickness: u8,
    pub option_as_alt: bool,
    pub background_alpha: f64,
    /// The window shell's opacity over the desktop.
    pub backdrop_alpha: f64,
    /// Scales precise (touchpad) scrolling.
    pub scroll_multiplier: f64,
    /// Pixels between tiled panes, drawers, the sidebar and the tab bar. A whole number on Linux.
    pub pane_gap: f64,
    pub window_chrome: bool,
    pub tab_bar_position: TabBarPosition,
    pub hidden_toolbar_buttons: HashSet<ToolbarButton>,
    /// Holds names the palette can't list now, such as a deleted float's, so they come back in place.
    pub favorite_commands: Vec<KeyAction>,
    pub pane_headers: bool,
    /// The share of a tab's height the bottom drawer opens to.
    pub bottom_drawer_fraction: f64,
    /// The share of a tab's width the right drawer opens to.
    pub right_drawer_fraction: f64,
    /// Points a resize shortcut moves a drawer's edge.
    pub drawer_resize_step: f64,
    /// The largest share of a tab a drawer takes.
    pub max_drawer_fraction: f64,
    /// Whether the sidebar shows a tile per machine.
    pub machine_tiles: bool,
    /// Whether each machine tile shows its machine's name.
    pub machine_tile_titles: bool,
    /// Whether the sidebar lists an agent's processes, such as a dev server, under it.
    pub agent_processes: bool,
    pub icon_style: IconStyle,
    /// Whether the cursor leaves a trail when it jumps. A bundled `cursor-shader` turns it on in a file without `cursor-trail`.
    pub cursor_trail: bool,
    pub reduce_motion: ReduceMotion,
    pub agent_notifications: bool,
    pub attention_toast: ToastDismissal,
    pub completion_toast: ToastDismissal,
    /// Seconds.
    pub toast_duration: f64,
    pub automatic_update_checks: bool,
    pub menu_bar_with_windows: bool,
    pub keep_awake_display: bool,
    /// The battery percentage Keep Awake stops below. None never stops.
    pub keep_awake_battery_stop: Option<u8>,
    /// Whole seconds Keep Awake waits after the last agent finishes.
    pub keep_awake_grace: f64,
    pub debug: bool,
    pub shell: Option<String>,
    pub shell_args: Vec<String>,
    /// Whether a new tab starts in the focused pane's folder.
    pub tab_inherit_cwd: bool,
    /// Whether a new tab starts in its workspace's folder. Off by default in a file that sets `tab-inherit-cwd`.
    pub tab_starts_in_workspace: bool,
    /// Program names that count as agents besides the built-in ones, lowercased. The older `ai` line adds the last one.
    pub agents: Vec<String>,
    /// Every readable `keybind` line, in file order.
    pub keybinds: Vec<KeybindLine>,
    /// Every float the `float` lines make, in the order they show.
    pub floats: Vec<KeyedFloat>,
}

impl GeneralConfig {
    /// What each app runs with when its config file is empty.
    pub fn defaults(platform: Platform) -> Self {
        Self {
            theme_name: None,
            accent_color: None,
            font_name: "JetBrainsMono Nerd Font Mono".to_string(),
            font_size: default_font_size(platform),
            font_thicken: false,
            cursor_style: CursorStyle::Block,
            cursor_blink: true,
            cursor_thickness: 2,
            option_as_alt: true,
            background_alpha: 1.0,
            backdrop_alpha: 0.82,
            scroll_multiplier: 1.5,
            pane_gap: 8.0,
            window_chrome: true,
            tab_bar_position: TabBarPosition::Bottom,
            hidden_toolbar_buttons: HashSet::new(),
            favorite_commands: Vec::new(),
            pane_headers: true,
            bottom_drawer_fraction: 0.28,
            right_drawer_fraction: 0.30,
            drawer_resize_step: 40.0,
            max_drawer_fraction: 0.7,
            machine_tiles: true,
            machine_tile_titles: false,
            agent_processes: true,
            icon_style: IconStyle::Solid,
            cursor_trail: false,
            reduce_motion: ReduceMotion::System,
            agent_notifications: true,
            attention_toast: ToastDismissal::Off,
            completion_toast: ToastDismissal::Off,
            toast_duration: Linger::TOAST.as_secs_f64(),
            automatic_update_checks: true,
            menu_bar_with_windows: true,
            keep_awake_display: false,
            keep_awake_battery_stop: Some(10),
            keep_awake_grace: 60.0,
            debug: false,
            shell: None,
            shell_args: Vec::new(),
            tab_inherit_cwd: false,
            tab_starts_in_workspace: true,
            agents: Vec::new(),
            keybinds: Vec::new(),
            floats: Vec::new(),
        }
    }

    /// The Linux defaults with this config's floats and then its `keybind` lines applied.
    pub fn keymap(&self) -> AssembledKeymap {
        let floats: Vec<FloatShortcut> = self
            .floats
            .iter()
            .map(|keyed| FloatShortcut {
                id: keyed.float.id.clone(),
                chord: keyed.chord.clone(),
            })
            .collect();
        let refused = RefusedChords::default();
        assemble_keymap(Platform::Linux, &floats, &self.keybinds, &refused)
    }
}

/// `GeneralConfig::defaults`.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn default_config(platform: Platform) -> GeneralConfig {
    GeneralConfig::defaults(platform)
}

// 14pt on the Mac's 72 dpi. Ghostty sets Linux type at 96 dpi, so the same height is 10.5pt.
/// The size in points a terminal showing `shown` takes when the config's font size goes from `was` to `now`. A zoomed
/// size holds until the config's size changes.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn font_size_after_reload(shown: f64, was: f64, now: f64) -> f64 {
    if was == now { shown } else { now }
}

fn default_font_size(platform: Platform) -> f64 {
    match platform {
        Platform::Mac => 14.0,
        Platform::Linux => 10.5,
    }
}
