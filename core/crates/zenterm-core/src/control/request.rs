use serde::{Deserialize, Deserializer, Serialize, Serializer};

use crate::control::response::{ControlError, ControlErrorCode, Drawer};
use crate::control::rules::DisplayName;
use crate::control::wire::ControlWire;

/// The `cmd` field of a control request.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub enum ControlCommand {
    #[serde(rename = "view")]
    View,
    #[serde(rename = "workspace.open")]
    WorkspaceOpen,
    #[serde(rename = "workspace.switch")]
    WorkspaceSwitch,
    #[serde(rename = "workspace.rename")]
    WorkspaceRename,
    #[serde(rename = "workspace.move")]
    WorkspaceMove,
    #[serde(rename = "workspace.close")]
    WorkspaceClose,
    #[serde(rename = "tab.select")]
    TabSelect,
    #[serde(rename = "tab.rename")]
    TabRename,
    #[serde(rename = "tab.move")]
    TabMove,
    #[serde(rename = "tab.close")]
    TabClose,
    #[serde(rename = "pane.can_split")]
    PaneCanSplit,
    #[serde(rename = "pane.drawer")]
    PaneDrawer,
    #[serde(rename = "pane.scratch")]
    PaneScratch,
    #[serde(rename = "pane.focus")]
    PaneFocus,
    #[serde(rename = "pane.close")]
    PaneClose,
    #[serde(rename = "pane.place")]
    PanePlace,
    #[serde(rename = "pane.snapshot")]
    PaneSnapshot,
    #[serde(rename = "pane.resize")]
    PaneResize,
    #[serde(rename = "pane.move")]
    PaneMove,
    #[serde(rename = "pane.arrange")]
    PaneArrange,
    #[serde(rename = "pane.dock")]
    PaneDock,
    #[serde(rename = "page.open")]
    PageOpen,
    #[serde(rename = "page.navigate")]
    PageNavigate,
    #[serde(rename = "page.read")]
    PageRead,
    #[serde(rename = "page.eval")]
    PageEval,
    #[serde(rename = "page.console")]
    PageConsole,
    #[serde(rename = "page.wait")]
    PageWait,
    #[serde(rename = "page.resize")]
    PageResize,
    #[serde(rename = "worktree.open")]
    WorktreeOpen,
    #[serde(rename = "worktree.close")]
    WorktreeClose,
    #[serde(rename = "action")]
    Action,
    #[serde(rename = "shortcut")]
    Shortcut,
    #[serde(rename = "ssh.askpass")]
    SshAskpass,
}

