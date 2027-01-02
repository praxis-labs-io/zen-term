use super::*;
use crate::keymap::{KeyAction, KeybindLine, parse_chord};
use crate::tool_float::{FloatDrop, FloatFieldProblem};

const HOME: &str = "/home/u";

fn mac(text: &str) -> ParsedConfig {
    parse_config(text, None, Platform::Mac, HOME)
}

fn parse(text: &str) -> ParsedConfig {
    parse_config(text, None, Platform::Linux, HOME)
}

fn ids(parsed: &ParsedConfig) -> Vec<&str> {
    parsed
        .config
        .floats
        .iter()
        .map(|keyed| keyed.float.id.as_str())
        .collect()
}

fn float_problem(key: &str, problem: ConfigProblem) -> ConfigDiagnostic {
    ConfigDiagnostic {
        key: key.to_string(),
        problem,
    }
}

#[test]
fn unknown_keys_comments_and_blank_lines_are_skipped() {
    let parsed = parse(
        "# a comment\n\nmacos-option-as-alt = true\nno equals here\nfont-size = 16 # trailing\n\
         font-family = \"Mono #1\"\ntheme =\n",
    );
    assert!(parsed.diagnostics.is_empty(), "{:?}", parsed.diagnostics);
    assert_eq!(parsed.config.font_size, 16.0);
    assert_eq!(parsed.config.font_name, "\"Mono #1\"");
    assert_eq!(parsed.config.theme_name, None);
    assert_eq!(
        crate::config_text::entry("color = #fff"),
        Some(("color", ""))
    );
    assert_eq!(
        crate::config_text::entry("color = a#b"),
        Some(("color", "a#b"))
    );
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
    let assembled = parsed.config.keymap();
    assert!(assembled.unbound.is_empty());
    assert_eq!(
        assembled
            .keymap
            .chords(&KeyAction::parse("new_tab").unwrap()),
        vec![&parse_chord("ctrl+shift+y", Platform::Linux).unwrap()]
    );
}

#[test]
fn a_hash_inside_a_quoted_command_survives() {
    let parsed = parse("float = title:x command:\"echo # hi\" key:cmd+shift+x # tail\n");
    assert_eq!(parsed.config.floats[0].float.command, "echo # hi");
    let unquoted = parse("float = title:x command:echo#1 key:cmd+shift+x\n");
    assert_eq!(unquoted.config.floats[0].float.command, "echo#1");
}

#[test]
fn floats_and_keybinds_both_reach_the_keymap() {
    let parsed = parse(
        "float = title:gitdash command:gd key:cmd+shift+g\nkeybind = toggle_command_palette=cmd+f\n",
    );
    assert_eq!(ids(&parsed), ["gitdash"]);
    let keymap = parsed.config.keymap().keymap;
    assert_eq!(
        keymap.lookup(&parse_chord("super+f", Platform::Linux).unwrap()),
        Some(&KeyAction::parse("toggle_command_palette").unwrap())
    );
    assert_eq!(
        keymap.lookup(&parse_chord("super+shift+g", Platform::Linux).unwrap()),
        Some(&KeyAction::ToggleFloat("gitdash".into()))
    );
}

#[test]
fn a_repeated_title_replaces_the_earlier_float_and_moves_to_the_end() {
    let parsed = parse(
        "float = title:x command:one key:cmd+shift+a\nfloat = title:y command:y key:cmd+shift+y\n\
         float = title:X command:two key:cmd+shift+b\n",
    );
    assert_eq!(ids(&parsed), ["y", "x"]);
    assert_eq!(parsed.config.floats[1].float.command, "two");
    let dropped = parse(
        "float = title:x command:one key:cmd+shift+a\nfloat = title:x command:two key:nope+\n",
    );
    assert_eq!(
        dropped.config.floats[0].float.command, "one",
        "a dropped line replaces nothing"
    );
}

