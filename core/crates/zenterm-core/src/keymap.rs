//! The actions a chord runs, and the keymap each app builds from its defaults and a config's lines.

mod chord;
mod defaults;
mod overrides;

use std::{collections::BTreeMap, ops::RangeInclusive};

use crate::{
    characters::starts_with,
    commands::{CommandId, CommandSurfaces, RegistryCommand},
};

pub use chord::{KeyChord, Modifiers, Platform, mac_key_glyphs, mac_shifted_symbols, parse_chord};
pub use defaults::default_keymap;
pub use overrides::{KeymapConflict, KeymapOverrides, keymap_overrides};

/// What a chord runs: a ZenTerm command, a parameterized one, or a terminal clipboard action, which only Linux binds.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub enum KeyAction {
    Command(CommandId),
    SelectTab(u8),
    SelectWorkspace(u8),
    SelectMachine(u8),
    ToggleFloat(String),
    CopyToClipboard,
    PasteFromClipboard,
}

/// The id a `toggle_float:` action takes for the built-in Scratch float.
pub const SCRATCH_FLOAT_ID: &str = "scratch";

const COPY_TOKEN: &str = "copy_to_clipboard";
const PASTE_TOKEN: &str = "paste_from_clipboard";

type NumberedAction = fn(u8) -> KeyAction;
const NUMBERED: [(RegistryCommand, NumberedAction, RangeInclusive<u8>); 3] = [
    (RegistryCommand::SelectTab, KeyAction::SelectTab, 1..=9),
    (
        RegistryCommand::SelectWorkspace,
        KeyAction::SelectWorkspace,
        1..=9,
    ),
    (
        RegistryCommand::SelectMachine,
        KeyAction::SelectMachine,
        0..=9,
    ),
];

impl KeyAction {
    pub fn command(id: CommandId) -> Self {
        Self::Command(id)
    }

    /// Reads an action token as `keybind` lines spell it, aliases included.
    pub fn parse(token: &str) -> Option<Self> {
        match token {
            COPY_TOKEN => Some(Self::CopyToClipboard),
            PASTE_TOKEN => Some(Self::PasteFromClipboard),
            _ => command_action(token),
        }
    }

    /// The registry entry this runs; nil for the clipboard actions, which the terminal owns.
    pub fn registry_command(&self) -> Option<RegistryCommand> {
        match self {
            Self::Command(id) => Some(RegistryCommand::Plain(*id)),
            Self::SelectTab(_) => Some(RegistryCommand::SelectTab),
            Self::SelectWorkspace(_) => Some(RegistryCommand::SelectWorkspace),
            Self::SelectMachine(_) => Some(RegistryCommand::SelectMachine),
            Self::ToggleFloat(_) => Some(RegistryCommand::ToggleToolFloat),
            Self::CopyToClipboard | Self::PasteFromClipboard => None,
        }
    }

    /// Whether this shows a float from a config. Its chord is the `key:` on its own line, never a `keybind` line's.
    pub fn is_config_float(&self) -> bool {
        matches!(self, Self::ToggleFloat(id) if id != SCRATCH_FLOAT_ID)
    }
}

#[cfg_attr(feature = "ffi", uniffi::export)]
impl KeyAction {
    /// The canonical token, which `parse` reads back.
    pub fn token(&self) -> String {
        let entry = self.registry_command();
        let prefix = entry.and_then(RegistryCommand::token_prefix);
        let prefix = prefix.unwrap_or_default();
        match self {
            Self::Command(id) => id.action_token().to_string(),
            Self::SelectTab(n) | Self::SelectWorkspace(n) | Self::SelectMachine(n) => {
                format!("{prefix}{n}")
            }
            Self::ToggleFloat(id) => format!("{prefix}{id}"),
            Self::CopyToClipboard => COPY_TOKEN.to_string(),
            Self::PasteFromClipboard => PASTE_TOKEN.to_string(),
        }
    }

