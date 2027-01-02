//! The shortcuts each app starts with, before a config changes any.

use super::{KeyAction, Keymap, Platform, SCRATCH_FLOAT_ID, parse_chord};
use crate::commands::CommandId as C;
use std::collections::BTreeMap;

// macOS takes ⌘⌥D, ⌃⌘D, ⌘↑ and ⌘↓ before an app sees them. The font size has two chords because ⌘+ is ⌘⇧= on a US keyboard.
const MAC: &[(&str, C)] = &[
    ("cmd+d", C::SplitVertical),
    ("cmd+shift+d", C::SplitHorizontal),
    ("cmd+enter", C::SplitBestFit),
    ("cmd+opt+left", C::NavLeft),
    ("cmd+opt+right", C::NavRight),
    ("cmd+opt+up", C::NavUp),
    ("cmd+opt+down", C::NavDown),
    ("cmd+ctrl+left", C::ResizeLeft),
    ("cmd+ctrl+right", C::ResizeRight),
    ("cmd+ctrl+up", C::ResizeUp),
    ("cmd+ctrl+down", C::ResizeDown),
    ("cmd+shift+opt+left", C::MovePaneLeft),
    ("cmd+shift+opt+right", C::MovePaneRight),
    ("cmd+shift+opt+up", C::MovePaneUp),
    ("cmd+shift+opt+down", C::MovePaneDown),
    ("cmd+[", C::PrevPane),
    ("cmd+]", C::NextPane),
    ("cmd+w", C::ClosePane),
    ("cmd+opt+w", C::CloseTab),
    ("cmd+shift+w", C::CloseWindow),
    ("cmd+shift+s", C::ToggleScrollMode),
    ("cmd+shift+[", C::PrevTab),
    ("cmd+shift+]", C::NextTab),
    ("cmd+t", C::NewTab),
    ("cmd+shift+n", C::NewWindow),
    ("cmd+shift+enter", C::ToggleFocusMode),
    ("cmd+ctrl+s", C::ToggleSidebar),
    ("cmd+s", C::PeekSidebar),
    ("cmd+f", C::ToggleSearch),
    ("cmd+l", C::EditAddress),
    ("cmd+shift+p", C::ToggleCommandPalette),
    ("cmd+p", C::ToggleWorkspacePicker),
    ("cmd+n", C::NewWorkspace),
    ("opt+enter", C::CreateWorktree),
    ("cmd+shift+backspace", C::RemoveWorktree),
    ("cmd+\\", C::ToggleRightDrawer),
    ("cmd+b", C::ToggleBottomDrawer),
    ("cmd+,", C::OpenSettings),
    ("cmd+shift+,", C::ReloadConfig),
    ("cmd+=", C::IncreaseFontSize),
    ("cmd+shift+=", C::IncreaseFontSize),
    ("cmd+-", C::DecreaseFontSize),
    ("cmd+0", C::ResetFontSize),
    ("cmd+home", C::ScrollToTop),
    ("cmd+end", C::ScrollToBottom),
    ("cmd+page_up", C::ScrollPageUp),
    ("cmd+page_down", C::ScrollPageDown),
    ("cmd+e", C::SearchSelection),
    ("cmd+k", C::ClearScreen),
    ("cmd+j", C::ScrollToSelection),
    ("cmd+shift+j", C::WriteScreenFile),
    ("cmd+shift+ctrl+j", C::WriteScreenFileCopy),
    ("cmd+shift+opt+j", C::WriteScreenFileOpen),
    ("cmd+shift+v", C::PasteSelection),
    ("cmd+shift+up", C::JumpToPreviousPrompt),
    ("cmd+shift+down", C::JumpToNextPrompt),
    ("cmd+shift+.", C::DismissToast),
    ("cmd+shift+opt+.", C::DismissAllToasts),
    ("cmd+ctrl+[", C::PrevWorkspace),
    ("cmd+ctrl+]", C::NextWorkspace),
    ("cmd+opt+[", C::PrevMachine),
    ("cmd+opt+]", C::NextMachine),
    ("cmd+ctrl+w", C::CloseWorkspace),
    ("cmd+shift+a", C::NextWaitingAgent),
    ("cmd+shift+o", C::ToggleAgentPicker),
];