#[test]
fn floats_sort_by_order_on_one_scale_and_keep_line_order_in_a_tie() {
    let order = |text: &str| ids(&parse(text)).join(" ");
    assert_eq!(
        order(
            "float = order:3 title:c command:c key:cmd+shift+c\nfloat = order:1 title:a command:a key:cmd+shift+a\n\
             float = order:2 title:b command:b key:cmd+shift+b\n"
        ),
        "a b c"
    );
    assert_eq!(
        order(
            "float = title:c command:c key:cmd+shift+c\nfloat = title:a command:a key:cmd+shift+a\n\
             float = title:b command:b key:cmd+shift+b\n"
        ),
        "c a b"
    );
    assert_eq!(
        order(
            "float = order:1 title:a command:a key:cmd+shift+a\nfloat = order:1 title:b command:b key:cmd+shift+b\n\
             float = order:1 title:c command:c key:cmd+shift+c\n"
        ),
        "a b c"
    );
    assert_eq!(
        order(
            "float = order:5 title:a command:a key:cmd+shift+a\nfloat = title:b command:b key:cmd+shift+b\n\
             float = title:c command:c key:cmd+shift+c\n"
        ),
        "b c a"
    );
}

#[test]
fn the_fallback_order_counts_every_float_line() {
    let parsed = parse(
        "float = title:a\nfloat = title:Scratch command:s key:cmd+shift+s\n\
         float = title:b command:b key:cmd+shift+b\n",
    );
    assert_eq!(parsed.config.floats[0].float.order, 2);
}

#[test]
fn a_dropped_float_line_reports_why_in_line_order() {
    let parsed = parse(
        "font-size = 200\nfloat = title:Notes key:cmd+shift+n\nfloat = title:k command:c key:cmd+opt+banana width:2\n",
    );
    assert_eq!(
        parsed.diagnostics,
        [
            float_problem(
                "font-size",
                ConfigProblem::Clamped {
                    value: 200.0,
                    to: 32.0
                }
            ),
            float_problem(
                "float",
                ConfigProblem::FloatDropped(FloatDrop::MissingCommand {
                    id: "notes".into(),
                    title: "Notes".into()
                })
            ),
            float_problem(
                "float",
                ConfigProblem::FloatDropped(FloatDrop::UnusableKey {
                    id: "k".into(),
                    title: "k".into(),
                    key: "cmd+opt+banana".into()
                })
            ),
        ]
    );
    assert!(parsed.config.floats.is_empty());
}

#[test]
fn a_reserved_title_is_refused_before_its_fields_are_reported() {
    let parsed = parse("float = title:Scratch command:s key:cmd+shift+s width:big\n");
    assert!(parsed.config.floats.is_empty());
    assert_eq!(
        parsed.diagnostics,
        [
            float_problem(
                "float",
                ConfigProblem::FloatReserved {
                    id: "scratch".into(),
                    title: "Scratch".into()
                }
            ),
            float_problem(
                "float",
                ConfigProblem::FloatField {
                    id: "scratch".into(),
                    title: "Scratch".into(),
                    problem: FloatFieldProblem::FractionUnreadable {
                        field: crate::tool_float::FractionField::Width,
                        got: "big".into()
                    }
                }
            ),
        ]
    );
    assert_eq!(
        parsed
            .config
            .keymap()
            .keymap
            .lookup(&parse_chord("ctrl+shift+;", Platform::Linux).unwrap()),
        Some(&KeyAction::ToggleFloat("scratch".into())),
        "Scratch keeps its default"
    );
}

#[test]
fn a_float_dir_expands_the_home_folder_passed_in() {
    let parsed = parse("float = title:n command:vim key:ctrl+alt+n dir:~/notes\n");
    assert_eq!(
        parsed.config.floats[0].float.dir.as_deref(),
        Some("/home/u/notes")
    );
}

#[test]
fn lines_split_and_trim_as_the_mac_reads_them() {
    let parsed = parse("font-size = 12\u{2028}theme = zen-paper\u{a0}\r\ncursor-style = bar\u{b}");
    assert_eq!(parsed.config.font_size, 12.0);
    assert_eq!(parsed.config.theme_name.as_deref(), Some("zen-paper"));
    assert_eq!(parsed.config.cursor_style, CursorStyle::Bar);
}

#[test]
fn the_mac_reads_text_and_numbers_as_swift_does() {
    let kelvin = "cursor-style = bloc\u{212a}\n";
    assert_eq!(mac(kelvin).diagnostics, []);
    assert_eq!(parse(kelvin).diagnostics.len(), 1);
    let hexadecimal = "font-size = 0x10\n";
    assert_eq!(mac(hexadecimal).config.font_size, 16.0);
    assert_eq!(parse(hexadecimal).config.font_size, 10.5);
    assert_eq!(parse(hexadecimal).diagnostics.len(), 1);
}

