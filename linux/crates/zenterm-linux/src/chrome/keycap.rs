// A shortcut drawn as the Mac's `KeycapView`: a mark for each modifier and named key, the rest as text.

use super::palette::chord_label;
use gtk4::prelude::*;
use zenterm_core::{keymap::KeyChord, tokens::Spacing};

/// One piece of a keycap: a bundled icon, or text.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Token {
    Icon(&'static str),
    Text(String),
}

// `Chord.displayGlyph`'s order on the Mac: command, shift, option, control, then the key.
const SUPER: &str = "zen-command-symbolic";
const SHIFT: &str = "zen-key-shift-symbolic";
const ALT: &str = "zen-key-alt-symbolic";
const CTRL: &str = "zen-key-ctrl-symbolic";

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

/// The pieces `chord` draws as, in the Mac's order.
pub fn tokens(chord: &KeyChord) -> Vec<Token> {
    let m = chord.modifiers;
    let mut tokens: Vec<Token> = [
        (m.super_key, SUPER),
        (m.shift, SHIFT),
        (m.alt, ALT),
        (m.ctrl, CTRL),
    ]
    .into_iter()
    .filter(|&(held, _)| held)
    .map(|(_, icon)| Token::Icon(icon))
    .collect();
    let mark = KEY_MARKS.iter().find(|(key, _)| *key == chord.key);
    tokens.push(match mark {
        Some(&(_, icon)) => Token::Icon(icon),
        None => Token::Text(key_text(&chord.key)),
    });
    tokens
}

pub(super) fn key_text(key: &str) -> String {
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

    fn tokens_of(spec: &str) -> Vec<Token> {
        tokens(&KeyChord::parse(spec).unwrap())
    }

    #[test]
    fn modifiers_draw_as_marks_in_the_macs_order_and_the_key_follows() {
        assert_eq!(
            tokens_of("ctrl+alt+shift+super+k"),
            [
                Token::Icon(SUPER),
                Token::Icon(SHIFT),
                Token::Icon(ALT),
                Token::Icon(CTRL),
                Token::Text("K".into()),
            ]
        );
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
