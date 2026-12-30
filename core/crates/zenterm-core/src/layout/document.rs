use serde::{Deserialize, Deserializer, Serialize, Serializer};
use std::collections::{BTreeMap, HashMap, HashSet};
use uuid::Uuid;

pub const DOCUMENT_NAME: &str = "zenterm";
pub const CURRENT_SCHEMA: i64 = 5;
const AGENT_PAGE_SCHEMA: i64 = 4;
const PAGE_SCHEMA: i64 = 3;
pub const PAGELESS_SCHEMA: i64 = 2;
pub const WRITE_RETRIES: usize = 5;

#[derive(Debug, Clone, PartialEq, Eq)]
#[cfg_attr(feature = "ffi", derive(uniffi::Error))]
pub enum LayoutUnreadableError {
    Schema { schema: Option<i64> },
    Newer { schema: i64 },
    Damaged { message: String },
}

impl std::fmt::Display for LayoutUnreadableError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Schema { schema: Some(s) } => write!(f, "unsupported layout schema {s}"),
            Self::Schema { schema: None } => write!(f, "layout document has no schema"),
            Self::Newer { schema } => {
                write!(f, "layout schema {schema} is newer than {CURRENT_SCHEMA}")
            }
            Self::Damaged { message } => write!(f, "damaged layout document: {message}"),
        }
    }
}

impl std::error::Error for LayoutUnreadableError {}