impl ControlCommand {
    pub const ALL: &'static [Self] = &[
        Self::View,
        Self::WorkspaceOpen,
        Self::WorkspaceSwitch,
        Self::WorkspaceRename,
        Self::WorkspaceMove,
        Self::WorkspaceClose,
        Self::TabSelect,
        Self::TabRename,
        Self::TabMove,
        Self::TabClose,
        Self::PaneCanSplit,
        Self::PaneDrawer,
        Self::PaneScratch,
        Self::PaneFocus,
        Self::PaneClose,
        Self::PanePlace,
        Self::PaneSnapshot,
        Self::PaneResize,
        Self::PaneMove,
        Self::PaneArrange,
        Self::PaneDock,
        Self::PageOpen,
        Self::PageNavigate,
        Self::PageRead,
        Self::PageEval,
        Self::PageConsole,
        Self::PageWait,
        Self::PageResize,
        Self::WorktreeOpen,
        Self::WorktreeClose,
        Self::Action,
        Self::Shortcut,
        Self::SshAskpass,
    ];

    pub const fn wire_name(self) -> &'static str {
        match self {
            Self::View => "view",
            Self::WorkspaceOpen => "workspace.open",
            Self::WorkspaceSwitch => "workspace.switch",
            Self::WorkspaceRename => "workspace.rename",
            Self::WorkspaceMove => "workspace.move",
            Self::WorkspaceClose => "workspace.close",
            Self::TabSelect => "tab.select",
            Self::TabRename => "tab.rename",
            Self::TabMove => "tab.move",
            Self::TabClose => "tab.close",
            Self::PaneCanSplit => "pane.can_split",
            Self::PaneDrawer => "pane.drawer",
            Self::PaneScratch => "pane.scratch",
            Self::PaneFocus => "pane.focus",
            Self::PaneClose => "pane.close",
            Self::PanePlace => "pane.place",
            Self::PaneSnapshot => "pane.snapshot",
            Self::PaneResize => "pane.resize",
            Self::PaneMove => "pane.move",
            Self::PaneArrange => "pane.arrange",
            Self::PaneDock => "pane.dock",
            Self::PageOpen => "page.open",
            Self::PageNavigate => "page.navigate",
            Self::PageRead => "page.read",
            Self::PageEval => "page.eval",
            Self::PageConsole => "page.console",
            Self::PageWait => "page.wait",
            Self::PageResize => "page.resize",
            Self::WorktreeOpen => "worktree.open",
            Self::WorktreeClose => "worktree.close",
            Self::Action => "action",
            Self::Shortcut => "shortcut",
            Self::SshAskpass => "ssh.askpass",
        }
    }

    pub fn from_wire_name(name: &str) -> Option<Self> {
        Self::ALL
            .iter()
            .copied()
            .find(|cmd| cmd.wire_name() == name)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum PaneDirection {
    Right,
    Down,
}

impl<'de> Deserialize<'de> for PaneDirection {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        match String::deserialize(deserializer)?.as_str() {
            "right" => Ok(Self::Right),
            "down" => Ok(Self::Down),
            other => Err(serde::de::Error::custom(format!(
                "unknown direction {other}"
            ))),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum PaneSide {
    Left,
    Right,
    Up,
    Down,
}

impl<'de> Deserialize<'de> for PaneSide {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        match String::deserialize(deserializer)?.as_str() {
            "left" => Ok(Self::Left),
            "right" => Ok(Self::Right),
            "up" => Ok(Self::Up),
            "down" => Ok(Self::Down),
            other => Err(serde::de::Error::custom(format!("unknown side {other}"))),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum PaneArrangement {
    FlipVertical,
    FlipHorizontal,
    Equalize,
    EqualizeAll,
}

impl<'de> Deserialize<'de> for PaneArrangement {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        match String::deserialize(deserializer)?.as_str() {
            "flip_vertical" => Ok(Self::FlipVertical),
            "flip_horizontal" => Ok(Self::FlipHorizontal),
            "equalize" => Ok(Self::Equalize),
            "equalize_all" => Ok(Self::EqualizeAll),
            other => Err(serde::de::Error::custom(format!(
                "unknown arrangement {other}"
            ))),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum PaneReadSince {
    Task,
}

impl<'de> Deserialize<'de> for PaneReadSince {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        match String::deserialize(deserializer)?.as_str() {
            "task" => Ok(Self::Task),
            other => Err(serde::de::Error::custom(format!("unknown since {other}"))),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum PageNavigation {
    Back,
    Forward,
    Reload,
}

impl<'de> Deserialize<'de> for PageNavigation {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        match String::deserialize(deserializer)?.as_str() {
            "back" => Ok(Self::Back),
            "forward" => Ok(Self::Forward),
            "reload" => Ok(Self::Reload),
            other => Err(serde::de::Error::custom(format!(
                "unknown navigation {other}"
            ))),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum WaitChildren {
    Any,
    All,
}

/// Pane size on one axis: a fraction in `(0, 1]` as a JSON number, or points as `"<n>pt"`.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum PaneExtent {
    Fraction(f64),
    Points(f64),
}

impl PaneExtent {
    pub fn parse(text: &str) -> Option<Self> {
        let trimmed = text.trim();
        if let Some(prefix) = trimmed.strip_suffix("pt") {
            let points: f64 = prefix.parse().ok()?;
            if points.is_finite() {
                Some(Self::Points(points))
            } else {
                None
            }
        } else {
            let fraction: f64 = trimmed.parse().ok()?;
            if fraction.is_finite() {
                Some(Self::Fraction(fraction))
            } else {
                None
            }
        }
    }

    pub fn is_valid(self) -> bool {
        match self {
            Self::Fraction(fraction) => fraction > 0.0 && fraction <= 1.0,
            Self::Points(points) => points > 0.0,
        }
    }

    fn trimmed_points(points: f64) -> String {
        if points.round() == points && points.abs() < 1e15 {
            format!("{}", points as i64)
        } else {
            points.to_string()
        }
    }
}

impl Serialize for PaneExtent {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        match *self {
            Self::Fraction(fraction) => serializer.serialize_f64(fraction),
            Self::Points(points) => {
                serializer.serialize_str(&format!("{}pt", Self::trimmed_points(points)))
            }
        }
    }
}

impl<'de> Deserialize<'de> for PaneExtent {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        let value = serde_json::Value::deserialize(deserializer)?;
        match value {
            serde_json::Value::Number(num) => num
                .as_f64()
                .filter(|v| v.is_finite())
                .map(Self::Fraction)
                .ok_or_else(|| serde::de::Error::custom("invalid fraction")),
            serde_json::Value::String(text) => {
                if !text.ends_with("pt") {
                    return Err(serde::de::Error::custom(
                        "A size is a fraction such as 0.25, or points such as \"440pt\".",
                    ));
                }
                Self::parse(&text).ok_or_else(|| {
                    serde::de::Error::custom(
                        "A size is a fraction such as 0.25, or points such as \"440pt\".",
                    )
                })
            }
            _ => Err(serde::de::Error::custom(
                "A size is a fraction such as 0.25, or points such as \"440pt\".",
            )),
        }
    }
}

/// Page layout viewport: `"<width>x<height>"` or `"fill"`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum PageViewport {
    Size { width: i64, height: i64 },
    Fill,
}

impl PageViewport {
    pub const LONGEST_SIDE: i64 = 8192;

    pub fn parse(text: &str) -> Option<Self> {
        if text == "fill" {
            return Some(Self::Fill);
        }
        let mut parts = text.split('x');
        let w_str = parts.next()?;
        let h_str = parts.next()?;
        if parts.next().is_some() {
            return None;
        }
        let width: i64 = w_str.parse().ok()?;
        let height: i64 = h_str.parse().ok()?;
        if !(1..=Self::LONGEST_SIDE).contains(&width) || !(1..=Self::LONGEST_SIDE).contains(&height)
        {
            return None;
        }
        let parsed = Self::Size { width, height };
        if parsed.text() == text {
            Some(parsed)
        } else {
            None
        }
    }

    pub fn text(self) -> String {
        match self {
            Self::Size { width, height } => format!("{width}x{height}"),
            Self::Fill => "fill".to_string(),
        }
    }
}

impl Serialize for PageViewport {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        serializer.serialize_str(&self.text())
    }
}

impl<'de> Deserialize<'de> for PageViewport {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        let text = String::deserialize(deserializer)?;
        Self::parse(&text).ok_or_else(|| {
            serde::de::Error::custom(
                "A viewport is two whole numbers joined by x, such as \"390x844\", or \"fill\".",
            )
        })
    }
}

/// Pane address carried on the wire: an integer token or a single-line pane name.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub enum PaneAddress {
    Token(i64),
    Name(String),
}

impl PaneAddress {
    pub fn parse(text: &str) -> Self {
        if !text.is_empty()
            && text.bytes().all(|b| b.is_ascii_digit())
            && let Ok(token) = text.parse::<i64>()
        {
            Self::Token(token)
        } else {
            Self::Name(DisplayName::single_line(text))
        }
    }

    pub fn is_valid_name(name: &str) -> bool {
        let Some(shown) = DisplayName::shown(Some(name)) else {
            return false;
        };
        Self::parse(&shown) == Self::Name(shown)
    }
}

impl Serialize for PaneAddress {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        match self {
            Self::Token(token) => serializer.serialize_i64(*token),
            Self::Name(name) => serializer.serialize_str(name),
        }
    }
}

impl<'de> Deserialize<'de> for PaneAddress {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        let value = serde_json::Value::deserialize(deserializer)?;
        match value {
            serde_json::Value::Number(num) => num
                .as_i64()
                .map(Self::Token)
                .ok_or_else(|| serde::de::Error::custom("pane token must be an integer")),
            serde_json::Value::String(text) => Ok(Self::parse(&text)),
            _ => Err(serde::de::Error::custom(
                "pane address must be an integer or string",
            )),
        }
    }
}

/// Window and tab address helpers (`w<window>`, `w<window>.t<tab>`).
pub struct ControlAddress;

impl ControlAddress {
    pub fn window(window: i64) -> String {
        format!("w{window}")
    }

    pub fn tab(window: i64, tab: i64) -> String {
        format!("w{window}.t{tab}")
    }

    pub fn parse_tab(address: &str) -> Option<(i64, i64)> {
        let mut parts = address.split('.');
        let w = parts.next()?.strip_prefix('w')?;
        let t = parts.next()?.strip_prefix('t')?;
        if parts.next().is_some() {
            return None;
        }
        Some((w.parse().ok()?, t.parse().ok()?))
    }
}

/// Key names accepted by `pane.keys`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum PaneKey {
    Enter,
    Escape,
    Tab,
    ShiftTab,
    Backspace,
    Space,
    Up,
    Down,
    Left,
    Right,
    Home,
    End,
    PageUp,
    PageDown,
    Control(char),
}

impl PaneKey {
    const NAMED: &'static [(&'static str, Self)] = &[
        ("enter", Self::Enter),
        ("escape", Self::Escape),
        ("tab", Self::Tab),
        ("shift-tab", Self::ShiftTab),
        ("backspace", Self::Backspace),
        ("space", Self::Space),
        ("up", Self::Up),
        ("down", Self::Down),
        ("left", Self::Left),
        ("right", Self::Right),
        ("home", Self::Home),
        ("end", Self::End),
        ("pageup", Self::PageUp),
        ("pagedown", Self::PageDown),
    ];

    pub fn parse(name: &str) -> Option<Self> {
        if let Some(&(_, key)) = Self::NAMED.iter().find(|&&(wire, _)| wire == name) {
            return Some(key);
        }
        let rest = name.strip_prefix("ctrl-")?;
        let mut chars = rest.chars();
        let ch = chars.next()?;
        if chars.next().is_none() && ch.is_ascii_lowercase() {
            Some(Self::Control(ch))
        } else {
            None
        }
    }

    pub fn name(self) -> String {
        if let Self::Control(ch) = self {
            return format!("ctrl-{ch}");
        }
        Self::NAMED
            .iter()
            .find(|&&(_, key)| key == self)
            .map(|&(wire, _)| wire.to_string())
            .unwrap_or_default()
    }

    pub fn server_name(self) -> String {
        self.name().replace('-', "+")
    }
}