// The desktop takes Super chords, and a terminal program needs its control characters and Alt+letters.
// Increase Font Size has three because + needs Shift on a US keyboard and is a key of its own on others.
const LINUX: &[(&str, C)] = &[
    ("alt+left", C::NavLeft),
    ("alt+right", C::NavRight),
    ("alt+up", C::NavUp),
    ("alt+down", C::NavDown),
    ("alt+[", C::PrevPane),
    ("alt+]", C::NextPane),
    ("ctrl+alt+left", C::ResizeLeft),
    ("ctrl+alt+right", C::ResizeRight),
    ("ctrl+alt+up", C::ResizeUp),
    ("ctrl+alt+down", C::ResizeDown),
    ("alt+shift+left", C::MovePaneLeft),
    ("alt+shift+right", C::MovePaneRight),
    ("alt+shift+up", C::MovePaneUp),
    ("alt+shift+down", C::MovePaneDown),
    ("alt+=", C::EqualizePanes),
    ("ctrl+shift+d", C::SplitVertical),
    ("ctrl+shift+e", C::SplitHorizontal),
    ("ctrl+shift+enter", C::ToggleFocusMode),
    ("ctrl+shift+z", C::ToggleFocusMode),
    ("ctrl+shift+w", C::ClosePane),
    ("ctrl+alt+w", C::CloseTab),
    ("ctrl+shift+q", C::CloseWindow),
    ("ctrl+shift+[", C::PrevTab),
    ("ctrl+shift+tab", C::PrevTab),
    ("ctrl+page_up", C::PrevTab),
    ("ctrl+shift+]", C::NextTab),
    ("ctrl+tab", C::NextTab),
    ("ctrl+page_down", C::NextTab),
    ("ctrl+shift+t", C::NewTab),
    ("f2", C::RenameTab),
    ("ctrl+alt+page_up", C::MoveTabLeft),
    ("ctrl+alt+page_down", C::MoveTabRight),
    ("ctrl+alt+[", C::PrevWorkspace),
    ("ctrl+shift+page_up", C::PrevWorkspace),
    ("ctrl+alt+]", C::NextWorkspace),
    ("ctrl+shift+page_down", C::NextWorkspace),
    ("ctrl+shift+n", C::NewWorkspace),
    ("shift+f2", C::RenameWorkspace),
    ("ctrl+shift+k", C::ToggleWorkspacePicker),
    ("alt+shift+[", C::PrevMachine),
    ("alt+shift+]", C::NextMachine),
    ("ctrl+shift+p", C::ToggleCommandPalette),
    ("ctrl+shift+l", C::EditAddress),
    ("ctrl+shift+o", C::ToggleAgentPicker),
    ("ctrl+shift+a", C::NextWaitingAgent),
    ("ctrl+shift+s", C::ToggleSidebar),
    ("ctrl+shift+b", C::ToggleBottomDrawer),
    ("ctrl+shift+\\", C::ToggleRightDrawer),
    ("ctrl+shift+f", C::ToggleSearch),
    ("ctrl+=", C::IncreaseFontSize),
    ("ctrl+shift+=", C::IncreaseFontSize),
    ("ctrl+plus", C::IncreaseFontSize),
    ("ctrl+-", C::DecreaseFontSize),
    ("ctrl+0", C::ResetFontSize),
    ("ctrl+,", C::OpenSettings),
    ("ctrl+shift+,", C::ReloadConfig),
    ("shift+home", C::ScrollToTop),
    ("shift+end", C::ScrollToBottom),
    ("shift+page_up", C::ScrollPageUp),
    ("shift+page_down", C::ScrollPageDown),
    ("ctrl+alt+s", C::ScrollToSelection),
    ("ctrl+shift+up", C::JumpToPreviousPrompt),
    ("ctrl+shift+down", C::JumpToNextPrompt),
    ("alt+shift+k", C::ClearScreen),
    ("ctrl+alt+a", C::SelectAll),
    ("alt+shift+v", C::PasteSelection),
    ("ctrl+shift+j", C::WriteScreenFile),
    ("alt+shift+j", C::WriteScreenFileCopy),
    ("alt+shift+o", C::WriteScreenFileOpen),
    ("ctrl+shift+.", C::DismissToast),
    ("alt+shift+.", C::DismissAllToasts),
];

