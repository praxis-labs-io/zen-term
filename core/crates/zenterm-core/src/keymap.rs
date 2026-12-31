//! The actions a chord runs, read by both apps, and Linux's chords, default layer and `keybind` rebinding.

use std::{collections::BTreeMap, ops::RangeInclusive};

use crate::{
    characters::starts_with,
    commands::{CommandId, CommandSurfaces, RegistryCommand},
};

/// The modifiers a chord holds. Linux has no Command key; `cmd` in a config reads as Super.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct Modifiers {
    pub ctrl: bool,
    pub shift: bool,
    pub alt: bool,
    pub super_key: bool,
}

/// A modifier set and one key: a single character, lowercased, or a named key such as `left` or `f5`.
/// The key is the unshifted base key, as a US layout's level 0 names it: Ctrl+Shift+= is `=`, never `+`.
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct KeyChord {
    pub modifiers: Modifiers,
    pub key: String,
}

const NAMED_KEYS: &[&str] = &[
    "left",
    "right",
    "up",
    "down",
    "enter",
    "home",
    "end",
    "page_up",
    "page_down",
    "tab",
    "backspace",
    "escape",
    "space",
    "delete",
    "insert",
];

const KEY_ALIASES: &[(&str, &str)] = &[
    ("arrow_left", "left"),
    ("arrow_right", "right"),
    ("arrow_up", "up"),
    ("arrow_down", "down"),
    ("return", "enter"),
    ("esc", "escape"),
    ("plus", "+"),
    ("iso_left_tab", "tab"),
];

impl KeyChord {
    pub fn new(modifiers: Modifiers, key: &str) -> Option<Self> {
        let key = normalize_key(key)?;
        Some(Self { modifiers, key })
    }

    /// Reads `ctrl+shift+t` or a bare `f2`; nil for no key, two keys, an unknown key, or no modifier on a non-function key.
    pub fn parse(spec: &str) -> Option<Self> {
        let mut modifiers = Modifiers::default();
        let mut key: Option<String> = None;
        for raw in spec.split('+') {
            let token = raw.trim().to_lowercase();
            match token.as_str() {
                "" => return None,
                "ctrl" | "control" => modifiers.ctrl = true,
                "shift" => modifiers.shift = true,
                "alt" | "opt" | "option" => modifiers.alt = true,
                "super" | "cmd" | "command" => modifiers.super_key = true,
                _ => {
                    if key.is_some() {
                        return None;
                    }
                    key = Some(normalize_key(&token)?);
                }
            }
        }
        let key = key?;
        (modifiers != Modifiers::default() || is_function_key(&key))
            .then_some(Self { modifiers, key })
    }

    /// The spelling `parse` reads back: modifiers in a fixed order, `+` as `plus`.
    pub fn config_token(&self) -> String {
        let mut token = String::new();
        for (held, name) in [
            (self.modifiers.ctrl, "ctrl+"),
            (self.modifiers.shift, "shift+"),
            (self.modifiers.alt, "alt+"),
            (self.modifiers.super_key, "super+"),
        ] {
            if held {
                token.push_str(name);
            }
        }
        token.push_str(if self.key == "+" { "plus" } else { &self.key });
        token
    }

    /// True for a chord a terminal program or the desktop expects to receive: any Super chord, Ctrl alone with a
    /// letter or a control-character symbol (`@ [ \ ] ^ _ ?`), or Alt alone with a letter.
    pub fn collides_with_terminal(&self) -> bool {
        let Modifiers {
            ctrl,
            shift,
            alt,
            super_key,
        } = self.modifiers;
        let letter = self.key.len() == 1 && self.key.chars().all(|c| c.is_ascii_lowercase());
        let control_symbol = ["@", "[", "\\", "]", "^", "_", "?"].contains(&self.key.as_str());
        let ctrl_alone = ctrl && !shift && !alt;
        let alt_alone = alt && !ctrl && !shift;
        super_key || (ctrl_alone && (letter || control_symbol)) || (alt_alone && letter)
    }
}

fn normalize_key(token: &str) -> Option<String> {
    let lowered = token.trim().to_lowercase();
    let key = KEY_ALIASES
        .iter()
        .find(|(alias, _)| *alias == lowered)
        .map_or(lowered.as_str(), |(_, key)| key);
    let is_single = key.chars().count() == 1 && !key.chars().any(char::is_whitespace);
    (is_single || is_function_key(key) || NAMED_KEYS.contains(&key)).then(|| key.to_string())
}