/// Caller metadata attached to a control request.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct ControlCaller {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub pane: Option<i64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub cwd: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub terminal: Option<String>,
}

/// Request arguments object; commands read the fields they take and ignore unknown fields.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct ControlArgs {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub workspace: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub path: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub tab: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub title: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub focus: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub force: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub pane: Option<PaneAddress>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub dir: Option<PaneDirection>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub text: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub enter: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub keys: Option<Vec<String>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub lines: Option<i64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub since: Option<PaneReadSince>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub name: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub token: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub prompt: Option<String>,
    #[serde(rename = "ssh_pid", default, skip_serializing_if = "Option::is_none")]
    pub ssh_pid: Option<i64>,
    #[serde(rename = "dry_run", default, skip_serializing_if = "Option::is_none")]
    pub dry_run: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub address: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub navigation: Option<PageNavigation>,
    #[serde(rename = "new_tab", default, skip_serializing_if = "Option::is_none")]
    pub new_tab: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub links: Option<bool>,
    #[serde(rename = "wait_for", default, skip_serializing_if = "Option::is_none")]
    pub wait_for: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub script: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub animate: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub after: Option<i64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub width: Option<PaneExtent>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub height: Option<PaneExtent>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub float: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub url: Option<String>,
    #[serde(
        rename = "exact_path",
        default,
        skip_serializing_if = "Option::is_none"
    )]
    pub exact_path: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub timeout: Option<i64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub edge: Option<Drawer>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub drawer: Option<Drawer>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub cwd: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub command: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub step: Option<i64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub toward: Option<PaneSide>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub arrangement: Option<PaneArrangement>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub scratch: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub beside: Option<PaneAddress>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub side: Option<PaneSide>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub between: Option<Vec<PaneAddress>>,
    #[serde(
        rename = "layout_edge",
        default,
        skip_serializing_if = "Option::is_none"
    )]
    pub layout_edge: Option<PaneSide>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub swap: Option<PaneAddress>,
    #[serde(
        rename = "outlive_parent",
        default,
        skip_serializing_if = "Option::is_none"
    )]
    pub outlive_parent: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub viewport: Option<PageViewport>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub selector: Option<String>,
}