    /// Where the action appears. Settings lists Scratch and no other float, whose shortcut is its own `key:`.
    pub fn surfaces(&self) -> CommandSurfaces {
        let (settings, palette, zen) = match self {
            Self::Command(id) => return id.surfaces(),
            Self::SelectTab(_) | Self::SelectWorkspace(_) => (true, true, true),
            Self::SelectMachine(_) => (true, false, true),
            Self::ToggleFloat(id) => (id == SCRATCH_FLOAT_ID, true, true),
            Self::CopyToClipboard | Self::PasteFromClipboard => (false, false, false),
        };
        CommandSurfaces {
            settings,
            palette,
            zen,
        }
    }
}

/// Reads the token of a command `zen` can run, aliases included; nil for a clipboard action or a command only the
/// palette lists.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn command_action(token: &str) -> Option<KeyAction> {
    if let Some(id) = CommandId::from_token(token) {
        return Some(KeyAction::Command(id));
    }
    let after_prefix = |entry: RegistryCommand| {
        let prefix = entry.token_prefix()?;
        starts_with(token, prefix).then(|| &token[prefix.len()..])
    };
    if let Some(float) = after_prefix(RegistryCommand::ToggleToolFloat) {
        return (!float.is_empty()).then(|| KeyAction::ToggleFloat(float.to_string()));
    }
    NUMBERED.iter().find_map(|(entry, action, numbers)| {
        let number: i64 = after_prefix(*entry)?.parse().ok()?;
        let number = u8::try_from(number).ok()?;
        numbers.contains(&number).then(|| action(number))
    })
}

/// Every action `command_action` reads, in registry order: one for each number a numbered command takes, and one for
/// each float in `float_ids`.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn command_actions(float_ids: Vec<String>) -> Vec<KeyAction> {
    let mut actions = Vec::new();
    for entry in RegistryCommand::ALL {
        match entry {
            RegistryCommand::Plain(id) => actions.push(KeyAction::Command(*id)),
            RegistryCommand::ToggleToolFloat => {
                actions.extend(float_ids.iter().cloned().map(KeyAction::ToggleFloat))
            }
            _ => {
                let numbered = NUMBERED.iter().find(|(numbered, ..)| numbered == entry);
                if let Some((_, action, numbers)) = numbered {
                    actions.extend(numbers.clone().map(action))
                }
            }
        }
    }
    actions
}

/// One `keybind = <action>=<chord>` line, or `<action>=none` / `<action>=unbind`.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum KeybindLine {
    Bind(KeyAction, KeyChord),
    Unbind(KeyAction),
}

/// Reads a `keybind` value; nil for an unknown action, a bad chord or an empty right side. Only Linux reads the
/// clipboard actions.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn parse_keybind(value: &str, platform: Platform) -> Option<KeybindLine> {
    let (action, chord) = platform.split_once(value, "=")?;
    let action = match platform {
        Platform::Mac => command_action(platform.trim(action)),
        Platform::Linux => KeyAction::parse(platform.trim(action)),
    }?;
    let chord = platform.trim(chord);
    if chord.eq_ignore_ascii_case("none") || chord.eq_ignore_ascii_case("unbind") {
        return Some(KeybindLine::Unbind(action));
    }
    Some(KeybindLine::Bind(action, parse_chord(chord, platform)?))
}

/// Chord to action, one action per chord.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Keymap {
    bindings: BTreeMap<KeyChord, KeyAction>,
}

#[cfg(feature = "ffi")]
uniffi::custom_type!(Keymap, std::collections::HashMap<KeyChord, KeyAction>, {
    lower: |keymap| keymap.bindings.into_iter().collect(),
    try_lift: |bindings| Ok(Keymap { bindings: bindings.into_iter().collect() }),
});

impl Keymap {
    pub fn lookup(&self, chord: &KeyChord) -> Option<&KeyAction> {
        self.bindings.get(chord)
    }

    /// Every chord bound to `action`, in chord order.
    pub fn chords(&self, action: &KeyAction) -> Vec<&KeyChord> {
        self.bindings
            .iter()
            .filter(|(_, bound)| *bound == action)
            .map(|(chord, _)| chord)
            .collect()
    }

    pub fn bindings(&self) -> impl Iterator<Item = (&KeyChord, &KeyAction)> {
        self.bindings.iter()
    }

