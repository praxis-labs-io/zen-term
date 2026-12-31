use super::*;

const HOME: &str = "/home/u";
const REFERENCE: &str = include_str!("../../../../../docs/config/config");

enum Bad {
    /// Any text is a value.
    Never,
    /// The value is refused, and the setting keeps the one before it.
    Value(&'static str, &'static str),
    /// One entry of the list is refused.
    Item(&'static str, &'static str),
}
use Bad::{Item, Never, Value};

struct Setting {
    key: &'static str,
    linux: bool,
    read: fn(&GeneralConfig) -> String,
    default: &'static str,
    good: &'static str,
    reads: &'static str,
    bad: Bad,
}

macro_rules! setting {
    ($key:literal, $linux:ident, $field:ident, $default:literal, $good:literal => $reads:literal, $bad:expr) => {
        Setting {
            key: $key,
            linux: $linux,
            read: |config| format!("{:?}", config.$field),
            default: $default,
            good: $good,
            reads: $reads,
            bad: $bad,
        }
    };
}

const BOTH: bool = true;
const MAC: bool = false;
const BOOL: Bad = Value("yes", "true or false");
const NUMBER: Bad = Value("big", "a number");
const TOAST: Bad = Value("forever", "off, sticky, or auto");
const SLOTS: &str = "black, red, green, yellow, blue, magenta, cyan, white, bright-black, bright-red, \
                     bright-green, bright-yellow, bright-blue, bright-magenta, bright-cyan, bright-white";
const BUTTONS: &str =
    "new-tab, bottom-drawer, right-drawer, scratch, command-palette, keep-awake, settings";

#[rustfmt::skip]
const SETTINGS: [Setting; 44] = [
    setting!("theme", BOTH, theme_name, "None", "zen-paper" => "Some(\"zen-paper\")", Never),
    setting!("accent-color", BOTH, accent_color, "None", "Bright-Red" => "Some(BrightRed)", Value("teal", SLOTS)),
    setting!("font-family", BOTH, font_name, "\"JetBrainsMono Nerd Font Mono\"", "Iosevka Term" => "\"Iosevka Term\"", Never),
    setting!("font-size", BOTH, font_size, "14.0", "15.5" => "15.5", NUMBER),
    setting!("font-thicken", MAC, font_thicken, "false", "true" => "true", BOOL),
    setting!("cursor-style", BOTH, cursor_style, "Block", "BAR" => "Bar", Value("beam", "block, bar, or underline")),
    setting!("cursor-style-blink", BOTH, cursor_blink, "true", "false" => "false", BOOL),
    setting!("cursor-thickness", BOTH, cursor_thickness, "2", "4.9" => "4", NUMBER),
    setting!("macos-option-as-alt", MAC, option_as_alt, "true", "false" => "false", BOOL),
    setting!("scroll-multiplier", BOTH, scroll_multiplier, "1.5", "3" => "3.0", NUMBER),
    setting!("cursor-shader", MAC, cursor_shader, "None", "cursor_warp" => "Some(\"cursor_warp\")", Never),
    setting!("background-alpha", BOTH, background_alpha, "1.0", "0.7" => "0.7", NUMBER),
    setting!("window-chrome", BOTH, window_chrome, "true", "FALSE" => "false", BOOL),
    setting!("tab-bar-position", BOTH, tab_bar_position, "Bottom", "top" => "Top", Value("left", "bottom or top")),
    setting!("pane-headers", BOTH, pane_headers, "true", "false" => "false", BOOL),
    setting!("machine-tiles", BOTH, machine_tiles, "true", "false" => "false", BOOL),
    setting!("machine-tile-titles", BOTH, machine_tile_titles, "false", "true" => "true", BOOL),
    setting!("icon-style", BOTH, icon_style, "Solid", "Tinted" => "Tinted", Value("flat", "solid, tinted, or neutral")),
    setting!("hide-toolbar-buttons", MAC, hidden_toolbar_buttons, "{}", "scratch" => "{Scratch}", Item("zoom", BUTTONS)),
    setting!("favorite-commands", MAC, favorite_commands, "[]", "toggle_float:btop" => "[ToggleFloat(\"btop\")]", Item("no_such", "an action in the command palette")),
    setting!("backdrop-alpha", BOTH, backdrop_alpha, "0.82", "0.9" => "0.9", NUMBER),
    setting!("pane-gap", BOTH, pane_gap, "8.0", "12" => "12.0", NUMBER),
    setting!("bottom-drawer-fraction", MAC, bottom_drawer_fraction, "0.28", "0.4" => "0.4", NUMBER),
    setting!("right-drawer-fraction", BOTH, right_drawer_fraction, "0.3", "0.45" => "0.45", NUMBER),
    setting!("drawer-resize-step", MAC, drawer_resize_step, "40.0", "60" => "60.0", NUMBER),
    setting!("max-drawer-fraction", MAC, max_drawer_fraction, "0.7", "0.8" => "0.8", NUMBER),
    setting!("reduce-motion", BOTH, reduce_motion, "System", "ON" => "On", Value("maybe", "system, on, or off")),
    setting!("shell", MAC, shell, "None", "/bin/fish" => "Some(\"/bin/fish\")", Never),
    setting!("shell-args", MAC, shell_args, "[]", "-l  -i" => "[\"-l\", \"-i\"]", Never),
    setting!("tab-inherit-cwd", MAC, tab_inherit_cwd, "false", "true" => "true", BOOL),
    setting!("tab-workspace-cwd", MAC, tab_starts_in_workspace, "true", "false" => "false", BOOL),
    setting!("agents", MAC, agents, "[]", "Aider, /opt/bin/pi" => "[\"aider\", \"pi\"]", Never),
    setting!("agent-processes", MAC, agent_processes, "true", "false" => "false", BOOL),
    setting!("ai", MAC, agents, "[]", "pi --model sonnet" => "[\"pi\"]", Never),
    setting!("agent-notifications", MAC, agent_notifications, "true", "false" => "false", BOOL),
    setting!("attention-toast", MAC, attention_toast, "Off", "sticky" => "Sticky", TOAST),
    setting!("completion-toast", MAC, completion_toast, "Off", "auto" => "Auto", TOAST),
    setting!("toast-duration", MAC, toast_duration, "4.0", "8" => "8.0", NUMBER),
    setting!("keep-awake-display", MAC, keep_awake_display, "false", "true" => "true", BOOL),
    setting!("keep-awake-battery-stop", MAC, keep_awake_battery_stop, "Some(10)", "Never" => "None", Value("15", "never, 5, 10, or 20")),
    setting!("keep-awake-grace", MAC, keep_awake_grace, "60.0", "12.6" => "13.0", NUMBER),
    setting!("menu-bar-with-windows", MAC, menu_bar_with_windows, "true", "false" => "false", BOOL),
    setting!("automatic-update-checks", MAC, automatic_update_checks, "true", "false" => "false", BOOL),
    setting!("debug", MAC, debug, "false", "true" => "true", BOOL),
];

