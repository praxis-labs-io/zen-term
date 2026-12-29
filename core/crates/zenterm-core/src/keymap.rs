//! Linux shortcuts: chords, the actions they run, the default layer and `keybind` rebinding.

use std::collections::BTreeMap;

use crate::commands::CommandId;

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
];

impl KeyChord {
    pub fn new(modifiers: Modifiers, key: &str) -> Option<Self> {
        let key = normalize_key(key)?;
        Some(Self { modifiers, key })
    }

    /// Reads `ctrl+shift+t`; nil for no key, two keys, an unknown key or no modifier.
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
        (modifiers != Modifiers::default()).then_some(Self { modifiers, key })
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

    /// True for a chord a terminal program or the desktop expects to receive: any Super chord, or Ctrl without Shift.
    pub fn collides_with_terminal(&self) -> bool {
        self.modifiers.super_key || (self.modifiers.ctrl && !self.modifiers.shift)
    }
}

fn normalize_key(token: &str) -> Option<String> {
    let lowered = token.trim().to_lowercase();
    let key = KEY_ALIASES
        .iter()
        .find(|(alias, _)| *alias == lowered)
        .map_or(lowered.as_str(), |(_, key)| key);
    let is_function = key
        .strip_prefix('f')
        .and_then(|n| n.parse::<u8>().ok())
        .is_some_and(|n| (1..=24).contains(&n));
    let is_single = key.chars().count() == 1 && !key.chars().any(char::is_whitespace);
    (is_single || is_function || NAMED_KEYS.contains(&key)).then(|| key.to_string())
}

