mod page_place;
#[cfg(test)]
mod page_place_tests;
mod page_reach;
mod request;
mod response;
mod rules;
mod target;
mod target_ffi;
#[cfg(test)]
mod target_tests;
mod wire;

#[cfg(test)]
mod tests;

pub use page_place::{
    PageContainer, PagePlaceRefusal, PageReplacementFacts, page_open_args_refusal,
    page_open_refusal, page_replacement_refusal,
};
pub use page_reach::{PAGE_COMMANDS, PageOwner, PageReach, page_reach_refusal, relayed_refusal};
pub use request::{
    ControlAddress, ControlArgs, ControlCaller, ControlCommand, ControlRequest,
    ControlRequestRejection, PageNavigation, PageViewport, PaneAddress, PaneArrangement,
    PaneDirection, PaneExtent, PaneKey, PaneReadSince, PaneSide, WaitChildren,
};
pub use response::{
    AgentNeed, AgentState, AgentStatus, AskpassAnswer, AskpassResult, BoundsSpace, ControlError,
    ControlErrorCode, ControlErrorDetails, ControlResponse, Drawer, FirstTask, FirstTaskReason,
    HelloResult, ListAgent, ListPane, ListProcess, ListResult, ListTab, ListWindow, ListWorkspace,
    ListWorktree, NoPayload, PageConsoleEntry, PageConsoleKind, PageConsoleResult, PageDownload,
    PageDownloadState, PageEvalResult, PageLink, PageOverflow, PageResizeResult, PageResult,
    PaneBoundsResult, PaneLayoutResult, PaneResult, PaneRunResult, PaneSendResult, PaneText,
    SnapshotCapture, SnapshotResult, TabMoveEntry, TabMoveResult, ViewResult, ViewServer, ViewTab,
    ViewWindow, ViewWorkspace, WaitChild, WaitReason, WaitResult, WireBounds, WireSize,
    WorkspaceMoveEntry, WorkspaceMoveResult, WorkspaceResult, WorktreeCarry, WorktreeEntry,
    WorktreeListResult, WorktreeResult, WorktreeSkipped,
};
pub use rules::{AgentKey, ControlEndpoint, DisplayName, PaneSendRules, SpokenList, ZenEnvelope};
pub use target::{
    TargetPane, TargetTab, TargetWorkspace, page_target, page_target_refusal, pane_target,
    tab_target, unnamed_close_refusal, workspace_target,
};
pub use target_ffi::{
    ControlTarget, TargetRefusal, control_page_reach_refusal, control_page_target,
    control_page_target_refusal, control_pane_target, control_relayed_refusal, control_tab_target,
    control_unnamed_close_refusal, control_workspace_target,
};
pub use wire::{ControlCoreError, ControlWire};

/// Result of decoding one control request line across FFI.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ControlRequestDecodeOutcome {
    Decoded {
        canonical_json: Vec<u8>,
    },
    Rejected {
        id: Option<i64>,
        error_code: String,
        message: String,
    },
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn control_wire_version() -> i64 {
    ControlWire::VERSION
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn control_wire_sets_own_deadline(cmd: String) -> bool {
    ControlCommand::from_wire_name(&cmd).is_some_and(ControlWire::sets_own_deadline)
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn control_wire_answer_wait(cmd: String) -> i64 {
    ControlCommand::from_wire_name(&cmd)
        .map(ControlWire::answer_wait)
        .unwrap_or(ControlWire::LONGEST_REPLY_WAIT)
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn control_wire_canonical_line(json: Vec<u8>) -> Result<Vec<u8>, ControlCoreError> {
    ControlWire::canonical_line(&json)
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn control_ok_response_line(
    id: Option<i64>,
    result_json: Vec<u8>,
) -> Result<Vec<u8>, ControlCoreError> {
    let result = wire::deserialize_value(&result_json)?;
    ControlWire::line(&ControlResponse::ok(id, result))
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn control_error_response_line(
    id: Option<i64>,
    error_json: Vec<u8>,
) -> Result<Vec<u8>, ControlCoreError> {
    let error: ControlError =
        serde_json::from_slice(&error_json).map_err(|err| ControlCoreError::InvalidJson {
            message: err.to_string(),
        })?;
    error.response_line(id)
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn control_request_decode(line: Vec<u8>) -> ControlRequestDecodeOutcome {
    match ControlRequest::decode(&line) {
        Ok(request) => match serde_json::to_vec(&request) {
            Ok(canonical_json) => ControlRequestDecodeOutcome::Decoded { canonical_json },
            Err(err) => ControlRequestDecodeOutcome::Rejected {
                id: Some(request.id),
                error_code: ControlErrorCode::BadRequest.wire_name().to_string(),
                message: err.to_string(),
            },
        },
        Err(rejection) => ControlRequestDecodeOutcome::Rejected {
            id: rejection.id,
            error_code: rejection.error.code.wire_name().to_string(),
            message: rejection.error.message,
        },
    }
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_send_starts_task(text: String, enter: bool) -> bool {
    PaneSendRules::starts_task(&text, enter)
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_send_is_slash_command(text: String) -> bool {
    PaneSendRules::is_slash_command(&text)
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_send_set_aside_key(text: String, enter: bool, agent: Option<String>) -> Option<String> {
    PaneSendRules::set_aside_key(&text, enter, agent.as_deref()).map(str::to_string)
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn agent_key_of(name: Option<String>) -> Option<String> {
    AgentKey::of(name.as_deref()).map(str::to_string)
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn agent_key_listed(reported: String) -> String {
    AgentKey::listed(&reported)
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn zen_envelope_wrap(
    text: String,
    sender: i64,
    named: Option<String>,
    include_reply: bool,
) -> String {
    ZenEnvelope::wrap(&text, sender, named.as_deref(), include_reply)
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn zen_envelope_carries_tag(text: String) -> bool {
    ZenEnvelope::carries_tag(&text)
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn zen_envelope_escaped(name: String) -> String {
    ZenEnvelope::escaped(&name)
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn display_name_single_line(text: String) -> String {
    DisplayName::single_line(&text)
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn display_name_shown(text: Option<String>) -> Option<String> {
    DisplayName::shown(text.as_deref())
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn control_endpoint_is_socket_file_name(name: String) -> bool {
    ControlEndpoint::is_socket_file_name(&name)
}