/// The default shortcuts of one app.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn default_keymap(platform: Platform) -> Keymap {
    let (commands, others) = match platform {
        Platform::Mac => (MAC, mac_parameterized()),
        Platform::Linux => (LINUX, linux_parameterized()),
    };
    let commands = commands
        .iter()
        .map(|(spec, id)| (spec.to_string(), KeyAction::Command(*id)));
    let mut bindings = BTreeMap::new();
    for (spec, action) in commands.chain(others) {
        let chord = parse_chord(&spec, platform).expect("default chord parses");
        let previous = bindings.insert(chord, action);
        assert!(previous.is_none(), "two defaults share {spec}");
    }
    Keymap { bindings }
}

fn scratch() -> KeyAction {
    KeyAction::ToggleFloat(SCRATCH_FLOAT_ID.to_string())
}

fn mac_parameterized() -> Vec<(String, KeyAction)> {
    let mut defaults = vec![("cmd+;".to_string(), scratch())];
    defaults.extend((1..=9).map(|n| (format!("cmd+{n}"), KeyAction::SelectTab(n))));
    defaults.extend((1..=9).map(|n| (format!("cmd+ctrl+{n}"), KeyAction::SelectWorkspace(n))));
    let machine = |n| {
        (
            format!("cmd+opt+{}", (n + 1) % 10),
            KeyAction::SelectMachine(n),
        )
    };
    defaults.extend((0..=9).map(machine));
    defaults
}

