//! The settings that hold a list: toolbar buttons, favorite commands and agent programs.

use std::collections::HashSet;

use super::accepted::{ToolbarButton, Words};
use crate::characters::{is_whitespace, lowercased, pieces, pieces_where};
use crate::config_text::trim_inline_space;
use crate::keymap::{KeyAction, command_action};
use crate::tool_float::slug;

/// Buttons ZenTerm no longer has. A line that hides one already holds, so it reports nothing.
const RETIRED_BUTTONS: [&str; 4] = ["diff-viewer", "split-h", "split-v", "focus-mode"];

/// The buttons `value` hides, and each entry that names none.
pub(super) fn toolbar_buttons(value: &str) -> (HashSet<ToolbarButton>, Vec<String>) {
    let mut hidden = HashSet::new();
    let mut unknown = Vec::new();
    for piece in pieces(value, ",") {
        let name = lowercased(trim_inline_space(piece));
        match ToolbarButton::named(&name) {
            Some(button) => {
                hidden.insert(button);
            }
            None if name.is_empty() || RETIRED_BUTTONS.contains(&name.as_str()) => {}
            None => unknown.push(name),
        }
    }
    (hidden, unknown)
}

/// The commands a `favorite-commands` value names, once each in file order. `composed` is `value` in Unicode's
/// composed form: two spellings of one float's id are one favorite, kept as first written.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn favorite_commands(value: &str, composed: &str) -> Vec<KeyAction> {
    favorites(value, composed).0
}

/// The favorites `value` names, and each entry the palette can't list.
pub(super) fn favorites(value: &str, composed: &str) -> (Vec<KeyAction>, Vec<String>) {
    let mut favorites = Vec::new();
    let mut unlisted = Vec::new();
    let mut seen: Vec<KeyAction> = Vec::new();
    for (piece, composed) in pieces(value, ",").zip(pieces(composed, ",")) {
        let token = trim_inline_space(piece);
        if token.is_empty() {
            continue;
        }
        let Some(command) = command_action(token).filter(can_list) else {
            unlisted.push(token.to_string());
            continue;
        };
        let identity =
            command_action(trim_inline_space(composed)).unwrap_or_else(|| command.clone());
        if !seen.contains(&identity) {
            seen.push(identity);
            favorites.push(command);
        }
    }
    (favorites, unlisted)
}

// A float's id is a slug, so any other spelling names no float.
fn can_list(command: &KeyAction) -> bool {
    match command {
        KeyAction::ToggleFloat(id) => slug(id) == *id,
        _ => command.surfaces().palette,
    }
}

/// A program a config counts as an agent, as written and in Unicode's composed form.
pub(super) struct Agent {
    name: String,
    composed: String,
}

impl Agent {
    /// Reads one path or name; None when it names a folder.
    fn at(path: &str, composed: &str) -> Option<Self> {
        Some(Self {
            name: lowercased(program(path)?),
            composed: lowercased(program(composed)?),
        })
    }

    /// The agents of an `agents` value, which commas or spaces separate.
    pub fn listed(value: &str, composed: &str) -> Vec<Self> {
        let separates = |cluster: &str| cluster == "," || is_whitespace(cluster);
        pieces_where(value, separates)
            .zip(pieces_where(composed, separates))
            .filter_map(|(path, composed)| Self::at(path, composed))
            .collect()
    }

    /// The agent a command line starts.
    pub fn launched_by(command: &str, composed: &str) -> Option<Self> {
        Self::at(
            pieces_where(command, is_whitespace).next()?,
            pieces_where(composed, is_whitespace).next()?,
        )
    }

    /// Each agent once, by its composed name.
    pub fn names(agents: impl Iterator<Item = Self>) -> Vec<String> {
        let mut seen: Vec<String> = Vec::new();
        let mut names = Vec::new();
        for agent in agents {
            if !seen.contains(&agent.composed) {
                seen.push(agent.composed);
                names.push(agent.name);
            }
        }
        names
    }
}

/// The arguments a value holds, split at whitespace.
pub(super) fn words(value: &str) -> Vec<String> {
    pieces_where(value, is_whitespace)
        .map(str::to_string)
        .collect()
}

// The last part of a path: `/` for the root. `.` and `..` name a folder, never a program.
fn program(path: &str) -> Option<&str> {
    match path.split('/').rfind(|part| !part.is_empty()) {
        None => Some("/"),
        Some("." | "..") => None,
        Some(name) => Some(name),
    }
}
