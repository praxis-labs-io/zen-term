//! The notices an app shows in its window: which is in front, which counts down, which repeat is refused, the card a
//! tab shows for its agent, when the desktop hears of it, which commands it refuses, and the words.

mod agents;
mod commands;
mod pile;
#[cfg(test)]
mod tests;
mod words;

pub use agents::{
    NoticeAgentMessage, NoticeCardCause, NoticeCardPlace, NoticeCommandEnd, notice_agent_message,
    notice_card_dismissal, notice_card_tail, notice_card_title, notice_command_end,
    notice_reaches_desktop,
};
pub use commands::{OverFloat, command_over_float, focus_mode_verb, notice_focus_mode_blocks};
pub use pile::{
    NoticePile, NoticePileChange, NoticePileView, PiledNotice, notice_pile_changed,
    notice_pile_counting, notice_pile_view,
};
pub use words::{
    NoticeRearrangeRefusal, notice_float_open, notice_focus_mode_unavailable, notice_font_size,
    notice_no_pane, notice_nothing_waiting, notice_rearrange_refused, notice_sidebar_hint,
    notice_terminal_failed,
};

// A held shortcut repeats, and each repeat would stack another notice.
const REPEAT_SECONDS: f64 = 3.0;

/// How bad a notice's news is, which picks its icon and its color.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum NoticeVariant {
    Info,
    Positive,
    Warning,
    Destructive,
}

/// A notice's words.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Notice {
    pub variant: NoticeVariant,
    pub title: String,
    pub message: String,
}

/// Returns whether a notice `seconds` after the last one is a repeat to refuse. `same` is whether both have one cause.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn notice_repeats(same: bool, seconds: f64) -> bool {
    same && seconds < REPEAT_SECONDS
}