fn linux_parameterized() -> Vec<(String, KeyAction)> {
    let mut defaults = vec![
        ("ctrl+shift+;".to_string(), scratch()),
        ("ctrl+shift+c".to_string(), KeyAction::CopyToClipboard),
        ("ctrl+insert".to_string(), KeyAction::CopyToClipboard),
        ("ctrl+shift+v".to_string(), KeyAction::PasteFromClipboard),
        ("shift+insert".to_string(), KeyAction::PasteFromClipboard),
    ];
    defaults.extend((1..=9).map(|n| (format!("ctrl+{n}"), KeyAction::SelectTab(n))));
    defaults.extend((1..=9).map(|n| (format!("alt+{n}"), KeyAction::SelectWorkspace(n))));
    defaults.extend((0..=9).map(|n| (format!("alt+shift+{n}"), KeyAction::SelectMachine(n))));
    defaults
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn edit_address_has_its_own_linux_chord_and_keeps_the_macs() {
        let chord = |spec, platform| parse_chord(spec, platform).unwrap();
        let edit = KeyAction::Command(C::EditAddress);
        let linux = default_keymap(Platform::Linux);
        let bound: Vec<_> = linux
            .bindings()
            .filter(|(_, action)| **action == edit)
            .collect();
        assert_eq!(bound.len(), 1);
        let shortcut = chord("ctrl+shift+l", Platform::Linux);
        assert_eq!(*bound[0].0, shortcut);
        assert!(!shortcut.collides_with_terminal());
        let mac = default_keymap(Platform::Mac);
        let on_mac: Vec<_> = mac
            .bindings()
            .filter(|(_, action)| **action == edit)
            .collect();
        assert_eq!(on_mac.len(), 1);
        assert_eq!(*on_mac[0].0, chord("cmd+l", Platform::Mac));
    }

    #[test]
    fn linux_defaults_follow_the_navigation_grammar_and_never_take_a_terminal_chord() {
        let keymap = default_keymap(Platform::Linux);
        for (chord, _) in keymap.bindings() {
            assert!(
                !chord.collides_with_terminal(),
                "{} takes a terminal chord",
                chord.config_token(Platform::Linux)
            );
            let m = chord.modifiers;
            assert!(
                !(m.ctrl && m.shift && m.alt),
                "{} is a three-modifier chord",
                chord.config_token(Platform::Linux)
            );
        }
        let mut expected: Vec<(String, String)> = [
            ("alt+left", "nav_left"),
            ("alt+right", "nav_right"),
            ("alt+up", "nav_up"),
            ("alt+down", "nav_down"),
            ("alt+[", "prev_pane"),
            ("alt+]", "next_pane"),
            ("ctrl+alt+left", "resize_left"),
            ("ctrl+alt+right", "resize_right"),
            ("ctrl+alt+up", "resize_up"),
            ("ctrl+alt+down", "resize_down"),
            ("alt+shift+left", "move_pane_left"),
            ("alt+shift+right", "move_pane_right"),
            ("alt+shift+up", "move_pane_up"),
            ("alt+shift+down", "move_pane_down"),
            ("alt+=", "equalize_panes"),
            ("ctrl+shift+d", "split_vertical"),
            ("ctrl+shift+e", "split_horizontal"),
            ("ctrl+shift+enter", "toggle_focus_mode"),
            ("ctrl+shift+z", "toggle_focus_mode"),
            ("ctrl+shift+w", "close_pane"),
            ("ctrl+alt+w", "close_tab"),
            ("ctrl+shift+q", "close_window"),
            ("ctrl+shift+[", "prev_tab"),
            ("ctrl+shift+tab", "prev_tab"),
            ("ctrl+page_up", "prev_tab"),
            ("ctrl+shift+]", "next_tab"),
            ("ctrl+tab", "next_tab"),
            ("ctrl+page_down", "next_tab"),
            ("ctrl+shift+t", "new_tab"),
            ("f2", "rename_tab"),
            ("ctrl+alt+page_up", "move_tab_left"),
            ("ctrl+alt+page_down", "move_tab_right"),
            ("ctrl+alt+[", "prev_workspace"),
            ("ctrl+shift+page_up", "prev_workspace"),
            ("ctrl+alt+]", "next_workspace"),
            ("ctrl+shift+page_down", "next_workspace"),
            ("ctrl+shift+n", "new_workspace"),
            ("shift+f2", "rename_workspace"),
            ("ctrl+shift+k", "toggle_workspace_picker"),
            ("alt+shift+[", "prev_machine"),
            ("alt+shift+]", "next_machine"),
            ("ctrl+shift+p", "toggle_command_palette"),
            ("ctrl+shift+l", "edit_address"),
            ("ctrl+shift+o", "toggle_agent_picker"),
            ("ctrl+shift+a", "next_waiting_agent"),
            ("ctrl+shift+s", "toggle_sidebar"),
            ("ctrl+shift+b", "toggle_bottom_drawer"),
            ("ctrl+shift+\\", "toggle_right_drawer"),
            ("ctrl+shift+;", "toggle_float:scratch"),
            ("ctrl+shift+c", "copy_to_clipboard"),
            ("ctrl+insert", "copy_to_clipboard"),
            ("ctrl+shift+v", "paste_from_clipboard"),
            ("shift+insert", "paste_from_clipboard"),
            ("ctrl+shift+f", "toggle_search"),
            ("ctrl+=", "increase_font_size"),
            ("ctrl+shift+=", "increase_font_size"),
            ("ctrl+plus", "increase_font_size"),
            ("ctrl+-", "decrease_font_size"),
            ("ctrl+0", "reset_font_size"),
            ("ctrl+,", "open_settings"),
            ("ctrl+shift+,", "reload_config"),
            ("shift+home", "scroll_to_top"),
            ("shift+end", "scroll_to_bottom"),
            ("shift+page_up", "scroll_page_up"),
            ("shift+page_down", "scroll_page_down"),
            ("ctrl+alt+s", "scroll_to_selection"),
            ("ctrl+shift+up", "jump_to_previous_prompt"),
            ("ctrl+shift+down", "jump_to_next_prompt"),
            ("alt+shift+k", "clear_screen"),
            ("ctrl+alt+a", "select_all"),
            ("alt+shift+v", "paste_selection"),
            ("ctrl+shift+j", "write_screen_file"),
            ("alt+shift+j", "write_screen_file_copy"),
            ("alt+shift+o", "write_screen_file_open"),
            ("ctrl+shift+.", "dismiss_toast"),
            ("alt+shift+.", "dismiss_all_toasts"),
        ]
        .into_iter()
        .map(|(spec, token)| {
            (
                parse_chord(spec, Platform::Linux)
                    .unwrap()
                    .config_token(Platform::Linux),
                token.to_string(),
            )
        })
        .collect();
        for n in 1..=9 {
            expected.push((format!("ctrl+{n}"), format!("select_tab_{n}")));
            expected.push((format!("alt+{n}"), format!("select_workspace_{n}")));
        }
        for n in 0..=9 {
            expected.push((format!("shift+alt+{n}"), format!("select_machine_{n}")));
        }
        expected.sort();
        let mut bound: Vec<(String, String)> = keymap
            .bindings()
            .map(|(chord, action)| (chord.config_token(Platform::Linux), action.token()))
            .collect();
        bound.sort();
        assert_eq!(bound, expected);
        assert!(keymap.chords(&KeyAction::Command(C::NewWindow)).is_empty());
        assert!(
            keymap
                .chords(&KeyAction::Command(C::SplitBestFit))
                .is_empty()
        );
    }

    #[test]
    fn a_mac_command_ships_one_chord_except_the_font_size() {
        let keymap = default_keymap(Platform::Mac);
        for (_, action) in keymap.bindings() {
            let chords = keymap.chords(action).len();
            let font_size = *action == KeyAction::Command(C::IncreaseFontSize);
            assert_eq!(chords, if font_size { 2 } else { 1 }, "{action:?}");
        }
    }

    #[test]
    fn mac_numbers_follow_the_digit_row() {
        let keymap = default_keymap(Platform::Mac);
        let at = |spec: &str| keymap.lookup(&parse_chord(spec, Platform::Mac).unwrap());
        for n in 1..=9 {
            assert_eq!(at(&format!("cmd+{n}")), Some(&KeyAction::SelectTab(n)));
            let workspace = Some(&KeyAction::SelectWorkspace(n));
            assert_eq!(at(&format!("cmd+ctrl+{n}")), workspace);
            assert_eq!(
                at(&format!("cmd+opt+{n}")),
                Some(&KeyAction::SelectMachine(n - 1))
            );
        }
        assert_eq!(at("cmd+opt+0"), Some(&KeyAction::SelectMachine(9)));
        assert_eq!(at("cmd+0"), Some(&KeyAction::Command(C::ResetFontSize)));
        assert_eq!(at("cmd+;"), Some(&scratch()));
    }

    #[test]
    fn mac_defaults_leave_macos_and_the_menu_their_chords() {
        let keymap = default_keymap(Platform::Mac);
        for spec in [
            "cmd+shift+3",
            "cmd+shift+4",
            "cmd+shift+5",
            "cmd+opt+d",
            "cmd+ctrl+d",
            "cmd+up",
            "cmd+down",
            "cmd+ctrl+f",
            "cmd+q",
            "cmd+a",
            "cmd+c",
            "cmd+v",
            "cmd+x",
            "cmd+z",
            "cmd+shift+z",
        ] {
            let chord = parse_chord(spec, Platform::Mac).unwrap();
            assert_eq!(keymap.lookup(&chord), None, "{spec}");
        }
    }
}