const RANGES: [(&str, f64, f64); 12] = [
    ("font-size", 6.0, 32.0),
    ("cursor-thickness", 1.0, 12.0),
    ("scroll-multiplier", 0.1, 10.0),
    ("background-alpha", 0.0, 1.0),
    ("backdrop-alpha", 0.82, 1.0),
    ("pane-gap", 8.0, 24.0),
    ("bottom-drawer-fraction", 0.1, 0.9),
    ("right-drawer-fraction", 0.1, 0.9),
    ("drawer-resize-step", 4.0, 400.0),
    ("max-drawer-fraction", 0.3, 0.95),
    ("toast-duration", 1.0, 60.0),
    ("keep-awake-grace", 0.0, 600.0),
];

fn parse(platform: Platform, text: &str) -> ParsedConfig {
    parse_config(text, None, platform, HOME)
}

fn problem(key: &str, problem: ConfigProblem) -> ConfigDiagnostic {
    ConfigDiagnostic {
        key: key.to_string(),
        problem,
    }
}

fn setting(key: &str) -> &'static Setting {
    SETTINGS
        .iter()
        .find(|setting| setting.key == key)
        .unwrap_or_else(|| panic!("no setting {key}"))
}

fn number(value: f64, setting: &Setting) -> String {
    match setting.key {
        "cursor-thickness" => format!("{value:.0}"),
        _ => format!("{value:?}"),
    }
}

#[test]
fn the_table_holds_every_setting_the_reference_config_lists() {
    let mut documented: Vec<&str> = REFERENCE
        .lines()
        .filter_map(|line| line.strip_prefix("# ")?.split_once(" ="))
        .map(|(key, _)| key)
        .filter(|key| !key.is_empty() && key.bytes().all(|b| b.is_ascii_lowercase() || b == b'-'))
        .filter(|key| !["keybind", "float"].contains(key))
        .collect();
    documented.sort_unstable();
    documented.dedup();
    let mut listed = SETTINGS.map(|setting| setting.key);
    listed.sort_unstable();
    assert_eq!(documented, listed);
}

#[test]
fn an_empty_file_keeps_each_apps_defaults() {
    for platform in [Platform::Mac, Platform::Linux] {
        let parsed = parse(platform, "");
        assert_eq!(parsed.config, GeneralConfig::defaults(platform));
        assert!(parsed.diagnostics.is_empty());
        for setting in &SETTINGS {
            let default = match (platform, setting.key) {
                (Platform::Linux, "font-size") => "10.5",
                _ => setting.default,
            };
            assert_eq!((setting.read)(&parsed.config), default, "{}", setting.key);
        }
    }
}

