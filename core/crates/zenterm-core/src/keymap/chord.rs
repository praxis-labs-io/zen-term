//! A chord, and how each app reads and writes one in a config.

use crate::{
    characters::{clusters, find, lowercased},
    config_text::trim_inline_space,
};
use std::collections::HashMap;

/// The app a shortcut rule is for. The two differ on purpose in their default shortcuts, the keys they accept, how
/// they spell a chord, and whether Shift folds a symbol onto its key.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Platform {
    Mac,
    Linux,
}

/// The modifiers a chord holds. `super_key` is Command on a Mac; `cmd` in a Linux config reads as Super.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct Modifiers {
    pub ctrl: bool,
    pub shift: bool,
    pub alt: bool,
    pub super_key: bool,
}

/// A modifier set and one key: a single character, lowercased, or a named key such as `left` or `f5`.
/// The key is the unshifted base key, as a US layout's level 0 names it: Ctrl+Shift+= is `=`, never `+`.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct KeyChord {
    pub modifiers: Modifiers,
    pub key: String,
}

// The Mac reads and draws each of these as its glyph.
const NAMED_KEYS: [(&str, &str); 11] = [
    ("left", "←"),
    ("right", "→"),
    ("up", "↑"),
    ("down", "↓"),
    ("enter", "⏎"),
    ("home", "↖"),
    ("end", "↘"),
    ("page_up", "⇞"),
    ("page_down", "⇟"),
    ("tab", "⇥"),
    ("backspace", "⌫"),
];

const LINUX_NAMED_KEYS: [&str; 4] = ["escape", "space", "delete", "insert"];

const KEY_ALIASES: &[(&str, &str)] = &[
    ("arrow_left", "left"),
    ("arrow_right", "right"),
    ("arrow_up", "up"),
    ("arrow_down", "down"),
    ("return", "enter"),
    ("plus", "+"),
];

const LINUX_KEY_ALIASES: &[(&str, &str)] = &[("esc", "escape"), ("iso_left_tab", "tab")];

const SHIFTED_SYMBOLS: [(&str, &str); 21] = [
    ("~", "`"),
    ("!", "1"),
    ("@", "2"),
    ("#", "3"),
    ("$", "4"),
    ("%", "5"),
    ("^", "6"),
    ("&", "7"),
    ("*", "8"),
    ("(", "9"),
    (")", "0"),
    ("_", "-"),
    ("+", "="),
    ("{", "["),
    ("}", "]"),
    ("|", "\\"),
    (":", ";"),
    ("\"", "'"),
    ("<", ","),
    (">", "."),
    ("?", "/"),
];

/// The glyph of each named key a Mac chord can hold, by its name.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn mac_key_glyphs() -> HashMap<String, String> {
    table(&NAMED_KEYS)
}

/// The key a Mac chord holds for a symbol typed with Shift. Without Shift the symbol is the key, because some layouts
/// type it unshifted.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn mac_shifted_symbols() -> HashMap<String, String> {
    table(&SHIFTED_SYMBOLS)
}

fn table(pairs: &[(&str, &str)]) -> HashMap<String, String> {
    let owned = |(from, to): &(&str, &str)| (from.to_string(), to.to_string());
    pairs.iter().map(owned).collect()
}

/// Reads `cmd+shift+t`, or a bare `f2` on Linux; nil for no key, two keys, a key the app does not accept, or no
/// modifier.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn parse_chord(spec: &str, platform: Platform) -> Option<KeyChord> {
    let mut modifiers = Modifiers::default();
    let mut key: Option<String> = None;
    let mut rest = Some(spec);
    while let Some(text) = rest {
        let (word, after) = match platform.split_once(text, "+") {
            Some((word, after)) => (word, Some(after)),
            None => (text, None),
        };
        rest = after;
        match lowercased(platform.trim(word)).as_str() {
            "ctrl" | "control" => modifiers.ctrl = true,
            "shift" => modifiers.shift = true,
            "alt" | "opt" | "option" => modifiers.alt = true,
            "super" | "cmd" | "command" => modifiers.super_key = true,
            _ if key.is_some() => return None,
            word => key = Some(platform.key(word)?),
        }
    }
    let key = key?;
    let needs_no_modifier = platform == Platform::Linux && is_function_key(&key);
    (needs_no_modifier || modifiers != Modifiers::default()).then(|| KeyChord {
        key: platform.base_key(key, modifiers.shift),
        modifiers,
    })
}