/// Decoded control socket request.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct ControlRequest {
    pub v: i64,
    pub id: i64,
    pub cmd: ControlCommand,
    pub args: ControlArgs,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub caller: Option<ControlCaller>,
}

/// Rejection produced when a line is not a valid control request.
#[derive(Debug, Clone, PartialEq)]
pub struct ControlRequestRejection {
    pub id: Option<i64>,
    pub error: ControlError,
}

impl ControlRequest {
    pub fn new(
        id: i64,
        cmd: ControlCommand,
        args: ControlArgs,
        caller: Option<ControlCaller>,
    ) -> Self {
        Self {
            v: ControlWire::VERSION,
            id,
            cmd,
            args,
            caller,
        }
    }

    /// Decodes one request line, with or without a trailing newline.
    pub fn decode(line: &[u8]) -> Result<Self, ControlRequestRejection> {
        let Ok(value) = crate::control::wire::deserialize_value(line) else {
            return Err(ControlRequestRejection {
                id: None,
                error: ControlError::new(
                    ControlErrorCode::BadRequest,
                    "The request is not a JSON object.",
                ),
            });
        };
        let Some(object) = value.as_object() else {
            return Err(ControlRequestRejection {
                id: None,
                error: ControlError::new(
                    ControlErrorCode::BadRequest,
                    "The request is not a JSON object.",
                ),
            });
        };
        let id = object.get("id").and_then(|v| v.as_i64());
        let reject = |code: ControlErrorCode, message: String| {
            Err(ControlRequestRejection {
                id,
                error: ControlError::new(code, message),
            })
        };
        let Some(v) = object
            .get("v")
            .and_then(|val| val.as_i64())
            .filter(|&val| val >= 1)
        else {
            return reject(
                ControlErrorCode::BadRequest,
                "The request has no valid v.".to_string(),
            );
        };
        if v > ControlWire::VERSION {
            return reject(
                ControlErrorCode::UnsupportedVersion,
                format!(
                    "This ZenTerm speaks protocol version {}, not {v}.",
                    ControlWire::VERSION
                ),
            );
        }
        let Some(id_value) = id else {
            return reject(
                ControlErrorCode::BadRequest,
                "The request has no integer id.".to_string(),
            );
        };
        let Some(name) = object.get("cmd").and_then(|val| val.as_str()) else {
            return reject(
                ControlErrorCode::BadRequest,
                "The request has no cmd.".to_string(),
            );
        };
        let Some(cmd) = ControlCommand::from_wire_name(name) else {
            return reject(
                ControlErrorCode::UnknownCommand,
                format!("There is no command named {name}."),
            );
        };
        let args = match object.get("args") {
            None | Some(serde_json::Value::Null) => ControlArgs::default(),
            Some(args_val) => {
                if !args_val.is_object() {
                    return reject(
                        ControlErrorCode::BadRequest,
                        format!("The request's args are not an object of the fields {name} takes."),
                    );
                }
                match serde_json::from_value::<ControlArgs>(args_val.clone()) {
                    Ok(parsed) => parsed,
                    Err(_) => {
                        return reject(
                            ControlErrorCode::BadRequest,
                            format!(
                                "The request's args are not an object of the fields {name} takes."
                            ),
                        );
                    }
                }
            }
        };
        let caller = object
            .get("caller")
            .and_then(|val| serde_json::from_value::<ControlCaller>(val.clone()).ok());
        Ok(Self {
            v,
            id: id_value,
            cmd,
            args,
            caller,
        })
    }
}