#[test]
fn each_line_sets_its_own_setting_and_no_other() {
    for platform in [Platform::Mac, Platform::Linux] {
        let defaults = GeneralConfig::defaults(platform);
        for setting in &SETTINGS {
            let parsed = parse(platform, &format!("{} = {}", setting.key, setting.good));
            assert_eq!(parsed.diagnostics, [], "{}", setting.key);
            if platform == Platform::Linux && !setting.linux {
                assert_eq!(parsed.config, defaults, "{}", setting.key);
                continue;
            }
            assert_eq!(
                (setting.read)(&parsed.config),
                setting.reads,
                "{}",
                setting.key
            );
            let changed: Vec<&str> = SETTINGS
                .iter()
                .filter(|other| (other.read)(&parsed.config) != (other.read)(&defaults))
                .map(|other| other.key)
                .collect();
            let expected: &[&str] = match setting.key {
                "ai" | "agents" => &["agents", "ai"],
                "tab-inherit-cwd" => &["tab-inherit-cwd", "tab-workspace-cwd"],
                key => &[key],
            };
            assert_eq!(changed, expected);
        }
    }
}

#[test]
fn a_bad_value_keeps_the_one_before_it_and_says_what_fits() {
    for setting in &SETTINGS {
        let (bad, expected) = match setting.bad {
            Never => continue,
            Value(bad, expected) => (
                bad,
                ConfigProblem::InvalidValue {
                    got: bad.to_string(),
                    expected: expected.to_string(),
                },
            ),
            Item(bad, expected) => (
                bad,
                ConfigProblem::IgnoredListItem {
                    got: bad.to_string(),
                    expected: expected.to_string(),
                },
            ),
        };
        let line = |value: &str| format!("{} = {value}\n", setting.key);
        let alone = parse(Platform::Mac, &line(bad));
        assert_eq!(
            alone.config,
            GeneralConfig::defaults(Platform::Mac),
            "{}",
            setting.key
        );
        assert_eq!(alone.diagnostics, [problem(setting.key, expected)]);
        let after = match setting.bad {
            Item(..) => parse(Platform::Mac, &line(&format!("{bad}, {}", setting.good))),
            _ => parse(Platform::Mac, &(line(setting.good) + &line(bad))),
        };
        assert_eq!(
            (setting.read)(&after.config),
            setting.reads,
            "{}",
            setting.key
        );
        let linux = parse(Platform::Linux, &line(bad));
        let reported = if setting.linux {
            alone.diagnostics
        } else {
            Vec::new()
        };
        assert_eq!(linux.diagnostics, reported, "{}", setting.key);
        assert_eq!(linux.config, GeneralConfig::defaults(Platform::Linux));
    }
}

#[test]
fn an_empty_value_is_ignored_where_any_text_fits() {
    for setting in &SETTINGS {
        if !matches!(setting.bad, Never) {
            continue;
        }
        let parsed = parse(
            Platform::Mac,
            &format!("{0} = {1}\n{0} =\n", setting.key, setting.good),
        );
        assert_eq!(parsed.diagnostics, []);
        let cleared = ["shell-args", "agents"].contains(&setting.key);
        let expected = if cleared { "[]" } else { setting.reads };
        assert_eq!((setting.read)(&parsed.config), expected, "{}", setting.key);
    }
}

#[test]
fn a_number_outside_its_range_moves_to_the_nearer_end_and_says_so() {
    for (key, min, max) in RANGES {
        let setting = setting(key);
        assert_eq!(config_range(key), Some(ConfigRange { min, max }));
        for edge in [min, max] {
            let parsed = parse(Platform::Mac, &format!("{key} = {edge}"));
            assert_eq!(parsed.diagnostics, [], "{key} takes {edge}");
            assert_eq!((setting.read)(&parsed.config), number(edge, setting));
        }
        for (value, to) in [(min - 1.0, min), (max + 1.0, max)] {
            for platform in [Platform::Mac, Platform::Linux] {
                if platform == Platform::Linux && !setting.linux {
                    continue;
                }
                let parsed = parse(platform, &format!("{key} = {value}"));
                assert_eq!((setting.read)(&parsed.config), number(to, setting), "{key}");
                assert_eq!(
                    parsed.diagnostics,
                    [problem(key, ConfigProblem::Clamped { value, to })]
                );
            }
        }
        for unusable in ["nan", "inf", "-inf", "1e999"] {
            let parsed = parse(Platform::Mac, &format!("{key} = {unusable}"));
            assert_eq!((setting.read)(&parsed.config), setting.default, "{key}");
            assert_eq!(parsed.diagnostics.len(), 1);
        }
    }
    let mut numeric: Vec<&str> = SETTINGS
        .iter()
        .filter(|setting| matches!(setting.bad, Value(_, "a number")))
        .map(|setting| setting.key)
        .collect();
    let mut ranged = RANGES.map(|(key, ..)| key);
    numeric.sort_unstable();
    ranged.sort_unstable();
    assert_eq!(numeric, ranged, "every number has a range");
    assert_eq!(config_range("theme"), None);
}
