// When a close from `zen` needs `force`, and what a tab does when its last tiled pane moves out.

use crate::control::SpokenList;

/// What a close ends, beyond what the caller named.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct CloseStakes {
    pub closes_window: bool,
    pub closes_other_windows: u32,
    pub is_running: bool,
}

/// Why closing `name` is refused without `force`, naming the work it stops. `None` when it stops nothing and closes no
/// window.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn close_refusal(name: String, stakes: CloseStakes, stopping: Vec<String>) -> Option<String> {
    let window = stakes.closes_window.then(|| "close the window".to_string());
    let others = match stakes.closes_other_windows {
        0 => None,
        1 => Some("close another window".to_string()),
        others => Some(format!("close {others} other windows")),
    };
    let work = stakes.is_running.then(|| stopped_work(stopping));
    let consequences: Vec<String> = [window, others, work].into_iter().flatten().collect();
    (!consequences.is_empty()).then(|| {
        format!(
            "Closing {name} would {}.",
            SpokenList::joined(&consequences)
        )
    })
}

/// `stop <names>`, or `stop what it is running` when nothing running has a name.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn stopped_work(names: Vec<String>) -> String {
    match names.is_empty() {
        true => "stop what it is running".to_string(),
        false => format!("stop {}", SpokenList::joined(&names)),
    }
}

/// What moving a tab's only tiled pane, with nothing swapped back, does to the tab it leaves.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LastPaneMove {
    KeepsTab,
    ClosesTab,
    Refused,
}

/// The pane lands before its tab would close, so a window that close would take stops nothing.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn last_pane_move(
    to_new_tab_beside: bool,
    stays_in_tab: bool,
    stakes: Option<CloseStakes>,
) -> LastPaneMove {
    let stops = stakes.is_some_and(|s| s.is_running || s.closes_other_windows > 0);
    match (stays_in_tab || stops, to_new_tab_beside) {
        (true, _) => LastPaneMove::KeepsTab,
        (false, true) => LastPaneMove::Refused,
        (false, false) => LastPaneMove::ClosesTab,
    }
}
