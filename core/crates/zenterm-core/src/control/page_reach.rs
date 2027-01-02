// Which pages a `zen` command from a pane may act on.

use super::{ControlCommand, ControlError, ControlErrorCode};

/// The commands that act on a page another pane may own, as the Mac's `RelayedCallerScope.pageCommands` lists them.
pub const PAGE_COMMANDS: &[ControlCommand] = &[
    ControlCommand::PageNavigate,
    ControlCommand::PageRead,
    ControlCommand::PageEval,
    ControlCommand::PageConsole,
    ControlCommand::PageWait,
    ControlCommand::PaneSnapshot,
    ControlCommand::PageResize,
    ControlCommand::PaneClose,
];

/// Refuses `command` from pane `caller` on a page `opener` opened, unless the caller opened it or is above the pane that
/// did. `parent_of` names the pane that opened a pane. An app that cannot tell an agent's pane from a shell's holds
/// every pane to this, in the Mac's words.
pub fn page_reach_refusal(
    command: ControlCommand,
    caller: i64,
    opener: Option<i64>,
    parent_of: impl Fn(i64) -> Option<i64>,
) -> Option<ControlError> {
    if !PAGE_COMMANDS.contains(&command) {
        return None;
    }
    let mut seen = Vec::new();
    let mut at = opener;
    while let Some(pane) = at.filter(|pane| !seen.contains(pane)) {
        if pane == caller {
            return None;
        }
        seen.push(pane);
        at = parent_of(pane);
    }
    Some(ControlError::new(
        ControlErrorCode::NotFound,
        "You can use only pages you or your helpers opened.",
    ))
}