impl Platform {
    // Swift splits by `Character` and trims a zero-width space. Linux reads scalars.
    pub(super) fn split_once<'a>(
        self,
        text: &'a str,
        separator: &str,
    ) -> Option<(&'a str, &'a str)> {
        let at = match self {
            Self::Mac => find(text, separator),
            Self::Linux => text.find(separator),
        }?;
        Some((&text[..at], &text[at + separator.len()..]))
    }

    pub(super) fn trim(self, text: &str) -> &str {
        match self {
            Self::Mac => trim_inline_space(text),
            Self::Linux => text.trim(),
        }
    }

    fn key(self, word: &str) -> Option<String> {
        let aliases = match self {
            Self::Mac => &[],
            Self::Linux => LINUX_KEY_ALIASES,
        };
        let mut aliases = KEY_ALIASES.iter().chain(aliases);
        let word = aliases
            .find(|(alias, _)| *alias == word)
            .map_or(word, |(_, key)| key);
        let named = NAMED_KEYS
            .iter()
            .find(|(name, glyph)| *name == word || (self == Self::Mac && *glyph == word));
        if let Some((name, _)) = named {
            return Some(name.to_string());
        }
        let accepted = match self {
            Self::Mac => clusters(word).count() == 1,
            Self::Linux => {
                let one_character =
                    word.chars().count() == 1 && !word.chars().any(char::is_whitespace);
                one_character || is_function_key(word) || LINUX_NAMED_KEYS.contains(&word)
            }
        };
        accepted.then(|| word.to_string())
    }

    fn base_key(self, key: String, shift: bool) -> String {
        let shifted = SHIFTED_SYMBOLS.iter().find(|(symbol, _)| *symbol == key);
        match shifted {
            Some((_, base)) if shift && self == Self::Mac => base.to_string(),
            _ => key,
        }
    }
}

fn is_function_key(key: &str) -> bool {
    key.strip_prefix('f')
        .and_then(|n| n.parse::<u8>().ok())
        .is_some_and(|n| (1..=24).contains(&n))
}

#[cfg_attr(feature = "ffi", uniffi::export)]
impl KeyChord {
    /// The spelling the app writes and `parse_chord` reads back: modifiers in the app's order, `+` as `plus`.
    pub fn config_token(&self, platform: Platform) -> String {
        let Modifiers {
            ctrl,
            shift,
            alt,
            super_key,
        } = self.modifiers;
        let modifiers = match platform {
            Platform::Mac => [
                (super_key, "cmd+"),
                (shift, "shift+"),
                (alt, "opt+"),
                (ctrl, "ctrl+"),
            ],
            Platform::Linux => [
                (ctrl, "ctrl+"),
                (shift, "shift+"),
                (alt, "alt+"),
                (super_key, "super+"),
            ],
        };
        let mut token = String::new();
        for (held, name) in modifiers {
            if held {
                token.push_str(name);
            }
        }
        token.push_str(if self.key == "+" { "plus" } else { &self.key });
        token
    }
}