#[test]
fn neither_app_reads_a_hexadecimal_number_with_an_uppercase_prefix() {
    for read in [mac, parse] {
        let parsed =
            read("font-size = 0X10\nfloat = title:A command:a key:cmd+opt+a width:0X1p-1\n");
        assert_eq!(parsed.config.font_size, read("").config.font_size);
        assert_eq!(parsed.config.floats[0].float.width_fraction, 0.85);
        assert_eq!(parsed.diagnostics.len(), 2, "{:?}", parsed.diagnostics);
    }
    let lowercase = parse("float = title:A command:a key:cmd+opt+a width:0x1p-1");
    assert_eq!(lowercase.config.floats[0].float.width_fraction, 0.5);
}

#[test]
fn a_report_prints_a_number_in_six_digits_in_both_apps() {
    for read in [mac, parse] {
        let parsed = read("font-size = 5.999999999999999");
        assert_eq!(
            parsed.diagnostics[0].words().message,
            "font-size = 6 is out of range. Using 6."
        );
    }
}

#[test]
fn minus_zero_is_read_as_zero() {
    for read in [mac, parse] {
        let parsed = read("background-alpha = -0");
        assert!(parsed.config.background_alpha.is_sign_positive());
        assert_eq!(parsed.config.background_alpha, 0.0);
        assert_eq!(parsed.diagnostics, []);
    }
}

#[test]
fn only_linux_rounds_the_pane_gap() {
    assert_eq!(mac("pane-gap = 9.6").config.pane_gap, 9.6);
    assert_eq!(parse("pane-gap = 9.6").config.pane_gap, 10.0);
}

#[test]
fn a_new_tab_leaves_its_workspace_when_the_file_picks_a_start_folder() {
    let starts = |text: &str| mac(text).config.tab_starts_in_workspace;
    assert!(starts(""));
    assert!(!starts("tab-inherit-cwd = true"));
    assert!(!starts("tab-inherit-cwd = false"));
    assert!(starts("tab-inherit-cwd = maybe"));
    assert!(starts("tab-workspace-cwd = true\ntab-inherit-cwd = true"));
    assert!(starts("tab-inherit-cwd = true\ntab-workspace-cwd = true"));
    assert!(!starts(
        "tab-workspace-cwd = false\ntab-workspace-cwd = maybe"
    ));
}

#[test]
fn a_former_cursor_shader_turns_the_trail_on_until_cursor_trail_says_otherwise() {
    let trails = |text: &str| mac(text).config.cursor_trail;
    assert!(trails("cursor-shader = cursor_warp"));
    assert!(trails("cursor-shader = cursor_tail"));
    assert!(trails("cursor-shader = cursor_warp\ncursor-shader ="));
    assert!(!trails("cursor-shader = cursor_blaze"));
    assert!(!trails(
        "cursor-shader = cursor_warp\ncursor-shader = cursor_blaze"
    ));
    assert!(!trails("cursor-trail = false\ncursor-shader = cursor_warp"));
    assert!(!trails("cursor-shader = cursor_warp\ncursor-trail = false"));
    assert!(trails("cursor-shader = cursor_warp\ncursor-trail = maybe"));
    assert_eq!(mac("cursor-shader = cursor_blaze").diagnostics, []);
    assert!(!parse("cursor-shader = cursor_warp").config.cursor_trail);
}

#[test]
fn hidden_buttons_skip_blanks_and_retired_names_in_silence() {
    let parsed =
        mac("hide-toolbar-buttons = Scratch , ,new-tab, diff-viewer,split-h,split-v,focus-mode,\n");
    assert_eq!(
        parsed.config.hidden_toolbar_buttons,
        HashSet::from([ToolbarButton::Scratch, ToolbarButton::NewTab])
    );
    assert_eq!(parsed.diagnostics, []);
}

fn favorites(value: &str) -> Vec<String> {
    let composed = value.replace("e\u{301}", "\u{e9}");
    favorite_commands(value, &composed)
        .iter()
        .map(KeyAction::token)
        .collect()
}

#[test]
fn favorites_keep_their_order_once_each_and_take_an_alias() {
    assert_eq!(
        favorites("new_tab, toggle_float:lazygit, , new_tab,open_settings"),
        ["new_tab", "toggle_float:lazygit", "open_settings"]
    );
    assert_eq!(
        favorites("toggle_float:cafe\u{301}, toggle_float:caf\u{e9}"),
        ["toggle_float:cafe\u{301}"]
    );
}

