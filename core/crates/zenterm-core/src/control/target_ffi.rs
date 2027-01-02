// Target lookup and caller limits as Swift calls them, with commands by wire name and errors as code and message.

use super::{
    ControlCommand, ControlError, PageOwner, PageReach, PaneAddress, TargetPane, TargetTab,
    TargetWorkspace, page_reach_refusal, page_target, page_target_refusal, pane_target,
    relayed_refusal, tab_target, unnamed_close_refusal, workspace_target,
};

/// Why a target is refused.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TargetRefusal {
    /// The error code's wire name.
    pub code: String,
    pub message: String,
}

impl From<ControlError> for TargetRefusal {
    fn from(error: ControlError) -> Self {
        Self {
            code: error.code.wire_name().to_string(),
            message: error.message,
        }
    }
}

/// What an address names in the list a caller passed.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ControlTarget {
    Found { index: u32 },
    Refused { refusal: TargetRefusal },
}

impl From<Result<usize, ControlError>> for ControlTarget {
    fn from(found: Result<usize, ControlError>) -> Self {
        match found {
            Ok(at) => Self::Found { index: at as u32 },
            Err(error) => Self::Refused {
                refusal: error.into(),
            },
        }
    }
}

/// [`pane_target`] for Swift.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn control_pane_target(
    address: PaneAddress,
    panes: Vec<TargetPane>,
    only_callers: bool,
) -> ControlTarget {
    pane_target(&address, &panes, only_callers).into()
}

/// [`page_target`] for Swift.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn control_page_target(
    command: String,
    address: PaneAddress,
    panes: Vec<TargetPane>,
    reach: Option<PageReach>,
) -> Option<u32> {
    let command = ControlCommand::from_wire_name(&command)?;
    page_target(command, &address, &panes, reach.as_ref()).map(|at| at as u32)
}

/// [`page_target_refusal`] for Swift.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn control_page_target_refusal(
    command: String,
    address: PaneAddress,
    panes: Vec<TargetPane>,
    reach: Option<PageReach>,
    callers_machine: Option<String>,
) -> Option<TargetRefusal> {
    let command = ControlCommand::from_wire_name(&command)?;
    let machine = callers_machine.as_deref();
    page_target_refusal(command, &address, &panes, reach.as_ref(), machine).map(Into::into)
}

/// [`page_reach_refusal`] for Swift.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn control_page_reach_refusal(
    command: String,
    owner: PageOwner,
    reach: PageReach,
) -> Option<TargetRefusal> {
    let command = ControlCommand::from_wire_name(&command)?;
    page_reach_refusal(command, &owner, &reach).map(Into::into)
}

/// [`relayed_refusal`] for Swift.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn control_relayed_refusal(
    command: String,
    pane: Option<PaneAddress>,
    opened_by_caller: bool,
) -> Option<TargetRefusal> {
    let command = ControlCommand::from_wire_name(&command)?;
    relayed_refusal(command, pane.as_ref(), opened_by_caller).map(Into::into)
}

/// [`tab_target`] for Swift.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn control_tab_target(address: String, tabs: Vec<TargetTab>) -> ControlTarget {
    tab_target(&address, &tabs).into()
}

/// [`workspace_target`] for Swift.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn control_workspace_target(
    address: String,
    spelled: String,
    workspaces: Vec<TargetWorkspace>,
) -> ControlTarget {
    workspace_target(&address, &spelled, &workspaces).into()
}

/// [`unnamed_close_refusal`] for Swift.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn control_unnamed_close_refusal(
    command: String,
    names_target: bool,
    has_caller: bool,
) -> Option<TargetRefusal> {
    let command = ControlCommand::from_wire_name(&command)?;
    unnamed_close_refusal(command, names_target, has_caller).map(Into::into)
}