impl KeyChord {
    /// The chord a Linux key press makes, whose key may need no modifier; nil for a key a config can't name.
    pub fn pressed(modifiers: Modifiers, key: &str) -> Option<Self> {
        let key = Platform::Linux.key(&lowercased(key.trim()))?;
        Some(Self { modifiers, key })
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

#[cfg(test)]
mod tests {
    use super::*;

    fn linux(spec: &str) -> KeyChord {
        parse_chord(spec, Platform::Linux).unwrap()
    }

    fn mac(spec: &str) -> KeyChord {
        parse_chord(spec, Platform::Mac).unwrap()
    }

    fn mac_token(spec: &str) -> String {
        mac(spec).config_token(Platform::Mac)
    }

    #[test]
    fn linux_chords_normalize_case_order_aliases_and_round_trip() {
        assert_eq!(linux("Shift+CTRL+T"), linux("ctrl+shift+t"));
        assert_eq!(linux("alt+arrow_left"), linux("opt+left"));
        assert_eq!(linux("ctrl+shift+return").key, "enter");
        assert_eq!(linux("ctrl+shift+plus").key, "+");
        assert_eq!(
            linux("ctrl+shift+plus").config_token(Platform::Linux),
            "ctrl+shift+plus"
        );
        assert!(linux("cmd+d").modifiers.super_key);
        assert_eq!(
            linux("F2"),
            KeyChord::pressed(Modifiers::default(), "f2").unwrap()
        );
        assert_eq!(linux("ctrl+shift+iso_left_tab"), linux("ctrl+shift+tab"));
        for spec in [
            "f2",
            "shift+f2",
            "ctrl+shift+alt+page_up",
            "alt+f5",
            "ctrl+shift+\\",
            "ctrl+shift+`",
        ] {
            assert_eq!(
                linux(&linux(spec).config_token(Platform::Linux)),
                linux(spec),
                "{spec}"
            );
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
            assert_eq!(parse_chord(bad, Platform::Linux), None, "{bad}");
        }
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
            assert!(linux(spec).collides_with_terminal(), "{spec}");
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
            assert!(!linux(spec).collides_with_terminal(), "{spec}");
        }
    }

    #[test]
    fn mac_chords_normalize_case_order_and_aliases() {
        assert_eq!(mac("Command+Alt+Control+G"), mac("cmd+opt+ctrl+g"));
        assert_eq!(mac(" super + option + F "), mac("cmd+opt+f"));
        for (spec, token) in [
            ("ctrl+opt+shift+cmd+a", "cmd+shift+opt+ctrl+a"),
            ("cmd+opt+arrow_left", "cmd+opt+left"),
            ("cmd+return", "cmd+enter"),
            ("cmd+ctrl+page_up", "cmd+ctrl+page_up"),
            ("cmd+plus", "cmd+plus"),
            ("shift+cmd+backspace", "cmd+shift+backspace"),
        ] {
            assert_eq!(mac_token(spec), token, "{spec}");
        }
        for bad in [
            "cmd+shift",
            "cmd+g+h",
            "hyper+g",
            "cmd++g",
            "cmd+",
            "",
            "k",
            "tab",
            "left",
        ] {
            assert_eq!(parse_chord(bad, Platform::Mac), None, "{bad}");
        }
    }

    #[test]
    fn a_mac_chord_reads_a_named_keys_glyph_and_linux_keeps_it_as_a_character() {
        for (name, glyph) in NAMED_KEYS {
            let spec = format!("cmd+{glyph}");
            assert_eq!(mac(&spec), mac(&format!("cmd+{name}")), "{glyph}");
            assert_eq!(linux(&spec).key, glyph);
            assert_eq!(mac_key_glyphs()[name], glyph);
        }
    }

    #[test]
    fn only_linux_names_function_keys_and_takes_one_with_no_modifier() {
        for spec in ["f2", "ctrl+f5", "ctrl+escape", "ctrl+space", "ctrl+insert"] {
            assert!(parse_chord(spec, Platform::Linux).is_some(), "{spec}");
            assert_eq!(parse_chord(spec, Platform::Mac), None, "{spec}");
        }
    }

    #[test]
    fn shift_folds_a_symbol_onto_its_key_on_a_mac_only() {
        for (symbol, key) in SHIFTED_SYMBOLS {
            let word = if symbol == "+" { "plus" } else { symbol };
            let shifted = format!("cmd+shift+{word}");
            assert_eq!(mac(&shifted).key, key, "{shifted}");
            assert_eq!(linux(&shifted).key, symbol, "{shifted}");
            assert_eq!(mac(&format!("cmd+{word}")).key, symbol, "{symbol}");
            assert_eq!(mac_shifted_symbols()[symbol], key);
        }
    }

    #[test]
    fn a_flag_or_a_joined_emoji_is_no_key() {
        for key in ["\u{1f1eb}\u{1f1f7}", "\u{1f469}\u{200d}\u{1f4bb}"] {
            for platform in [Platform::Mac, Platform::Linux] {
                let spec = format!("cmd+{key}");
                assert_eq!(parse_chord(&spec, platform), None, "{key}");
            }
        }
        assert_eq!(mac("cmd+\u{1f4bb}").key, "\u{1f4bb}");
    }

    #[test]
    fn each_app_reads_a_chord_as_its_own_language_reads_text() {
        assert_eq!(mac("cmd+\u{200b}y"), mac("cmd+y"));
        assert_eq!(parse_chord("cmd+\u{200b}y", Platform::Linux), None);
        assert_eq!(mac("cmd+e\u{301}").key, "e\u{301}");
        assert_eq!(parse_chord("cmd+e\u{301}", Platform::Linux), None);
        assert_eq!(parse_chord("cmd+\u{301}", Platform::Mac), None);
        assert_eq!(linux("cmd+\u{301}").key, "\u{301}");
    }
}