/// What a chord runs: a ZenTerm command, a parameterized one, or a terminal clipboard action.
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub enum KeyAction {
    /// A command with no parameter. `parse` never builds one for an indexed or float command.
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

impl KeyAction {
    pub fn command(id: CommandId) -> Self {
        Self::Command(id)
    }

    /// Reads an action token as `keybind` lines spell it, aliases included.
    pub fn parse(token: &str) -> Option<Self> {
        match token {
            COPY_TOKEN => return Some(Self::CopyToClipboard),
            PASTE_TOKEN => return Some(Self::PasteFromClipboard),
            _ => {}
        }
        let id = CommandId::from_action_token(token)?;
        let index = |prefix: &str| token.strip_prefix(prefix).and_then(|n| n.parse().ok());
        Some(match id {
            CommandId::SelectTab => Self::SelectTab(index("select_tab_")?),
            CommandId::SelectWorkspace => Self::SelectWorkspace(index("select_workspace_")?),
            CommandId::SelectMachine => Self::SelectMachine(index("select_machine_")?),
            CommandId::ToggleToolFloat => {
                Self::ToggleFloat(token.strip_prefix("toggle_float:")?.to_string())
            }
            id => Self::command(id),
        })
    }

    /// The canonical token, which `parse` reads back.
    pub fn token(&self) -> String {
        match self {
            Self::Command(id) => id.action_token().to_string(),
            Self::SelectTab(n) => format!("select_tab_{n}"),
            Self::SelectWorkspace(n) => format!("select_workspace_{n}"),
            Self::SelectMachine(n) => format!("select_machine_{n}"),
            Self::ToggleFloat(id) => format!("toggle_float:{id}"),
            Self::CopyToClipboard => COPY_TOKEN.to_string(),
            Self::PasteFromClipboard => PASTE_TOKEN.to_string(),
        }
    }

    /// The registry command this runs; nil for the clipboard actions, which the terminal owns.
    pub fn command_id(&self) -> Option<CommandId> {
        match self {
            Self::Command(id) => Some(*id),
            Self::SelectTab(_) => Some(CommandId::SelectTab),
            Self::SelectWorkspace(_) => Some(CommandId::SelectWorkspace),
            Self::SelectMachine(_) => Some(CommandId::SelectMachine),
            Self::ToggleFloat(_) => Some(CommandId::ToggleToolFloat),
            Self::CopyToClipboard | Self::PasteFromClipboard => None,
        }
    }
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
    /// The Linux default layer: Ctrl+Shift or Alt chords, never Super and never Ctrl without Shift.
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

    /// Applies `keybind` lines in order: a bound action drops its other chords, an unbound one drops all of them.
    /// `floats` names the configured floats; Scratch is always known.
    pub fn assemble(mut self, lines: &[KeybindLine], floats: &[&str]) -> AssembledKeymap {
        let known = |id: &str| id == SCRATCH_FLOAT_ID || floats.contains(&id);
        let mut unbinds: Vec<&KeyAction> = Vec::new();
        let mut binds: Vec<(&KeyAction, &KeyChord)> = Vec::new();
        let mut ignored: Vec<KeybindLine> = Vec::new();
        for line in lines {
            match line {
                KeybindLine::Bind(KeyAction::ToggleFloat(id), _) if !known(id) => {
                    ignored.push(line.clone())
                }
                KeybindLine::Unbind(KeyAction::ToggleFloat(id)) if id != SCRATCH_FLOAT_ID => {
                    ignored.push(line.clone())
                }
                KeybindLine::Bind(action, chord) => binds.push((action, chord)),
                KeybindLine::Unbind(action) => unbinds.push(action),
            }
        }
        self.bindings.retain(|_, action| {
            !unbinds.contains(&&*action) && !binds.iter().any(|(bound, _)| *bound == action)
        });
        let mut displaced: Vec<(KeyChord, KeyAction)> = Vec::new();
        for (action, chord) in binds {
            if let Some(previous) = self.bindings.insert(chord.clone(), action.clone())
                && previous != *action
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
        ("ctrl+shift+t", C::NewTab),
        ("ctrl+shift+n", C::NewWindow),
        ("ctrl+shift+w", C::ClosePane),
        ("ctrl+shift+alt+w", C::CloseTab),
        ("ctrl+shift+q", C::CloseWindow),
        ("ctrl+shift+page_up", C::PrevTab),
        ("ctrl+shift+page_down", C::NextTab),
        ("ctrl+shift+alt+page_up", C::MoveTabLeft),
        ("ctrl+shift+alt+page_down", C::MoveTabRight),
        ("ctrl+shift+d", C::SplitVertical),
        ("ctrl+shift+alt+d", C::SplitHorizontal),
        ("ctrl+shift+enter", C::SplitBestFit),
        ("alt+left", C::NavLeft),
        ("alt+right", C::NavRight),
        ("alt+up", C::NavUp),
        ("alt+down", C::NavDown),
        ("alt+[", C::PrevPane),
        ("alt+]", C::NextPane),
        ("alt+shift+left", C::ResizeLeft),
        ("alt+shift+right", C::ResizeRight),
        ("alt+shift+up", C::ResizeUp),
        ("alt+shift+down", C::ResizeDown),
        ("ctrl+shift+alt+left", C::MovePaneLeft),
        ("ctrl+shift+alt+right", C::MovePaneRight),
        ("ctrl+shift+alt+up", C::MovePaneUp),
        ("ctrl+shift+alt+down", C::MovePaneDown),
        ("alt+=", C::EqualizePanes),
        ("ctrl+shift+s", C::ToggleSidebar),
        ("ctrl+shift+b", C::ToggleBottomDrawer),
        ("ctrl+shift+\\", C::ToggleRightDrawer),
        ("ctrl+shift+z", C::ToggleFocusMode),
        ("ctrl+shift+f", C::ToggleSearch),
        ("ctrl+shift+p", C::ToggleCommandPalette),
        ("ctrl+shift+,", C::ReloadConfig),
        ("ctrl+shift+=", C::IncreaseFontSize),
        ("ctrl+shift+-", C::DecreaseFontSize),
        ("ctrl+shift+0", C::ResetFontSize),
    ]
    .into_iter()
    .map(|(spec, id)| (spec.to_string(), KeyAction::command(id)))
    .collect();
    defaults.push((
        "ctrl+shift+`".to_string(),
        KeyAction::ToggleFloat(SCRATCH_FLOAT_ID.to_string()),
    ));
    defaults.push(("ctrl+shift+c".to_string(), KeyAction::CopyToClipboard));
    defaults.push(("ctrl+shift+v".to_string(), KeyAction::PasteFromClipboard));
    defaults.extend((1..=9).map(|n| (format!("alt+{n}"), KeyAction::SelectTab(n))));
    defaults
}

#[cfg(test)]
mod tests {
    use super::*;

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
        Keymap::linux_defaults().assemble(lines, &[])
    }

    #[test]
    fn chords_normalize_case_order_aliases_and_round_trip() {
        assert_eq!(chord("Shift+CTRL+T"), chord("ctrl+shift+t"));
        assert_eq!(chord("alt+arrow_left"), chord("opt+left"));
        assert_eq!(chord("ctrl+shift+return").key, "enter");
        assert_eq!(chord("ctrl+shift+plus").key, "+");
        assert_eq!(chord("ctrl+shift+plus").config_token(), "ctrl+shift+plus");
        assert!(chord("cmd+d").modifiers.super_key);
        for spec in [
            "ctrl+shift+alt+page_up",
            "alt+f5",
            "ctrl+shift+\\",
            "ctrl+shift+`",
        ] {
            assert_eq!(chord(&chord(spec).config_token()), chord(spec), "{spec}");
        }
        for bad in [
            "t",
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
        assert_eq!(
            action("split_vertical"),
            KeyAction::command(CommandId::SplitVertical)
        );
        assert_eq!(
            action("toggle_zoom"),
            KeyAction::command(CommandId::ToggleFocusMode)
        );
        assert_eq!(action("select_tab_3"), KeyAction::SelectTab(3));
        assert_eq!(action("select_machine_0"), KeyAction::SelectMachine(0));
        assert_eq!(
            action("toggle_float:scratch"),
            KeyAction::ToggleFloat("scratch".into())
        );
        assert_eq!(action("copy_to_clipboard"), KeyAction::CopyToClipboard);
        assert_eq!(KeyAction::parse("select_tab_0"), None);
        assert_eq!(KeyAction::parse("select_tab_<n>"), None);
        assert_eq!(
            KeyAction::parse("toggle_float:<id>"),
            Some(KeyAction::ToggleFloat("<id>".into()))
        );
        assert_eq!(KeyAction::parse("nope"), None);
        for token in [
            "select_workspace_9",
            "toggle_float:lazygit",
            "paste_from_clipboard",
            "close_pane",
        ] {
            assert_eq!(action(token).token(), token);
        }
        assert_eq!(
            action("select_tab_2").command_id(),
            Some(CommandId::SelectTab)
        );
        assert_eq!(KeyAction::CopyToClipboard.command_id(), None);
    }

    #[test]
    fn defaults_cover_phase_two_and_never_take_a_terminal_chord() {
        let keymap = Keymap::linux_defaults();
        for (chord, action) in keymap.bindings() {
            assert!(
                !chord.collides_with_terminal(),
                "{} takes a terminal chord",
                chord.config_token()
            );
            let alt_only = chord.modifiers.alt && !chord.modifiers.ctrl;
            let letter = chord.key.chars().all(|c| c.is_ascii_alphabetic()) && chord.key.len() == 1;
            assert!(
                !(alt_only && letter),
                "{} shadows readline's Alt+letter",
                chord.config_token()
            );
            assert!(
                chord.modifiers.ctrl || chord.modifiers.alt,
                "{} has neither Ctrl+Shift nor Alt",
                action.token()
            );
        }
        let phase_two = [
            "new_tab",
            "close_tab",
            "prev_tab",
            "next_tab",
            "move_tab_left",
            "move_tab_right",
            "split_vertical",
            "split_horizontal",
            "nav_left",
            "nav_right",
            "nav_up",
            "nav_down",
            "close_pane",
            "resize_left",
            "resize_right",
            "resize_up",
            "resize_down",
            "equalize_panes",
            "toggle_sidebar",
            "toggle_bottom_drawer",
            "toggle_right_drawer",
            "toggle_float:scratch",
            "toggle_focus_mode",
            "copy_to_clipboard",
            "paste_from_clipboard",
            "increase_font_size",
            "decrease_font_size",
            "reset_font_size",
            "reload_config",
            "toggle_command_palette",
            "select_tab_1",
            "select_tab_9",
        ];
        for token in phase_two {
            assert!(
                !keymap.chords(&action(token)).is_empty(),
                "{token} has no default"
            );
        }
        assert_eq!(
            keymap.lookup(&chord("ctrl+shift+t")),
            Some(&action("new_tab"))
        );
        assert_eq!(keymap.lookup(&chord("ctrl+t")), None);
    }

    #[test]
    fn collision_rule_flags_super_and_ctrl_without_shift() {
        assert!(chord("super+t").collides_with_terminal());
        assert!(chord("ctrl+c").collides_with_terminal());
        assert!(chord("ctrl+alt+t").collides_with_terminal());
        assert!(!chord("ctrl+shift+c").collides_with_terminal());
        assert!(!chord("alt+1").collides_with_terminal());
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
        let assembled = Keymap::linux_defaults().assemble(&lines, &["review"]);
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
}
