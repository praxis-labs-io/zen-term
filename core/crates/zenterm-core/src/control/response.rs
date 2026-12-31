use std::collections::BTreeMap;
use std::fmt;

use serde::{Deserialize, Deserializer, Serialize, Serializer};
use uuid::Uuid;

use crate::control::wire::{ControlCoreError, ControlWire};
use crate::layout::document::{opt_base64, uppercase_uuid};

/// Error codes returned on the control wire when `ok` is false.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ControlErrorCode {
    BadRequest,
    UnknownCommand,
    UnsupportedVersion,
    NotFound,
    Ambiguous,
    Refused,
    Failed,
    NotShown,
}

impl ControlErrorCode {
    pub const ALL: &'static [Self] = &[
        Self::BadRequest,
        Self::UnknownCommand,
        Self::UnsupportedVersion,
        Self::NotFound,
        Self::Ambiguous,
        Self::Refused,
        Self::Failed,
        Self::NotShown,
    ];

    pub const fn wire_name(self) -> &'static str {
        match self {
            Self::BadRequest => "bad_request",
            Self::UnknownCommand => "unknown_command",
            Self::UnsupportedVersion => "unsupported_version",
            Self::NotFound => "not_found",
            Self::Ambiguous => "ambiguous",
            Self::Refused => "refused",
            Self::Failed => "failed",
            Self::NotShown => "not_shown",
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ControlError {
    pub code: ControlErrorCode,
    pub message: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub details: Option<Box<ControlErrorDetails>>,
}

impl ControlError {
    pub fn new(code: ControlErrorCode, message: impl Into<String>) -> Self {
        Self {
            code,
            message: message.into(),
            details: None,
        }
    }

    pub fn with_details(
        code: ControlErrorCode,
        message: impl Into<String>,
        details: ControlErrorDetails,
    ) -> Self {
        Self {
            code,
            message: message.into(),
            details: Some(Box::new(details)),
        }
    }

    pub fn response_line(&self, id: Option<i64>) -> Result<Vec<u8>, ControlCoreError> {
        ControlWire::line(&ControlResponse::<NoPayload>::error(id, self.clone()))
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ControlErrorDetails {
    pub panes: Vec<ListPane>,
    pub floats: Vec<String>,
    #[serde(rename = "closesWindow")]
    pub closes_window: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub files: Option<Vec<String>>,
    #[serde(
        rename = "lostCommits",
        default,
        skip_serializing_if = "Option::is_none"
    )]
    pub lost_commits: Option<i64>,
}

/// One control response line carrying either `result` or `error`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ControlResponse<T> {
    pub v: i64,
    pub id: Option<i64>,
    pub ok: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub result: Option<T>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub error: Option<ControlError>,
}

impl<T> ControlResponse<T> {
    pub fn ok(id: Option<i64>, result: T) -> Self {
        Self {
            v: ControlWire::VERSION,
            id,
            ok: true,
            result: Some(result),
            error: None,
        }
    }

