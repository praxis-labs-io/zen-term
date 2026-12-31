//! What a config changes about the default shortcuts, and the two answers to a conflict.

use super::{KeyAction, KeyChord, Keymap};
use std::collections::HashSet;

/// The shortcuts `keybind` lines decide. `unbound` holds each action left with no chord on purpose, which `binds`
/// alone can't tell from a default.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct KeymapOverrides {
    pub binds: Keymap,
    pub unbound: HashSet<KeyAction>,
}

/// Reads the overrides out of an assembled keymap. It leaves out a config float, whose chord is its own `key:`.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn keymap_overrides(keymap: Keymap, unbound: HashSet<KeyAction>) -> KeymapOverrides {
    let mut binds = keymap;
    binds.bindings.retain(|_, action| !action.is_config_float());
    KeymapOverrides { binds, unbound }
}

#[cfg_attr(feature = "ffi", uniffi::export)]
impl KeymapOverrides {
    /// Gives `action` these chords and no other. A chord another action holds moves to it.
    pub fn binding(&self, action: KeyAction, chords: Vec<KeyChord>) -> Self {
        let mut result = self.clearing(&action);
        let bindings = chords.into_iter().map(|chord| (chord, action.clone()));
        result.binds.bindings.extend(bindings);
        result
    }

    /// Leaves `action` with no chord on purpose.
    pub fn unbinding(&self, action: KeyAction) -> Self {
        let mut result = self.clearing(&action);
        result.unbound.insert(action);
        result
    }
}

impl KeymapOverrides {
    fn clearing(&self, action: &KeyAction) -> Self {
        let mut result = self.clone();
        result.binds.bindings.retain(|_, bound| bound != action);
        result.unbound.remove(action);
        result
    }
}

/// A chord a later binding took from an action that was left with no chord.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct KeymapConflict {
    pub chord: KeyChord,
    pub displaced: KeyAction,
    pub winner: KeyAction,
}

#[cfg_attr(feature = "ffi", uniffi::export)]
impl KeymapConflict {
    /// Whether the displaced action can be left with no shortcut. A config float can't: its `key:` is required.
    pub fn can_accept(&self) -> bool {
        !self.displaced.is_config_float()
    }

    /// Whether the winner has a `keybind` line to take back. A config float's chord is its required `key:`.
    pub fn can_revert(&self) -> bool {
        !self.winner.is_config_float()
    }

    /// Unbinds the displaced action.
    pub fn accepting(&self, overrides: &KeymapOverrides) -> KeymapOverrides {
        overrides.unbinding(self.displaced.clone())
    }

    /// Drops the winner's lines. It binds no default, which would take a chord something else holds now.
    pub fn reverting(&self, overrides: &KeymapOverrides) -> KeymapOverrides {
        overrides.clearing(&self.winner)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::keymap::{Platform, default_keymap, parse_chord};

    fn chord(spec: &str) -> KeyChord {
        parse_chord(spec, Platform::Mac).unwrap()
    }

    fn action(token: &str) -> KeyAction {
        KeyAction::parse(token).unwrap()
    }

    fn defaults() -> KeymapOverrides {
        keymap_overrides(default_keymap(Platform::Mac), HashSet::new())
    }

    fn conflict(displaced: &str, winner: &str) -> KeymapConflict {
        KeymapConflict {
            chord: chord("cmd+y"),
            displaced: action(displaced),
            winner: action(winner),
        }
    }

    #[test]
    fn a_config_floats_chord_is_no_override() {
        let notes = KeyAction::ToggleFloat("notes".into());
        let mut keymap = default_keymap(Platform::Mac);
        keymap.bind(&chord("cmd+shift+y"), &notes);
        let overrides = keymap_overrides(keymap, HashSet::new());
        assert_eq!(overrides, defaults());
        let scratch = action("toggle_float:scratch");
        assert_eq!(overrides.binds.chords(&scratch), [&chord("cmd+;")]);
    }

    #[test]
    fn binding_replaces_every_chord_of_the_action_and_takes_one_another_holds() {
        let start = defaults().unbinding(action("increase_font_size"));
        let bound = start.binding(
            action("increase_font_size"),
            vec![chord("cmd+y"), chord("cmd+t")],
        );
        assert_eq!(
            bound.binds.chords(&action("increase_font_size")),
            [&chord("cmd+t"), &chord("cmd+y")]
        );
        assert!(bound.binds.chords(&action("new_tab")).is_empty());
        assert!(bound.unbound.is_empty());
        let moved = bound.binding(action("increase_font_size"), vec![chord("cmd+u")]);
        assert_eq!(moved.binds.lookup(&chord("cmd+y")), None);
    }

    #[test]
    fn a_conflict_is_answered_by_the_side_that_has_a_line_to_change() {
        for (displaced, winner, can_accept, can_revert) in [
            ("new_tab", "split_vertical", true, true),
            ("new_tab", "toggle_float:notes", true, false),
            ("toggle_float:notes", "new_tab", false, true),
            ("toggle_float:notes", "toggle_float:btop", false, false),
            ("toggle_float:scratch", "new_tab", true, true),
            ("new_tab", "toggle_float:scratch", true, true),
        ] {
            let conflict = conflict(displaced, winner);
            assert_eq!(conflict.can_accept(), can_accept, "{displaced} {winner}");
            assert_eq!(conflict.can_revert(), can_revert, "{displaced} {winner}");
        }
    }

    #[test]
    fn accepting_unbinds_the_loser_and_reverting_drops_the_winners_lines() {
        let taken = defaults().binding(action("split_vertical"), vec![chord("cmd+t")]);
        let conflict = conflict("new_tab", "split_vertical");
        let accepted = conflict.accepting(&taken);
        assert!(accepted.unbound.contains(&action("new_tab")));
        assert_eq!(
            accepted.binds.lookup(&chord("cmd+t")),
            Some(&action("split_vertical"))
        );
        let reverted = conflict.reverting(&taken);
        assert!(reverted.unbound.is_empty());
        assert!(
            reverted.binds.chords(&action("split_vertical")).is_empty(),
            "a default could take a chord something else holds now"
        );
    }
}