    fn bind(&mut self, chord: &KeyChord, action: &KeyAction) -> Option<KeymapNote> {
        let from = self.bindings.insert(chord.clone(), action.clone())?;
        (from != *action).then(|| KeymapNote::Rebound {
            chord: chord.clone(),
            from,
            to: action.clone(),
        })
    }
}

/// A configured float and the chord its `key:` names.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FloatShortcut {
    pub id: String,
    pub chord: KeyChord,
}

/// The chords an app can't give an action: one its main menu holds, and one the keyboard layout can't type. A chord
/// in both is the menu's.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct RefusedChords {
    pub menu: Vec<KeyChord>,
    pub untypeable: Vec<KeyChord>,
}

/// What `assemble_keymap` ignored in a config, or a chord it moved.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum KeymapNote {
    /// A line unbinds a config float, whose chord is its own `key:`.
    FloatUnbindIgnored {
        id: String,
    },
    UntypeableBindIgnored {
        action: KeyAction,
        chord: KeyChord,
    },
    MenuBindIgnored {
        action: KeyAction,
        chord: KeyChord,
    },
    /// The float at `place` in the list given, since two floats can share an id.
    MenuFloatKeyIgnored {
        place: u32,
    },
    /// A line binds a float no config line defines.
    UnknownFloatIgnored {
        id: String,
    },
    Rebound {
        chord: KeyChord,
        from: KeyAction,
        to: KeyAction,
    },
}

/// The keymap a config makes. `notes` is in the order an app reports them.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AssembledKeymap {
    pub keymap: Keymap,
    /// Each action a line unbinds and no line binds. An action that lost its chord to another is in `conflicts`.
    pub unbound: Vec<KeyAction>,
    pub conflicts: Vec<KeymapConflict>,
    pub notes: Vec<KeymapNote>,
}

/// Applies each float's chord and then the `keybind` lines, in order, to the app's defaults. A bound action drops its
/// other chords, an unbound one drops all of them, and the last binding of a chord wins.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn assemble_keymap(
    platform: Platform,
    floats: &[FloatShortcut],
    lines: &[KeybindLine],
    refused: &RefusedChords,
) -> AssembledKeymap {
    let mut unbinds: Vec<&KeyAction> = Vec::new();
    let mut binds: Vec<(&KeyAction, &KeyChord)> = Vec::new();
    let mut notes: Vec<KeymapNote> = Vec::new();
    let mut untypeable: Vec<KeymapNote> = Vec::new();
    let mut menu: Vec<KeymapNote> = Vec::new();
    for line in lines {
        match line {
            KeybindLine::Unbind(KeyAction::ToggleFloat(id)) if id != SCRATCH_FLOAT_ID => {
                notes.push(KeymapNote::FloatUnbindIgnored { id: id.clone() })
            }
            KeybindLine::Unbind(action) => unbinds.push(action),
            KeybindLine::Bind(action, chord) if refused.menu.contains(chord) => {
                menu.push(KeymapNote::MenuBindIgnored {
                    action: action.clone(),
                    chord: chord.clone(),
                })
            }
            KeybindLine::Bind(action, chord) if refused.untypeable.contains(chord) => untypeable
                .push(KeymapNote::UntypeableBindIgnored {
                    action: action.clone(),
                    chord: chord.clone(),
                }),
            KeybindLine::Bind(action, chord) => binds.push((action, chord)),
        }
    }
    notes.append(&mut untypeable);
    notes.append(&mut menu);

    let mut keymap = default_keymap(platform);
    keymap.bindings.retain(|_, action| {
        !unbinds.contains(&&*action) && !binds.iter().any(|(bound, _)| *bound == action)
    });
    for (place, FloatShortcut { id, chord }) in (0..).zip(floats) {
        if id == SCRATCH_FLOAT_ID {
            continue;
        }
        if refused.menu.contains(chord) {
            notes.push(KeymapNote::MenuFloatKeyIgnored { place });
        } else {
            notes.extend(keymap.bind(chord, &KeyAction::ToggleFloat(id.clone())));
        }
    }
    for (action, chord) in binds {
        match action {
            KeyAction::ToggleFloat(id)
                if id != SCRATCH_FLOAT_ID && !floats.iter().any(|float| float.id == *id) =>
            {
                notes.push(KeymapNote::UnknownFloatIgnored { id: id.clone() })
            }
            _ => notes.extend(keymap.bind(chord, action)),
        }
    }

    let mut unbound: Vec<KeyAction> = Vec::new();
    for action in unbinds {
        if keymap.chords(action).is_empty() && !unbound.contains(action) {
            unbound.push(action.clone());
        }
    }
    AssembledKeymap {
        conflicts: conflicts(&notes, &keymap),
        keymap,
        unbound,
        notes,
    }
}