    pub fn error(id: Option<i64>, error: ControlError) -> Self {
        Self {
            v: ControlWire::VERSION,
            id,
            ok: false,
            result: None,
            error: Some(error),
        }
    }
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct NoPayload {}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct HelloResult {
    pub app: String,
    #[serde(rename = "protocol")]
    pub protocol_version: i64,
}

impl HelloResult {
    pub fn new(app: impl Into<String>) -> Self {
        Self {
            app: app.into(),
            protocol_version: ControlWire::VERSION,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Drawer {
    Bottom,
    Right,
}

impl<'de> Deserialize<'de> for Drawer {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        match String::deserialize(deserializer)?.as_str() {
            "bottom" => Ok(Self::Bottom),
            "right" => Ok(Self::Right),
            other => Err(serde::de::Error::custom(format!("unknown drawer {other}"))),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum BoundsSpace {
    Window,
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct WireSize {
    pub width: f64,
    pub height: f64,
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct WireBounds {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ListProcess {
    pub pid: i32,
    pub program: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AgentState {
    Working,
    Waiting,
    Idle,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AgentStatus {
    Idle,
    Working,
    Done,
    Blocked,
    Error,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum AgentNeed {
    Permission,
    Question,
    Auth,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ListAgent {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub name: Option<String>,
    pub state: AgentState,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub status: Option<AgentStatus>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub kind: Option<AgentNeed>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub msg: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub title: Option<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum FirstTaskReason {
    NotReady,
    Blocked,
    NoStatus,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct FirstTask {
    pub sent: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub reason: Option<FirstTaskReason>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub kept: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub why: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub text: Option<String>,
}

impl FirstTask {
    pub fn delivered() -> Self {
        Self {
            sent: true,
            reason: None,
            kept: None,
            why: None,
            text: None,
        }
    }

    pub fn held(reason: FirstTaskReason) -> Self {
        Self {
            sent: false,
            reason: Some(reason),
            kept: None,
            why: None,
            text: None,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ListPane {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub token: Option<i64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub address: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub drawer: Option<Drawer>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub float: Option<bool>,
    pub title: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub cwd: Option<String>,
    pub busy: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub process: Option<ListProcess>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub agent: Option<ListAgent>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub name: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub parent: Option<i64>,
    #[serde(
        rename = "parent_address",
        default,
        skip_serializing_if = "Option::is_none"
    )]
    pub parent_address: Option<String>,
    #[serde(
        rename = "first_task",
        default,
        skip_serializing_if = "Option::is_none"
    )]
    pub first_task: Option<FirstTask>,
    #[serde(rename = "tab_named", default, skip_serializing_if = "Option::is_none")]
    pub tab_named: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub kind: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub url: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub file: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub bounds: Option<WireBounds>,
    #[serde(rename = "bounds_in", default, skip_serializing_if = "Option::is_none")]
    pub bounds_in: Option<BoundsSpace>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub canvas: Option<WireSize>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub viewport: Option<WireSize>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ListWorktree {
    pub name: String,
    pub parent: String,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ListTab {
    pub id: String,
    pub title: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub active: Option<bool>,
    pub panes: Vec<ListPane>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub size: Option<WireSize>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ListWorkspace {
    pub title: String,
    pub folder: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub machine: Option<String>,
    pub configured: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub worktree: Option<ListWorktree>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub active: Option<bool>,
    pub tabs: Vec<ListTab>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ListWindow {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub id: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub key: Option<bool>,
    pub workspaces: Vec<ListWorkspace>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ListResult {
    pub windows: Vec<ListWindow>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ViewServer {
    pub executable: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub session: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ViewTab {
    #[serde(with = "uppercase_uuid")]
    pub key: Uuid,
    pub id: String,
    pub title: String,
    pub active: bool,
    pub panes: Vec<ListPane>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub environment: Option<BTreeMap<String, String>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub size: Option<WireSize>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ViewWorkspace {
    #[serde(with = "uppercase_uuid")]
    pub key: Uuid,
    pub title: String,
    pub folder: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub machine: Option<String>,
    pub configured: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub worktree: Option<ListWorktree>,
    pub active: bool,
    pub tabs: Vec<ViewTab>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ViewWindow {
    pub id: String,
    pub key: bool,
    pub workspaces: Vec<ViewWorkspace>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ViewResult {
    pub windows: Vec<ViewWindow>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub server: Option<ViewServer>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PaneRunResult {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub pane: Option<i64>,
    pub address: String,
    #[serde(
        rename = "first_task",
        default,
        skip_serializing_if = "Option::is_none"
    )]
    pub first_task: Option<FirstTask>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub unshown: Option<bool>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct PaneResult {
    pub pane: i64,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct PaneBoundsResult {
    pub pane: i64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub address: Option<String>,
    pub bounds: WireBounds,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct PaneLayoutResult {
    pub tab: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub size: Option<WireSize>,
    pub panes: Vec<PaneBoundsResult>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct PaneSendResult {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub queued: Option<bool>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PaneText {
    pub text: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub truncated: Option<bool>,
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SnapshotCapture {
    #[default]
    Window,
    Page,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SnapshotResult {
    pub pane: i64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub address: Option<String>,
    pub path: String,
    #[serde(default)]
    pub capture: SnapshotCapture,
    pub width: i64,
    pub height: i64,
    pub scale: f64,
    #[serde(default, with = "opt_base64", skip_serializing_if = "Option::is_none")]
    pub png: Option<Vec<u8>>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PageLink {
    pub text: String,
    pub url: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PageDownloadState {
    InProgress,
    Done,
    Failed,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PageDownload {
    pub path: String,
    pub state: PageDownloadState,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct PageOverflow {
    pub document: i64,
    pub viewport: i64,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct PageResult {
    pub pane: i64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub url: Option<String>,
    pub title: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub status: Option<i64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub text: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub links: Option<Vec<PageLink>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub downloads: Option<Vec<PageDownload>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub overflow: Option<PageOverflow>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub bounds: Option<WireBounds>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub viewport: Option<WireSize>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct PageEvalResult {
    pub pane: i64,
    pub value: serde_json::Value,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub animated: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
}

#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PageConsoleKind {
    Warning,
    Error,
    Exception,
    Load,
}

#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PageConsoleEntry {
    pub seq: i64,
    pub kind: PageConsoleKind,
    pub text: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub source: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct PageConsoleResult {
    pub pane: i64,
    pub entries: Vec<PageConsoleEntry>,
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct PageResizeResult {
    pub pane: i64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub viewport: Option<WireSize>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum WaitReason {
    Stopped,
    Exited,
    Output,
    Message,
    Timeout,
    Url,
    Closed,
    NoChildren,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct WaitChild {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub reason: Option<WaitReason>,
    #[serde(rename = "exitCode", default, skip_serializing_if = "Option::is_none")]
    pub exit_code: Option<i64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub text: Option<String>,
    #[serde(
        rename = "outputFile",
        default,
        skip_serializing_if = "Option::is_none"
    )]
    pub output_file: Option<String>,
    #[serde(
        rename = "endedByUser",
        default,
        skip_serializing_if = "Option::is_none"
    )]
    pub ended_by_user: Option<String>,
    pub pane: ListPane,
    #[serde(skip)]
    pub closed_by_agent: bool,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct WaitResult {
    pub reason: WaitReason,
    #[serde(rename = "exitCode", default, skip_serializing_if = "Option::is_none")]
    pub exit_code: Option<i64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub text: Option<String>,
    #[serde(
        rename = "outputFile",
        default,
        skip_serializing_if = "Option::is_none"
    )]
    pub output_file: Option<String>,
    #[serde(
        rename = "endedByUser",
        default,
        skip_serializing_if = "Option::is_none"
    )]
    pub ended_by_user: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub pane: Option<ListPane>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub url: Option<String>,
    // Preserves explicit JSON `"value":null` distinct from an absent field.
    #[serde(
        default,
        deserialize_with = "deserialize_present_json_value",
        skip_serializing_if = "Option::is_none"
    )]
    pub value: Option<serde_json::Value>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub from: Option<String>,
    #[serde(rename = "fromName", default, skip_serializing_if = "Option::is_none")]
    pub from_name: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub children: Option<Vec<WaitChild>>,
    #[serde(
        rename = "timeoutCapped",
        default,
        skip_serializing_if = "Option::is_none"
    )]
    pub timeout_capped: Option<i64>,
}

fn deserialize_present_json_value<'de, D: Deserializer<'de>>(
    deserializer: D,
) -> Result<Option<serde_json::Value>, D::Error> {
    serde_json::Value::deserialize(deserializer).map(Some)
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct WorktreeSkipped {
    pub name: String,
    pub reason: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct WorktreeCarry {
    pub carried: Vec<String>,
    pub skipped: Vec<WorktreeSkipped>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct WorktreeResult {
    pub path: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub carry: Option<WorktreeCarry>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub window: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub workspace: Option<ListWorkspace>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct WorktreeEntry {
    pub path: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub branch: Option<String>,
    pub head: String,
    pub locked: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct WorktreeListResult {
    pub worktrees: Vec<WorktreeEntry>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct WorkspaceResult {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub window: Option<String>,
    pub workspace: ListWorkspace,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct WorkspaceMoveEntry {
    pub title: String,
    pub folder: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub worktree: Option<ListWorktree>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct WorkspaceMoveResult {
    pub window: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub machine: Option<String>,
    pub workspaces: Vec<WorkspaceMoveEntry>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct TabMoveEntry {
    pub id: String,
    pub title: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct TabMoveResult {
    pub window: String,
    pub workspace: String,
    pub folder: String,
    pub tabs: Vec<TabMoveEntry>,
}

/// Redacted SSH askpass answer encoded as a bare JSON string.
#[derive(Clone, PartialEq, Eq)]
pub struct AskpassAnswer {
    pub text: String,
}

impl AskpassAnswer {
    pub const REDACTED: &'static str = "<redacted>";

    pub fn new(text: impl Into<String>) -> Self {
        Self { text: text.into() }
    }
}

impl fmt::Debug for AskpassAnswer {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(Self::REDACTED)
    }
}

impl fmt::Display for AskpassAnswer {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(Self::REDACTED)
    }
}

impl Serialize for AskpassAnswer {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        serializer.serialize_str(&self.text)
    }
}

impl<'de> Deserialize<'de> for AskpassAnswer {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        String::deserialize(deserializer).map(Self::new)
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct AskpassResult {
    pub answer: AskpassAnswer,
}
