use super::{Notice, NoticeVariant};
use crate::panes::{Direction, PaneFloor};

/// Why a pane did not move, flip or resize.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum NoticeRearrangeRefusal {
    TooSmall,
    Drawer,
}

pub(super) fn info(title: impl Into<String>, message: impl Into<String>) -> Notice {
    Notice {
        variant: NoticeVariant::Info,
        title: title.into(),
        message: message.into(),
    }
}

/// A pane command ran while a float covers the panes. `pane` is whether the float holds a pane, not a tool.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn notice_float_open(pane: bool, name: Option<String>) -> Notice {
    let (title, unnamed) = if pane {
        ("Float Pane", "This float pane")
    } else {
        ("Tool Float", "This tool")
    };
    let name = name.unwrap_or_else(|| unnamed.into());
    info(
        title,
        format!("{name} is open. Close it to get back to your panes."),
    )
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn notice_focus_mode_unavailable() -> Notice {
    info(
        "Focus Mode",
        "Focus Mode needs a second pane or an open drawer.",
    )
}

/// The sidebar is where left would have gone, so a hidden one says how to show it. None when it has no shortcut.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn notice_sidebar_hint(
    direction: Direction,
    sidebar_shown: bool,
    chord: Option<String>,
) -> Option<String> {
    let chord = chord.filter(|_| direction == Direction::Left && !sidebar_shown)?;
    Some(format!("Press {chord} to show the sidebar."))
}

/// `title` is the focus command's own.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn notice_no_pane(title: String, direction: Direction, hint: Option<String>) -> Notice {
    let way = match direction {
        Direction::Left => "left",
        Direction::Right => "right",
        Direction::Up => "up",
        Direction::Down => "down",
    };
    let hint = hint.map(|hint| format!("\n{hint}")).unwrap_or_default();
    info(title, format!("No pane {way} to focus{hint}"))
}

/// `title` is the refused command's own.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn notice_rearrange_refused(title: String, refusal: NoticeRearrangeRefusal) -> Notice {
    info(
        title,
        match refusal {
            NoticeRearrangeRefusal::TooSmall => format!(
                "The panes don't fit that way.\nEach needs {} × {} pt.",
                PaneFloor::WIDTH,
                PaneFloor::HEIGHT
            ),
            NoticeRearrangeRefusal::Drawer => {
                "A drawer is not part of the layout.\nFocus a pane first.".into()
            }
        },
    )
}

/// A terminal did not start. `reopened` names the drawer or float that opening again retries, and a pane has none.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn notice_terminal_failed(reopened: Option<String>) -> Notice {
    Notice {
        variant: NoticeVariant::Warning,
        title: "Terminal Didn't Start".into(),
        message: match reopened {
            Some(name) => format!("{name} failed to launch. Open it again to retry."),
            None => "The terminal surface failed to launch.".into(),
        },
    }
}

/// No agent here can be jumped to. `elsewhere` is whether one waits in another window, and `offline` whether one waits
/// on a machine that is not connected.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn notice_nothing_waiting(elsewhere: bool, offline: bool) -> Notice {
    match (elsewhere, offline) {
        (true, _) => info(
            "Waiting in Another Window",
            "An agent is waiting in another window.",
        ),
        (false, true) => info("Waiting Agent Is Offline", "Its machine is not connected."),
        (false, false) => info(
            "Nothing Is Waiting",
            "No agent in this window is asking for you.\nThe sidebar lists the ones that are.",
        ),
    }
}

/// What the card says after a command changed the terminals' font size.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn notice_font_size(points: f64) -> String {
    format!("{points}pt")
}
