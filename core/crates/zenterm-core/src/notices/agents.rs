use super::NoticeVariant;
use crate::config::ToastDismissal;

const LONG_COMMAND_SECONDS: f64 = 10.0;
// A shell reports a signal's death as 128 plus its number. These two are someone stopping the program.
const STOPPED_CODES: [i64; 2] = [130, 143];

/// Why a tab's card shows.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum NoticeCardCause {
    Ask,
    TurnEnd,
    /// A long command ended, or a program that is not an agent sent a notification.
    Completed,
}

/// Where in its tab the terminal a card is about sits.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum NoticeCardPlace {
    Pane,
    RightDrawer,
    BottomDrawer,
    ToolFloat { title: String },
}

/// What an agent that sent no words of its own wants.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum NoticeAgentMessage {
    Approval,
    Answer,
    SignIn,
    Failed,
    TurnEnd,
}

/// How a command ended, for its card and for telling a crash from a stop.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct NoticeCommandEnd {
    pub message: String,
    pub variant: NoticeVariant,
    pub crashed: bool,
    /// It ran long enough for its end to be news.
    pub long: bool,
}

/// How the card for `cause` leaves, where `Off` is a notice that shows no card. None when the tab keeps its ask, which
/// a finished turn never replaces while the ask's card is up or off. `asking` is whether the tab's last notice is an
/// ask still unanswered, and `card_up` whether the tab shows a card.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn notice_card_dismissal(
    cause: NoticeCardCause,
    attention: ToastDismissal,
    completion: ToastDismissal,
    asking: bool,
    card_up: bool,
) -> Option<ToastDismissal> {
    match cause {
        NoticeCardCause::TurnEnd if asking && (card_up || attention == ToastDismissal::Off) => None,
        NoticeCardCause::Ask | NoticeCardCause::TurnEnd => Some(attention),
        NoticeCardCause::Completed => Some(completion),
    }
}

/// Returns whether the desktop hears of an agent that needs the person. `enabled` is `agent-notifications`.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn notice_reaches_desktop(app_active: bool, enabled: bool) -> bool {
    enabled && !app_active
}

/// A card's title: its tab, after the workspace when the window holds more than one.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn notice_card_title(tab: String, workspace: String, workspaces: u64) -> String {
    if workspaces > 1 {
        format!("{workspace}: {tab}")
    } else {
        tab
    }
}

/// What follows a card's title when its terminal is not one of the tab's panes.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn notice_card_tail(place: NoticeCardPlace) -> Option<String> {
    match place {
        NoticeCardPlace::Pane => None,
        NoticeCardPlace::RightDrawer => Some(": right drawer".into()),
        NoticeCardPlace::BottomDrawer => Some(": bottom drawer".into()),
        NoticeCardPlace::ToolFloat { title } => Some(format!(": {title}")),
    }
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn notice_agent_message(message: NoticeAgentMessage) -> String {
    match message {
        NoticeAgentMessage::Approval => "Waiting for your approval.",
        NoticeAgentMessage::Answer => "Waiting for your answer.",
        NoticeAgentMessage::SignIn => "Waiting for you to sign in.",
        NoticeAgentMessage::Failed => "Stopped with an error.",
        NoticeAgentMessage::TurnEnd => "Finished its turn.",
    }
    .into()
}

/// Reads a command that ran for `seconds`. `exit_code` is none when its shell did not say.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn notice_command_end(exit_code: Option<i64>, seconds: f64) -> NoticeCommandEnd {
    let ran = elapsed(seconds);
    let code = exit_code.unwrap_or(0);
    let stopped = STOPPED_CODES.contains(&code);
    NoticeCommandEnd {
        message: match code {
            0 => format!("Finished in {ran}."),
            _ if stopped => format!("Stopped after {ran}."),
            _ => format!("Exited {code} after {ran}."),
        },
        variant: if code == 0 {
            NoticeVariant::Positive
        } else {
            NoticeVariant::Warning
        },
        crashed: code != 0 && !stopped,
        long: seconds >= LONG_COMMAND_SECONDS,
    }
}

fn elapsed(seconds: f64) -> String {
    let whole = seconds.round().max(0.0) as u64;
    let (hours, minutes, seconds) = (whole / 3600, whole % 3600 / 60, whole % 60);
    match (hours, minutes) {
        (0, 0) => format!("{seconds}s"),
        (0, _) => format!("{minutes}m {seconds}s"),
        _ => format!("{hours}h {minutes}m {seconds}s"),
    }
}
