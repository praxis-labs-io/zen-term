// Which pages a `zen` command from a pane may act on.

use super::{ControlCommand, ControlError, ControlErrorCode as Code, PaneAddress};
use std::collections::HashMap;

/// The commands that act on a page another pane may own.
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

/// Who opened a page.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct PageOwner {
    /// The agent whose website store it uses.
    pub agent: Option<String>,
    /// The pane that opened it.
    pub opener: Option<i64>,
}

/// What a calling pane needs to reach a page.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PageReach {
    pub caller: i64,
    /// The agent the caller runs under. None in an app that cannot tell an agent's pane from a shell's, which holds
    /// every pane to the pages opened at or below it.
    pub agent: Option<String>,
    /// The pane that started each open pane.
    pub parents: HashMap<i64, i64>,
}

/// Refuses `command` on a page unless the caller, or a pane below it, opened the page for the same agent.
pub fn page_reach_refusal(
    command: ControlCommand,
    owner: &PageOwner,
    reach: &PageReach,
) -> Option<ControlError> {
    if !PAGE_COMMANDS.contains(&command) {
        return None;
    }
    if reach.agent.is_none() || reach.agent == owner.agent {
        let mut seen = Vec::new();
        let mut at = owner.opener;
        while let Some(pane) = at.filter(|pane| !seen.contains(pane)) {
            if pane == reach.caller {
                return None;
            }
            seen.push(pane);
            at = reach.parents.get(&pane).copied();
        }
    }
    Some(ControlError::new(
        Code::NotFound,
        "You can use only pages you or your helpers opened.",
    ))
}

/// Refuses `command` from a pane whose terminal runs on another machine, which ZenTerm Server relays for any process
/// there, unless it opens a page or acts on one the pane opened.
pub fn relayed_refusal(
    command: ControlCommand,
    pane: Option<&PaneAddress>,
    opened_by_caller: bool,
) -> Option<ControlError> {
    let refused = |code: Code, message: String| Some(ControlError::new(code, message));
    if command == ControlCommand::PageOpen {
        pane?;
        return refused(
            Code::Refused,
            "From another machine, a page opens beside the pane that asks for it.".to_string(),
        );
    }
    if !PAGE_COMMANDS.contains(&command) {
        return refused(
            Code::Refused,
            "From another machine, zen reaches only the pages its pane opened: open, navigate, read, eval, console, \
             wait, snapshot, resize and close."
                .to_string(),
        );
    }
    let named = match pane {
        Some(_) if opened_by_caller => return None,
        Some(PaneAddress::Token(token)) => format!("Pane {token}"),
        Some(PaneAddress::Name(name)) => format!("Pane {name}"),
        None => "This pane".to_string(),
    };
    refused(
        Code::NotFound,
        format!("{named} is not a page this pane opened."),
    )
}