#[test]
fn a_favorite_the_palette_cannot_list_is_reported_as_written() {
    let parsed = mac("favorite-commands = select_machine_1, toggle_float:Lazy Git, new_tab, Nope");
    assert_eq!(
        parsed.config.favorite_commands,
        [KeyAction::parse("new_tab").unwrap()]
    );
    let ignored: Vec<&str> = parsed
        .diagnostics
        .iter()
        .map(|diagnostic| match &diagnostic.problem {
            ConfigProblem::IgnoredListItem { got, .. } => got.as_str(),
            other => panic!("{other:?}"),
        })
        .collect();
    assert_eq!(
        ignored,
        ["select_machine_1", "toggle_float:Lazy Git", "Nope"]
    );
}

#[test]
fn agents_are_program_names_once_each_with_the_ai_line_last() {
    let agents = |text: &str| mac(text).config.agents;
    assert_eq!(
        agents("agents = Pi, /opt/bin/gemini, , pi,"),
        ["pi", "gemini"]
    );
    assert_eq!(agents("agents = pi gemini"), ["pi", "gemini"]);
    assert_eq!(agents("ai = /opt/bin/Pi --model sonnet"), ["pi"]);
    assert_eq!(agents("ai = pi\nagents = gemini"), ["gemini", "pi"]);
    assert_eq!(agents("agents = gemini\nai = gemini"), ["gemini"]);
    assert_eq!(agents("agents = pi\nagents ="), [""; 0]);
    assert_eq!(agents("agents = pi/, /, ., .., ./, bin/.."), ["pi", "/"]);
    assert_eq!(agents("ai = ."), [""; 0]);
    assert_eq!(agents("agents = /bin/\0x"), ["\0x"]);
}

#[test]
fn a_retired_keybind_is_handed_to_the_mac_and_unreadable_on_linux() {
    let retired = |action, chord: Option<&str>| RetiredKeybind {
        action,
        chord: chord.map(str::to_string),
    };
    let text = "keybind = toggle_lazygit = cmd+l\nkeybind = diff_viewer=\nkeybind = diff_viewer\n\
                keybind = diff_viewer_old=cmd+g\n";
    let parsed = mac(text);
    assert_eq!(
        parsed.retired_keybinds,
        [
            retired(RetiredAction::ToggleLazygit, Some("cmd+l")),
            retired(RetiredAction::DiffViewer, None),
            retired(RetiredAction::DiffViewer, None),
        ]
    );
    assert_eq!(parsed.diagnostics.len(), 1);
    let linux = parse(text);
    assert_eq!(linux.retired_keybinds, []);
    assert_eq!(linux.diagnostics.len(), 4);
}

#[test]
fn an_accented_key_is_one_character_however_it_is_written() {
    let written =
        "float = title:a command:a key:cmd+e\u{301}\nkeybind = new_tab=cmd+opt+e\u{301}\n";
    let composed = written.replace("e\u{301}", "\u{e9}");
    let parsed = parse_config(written, Some(composed), Platform::Mac, HOME);
    assert_eq!(parsed.diagnostics, []);
    assert_eq!(parsed.config.floats[0].chord.key, "\u{e9}");
    assert_eq!(parsed.config.floats[0].float.key, "cmd+e\u{301}");
    let [KeybindLine::Bind(_, chord)] = &parsed.config.keybinds[..] else {
        panic!("{:?}", parsed.config.keybinds);
    };
    assert_eq!(chord.key, "\u{e9}");
}

#[test]
fn a_shell_is_read_without_the_rest_of_the_file() {
    let shell = |text: &str| {
        let shell = configured_shell(text);
        (shell.program, shell.arguments)
    };
    assert_eq!(shell("font-size = big\n"), (None, Vec::new()));
    assert_eq!(
        shell("shell = /bin/zsh # login\nshell = /opt/bin/fish\nshell =\nshell-args = -l  -i\n"),
        (Some("/opt/bin/fish".into()), vec!["-l".into(), "-i".into()])
    );
    assert_eq!(shell("shell-args = -l\nshell-args =\n"), (None, Vec::new()));
}

#[test]
fn a_zoomed_font_size_holds_until_the_configs_size_changes() {
    assert_eq!(font_size_after_reload(15.0, 13.0, 13.0), 15.0);
    assert_eq!(font_size_after_reload(15.0, 13.0, 18.0), 18.0);
}