// A later line can retake a chord, so the winner is read from the finished keymap.
fn conflicts(notes: &[KeymapNote], keymap: &Keymap) -> Vec<KeymapConflict> {
    let mut conflicts: Vec<KeymapConflict> = Vec::new();
    for note in notes {
        let KeymapNote::Rebound { chord, from, .. } = note else {
            continue;
        };
        let reported = conflicts.iter().any(|c| c.displaced == *from);
        if let Some(winner) = keymap.lookup(chord)
            && !reported
            && keymap.chords(from).is_empty()
        {
            conflicts.push(KeymapConflict {
                chord: chord.clone(),
                displaced: from.clone(),
                winner: winner.clone(),
            });
        }
    }
    conflicts
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashSet;

    fn chord(spec: &str) -> KeyChord {
        parse_chord(spec, Platform::Linux).unwrap()
    }

    fn action(token: &str) -> KeyAction {
        KeyAction::parse(token).unwrap()
    }

    fn line(value: &str) -> KeybindLine {
        parse_keybind(value, Platform::Linux).unwrap()
    }

    fn defaults_with(lines: &[KeybindLine]) -> AssembledKeymap {
        assemble_keymap(Platform::Linux, &[], lines, &RefusedChords::default())
    }

    fn float((id, chord): &(&str, &KeyChord)) -> FloatShortcut {
        FloatShortcut {
            id: id.to_string(),
            chord: (*chord).clone(),
        }
    }

    fn linux(floats: &[(&str, &KeyChord)], lines: &[KeybindLine]) -> AssembledKeymap {
        let floats: Vec<_> = floats.iter().map(float).collect();
        assemble_keymap(Platform::Linux, &floats, lines, &RefusedChords::default())
    }

    fn mac_chord(spec: &str) -> KeyChord {
        parse_chord(spec, Platform::Mac).unwrap()
    }

    fn mac(floats: &[(&str, &str)], lines: &[&str], refused: &RefusedChords) -> AssembledKeymap {
        let floats: Vec<_> = floats
            .iter()
            .map(|(id, spec)| float(&(id, &mac_chord(spec))))
            .collect();
        let lines: Vec<_> = lines
            .iter()
            .map(|line| parse_keybind(line, Platform::Mac).unwrap())
            .collect();
        assemble_keymap(Platform::Mac, &floats, &lines, refused)
    }

    fn mac_lines(lines: &[&str]) -> AssembledKeymap {
        mac(&[], lines, &RefusedChords::default())
    }

    #[test]
    fn actions_parse_tokens_aliases_and_parameters() {
        for (token, expected) in [
            (
                "split_vertical",
                KeyAction::Command(CommandId::SplitVertical),
            ),
            (
                "toggle_zoom",
                KeyAction::Command(CommandId::ToggleFocusMode),
            ),
            (
                "toggle_repo_picker",
                KeyAction::Command(CommandId::ToggleWorkspacePicker),
            ),
            ("start_search", KeyAction::Command(CommandId::ToggleSearch)),
            ("find_next", KeyAction::Command(CommandId::SearchNext)),
            (
                "find_previous",
                KeyAction::Command(CommandId::SearchPrevious),
            ),
            ("select_tab_3", KeyAction::SelectTab(3)),
            ("select_workspace_9", KeyAction::SelectWorkspace(9)),
            ("select_machine_0", KeyAction::SelectMachine(0)),
            (
                "toggle_float:scratch",
                KeyAction::ToggleFloat("scratch".into()),
            ),
            ("toggle_float:<id>", KeyAction::ToggleFloat("<id>".into())),
        ] {
            assert_eq!(command_action(token), Some(expected), "{token}");
            assert_eq!(KeyAction::parse(token), command_action(token), "{token}");
        }
    }

    #[test]
    fn a_number_may_carry_a_sign_or_leading_zeros() {
        for (token, expected) in [
            ("select_tab_01", KeyAction::SelectTab(1)),
            ("select_tab_+9", KeyAction::SelectTab(9)),
            (
                "select_workspace_0000000000000000000001",
                KeyAction::SelectWorkspace(1),
            ),
            ("select_machine_-0", KeyAction::SelectMachine(0)),
        ] {
            assert_eq!(command_action(token), Some(expected), "{token}");
        }
    }

    #[test]
    fn a_token_that_names_no_action_is_refused() {
        for token in [
            "",
            "nope",
            "Split_Vertical",
            " split_vertical",
            "split_vertical ",
            "select_tab_",
            "select_tab_0",
            "select_tab_10",
            "select_tab_-1",
            "select_tab_257",
            "select_tab_<n>",
            "select_tab_\u{661}",
            "SELECT_TAB_1",
            "select_workspace_0",
            "select_machine_10",
            "toggle_float:",
            "toggle_float",
        ] {
            assert_eq!(KeyAction::parse(token), None, "{token}");
        }
    }

    #[test]
    fn a_mark_after_the_colon_leaves_no_float_prefix() {
        for id in [
            "\u{301}x",
            "\u{903}x",
            "\u{200d}",
            "\u{fe0f}x",
            "\u{1f3fb}x",
        ] {
            let token = format!("toggle_float:{id}");
            assert_eq!(command_action(&token), None, "{token}");
        }
        assert_eq!(
            command_action("toggle_float:\u{200b}x"),
            Some(KeyAction::ToggleFloat("\u{200b}x".into()))
        );
    }

    #[test]
    fn a_command_only_the_palette_lists_has_no_key_action() {
        for token in [
            "open_page",
            "edit_tool_float",
            "set_favorite",
            "add_machine",
            "machine_reconnect",
            "machine_log_in",
            "machine_update",
        ] {
            assert_eq!(KeyAction::parse(token), None, "{token}");
        }
    }

    #[test]
    fn the_clipboard_actions_are_key_actions_and_no_command() {
        for (token, clipboard) in [
            ("copy_to_clipboard", KeyAction::CopyToClipboard),
            ("paste_from_clipboard", KeyAction::PasteFromClipboard),
        ] {
            assert_eq!(command_action(token), None);
            assert_eq!(KeyAction::parse(token), Some(clipboard.clone()));
            assert_eq!(clipboard.token(), token);
            assert_eq!(clipboard.registry_command(), None);
        }
    }

    #[test]
    fn every_command_action_is_listed_once_and_reads_back() {
        let floats = ["scratch".to_string(), "lazygit".to_string()];
        let actions = command_actions(floats.to_vec());
        let tokens: HashSet<String> = actions.iter().map(KeyAction::token).collect();
        assert_eq!(tokens.len(), actions.len());
        for action in &actions {
            assert_eq!(command_action(&action.token()).as_ref(), Some(action));
            assert!(action.surfaces().zen, "{action:?}");
        }
        for token in [
            "select_tab_1",
            "select_tab_9",
            "select_machine_0",
            "select_machine_9",
            "select_workspace_9",
            "toggle_float:lazygit",
        ] {
            assert!(tokens.contains(token), "{token}");
        }
        let listed: Vec<_> = actions
            .iter()
            .filter_map(KeyAction::registry_command)
            .collect();
        for entry in RegistryCommand::ALL {
            let palette_only = matches!(entry, RegistryCommand::PaletteOnly(_));
            assert_eq!(listed.contains(entry), !palette_only, "{entry:?}");
        }
    }

    #[test]
    fn settings_lists_scratch_and_no_other_float() {
        let scratch = KeyAction::ToggleFloat(SCRATCH_FLOAT_ID.into()).surfaces();
        assert!(scratch.settings && scratch.palette && scratch.zen);
        let other = KeyAction::ToggleFloat("btop".into()).surfaces();
        assert!(!other.settings && other.palette && other.zen);
    }

    #[test]
    fn keybind_lines_read_action_first_with_none_or_unbind() {
        assert_eq!(
            line("new_tab = ctrl+shift+y"),
            KeybindLine::Bind(action("new_tab"), chord("ctrl+shift+y"))
        );
        assert_eq!(
            line("close_pane=None"),
            KeybindLine::Unbind(action("close_pane"))
        );
        assert_eq!(
            line("close_pane=UNBIND"),
            KeybindLine::Unbind(action("close_pane"))
        );
        for bad in [
            "new_tab",
            "new_tab=",
            "nope=ctrl+shift+t",
            "new_tab=ctrl+shift+banana",
        ] {
            assert_eq!(parse_keybind(bad, Platform::Linux), None, "{bad}");
        }
    }

    #[test]
    fn rebinding_moves_every_chord_of_the_action() {
        let assembled = defaults_with(&[line("new_tab=alt+shift+t")]);
        let keymap = &assembled.keymap;
        assert_eq!(keymap.lookup(&chord("ctrl+shift+t")), None);
        assert_eq!(
            keymap.chords(&action("new_tab")),
            vec![&chord("alt+shift+t")]
        );
        assert!(assembled.conflicts.is_empty());
        assert!(assembled.unbound.is_empty());
    }

    #[test]
    fn unbinding_drops_the_action_and_is_reported() {
        let assembled = defaults_with(&[line("close_pane=none"), line("close_pane=unbind")]);
        assert_eq!(assembled.keymap.lookup(&chord("ctrl+shift+w")), None);
        assert_eq!(assembled.unbound, vec![action("close_pane")]);
        let rebound = defaults_with(&[line("close_pane=none"), line("close_pane=ctrl+shift+x")]);
        assert!(
            rebound.unbound.is_empty(),
            "a later bind wins over the unbind"
        );
        assert_eq!(
            rebound.keymap.lookup(&chord("ctrl+shift+x")),
            Some(&action("close_pane"))
        );
    }

    #[test]
    fn taking_another_actions_only_chord_is_a_conflict() {
        let assembled = defaults_with(&[line("split_vertical=ctrl+shift+t")]);
        assert_eq!(
            assembled.keymap.lookup(&chord("ctrl+shift+t")),
            Some(&action("split_vertical"))
        );
        assert_eq!(
            assembled.conflicts,
            vec![KeymapConflict {
                chord: chord("ctrl+shift+t"),
                displaced: action("new_tab"),
                winner: action("split_vertical"),
            }]
        );
        let swapped = defaults_with(&[
            line("split_vertical=ctrl+shift+t"),
            line("new_tab=ctrl+shift+d"),
        ]);
        assert!(
            swapped.conflicts.is_empty(),
            "both actions still have a chord"
        );
    }

    #[test]
    fn the_last_binding_of_a_chord_wins() {
        let assembled = defaults_with(&[
            line("new_tab=ctrl+shift+y"),
            line("new_window=ctrl+shift+y"),
        ]);
        assert_eq!(
            assembled.keymap.lookup(&chord("ctrl+shift+y")),
            Some(&action("new_window"))
        );
        assert_eq!(assembled.conflicts.len(), 1);
        assert_eq!(assembled.conflicts[0].displaced, action("new_tab"));
        assert_eq!(assembled.conflicts[0].winner, action("new_window"));
    }

    #[test]
    fn a_float_no_config_defines_keeps_its_chord_off_the_map() {
        let lines = [
            line("toggle_float:lazygit=ctrl+shift+t"),
            line("toggle_float:notes=none"),
            line("toggle_float:review=ctrl+shift+y"),
        ];
        let review = chord("ctrl+alt+r");
        let assembled = linux(&[("review", &review)], &lines);
        assert_eq!(
            assembled.keymap.lookup(&chord("ctrl+shift+t")),
            Some(&action("new_tab"))
        );
        assert_eq!(
            assembled.keymap.lookup(&chord("ctrl+shift+y")),
            Some(&action("toggle_float:review"))
        );
        assert_eq!(
            assembled.notes[..2],
            [
                KeymapNote::FloatUnbindIgnored { id: "notes".into() },
                KeymapNote::UnknownFloatIgnored {
                    id: "lazygit".into()
                },
            ]
        );
        assert!(assembled.conflicts.is_empty());
        assert!(assembled.unbound.is_empty());
        let scratch = defaults_with(&[line("toggle_float:scratch=none")]);
        assert!(scratch.notes.is_empty());
        assert_eq!(scratch.unbound, vec![action("toggle_float:scratch")]);
        let moved = defaults_with(&[line("toggle_float:scratch=ctrl+shift+y")]);
        assert!(moved.notes.is_empty(), "Scratch needs no config line");
        assert_eq!(
            moved.keymap.chords(&action("toggle_float:scratch")),
            [&chord("ctrl+shift+y")]
        );
    }

    #[test]
    fn a_floats_key_binds_its_toggle_and_takes_a_defaults_only_chord() {
        let new_tab = chord("ctrl+shift+t");
        let notes = chord("ctrl+alt+n");
        let assembled = linux(&[("dev", &new_tab), ("notes", &notes)], &[]);
        assert_eq!(
            assembled.keymap.lookup(&notes),
            Some(&KeyAction::ToggleFloat("notes".into()))
        );
        assert_eq!(
            assembled.keymap.lookup(&new_tab),
            Some(&KeyAction::ToggleFloat("dev".into()))
        );
        assert_eq!(
            assembled.conflicts,
            [KeymapConflict {
                chord: new_tab,
                displaced: action("new_tab"),
                winner: action("toggle_float:dev"),
            }]
        );
    }

    #[test]
    fn a_later_float_takes_an_earlier_floats_chord() {
        let shared = chord("ctrl+alt+x");
        let assembled = linux(&[("a", &shared), ("b", &shared)], &[]);
        assert_eq!(
            assembled.keymap.lookup(&shared),
            Some(&action("toggle_float:b"))
        );
        assert_eq!(
            assembled.conflicts,
            [KeymapConflict {
                chord: shared,
                displaced: action("toggle_float:a"),
                winner: action("toggle_float:b"),
            }]
        );
    }

    #[test]
    fn a_keybind_line_applies_after_the_floats() {
        let review = chord("ctrl+alt+r");
        let floats = [("review", &review)];
        let taken = linux(&floats, &[line("new_tab=ctrl+alt+r")]);
        assert_eq!(taken.keymap.lookup(&review), Some(&action("new_tab")));
        assert_eq!(
            taken.conflicts,
            [KeymapConflict {
                chord: review.clone(),
                displaced: action("toggle_float:review"),
                winner: action("new_tab"),
            }]
        );
        let second = linux(&floats, &[line("toggle_float:review=ctrl+alt+y")]);
        assert_eq!(
            second.keymap.chords(&action("toggle_float:review")),
            [&review, &chord("ctrl+alt+y")],
            "a keybind line adds a chord to the float's own"
        );
        let unbound = linux(&floats, &[line("toggle_float:review=none")]);
        assert_eq!(
            unbound.keymap.lookup(&review),
            Some(&action("toggle_float:review"))
        );
        assert_eq!(
            unbound.notes,
            [KeymapNote::FloatUnbindIgnored {
                id: "review".into()
            }]
        );
    }

    #[test]
    fn a_float_named_scratch_never_takes_a_chord() {
        let taken = chord("ctrl+alt+s");
        let assembled = linux(&[(SCRATCH_FLOAT_ID, &taken)], &[]);
        assert_eq!(assembled.keymap.lookup(&taken), None);
        assert_eq!(
            assembled.keymap.lookup(&chord("ctrl+shift+;")),
            Some(&action("toggle_float:scratch"))
        );
    }

    #[test]
    fn a_mac_keybind_line_names_no_clipboard_action() {
        for value in ["copy_to_clipboard=cmd+y", "paste_from_clipboard=none"] {
            assert_eq!(parse_keybind(value, Platform::Mac), None, "{value}");
            assert!(parse_keybind(value, Platform::Linux).is_some(), "{value}");
        }
        assert_eq!(
            parse_keybind("new_tab = cmd+shift+?", Platform::Mac),
            Some(KeybindLine::Bind(
                action("new_tab"),
                mac_chord("cmd+shift+/")
            ))
        );
        assert_eq!(parse_keybind("new_tab=\u{338}cmd+y", Platform::Mac), None);
    }

    #[test]
    fn rebinding_the_font_size_frees_both_its_mac_chords() {
        let assembled = mac_lines(&["increase_font_size=cmd+opt+="]);
        assert_eq!(assembled.keymap.lookup(&mac_chord("cmd+=")), None);
        assert_eq!(assembled.keymap.lookup(&mac_chord("cmd+shift+=")), None);
        let unbound = mac_lines(&["increase_font_size=none"]);
        assert_eq!(unbound.unbound, [action("increase_font_size")]);
        assert!(unbound.conflicts.is_empty() && unbound.notes.is_empty());
    }

    #[test]
    fn a_refused_line_is_noted_and_costs_the_action_nothing() {
        let refused = RefusedChords {
            menu: vec![mac_chord("cmd+q"), mac_chord("cmd+|")],
            untypeable: vec![mac_chord("cmd+_"), mac_chord("cmd+|")],
        };
        let lines = ["new_tab=cmd+q", "split_vertical=cmd+_", "close_pane=cmd+|"];
        let assembled = mac(&[("notes", "cmd+q")], &lines, &refused);
        assert_eq!(assembled.keymap, default_keymap(Platform::Mac));
        assert_eq!(
            assembled.notes,
            [
                KeymapNote::UntypeableBindIgnored {
                    action: action("split_vertical"),
                    chord: mac_chord("cmd+_"),
                },
                KeymapNote::MenuBindIgnored {
                    action: action("new_tab"),
                    chord: mac_chord("cmd+q"),
                },
                KeymapNote::MenuBindIgnored {
                    action: action("close_pane"),
                    chord: mac_chord("cmd+|"),
                },
                KeymapNote::MenuFloatKeyIgnored { place: 0 },
            ],
            "a chord in both lists is the menu's"
        );
        let bound = mac(
            &[("notes", "cmd+q")],
            &["toggle_float:notes=cmd+y"],
            &refused,
        );
        assert_eq!(
            bound.keymap.lookup(&mac_chord("cmd+y")),
            Some(&action("toggle_float:notes")),
            "the float is still a configured one"
        );
    }

    #[test]
    fn a_conflict_names_what_holds_the_chord_in_the_end_and_is_reported_once() {
        let assembled = mac_lines(&["toggle_zoom=cmd+d", "new_window=cmd+d"]);
        assert_eq!(
            assembled.conflicts,
            [
                KeymapConflict {
                    chord: mac_chord("cmd+d"),
                    displaced: action("split_vertical"),
                    winner: action("new_window"),
                },
                KeymapConflict {
                    chord: mac_chord("cmd+d"),
                    displaced: action("toggle_zoom"),
                    winner: action("new_window"),
                },
            ]
        );
        let both = mac_lines(&["new_tab=cmd+shift+=", "new_window=cmd+="]);
        assert_eq!(both.conflicts.len(), 1);
        assert_eq!(both.conflicts[0].chord, mac_chord("cmd+shift+="));
        assert_eq!(both.conflicts[0].displaced, action("increase_font_size"));
        assert!(both.unbound.is_empty() && assembled.unbound.is_empty());
    }

    #[test]
    fn an_action_that_keeps_another_chord_is_in_no_conflict() {
        let assembled = mac_lines(&["new_tab=cmd+="]);
        let left = assembled.keymap.lookup(&mac_chord("cmd+shift+="));
        assert_eq!(left, Some(&action("increase_font_size")));
        assert!(assembled.conflicts.is_empty());
    }
}