#[derive(Debug, Clone, PartialEq)]
pub struct LayoutDocument {
    pub workspaces: Vec<Workspace>,
    pub core: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Workspace {
    #[serde(with = "uppercase_uuid")]
    pub key: Uuid,
    pub folder: String,
    pub configured: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub name: Option<String>,
    #[serde(
        rename = "pinnedName",
        default,
        skip_serializing_if = "Option::is_none"
    )]
    pub pinned_name: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub worktree: Option<Worktree>,
    pub tabs: Vec<Tab>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Worktree {
    #[serde(rename = "parentTitle")]
    pub parent_title: String,
    #[serde(rename = "parentFolder")]
    pub parent_folder: String,
    pub name: String,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Tab {
    #[serde(with = "uppercase_uuid")]
    pub key: Uuid,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub name: Option<String>,
    pub panes: Pane,
    pub drawers: Drawers,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub scratch: Option<Terminal>,
    pub floats: Vec<Float>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub recipe: Option<Recipe>,
}

impl Tab {
    pub fn terminals(&self) -> Vec<&Terminal> {
        let mut out = self.panes.terminals();
        if let Some(ref b) = self.drawers.bottom {
            out.push(b);
        }
        if let Some(ref r) = self.drawers.right {
            out.push(r);
        }
        if let Some(ref s) = self.scratch {
            out.push(s);
        }
        for fl in &self.floats {
            out.push(&fl.pane);
        }
        out
    }

    pub fn map_terminals(&self, f: &mut impl FnMut(&Terminal) -> Terminal) -> Tab {
        Tab {
            key: self.key,
            name: self.name.clone(),
            panes: self.panes.map_terminals(f),
            drawers: Drawers {
                bottom: self.drawers.bottom.as_ref().map(&mut *f),
                right: self.drawers.right.as_ref().map(&mut *f),
            },
            scratch: self.scratch.as_ref().map(&mut *f),
            floats: self
                .floats
                .iter()
                .map(|fl| Float { pane: f(&fl.pane) })
                .collect(),
            recipe: self.recipe.clone(),
        }
    }

    pub fn page_terminals_by_token(&self) -> HashMap<i64, Terminal> {
        let mut out = HashMap::new();
        for terminal in self.terminals() {
            if let Some(token) = terminal.page.as_ref().and_then(|p| p.token) {
                out.entry(token).or_insert_with(|| terminal.clone());
            }
        }
        out
    }

    pub fn pages_by_token(&self) -> HashMap<i64, Page> {
        self.page_terminals_by_token()
            .into_iter()
            .filter_map(|(token, terminal)| terminal.page.map(|page| (token, page)))
            .collect()
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Recipe {
    pub tab: i64,
    #[serde(rename = "mainPane", default, skip_serializing_if = "Option::is_none")]
    pub main_pane: Option<i64>,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct Drawers {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub bottom: Option<Terminal>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub right: Option<Terminal>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Float {
    pub pane: Terminal,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Terminal {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub cwd: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub terminal: Option<String>,
    #[serde(skip)]
    pub pane: Option<i64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub record: Option<Record>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub page: Option<Page>,
}

impl Terminal {
    pub fn without_page_session_state(&self) -> Self {
        let mut copy = self.clone();
        if let Some(ref mut page) = copy.page {
            page.session_state = None;
        }
        copy
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Page {
    pub url: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub token: Option<i64>,
    #[serde(
        rename = "sessionState",
        default,
        skip_serializing_if = "Option::is_none",
        with = "opt_base64"
    )]
    pub session_state: Option<Vec<u8>>,
    #[serde(
        rename = "servedFolders",
        default,
        skip_serializing_if = "Option::is_none",
        with = "opt_url_pairs"
    )]
    pub served_folders: Option<BTreeMap<String, String>>,
    #[serde(rename = "agentID", default, skip_serializing_if = "Option::is_none")]
    pub agent_id: Option<String>,
    /// The terminal that opened it, as its server's id and its address there, such as `<server id>/t7`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub parent: Option<String>,
    #[serde(
        rename = "agentNavigation",
        default,
        skip_serializing_if = "Option::is_none"
    )]
    pub agent_navigation: Option<AgentNavigation>,
}

impl Page {
    pub fn matches_session(&self, other: &Self) -> bool {
        self.url == other.url && self.agent_id == other.agent_id
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct AgentNavigation {
    #[serde(with = "uppercase_uuid")]
    pub id: Uuid,
    pub url: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Record {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub name: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub parent: Option<i64>,
    #[serde(rename = "outlivesParent")]
    pub outlives_parent: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Axis {
    Vertical,
    Horizontal,
}

#[derive(Debug, Clone)]
pub enum Pane {
    Leaf(Box<Terminal>),
    Split {
        axis: Axis,
        ratio: f64,
        a: Box<Pane>,
        b: Box<Pane>,
    },
}

impl PartialEq for Pane {
    fn eq(&self, other: &Self) -> bool {
        match (self, other) {
            (Self::Leaf(a), Self::Leaf(b)) => a == b,
            (
                Self::Split {
                    axis: ax1,
                    ratio: r1,
                    a: a1,
                    b: b1,
                },
                Self::Split {
                    axis: ax2,
                    ratio: r2,
                    a: a2,
                    b: b2,
                },
            ) => ax1 == ax2 && Self::is_same_ratio(*r1, *r2) && a1 == a2 && b1 == b2,
            _ => false,
        }
    }
}

impl Pane {
    pub fn is_same_ratio(one: f64, other: f64) -> bool {
        (one - other).abs() < 1e-9
    }

    pub fn terminals(&self) -> Vec<&Terminal> {
        let mut out = Vec::new();
        self.collect_terminals(&mut out);
        out
    }

    fn collect_terminals<'a>(&'a self, out: &mut Vec<&'a Terminal>) {
        match self {
            Self::Leaf(t) => out.push(t),
            Self::Split { a, b, .. } => {
                a.collect_terminals(out);
                b.collect_terminals(out);
            }
        }
    }

    pub fn map_terminals(&self, f: &mut impl FnMut(&Terminal) -> Terminal) -> Pane {
        match self {
            Self::Leaf(t) => Self::Leaf(Box::new(f(t))),
            Self::Split { axis, ratio, a, b } => Self::Split {
                axis: *axis,
                ratio: *ratio,
                a: Box::new(a.map_terminals(f)),
                b: Box::new(b.map_terminals(f)),
            },
        }
    }

    pub fn ratios_are_in_range(&self) -> bool {
        match self {
            Self::Leaf(_) => true,
            Self::Split { ratio, a, b, .. } => {
                *ratio > 0.0 && *ratio < 1.0 && a.ratios_are_in_range() && b.ratios_are_in_range()
            }
        }
    }

    pub fn removing(&self, addresses: &HashSet<String>) -> Option<Pane> {
        match self {
            Self::Leaf(t) => {
                if t.terminal
                    .as_ref()
                    .is_some_and(|addr| addresses.contains(addr))
                {
                    None
                } else {
                    Some(self.clone())
                }
            }
            Self::Split { axis, ratio, a, b } => {
                match (a.removing(addresses), b.removing(addresses)) {
                    (Some(a), Some(b)) => Some(Self::Split {
                        axis: *axis,
                        ratio: *ratio,
                        a: Box::new(a),
                        b: Box::new(b),
                    }),
                    (Some(side), None) | (None, Some(side)) => Some(side),
                    (None, None) => None,
                }
            }
        }
    }
}

#[derive(Serialize, Deserialize)]
struct PaneSplitWire {
    axis: Axis,
    ratio: f64,
    a: Box<Pane>,
    b: Box<Pane>,
}

#[derive(Serialize, Deserialize)]
struct PaneWire {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    leaf: Option<Terminal>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    split: Option<PaneSplitWire>,
}

impl Serialize for Pane {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        let wire = match self {
            Self::Leaf(t) => PaneWire {
                leaf: Some((**t).clone()),
                split: None,
            },
            Self::Split { axis, ratio, a, b } => PaneWire {
                leaf: None,
                split: Some(PaneSplitWire {
                    axis: *axis,
                    ratio: *ratio,
                    a: a.clone(),
                    b: b.clone(),
                }),
            },
        };
        wire.serialize(serializer)
    }
}

impl<'de> Deserialize<'de> for Pane {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        let wire = PaneWire::deserialize(deserializer)?;
        if let Some(leaf) = wire.leaf {
            return Ok(Self::Leaf(Box::new(leaf)));
        }
        let split = wire
            .split
            .ok_or_else(|| serde::de::Error::missing_field("leaf or split"))?;
        Ok(Self::Split {
            axis: split.axis,
            ratio: split.ratio,
            a: split.a,
            b: split.b,
        })
    }
}

#[derive(Serialize, Deserialize)]
struct LayoutDocumentWire {
    #[serde(default)]
    schema: Option<i64>,
    workspaces: Vec<Workspace>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    core: Option<String>,
}

impl Serialize for LayoutDocument {
    fn serialize<S: Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        let wire = LayoutDocumentWire {
            schema: Some(self.schema()),
            workspaces: self.workspaces.clone(),
            core: self.core.clone(),
        };
        wire.serialize(serializer)
    }
}

impl<'de> Deserialize<'de> for LayoutDocument {
    fn deserialize<D: Deserializer<'de>>(deserializer: D) -> Result<Self, D::Error> {
        let wire = LayoutDocumentWire::deserialize(deserializer)?;
        Ok(Self {
            workspaces: wire.workspaces,
            core: wire.core,
        })
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct ServerIds {
    pub core: Option<String>,
    pub by_name: HashMap<String, String>,
}

impl ServerIds {
    pub fn id_of(&self, machine: Option<&str>) -> Option<&str> {
        match machine {
            Some(m) => self.by_name.get(m).map(String::as_str),
            None => self.core.as_deref(),
        }
    }

    pub fn name_of_server(&self, id: &str) -> Option<&str> {
        self.by_name
            .iter()
            .find_map(|(name, server_id)| (server_id == id).then_some(name.as_str()))
    }
}

impl LayoutDocument {
    pub fn schema(&self) -> i64 {
        let tabs: Vec<&Tab> = self.workspaces.iter().flat_map(|w| &w.tabs).collect();
        if tabs
            .iter()
            .any(|t| t.scratch.as_ref().and_then(|s| s.page.as_ref()).is_some())
        {
            return CURRENT_SCHEMA;
        }
        let mut has_page = false;
        for tab in tabs {
            for term in tab.terminals() {
                if let Some(ref page) = term.page {
                    has_page = true;
                    if page.agent_id.is_some() {
                        return AGENT_PAGE_SCHEMA;
                    }
                }
            }
        }
        if has_page {
            PAGE_SCHEMA
        } else {
            PAGELESS_SCHEMA
        }
    }

    pub fn encode(&self) -> Result<Vec<u8>, LayoutUnreadableError> {
        let value = serde_json::to_value(self).map_err(|e| LayoutUnreadableError::Damaged {
            message: e.to_string(),
        })?;
        serde_json::to_vec(&value).map_err(|e| LayoutUnreadableError::Damaged {
            message: e.to_string(),
        })
    }

    pub fn decode(data: &[u8]) -> Result<Self, LayoutUnreadableError> {
        #[derive(Deserialize)]
        struct Header {
            #[serde(default)]
            schema: Option<serde_json::Value>,
        }
        let header: Header = deserialize_unbounded(data)?;
        let schema_val = match header.schema {
            None | Some(serde_json::Value::Null) => {
                return Err(LayoutUnreadableError::Schema { schema: None });
            }
            Some(v) => v.as_i64().ok_or_else(|| LayoutUnreadableError::Damaged {
                message: "layout document schema is not an integer".into(),
            })?,
        };
        let doc: LayoutDocument = match schema_val {
            PAGELESS_SCHEMA | PAGE_SCHEMA | AGENT_PAGE_SCHEMA | CURRENT_SCHEMA => {
                deserialize_unbounded(data)?
            }
            1 => {
                let root: serde_json::Value = deserialize_unbounded(data)?;
                let migrated = migrate_schema_one(root)?;
                serde_json::from_value(migrated).map_err(|e| LayoutUnreadableError::Damaged {
                    message: e.to_string(),
                })?
            }
            s if s > CURRENT_SCHEMA => return Err(LayoutUnreadableError::Newer { schema: s }),
            s => return Err(LayoutUnreadableError::Schema { schema: Some(s) }),
        };
        if let Some(problem) = doc.problem() {
            return Err(LayoutUnreadableError::Damaged { message: problem });
        }
        Ok(doc.named_on_one_line())
    }

    fn named_on_one_line(self) -> Self {
        Self {
            workspaces: self
                .workspaces
                .into_iter()
                .map(|mut ws| {
                    ws.name = shown_name(ws.name.as_deref());
                    ws.pinned_name = shown_name(ws.pinned_name.as_deref());
                    ws.tabs = ws
                        .tabs
                        .into_iter()
                        .map(|mut tab| {
                            tab.name = shown_name(tab.name.as_deref());
                            tab.map_terminals(&mut |term| {
                                let mut copy = term.clone();
                                if let Some(ref mut record) = copy.record {
                                    record.name = shown_name(record.name.as_deref());
                                }
                                copy
                            })
                        })
                        .collect();
                    ws
                })
                .collect(),
            core: self.core,
        }
    }

    fn problem(&self) -> Option<String> {
        let mut keys = HashSet::with_capacity(self.workspaces.len());
        for workspace in &self.workspaces {
            if workspace.tabs.is_empty() {
                return Some(format!(
                    "workspace {} has no tabs",
                    workspace.key.as_hyphenated().to_string().to_uppercase()
                ));
            }
            if workspace
                .tabs
                .iter()
                .any(|t| !t.panes.ratios_are_in_range())
            {
                return Some(format!(
                    "workspace {} has a split ratio outside 0 to 1",
                    workspace.key.as_hyphenated().to_string().to_uppercase()
                ));
            }
            if !keys.insert(workspace.key) {
                return Some("two workspaces share a key".into());
            }
        }
        None
    }

    pub fn seen_address(address: &str, owner: Option<&str>, ids: &ServerIds) -> String {
        let Some((id, terminal)) = address.split_once('/') else {
            return match owner {
                Some(owner) => format!("{owner}/{address}"),
                None => address.to_string(),
            };
        };
        if ids.core.as_deref() == Some(id) {
            return terminal.to_string();
        }
        match ids.name_of_server(id) {
            Some(name) => format!("{name}/{terminal}"),
            None => address.to_string(),
        }
    }

    pub fn stored_address(address: &str, owner: Option<&str>, ids: &ServerIds) -> Option<String> {
        let (machine, terminal) = match address.split_once('/') {
            Some((m, t)) => (Some(m), t),
            None => (None, address),
        };
        if machine == owner {
            return Some(terminal.to_string());
        }
        match ids.id_of(machine) {
            Some(id) => Some(format!("{id}/{terminal}")),
            None => machine.map(|_| address.to_string()),
        }
    }

    pub fn mapping_terminals(
        &self,
        core: Option<String>,
        mut f: impl FnMut(&Terminal) -> Terminal,
    ) -> Self {
        Self {
            workspaces: self
                .workspaces
                .iter()
                .map(|ws| {
                    let mut ws = ws.clone();
                    ws.tabs = ws.tabs.iter().map(|t| t.map_terminals(&mut f)).collect();
                    ws
                })
                .collect(),
            core,
        }
    }

    pub fn seen(&self, owner: Option<&str>, ids: &ServerIds) -> Self {
        let core = if owner.is_none() {
            self.core.clone()
        } else {
            None
        };
        self.mapping_terminals(core, |terminal| {
            let mut copy = terminal.clone();
            copy.terminal = copy
                .terminal
                .as_deref()
                .map(|addr| Self::seen_address(addr, owner, ids));
            copy
        })
    }

    pub fn stored(&self, owner: Option<&str>, core: Option<String>, ids: &ServerIds) -> Self {
        self.mapping_terminals(core, |terminal| {
            let mut copy = terminal.clone();
            copy.terminal = copy
                .terminal
                .as_deref()
                .and_then(|addr| Self::stored_address(addr, owner, ids));
            if owner.is_some() {
                copy.pane = None;
            }
            copy
        })
    }

    pub fn is_from_another_store(&self, core: Option<&str>) -> bool {
        match (self.core.as_deref(), core) {
            (Some(recorded), Some(current)) => recorded != current,
            _ => false,
        }
    }

    pub fn forgetting_terminals(&self, core: Option<&str>) -> Self {
        if !self.is_from_another_store(core) {
            return self.clone();
        }
        self.mapping_terminals(self.core.clone(), |terminal| {
            let mut copy = terminal.clone();
            copy.terminal = None;
            copy
        })
    }

    pub fn removing_terminals(&self, addresses: &HashSet<String>) -> Self {
        let ended = |t: Option<&Terminal>| {
            t.and_then(|t| t.terminal.as_ref())
                .is_some_and(|addr| addresses.contains(addr))
        };
        Self {
            workspaces: self
                .workspaces
                .iter()
                .filter_map(|ws| {
                    let tabs: Vec<Tab> = ws
                        .tabs
                        .iter()
                        .filter_map(|tab| {
                            let panes = tab.panes.removing(addresses)?;
                            let mut kept = tab.clone();
                            kept.panes = panes;
                            if ended(kept.drawers.bottom.as_ref()) {
                                kept.drawers.bottom = None;
                            }
                            if ended(kept.drawers.right.as_ref()) {
                                kept.drawers.right = None;
                            }
                            if ended(kept.scratch.as_ref()) {
                                kept.scratch = None;
                            }
                            kept.floats.retain(|fl| !ended(Some(&fl.pane)));
                            Some(kept)
                        })
                        .collect();
                    if tabs.is_empty() {
                        None
                    } else {
                        let mut kept = ws.clone();
                        kept.tabs = tabs;
                        Some(kept)
                    }
                })
                .collect(),
            core: self.core.clone(),
        }
    }

    pub fn removing_tab(&self, key: Uuid) -> Self {
        Self {
            workspaces: self
                .workspaces
                .iter()
                .filter_map(|ws| {
                    let mut kept = ws.clone();
                    kept.tabs.retain(|t| t.key != key);
                    (!kept.tabs.is_empty()).then_some(kept)
                })
                .collect(),
            core: self.core.clone(),
        }
    }

    pub fn removing_workspace(&self, key: Uuid) -> Self {
        Self {
            workspaces: self
                .workspaces
                .iter()
                .filter(|ws| ws.key != key)
                .cloned()
                .collect(),
            core: self.core.clone(),
        }
    }

    pub fn given_name(title: &str) -> Option<String> {
        let single = single_line(title);
        let trimmed = single.trim();
        (!trimmed.is_empty()).then(|| trimmed.to_string())
    }

    pub fn renaming_tab(&self, key: Uuid, title: &str) -> Option<Self> {
        if !self
            .workspaces
            .iter()
            .any(|ws| ws.tabs.iter().any(|t| t.key == key))
        {
            return None;
        }
        let name = Self::given_name(title);
        Some(Self {
            workspaces: self
                .workspaces
                .iter()
                .map(|ws| {
                    let mut ws = ws.clone();
                    for tab in &mut ws.tabs {
                        if tab.key == key {
                            tab.name = name.clone();
                        }
                    }
                    ws
                })
                .collect(),
            core: self.core.clone(),
        })
    }

    pub fn renaming_workspace(&self, key: Uuid, title: &str) -> Option<Self> {
        if !self.workspaces.iter().any(|ws| ws.key == key) {
            return None;
        }
        let pinned = Self::given_name(title);
        Some(Self {
            workspaces: self
                .workspaces
                .iter()
                .map(|ws| {
                    let mut ws = ws.clone();
                    if ws.key == key {
                        ws.pinned_name = pinned.clone();
                    }
                    ws
                })
                .collect(),
            core: self.core.clone(),
        })
    }
}

pub(crate) fn single_line(text: &str) -> String {
    let mut shown = String::with_capacity(text.len());
    let mut ends_in_break = false;
    for ch in text.chars() {
        let is_break = ch.is_control() || matches!(ch, '\u{2028}' | '\u{2029}');
        if !is_break {
            shown.push(ch);
        } else if !ends_in_break {
            shown.push(' ');
        }
        ends_in_break = is_break;
    }
    shown
}

pub(crate) fn shown_name(text: Option<&str>) -> Option<String> {
    let single = single_line(text?);
    if single.chars().all(char::is_whitespace) {
        None
    } else {
        Some(single)
    }
}

pub(crate) fn deserialize_unbounded<T: for<'de> Deserialize<'de>>(
    data: &[u8],
) -> Result<T, LayoutUnreadableError> {
    let mut de = serde_json::Deserializer::from_slice(data);
    de.disable_recursion_limit();
    let value = T::deserialize(&mut de).map_err(|e| LayoutUnreadableError::Damaged {
        message: e.to_string(),
    })?;
    de.end().map_err(|e| LayoutUnreadableError::Damaged {
        message: e.to_string(),
    })?;
    Ok(value)
}

fn migrate_schema_one(
    mut root: serde_json::Value,
) -> Result<serde_json::Value, LayoutUnreadableError> {
    let Some(obj) = root.as_object_mut() else {
        return Err(LayoutUnreadableError::Damaged {
            message: "schema 1 document has no workspace list".into(),
        });
    };
    let Some(workspaces) = obj.get("workspaces").and_then(|v| v.as_array()) else {
        return Err(LayoutUnreadableError::Damaged {
            message: "schema 1 document has no workspace list".into(),
        });
    };
    let mut local = Vec::with_capacity(workspaces.len());
    for ws in workspaces {
        let Some(ws_obj) = ws.as_object() else {
            return Err(LayoutUnreadableError::Damaged {
                message: "schema 1 workspace is not an object".into(),
            });
        };
        if ws_obj.get("host").is_some_and(|h| !h.is_null()) {
            continue;
        }
        let mut migrated_ws = ws_obj.clone();
        migrated_ws.remove("host");
        if let Some(tabs) = migrated_ws.get_mut("tabs").and_then(|v| v.as_array_mut()) {
            for tab in tabs {
                if let Some(tab_obj) = tab.as_object_mut() {
                    let needs_key = tab_obj.get("key").is_none_or(|k| k.is_null());
                    if needs_key {
                        let key = Uuid::new_v4().as_hyphenated().to_string().to_uppercase();
                        tab_obj.insert("key".into(), serde_json::Value::String(key));
                    }
                }
            }
        }
        local.push(serde_json::Value::Object(migrated_ws));
    }
    obj.insert(
        "schema".into(),
        serde_json::Value::Number(PAGELESS_SCHEMA.into()),
    );
    obj.insert("workspaces".into(), serde_json::Value::Array(local));
    Ok(root)
}

pub(crate) mod uppercase_uuid {
    use serde::{Deserialize, Deserializer, Serializer};
    use uuid::Uuid;

    pub fn serialize<S: Serializer>(uuid: &Uuid, serializer: S) -> Result<S::Ok, S::Error> {
        let mut buf = [0u8; 36];
        let text = uuid.as_hyphenated().encode_upper(&mut buf);
        serializer.serialize_str(text)
    }

    pub fn deserialize<'de, D: Deserializer<'de>>(deserializer: D) -> Result<Uuid, D::Error> {
        let s = String::deserialize(deserializer)?;
        Uuid::parse_str(&s).map_err(serde::de::Error::custom)
    }
}

pub(crate) mod opt_base64 {
    use serde::{Deserialize, Deserializer, Serializer};

    const TABLE: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

    pub fn encode(bytes: &[u8]) -> String {
        let mut out = String::with_capacity(bytes.len().div_ceil(3) * 4);
        for chunk in bytes.chunks(3) {
            let b0 = chunk[0] as u32;
            let b1 = chunk.get(1).copied().unwrap_or(0) as u32;
            let b2 = chunk.get(2).copied().unwrap_or(0) as u32;
            let n = (b0 << 16) | (b1 << 8) | b2;
            out.push(TABLE[((n >> 18) & 0x3f) as usize] as char);
            out.push(TABLE[((n >> 12) & 0x3f) as usize] as char);
            if chunk.len() > 1 {
                out.push(TABLE[((n >> 6) & 0x3f) as usize] as char);
            } else {
                out.push('=');
            }
            if chunk.len() > 2 {
                out.push(TABLE[(n & 0x3f) as usize] as char);
            } else {
                out.push('=');
            }
        }
        out
    }

    fn val(byte: u8) -> Option<u8> {
        match byte {
            b'A'..=b'Z' => Some(byte - b'A'),
            b'a'..=b'z' => Some(byte - b'a' + 26),
            b'0'..=b'9' => Some(byte - b'0' + 52),
            b'+' => Some(62),
            b'/' => Some(63),
            _ => None,
        }
    }

    pub fn decode(input: &str) -> Result<Vec<u8>, String> {
        let filtered: Vec<u8> = input.bytes().filter(|b| !b.is_ascii_whitespace()).collect();
        if !filtered.len().is_multiple_of(4) {
            return Err("invalid base64 length".into());
        }
        let mut out = Vec::with_capacity(filtered.len() / 4 * 3);
        for chunk in filtered.chunks_exact(4) {
            let v0 = val(chunk[0]).ok_or_else(|| "invalid base64 byte".to_string())? as u32;
            let v1 = val(chunk[1]).ok_or_else(|| "invalid base64 byte".to_string())? as u32;
            let pad2 = chunk[2] == b'=';
            let pad3 = chunk[3] == b'=';
            if pad2 && !pad3 {
                return Err("invalid base64 padding".into());
            }
            let v2 = if pad2 {
                0
            } else {
                val(chunk[2]).ok_or_else(|| "invalid base64 byte".to_string())? as u32
            };
            let v3 = if pad3 {
                0
            } else {
                val(chunk[3]).ok_or_else(|| "invalid base64 byte".to_string())? as u32
            };
            let n = (v0 << 18) | (v1 << 12) | (v2 << 6) | v3;
            out.push(((n >> 16) & 0xff) as u8);
            if !pad2 {
                out.push(((n >> 8) & 0xff) as u8);
            }
            if !pad3 {
                out.push((n & 0xff) as u8);
            }
        }
        Ok(out)
    }

    pub fn serialize<S: Serializer>(
        data: &Option<Vec<u8>>,
        serializer: S,
    ) -> Result<S::Ok, S::Error> {
        match data {
            Some(bytes) => serializer.serialize_str(&encode(bytes)),
            None => serializer.serialize_none(),
        }
    }

    pub fn deserialize<'de, D: Deserializer<'de>>(
        deserializer: D,
    ) -> Result<Option<Vec<u8>>, D::Error> {
        let opt = Option::<String>::deserialize(deserializer)?;
        match opt {
            Some(s) => decode(&s).map(Some).map_err(serde::de::Error::custom),
            None => Ok(None),
        }
    }
}

// Swift JSONEncoder encodes Dictionary<URL, URL> as a flat alternating array [k1, v1, k2, v2].
mod opt_url_pairs {
    use serde::ser::SerializeSeq;
    use serde::{Deserialize, Deserializer, Serializer};
    use std::collections::BTreeMap;

    #[derive(Deserialize)]
    #[serde(untagged)]
    enum Wire {
        Pairs(Vec<String>),
        Map(BTreeMap<String, String>),
    }

    pub fn serialize<S: Serializer>(
        map: &Option<BTreeMap<String, String>>,
        serializer: S,
    ) -> Result<S::Ok, S::Error> {
        match map {
            Some(entries) => {
                let mut seq = serializer.serialize_seq(Some(entries.len() * 2))?;
                for (k, v) in entries {
                    seq.serialize_element(k)?;
                    seq.serialize_element(v)?;
                }
                seq.end()
            }
            None => serializer.serialize_none(),
        }
    }

    pub fn deserialize<'de, D: Deserializer<'de>>(
        deserializer: D,
    ) -> Result<Option<BTreeMap<String, String>>, D::Error> {
        let opt = Option::<Wire>::deserialize(deserializer)?;
        match opt {
            None => Ok(None),
            Some(Wire::Map(m)) => Ok(Some(m)),
            Some(Wire::Pairs(list)) => {
                if !list.len().is_multiple_of(2) {
                    return Err(serde::de::Error::custom(
                        "servedFolders array has odd length",
                    ));
                }
                let mut map = BTreeMap::new();
                for pair in list.chunks_exact(2) {
                    map.insert(pair[0].clone(), pair[1].clone());
                }
                Ok(Some(map))
            }
        }
    }
}
