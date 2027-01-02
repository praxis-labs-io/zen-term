// A shortcut drawn as the Mac's `KeycapView`: a mark for each modifier and named key, the rest as text.

use crate::features::palette::palette::chord_label;
use gtk4::prelude::*;
use zenterm_core::{
    keymap::{KeyChord, Modifiers},
    tokens::Spacing,
};

/// One piece of a keycap: a bundled icon, or text.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Token {
    Icon(&'static str),
    Text(String),
}

const SUPER: &str = "zen-command-symbolic";
const SHIFT: &str = "zen-key-shift-symbolic";
const ALT: &str = "zen-key-alt-symbolic";
const CTRL: &str = "zen-key-ctrl-symbolic";

// Shift comes last, unlike `Chord.displayGlyph` where it follows Command: on Linux Ctrl takes Command's place.
/// The modifiers `modifiers` holds, in the order a keycap and a chord's name list them, as word and mark.
pub fn held(modifiers: Modifiers) -> impl Iterator<Item = (&'static str, &'static str)> {
    [
        (modifiers.super_key, "Super", SUPER),
        (modifiers.ctrl, "Ctrl", CTRL),
        (modifiers.alt, "Alt", ALT),
        (modifiers.shift, "Shift", SHIFT),
    ]
    .into_iter()
    .filter(|&(down, ..)| down)
    .map(|(_, word, mark)| (word, mark))
}

// The keys `KeycapView.glyphSymbols` draws as a mark on the Mac.
const KEY_MARKS: &[(&str, &str)] = &[
    ("enter", "zen-key-enter-symbolic"),
    ("escape", "zen-key-escape-symbolic"),
    ("tab", "zen-key-tab-symbolic"),
    ("up", "zen-key-up-symbolic"),
    ("down", "zen-key-down-symbolic"),
    ("left", "zen-key-left-symbolic"),
    ("right", "zen-key-right-symbolic"),
    ("home", "zen-key-home-symbolic"),
    ("end", "zen-key-end-symbolic"),
    ("page_up", "zen-key-page-up-symbolic"),
    ("page_down", "zen-key-page-down-symbolic"),
];

/// The pieces `chord` draws as: its modifiers in `held`'s order, then its key.
pub fn tokens(chord: &KeyChord) -> Vec<Token> {
    let mut tokens: Vec<Token> = held(chord.modifiers)
        .map(|(_, mark)| Token::Icon(mark))
        .collect();
    let mark = KEY_MARKS.iter().find(|(key, _)| *key == chord.key);
    tokens.push(match mark {
        Some(&(_, icon)) => Token::Icon(icon),
        None => Token::Text(key_text(&chord.key)),
    });
    tokens
}

pub(crate) fn key_text(key: &str) -> String {
    key.split('_')
        .map(|word| {
            let mut chars = word.chars();
            chars.next().map_or_else(String::new, |c| {
                c.to_uppercase().chain(chars).collect::<String>()
            })
        })
        .collect::<Vec<_>>()
        .join(" ")
}

/// A keycap for `chord`, named by its words for assistive technology.
pub fn keycap(chord: &KeyChord) -> gtk4::Box {
    let cap = gtk4::Box::new(gtk4::Orientation::Horizontal, Spacing::S4);
    cap.add_css_class("keycap");
    cap.set_valign(gtk4::Align::Center);
    cap.set_accessible_role(gtk4::AccessibleRole::Img);
    cap.update_property(&[gtk4::accessible::Property::Label(&chord_label(chord))]);
    for token in tokens(chord) {
        let piece: gtk4::Widget = match token {
            Token::Icon(icon) => gtk4::Image::from_icon_name(icon).upcast(),
            Token::Text(text) => gtk4::Label::new(Some(&text)).upcast(),
        };
        piece.set_valign(gtk4::Align::Center);
        cap.append(&piece);
    }
    cap
}

#[cfg(test)]
mod tests {
    use super::*;
    use zenterm_core::keymap::{Platform, parse_chord};

    fn tokens_of(spec: &str) -> Vec<Token> {
        tokens(&parse_chord(spec, Platform::Linux).unwrap())
    }

    #[test]
    fn modifiers_draw_as_marks_with_shift_last_and_the_name_reads_the_same() {
        assert_eq!(
            tokens_of("ctrl+alt+shift+super+k"),
            [
                Token::Icon(SUPER),
                Token::Icon(CTRL),
                Token::Icon(ALT),
                Token::Icon(SHIFT),
                Token::Text("K".into()),
            ]
        );
        assert_eq!(
            tokens_of("ctrl+shift+k"),
            [
                Token::Icon(CTRL),
                Token::Icon(SHIFT),
                Token::Text("K".into())
            ]
        );
        assert_eq!(
            tokens_of("alt+shift+1"),
            [
                Token::Icon(ALT),
                Token::Icon(SHIFT),
                Token::Text("1".into())
            ]
        );
        let name = |spec: &str| chord_label(&parse_chord(spec, Platform::Linux).unwrap());
        assert_eq!(name("shift+super+ctrl+alt+k"), "Super+Ctrl+Alt+Shift+K");
        assert_eq!(name("shift+alt+1"), "Alt+Shift+1");
    }

    #[test]
    fn a_named_key_draws_its_mark_and_any_other_key_its_name() {
        assert_eq!(
            tokens_of("shift+page_down"),
            [
                Token::Icon(SHIFT),
                Token::Icon("zen-key-page-down-symbolic")
            ]
        );
        assert_eq!(
            tokens_of("ctrl+return"),
            [Token::Icon(CTRL), Token::Icon("zen-key-enter-symbolic")]
        );
        assert_eq!(
            tokens_of("alt+1"),
            [Token::Icon(ALT), Token::Text("1".into())]
        );
        assert_eq!(tokens_of("f2"), [Token::Text("F2".into())]);
        assert_eq!(
            tokens_of("ctrl+backspace"),
            [Token::Icon(CTRL), Token::Text("Backspace".into())]
        );
    }
}