fn is_function_key(key: &str) -> bool {
    key.strip_prefix('f')
        .and_then(|n| n.parse::<u8>().ok())
        .is_some_and(|n| (1..=24).contains(&n))
}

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
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum KeybindLine {
    Bind(KeyAction, KeyChord),
    Unbind(KeyAction),
}

impl KeybindLine {
    /// Nil for an unknown action, a bad chord or an empty right side.
    pub fn parse(value: &str) -> Option<Self> {
        let (action, chord) = value.split_once('=')?;
        let action = KeyAction::parse(action.trim())?;
        let chord = chord.trim();
        if chord.eq_ignore_ascii_case("none") || chord.eq_ignore_ascii_case("unbind") {
            return Some(Self::Unbind(action));
        }
        Some(Self::Bind(action, KeyChord::parse(chord)?))
    }
}

/// A chord a later binding took from an action that was left with no chord.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct KeymapConflict {
    pub chord: KeyChord,
    pub displaced: KeyAction,
    pub winner: KeyAction,
}

/// Chord to action, one action per chord.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Keymap {
    bindings: BTreeMap<KeyChord, KeyAction>,
}

/// The keymap after a config's `keybind` lines, with what they unbound and displaced.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AssembledKeymap {
    pub keymap: Keymap,
    pub unbound: Vec<KeyAction>,
    pub conflicts: Vec<KeymapConflict>,
    /// Lines that bind a float no config defines, or unbind a float other than Scratch, whose chord is its own `key:`.
    pub ignored: Vec<KeybindLine>,
}

impl Keymap {
    /// The Linux default layer: no Super chord, and no chord that sends a terminal program a control character or an Alt+letter.
    pub fn linux_defaults() -> Self {
        let mut bindings = BTreeMap::new();
        for (spec, action) in linux_default_bindings() {
            let chord = KeyChord::parse(&spec).expect("default chord parses");
            let previous = bindings.insert(chord, action);
            assert!(previous.is_none(), "two defaults share {spec}");
        }
        Self { bindings }
    }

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

    /// Binds each float's chord to its `toggle_float:` action, then applies `keybind` lines in order: a bound action
    /// drops its other chords, an unbound one drops all of them. `floats` holds each configured float's id and chord;
    /// Scratch is always known.
    pub fn assemble(
        mut self,
        floats: &[(&str, &KeyChord)],
        lines: &[KeybindLine],
    ) -> AssembledKeymap {
        let known =
            |id: &str| id == SCRATCH_FLOAT_ID || floats.iter().any(|(float, _)| *float == id);
        let mut unbinds: Vec<&KeyAction> = Vec::new();
        let mut binds: Vec<(KeyAction, &KeyChord)> = Vec::new();
        let mut ignored: Vec<KeybindLine> = Vec::new();
        for line in lines {
            match line {
                KeybindLine::Bind(KeyAction::ToggleFloat(id), _) if !known(id) => {
                    ignored.push(line.clone())
                }
                KeybindLine::Unbind(KeyAction::ToggleFloat(id)) if id != SCRATCH_FLOAT_ID => {
                    ignored.push(line.clone())
                }
                KeybindLine::Bind(action, chord) => binds.push((action.clone(), chord)),
                KeybindLine::Unbind(action) => unbinds.push(action),
            }
        }
        self.bindings.retain(|_, action| {
            !unbinds.contains(&&*action) && !binds.iter().any(|(bound, _)| bound == action)
        });
        let float_binds = floats
            .iter()
            .filter(|(id, _)| *id != SCRATCH_FLOAT_ID)
            .map(|(id, chord)| (KeyAction::ToggleFloat(id.to_string()), *chord));
        let mut displaced: Vec<(KeyChord, KeyAction)> = Vec::new();
        for (action, chord) in float_binds.chain(binds) {
            if let Some(previous) = self.bindings.insert(chord.clone(), action.clone())
                && previous != action
            {
                displaced.push((chord.clone(), previous));
            }
        }
        let mut conflicts: Vec<KeymapConflict> = Vec::new();
        for (chord, loser) in displaced {
            let chordless = self.chords(&loser).is_empty();
            let reported = conflicts.iter().any(|c| c.displaced == loser);
            if let (true, false, Some(winner)) = (chordless, reported, self.lookup(&chord)) {
                conflicts.push(KeymapConflict {
                    winner: winner.clone(),
                    chord,
                    displaced: loser,
                });
            }
        }
        let mut unbound: Vec<KeyAction> = Vec::new();
        for action in unbinds {
            if self.chords(action).is_empty() && !unbound.contains(action) {
                unbound.push(action.clone());
            }
        }
        AssembledKeymap {
            keymap: self,
            unbound,
            conflicts,
            ignored,
        }
    }
}

