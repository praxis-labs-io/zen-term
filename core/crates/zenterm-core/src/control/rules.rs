use crate::layout::document::{shown_name, single_line};

/// Control socket environment keys and filename validation.
pub struct ControlEndpoint;

impl ControlEndpoint {
    pub const ENVIRONMENT_KEY: &'static str = "ZEN_CONTROL_SOCK";
    pub const ASKPASS_TOKEN_KEY: &'static str = "ZEN_ASKPASS_TOKEN";
    pub const FILE_NAME_PREFIX: &'static str = "control.";
    pub const FILE_NAME_SUFFIX: &'static str = ".sock";

    pub fn is_socket_file_name(name: &str) -> bool {
        name.starts_with(Self::FILE_NAME_PREFIX)
            && name.ends_with(Self::FILE_NAME_SUFFIX)
            && name.len() > Self::FILE_NAME_PREFIX.len() + Self::FILE_NAME_SUFFIX.len()
    }
}

/// Single-line normalization for workspace, tab, pane, and page display names.
pub struct DisplayName;

impl DisplayName {
    pub fn single_line(text: &str) -> String {
        single_line(text)
    }

    pub fn shown(text: Option<&str>) -> Option<String> {
        shown_name(text)
    }
}

/// Canonical keys for agents with ZenTerm-specific rules.
pub struct AgentKey;

impl AgentKey {
    /// Maps a program or status name to its canonical key (`claude`, `codex`, `gemini`), or `None`.
    pub fn of(name: Option<&str>) -> Option<&'static str> {
        let lower = name?.to_lowercase();
        if lower.is_empty() {
            return None;
        }
        if lower.contains("claude") {
            return Some("claude");
        }
        if lower.contains("codex") {
            return Some("codex");
        }
        if matches!(lower.as_str(), "gemini" | "gemini cli" | "gemini-cli") {
            return Some("gemini");
        }
        None
    }

    /// Returns the canonical agent key when known, otherwise `reported`.
    pub fn listed(reported: &str) -> String {
        Self::of(Some(reported)).unwrap_or(reported).to_string()
    }
}

/// Task and draft-stash rules for `pane.send` messages.
pub struct PaneSendRules;

impl PaneSendRules {
    // Claude Code's chat:stash sets the prompt's text aside, and its next submit puts it back.
    const CLAUDE_STASH: &'static str = "ctrl+s";

    /// Returns whether the message starts a turn: submitted, non-empty, and not a slash command.
    pub fn starts_task(text: &str, enter: bool) -> bool {
        enter && !text.is_empty() && !Self::is_slash_command(text)
    }

    /// Returns whether `text` is a single-line slash command.
    pub fn is_slash_command(text: &str) -> bool {
        text.starts_with('/') && !text.chars().any(is_swift_newline)
    }

    /// Returns the server key name that stashes a draft before sending this task, or `None`.
    pub fn set_aside_key(text: &str, enter: bool, agent: Option<&str>) -> Option<&'static str> {
        if Self::starts_task(text, enter) && AgentKey::of(agent) == Some("claude") {
            Some(Self::CLAUDE_STASH)
        } else {
            None
        }
    }
}

fn is_swift_newline(ch: char) -> bool {
    matches!(
        ch,
        '\n' | '\r' | '\u{000B}' | '\u{000C}' | '\u{0085}' | '\u{2028}' | '\u{2029}'
    )
}

/// `<zen>` message wrapper for cross-pane sends.
pub struct ZenEnvelope;

impl ZenEnvelope {
    /// Wraps `text` as a message from pane `sender`, optionally named and carrying a reply command.
    pub fn wrap(text: &str, sender: i64, named: Option<&str>, include_reply: bool) -> String {
        let from = match named {
            Some(name) if !name.is_empty() => format!("{sender} {}", Self::escaped(name)),
            _ => sender.to_string(),
        };
        if include_reply {
            format!(
                "<zen from=\"{from}\" reply=\"zen pane send --pane {sender} --enter\">{text}</zen>"
            )
        } else {
            format!("<zen from=\"{from}\">{text}</zen>")
        }
    }

    /// Returns whether `text` contains a `<zen` or `</zen` tag in any ASCII case.
    pub fn carries_tag(text: &str) -> bool {
        let lower = text.to_ascii_lowercase();
        lower.contains("<zen") || lower.contains("</zen")
    }

    /// Escapes characters that would close an attribute or XML tag.
    pub fn escaped(name: &str) -> String {
        name.replace('&', "&amp;")
            .replace('"', "&quot;")
            .replace('<', "&lt;")
            .replace('>', "&gt;")
    }
}

/// Prose list formatting shared by refusal messages.
pub struct SpokenList;

impl SpokenList {
    pub fn joined(names: &[String]) -> String {
        match names {
            [] => String::new(),
            [only] => only.clone(),
            [prefix @ .., last] => format!("{} and {last}", prefix.join(", ")),
        }
    }

    pub fn counted(count: usize, noun: &str) -> String {
        if count == 1 {
            format!("1 {noun}")
        } else {
            format!("{count} {noun}s")
        }
    }
}