fn linux_default_bindings() -> Vec<(String, KeyAction)> {
    use CommandId as C;
    let mut defaults: Vec<(String, KeyAction)> = [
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
        ("ctrl+shift+o", C::ToggleAgentPicker),
        ("ctrl+shift+a", C::NextWaitingAgent),
        ("ctrl+shift+s", C::ToggleSidebar),
        ("ctrl+shift+b", C::ToggleBottomDrawer),
        ("ctrl+shift+\\", C::ToggleRightDrawer),
        ("ctrl+shift+f", C::ToggleSearch),
        ("ctrl+=", C::IncreaseFontSize),
        ("ctrl+-", C::DecreaseFontSize),
        ("ctrl+0", C::ResetFontSize),
        ("ctrl+,", C::OpenSettings),
        ("ctrl+shift+,", C::ReloadConfig),
    ]
    .into_iter()
    .map(|(spec, id)| (spec.to_string(), KeyAction::command(id)))
    .collect();
    defaults.push((
        "ctrl+shift+;".to_string(),
        KeyAction::ToggleFloat(SCRATCH_FLOAT_ID.to_string()),
    ));
    for spec in ["ctrl+shift+c", "ctrl+insert"] {
        defaults.push((spec.to_string(), KeyAction::CopyToClipboard));
    }
    for spec in ["ctrl+shift+v", "shift+insert"] {
        defaults.push((spec.to_string(), KeyAction::PasteFromClipboard));
    }
    defaults.extend((1..=9).map(|n| (format!("ctrl+{n}"), KeyAction::SelectTab(n))));
    defaults.extend((1..=9).map(|n| (format!("alt+{n}"), KeyAction::SelectWorkspace(n))));
    defaults.extend((0..=9).map(|n| (format!("alt+shift+{n}"), KeyAction::SelectMachine(n))));
    defaults
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashSet;

    fn chord(spec: &str) -> KeyChord {
        KeyChord::parse(spec).unwrap()
    }

    fn action(token: &str) -> KeyAction {
        KeyAction::parse(token).unwrap()
    }

    fn line(value: &str) -> KeybindLine {
        KeybindLine::parse(value).unwrap()
    }

    fn defaults_with(lines: &[KeybindLine]) -> AssembledKeymap {
        Keymap::linux_defaults().assemble(&[], lines)
    }

    #[test]
    fn chords_normalize_case_order_aliases_and_round_trip() {
        assert_eq!(chord("Shift+CTRL+T"), chord("ctrl+shift+t"));
        assert_eq!(chord("alt+arrow_left"), chord("opt+left"));
        assert_eq!(chord("ctrl+shift+return").key, "enter");
        assert_eq!(chord("ctrl+shift+plus").key, "+");
        assert_eq!(chord("ctrl+shift+plus").config_token(), "ctrl+shift+plus");
        assert!(chord("cmd+d").modifiers.super_key);
        assert_eq!(
            chord("F2"),
            KeyChord::new(Modifiers::default(), "f2").unwrap()
        );
        assert_eq!(chord("ctrl+shift+iso_left_tab"), chord("ctrl+shift+tab"));
        for spec in [
            "f2",
            "shift+f2",
            "ctrl+shift+alt+page_up",
            "alt+f5",
            "ctrl+shift+\\",
            "ctrl+shift+`",
        ] {
            assert_eq!(chord(&chord(spec).config_token()), chord(spec), "{spec}");
        }
        for bad in [
            "t",
            "tab",
            "1",
            "f25",
            "ctrl+",
            "ctrl++",
            "ctrl+a+b",
            "ctrl+banana",
            "ctrl+f25",
            "",
        ] {
            assert_eq!(KeyChord::parse(bad), None, "{bad}");
        }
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
    fn defaults_follow_the_navigation_grammar_and_never_take_a_terminal_chord() {
        let keymap = Keymap::linux_defaults();
        for (chord, _) in keymap.bindings() {
            assert!(
                !chord.collides_with_terminal(),
                "{} takes a terminal chord",
                chord.config_token()
            );
            let m = chord.modifiers;
            assert!(
                !(m.ctrl && m.shift && m.alt),
                "{} is a three-modifier chord",
                chord.config_token()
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
            ("ctrl+-", "decrease_font_size"),
            ("ctrl+0", "reset_font_size"),
            ("ctrl+,", "open_settings"),
            ("ctrl+shift+,", "reload_config"),
        ]
        .into_iter()
        .map(|(spec, token)| (chord(spec).config_token(), action(token).token()))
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
            .map(|(chord, action)| (chord.config_token(), action.token()))
            .collect();
        bound.sort();
        assert_eq!(bound, expected);
        assert!(keymap.chords(&action("new_window")).is_empty());
        assert!(keymap.chords(&action("split_best_fit")).is_empty());
    }

    #[test]
    fn collision_rule_flags_super_bare_ctrl_control_keys_and_bare_alt_letters() {
        for spec in [
            "super+t",
            "super+shift+1",
            "ctrl+c",
            "ctrl+d",
            "ctrl+t",
            "ctrl+[",
            "ctrl+\\",
            "ctrl+]",
            "ctrl+@",
            "ctrl+^",
            "ctrl+_",
            "ctrl+?",
            "alt+b",
            "alt+f",
        ] {
            assert!(chord(spec).collides_with_terminal(), "{spec}");
        }
        for spec in [
            "ctrl+shift+c",
            "ctrl+1",
            "ctrl+tab",
            "ctrl+page_up",
            "ctrl+=",
            "ctrl+-",
            "ctrl+0",
            "ctrl+,",
            "ctrl+insert",
            "ctrl+alt+w",
            "ctrl+alt+[",
            "shift+insert",
            "f2",
            "shift+f2",
            "alt+1",
            "alt+left",
            "alt+[",
            "alt+=",
            "alt+shift+b",
        ] {
            assert!(!chord(spec).collides_with_terminal(), "{spec}");
        }
    }

    #[test]
    fn keybind_lines_read_action_first_with_none_or_unbind() {
        assert_eq!(
            line("new_tab = ctrl+shift+y"),
            KeybindLine::Bind(action("new_tab"), chord("ctrl+shift+y"))
        );
        assert_eq!(
            line("close_pane=none"),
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
            assert_eq!(KeybindLine::parse(bad), None, "{bad}");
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
        let assembled = Keymap::linux_defaults().assemble(&[("review", &review)], &lines);
        assert_eq!(
            assembled.keymap.lookup(&chord("ctrl+shift+t")),
            Some(&action("new_tab"))
        );
        assert_eq!(
            assembled.keymap.lookup(&chord("ctrl+shift+y")),
            Some(&action("toggle_float:review"))
        );
        assert_eq!(assembled.ignored, lines[..2].to_vec());
        assert!(assembled.conflicts.is_empty());
        assert!(assembled.unbound.is_empty());
        let scratch = defaults_with(&[line("toggle_float:scratch=none")]);
        assert!(scratch.ignored.is_empty());
        assert_eq!(scratch.unbound, vec![action("toggle_float:scratch")]);
    }
    #[test]
    fn a_floats_key_binds_its_toggle_and_takes_a_defaults_only_chord() {
        let new_tab = chord("ctrl+shift+t");
        let notes = chord("ctrl+alt+n");
        let assembled =
            Keymap::linux_defaults().assemble(&[("dev", &new_tab), ("notes", &notes)], &[]);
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
        let assembled = Keymap::linux_defaults().assemble(&[("a", &shared), ("b", &shared)], &[]);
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
        let taken = Keymap::linux_defaults().assemble(&floats, &[line("new_tab=ctrl+alt+r")]);
        assert_eq!(taken.keymap.lookup(&review), Some(&action("new_tab")));
        assert_eq!(
            taken.conflicts,
            [KeymapConflict {
                chord: review.clone(),
                displaced: action("toggle_float:review"),
                winner: action("new_tab"),
            }]
        );
        let second =
            Keymap::linux_defaults().assemble(&floats, &[line("toggle_float:review=ctrl+alt+y")]);
        assert_eq!(
            second.keymap.chords(&action("toggle_float:review")),
            [&review, &chord("ctrl+alt+y")],
            "a keybind line adds a chord to the float's own"
        );
        let unbound =
            Keymap::linux_defaults().assemble(&floats, &[line("toggle_float:review=none")]);
        assert_eq!(
            unbound.keymap.lookup(&review),
            Some(&action("toggle_float:review"))
        );
        assert_eq!(unbound.ignored, [line("toggle_float:review=none")]);
    }

    #[test]
    fn a_float_named_scratch_never_takes_a_chord() {
        let taken = chord("ctrl+alt+s");
        let assembled = Keymap::linux_defaults().assemble(&[(SCRATCH_FLOAT_ID, &taken)], &[]);
        assert_eq!(assembled.keymap.lookup(&taken), None);
        assert_eq!(
            assembled.keymap.lookup(&chord("ctrl+shift+;")),
            Some(&action("toggle_float:scratch"))
        );
    }
}
