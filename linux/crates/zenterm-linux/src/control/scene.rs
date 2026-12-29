use crate::chrome::state::{Page, Shell, Slot};
use serde_json::Value;
use std::collections::HashMap;
use std::path::Path;
use zenterm_core::{
    control::{
        AgentKey, AgentNeed, AgentState, AgentStatus, BoundsSpace, ControlAddress, ControlCaller,
        ControlError, ControlErrorCode as Code, Drawer, ListAgent, ListPane, ListProcess, ListTab,
        ListWorkspace, PaneAddress, ViewResult, ViewServer, ViewTab, ViewWindow, ViewWorkspace,
        WireBounds, WireSize,
    },
    keymap::KeyAction,
    panes::PaneRect,
};

pub const WINDOW: i64 = 1;

/// The token and terminal address the host gave a mounted pane.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Binding {
    pub token: i64,
    pub address: Option<String>,
}

/// What zen-server reports about one live terminal.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Facts {
    pub busy: bool,
    pub title: Option<String>,
    pub cwd: Option<String>,
    pub name: Option<String>,
    pub process: Option<ListProcess>,
    pub labels: HashMap<String, String>,
    /// The agent the terminal's OSC 7501 status reports, as `zen` lists one.
    pub agent: Option<ListAgent>,
}

// The Mac's `PaneListing.agent`: a status the server holds for a live terminal.
fn agent(status: &Value) -> Option<ListAgent> {
    let word = |key: &str| status[key].as_str().filter(|s| !s.is_empty());
    let state = word("state")?;
    let status: Option<AgentStatus> = serde_json::from_value(Value::from(state)).ok();
    let kind = word("kind").and_then(|k| serde_json::from_value(Value::from(k)).ok());
    Some(ListAgent {
        name: word("app").map(AgentKey::listed),
        state: match status {
            Some(AgentStatus::Working) => AgentState::Working,
            Some(AgentStatus::Blocked | AgentStatus::Done) => AgentState::Waiting,
            _ => AgentState::Idle,
        },
        status,
        kind: kind.filter(|_: &AgentNeed| status == Some(AgentStatus::Blocked)),
        msg: word("msg").map(str::to_string),
        title: word("title").map(str::to_string),
    })
}

impl Facts {
    /// Reads one `terminal.list` entry, keyed by its address.
    pub fn read(terminal: &Value) -> Option<(String, Self)> {
        let address = terminal["address"].as_str()?.to_string();
        let text = |key: &str| {
            terminal[key]
                .as_str()
                .filter(|s| !s.is_empty())
                .map(str::to_string)
        };
        let live = terminal["state"].as_str() == Some("live");
        let front = &terminal["foreground"];
        let process = front["pid"]
            .as_i64()
            .filter(|pid| *pid > 0)
            .map(|pid| ListProcess {
                pid: pid as i32,
                program: front["name"].as_str().unwrap_or_default().to_string(),
            });
        let labels = terminal["labels"]
            .as_object()
            .map(|labels| {
                labels
                    .iter()
                    .filter_map(|(k, v)| Some((k.clone(), v.as_str()?.to_string())))
                    .collect()
            })
            .unwrap_or_default();
        let facts = Self {
            agent: agent(&terminal["status"]).filter(|_| live),
            busy: live && front["shell"].as_bool() == Some(false),
            title: text("title"),
            cwd: front["cwd"]
                .as_str()
                .filter(|s| !s.is_empty())
                .map(str::to_string)
                .or_else(|| text("cwd")),
            name: text("name"),
            process,
            labels,
        };
        Some((address, facts))
    }
}

/// What a control command changes besides the shell, applied once it returns.
#[derive(Clone, Debug, PartialEq)]
pub enum Change {
    Render,
    Present,
    Run(KeyAction),
    /// The command closes this pane's terminal itself, so the host must not.
    Release(i64),
}

/// One pane, by where the shell holds it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct At {
    pub space: usize,
    pub tab: i64,
    pub pane: i64,
}

/// The shell as a control command sees it on the GTK thread.
pub struct Scene<'a> {
    pub shell: &'a mut Shell,
    pub bound: &'a HashMap<i64, Binding>,
    pub size: (f64, f64),
    pub changes: Vec<Change>,
}

pub fn error(code: Code, message: impl Into<String>) -> ControlError {
    ControlError::new(code, message)
}

fn folder_name(folder: &str) -> String {
    Path::new(folder)
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_else(|| folder.to_string())
}

impl Scene<'_> {
    pub fn canvas(&self) -> PaneRect {
        PaneRect::new(0., 0., self.size.0, self.size.1)
    }

    pub fn page(&self, at: At) -> &Page {
        &self.shell.spaces[at.space].pages[&at.tab]
    }

    pub fn page_mut(&mut self, space: usize, tab: i64) -> &mut Page {
        self.shell.spaces[space].pages.get_mut(&tab).unwrap()
    }

    pub fn binding(&self, page: &Page, id: i64) -> (Option<i64>, Option<String>) {
        match self.bound.get(&id) {
            Some(b) => (Some(b.token), b.address.clone()),
            None => {
                let t = &page.terminals[&id];
                (t.pane, t.terminal.clone())
            }
        }
    }

    pub fn panes(&self) -> Vec<At> {
        let mut all = vec![];
        for (space, s) in self.shell.spaces.iter().enumerate() {
            for &tab in s.tabs.order() {
                let mut ids: Vec<_> = s.pages[&tab].terminals.keys().copied().collect();
                ids.sort();
                all.extend(ids.into_iter().map(|pane| At { space, tab, pane }));
            }
        }
        all
    }

    pub fn find_pane(
        &self,
        address: &PaneAddress,
        facts: &HashMap<String, Facts>,
    ) -> Result<At, ControlError> {
        let matches: Vec<At> = self
            .panes()
            .into_iter()
            .filter(|&at| {
                let (token, addr) = self.binding(self.page(at), at.pane);
                match address {
                    PaneAddress::Token(t) => token == Some(*t),
                    PaneAddress::Name(name) => {
                        addr.as_deref() == Some(name.as_str())
                            || addr
                                .as_ref()
                                .and_then(|a| facts.get(a))
                                .and_then(|f| f.name.as_deref())
                                == Some(name.as_str())
                    }
                }
            })
            .collect();
        let shown = match address {
            PaneAddress::Token(t) => t.to_string(),
            PaneAddress::Name(n) => n.clone(),
        };
        match matches.as_slice() {
            [one] => Ok(*one),
            [] => Err(error(Code::NotFound, format!("No pane is {shown}."))),
            _ => Err(error(
                Code::Ambiguous,
                format!("{shown} names more than one pane."),
            )),
        }
    }

    /// The caller's pane, `None` without one, and `not_found` for a caller no pane shows.
    pub fn caller(
        &self,
        caller: Option<&ControlCaller>,
        facts: &HashMap<String, Facts>,
    ) -> Result<Option<At>, ControlError> {
        let Some(caller) = caller else {
            return Ok(None);
        };
        if let Some(terminal) = &caller.terminal {
            return self
                .find_pane(&PaneAddress::Name(terminal.clone()), facts)
                .map(Some)
                .map_err(|_| error(Code::NotShown, format!("No pane shows {terminal}.")));
        }
        match caller.pane {
            Some(token) => self.find_pane(&PaneAddress::Token(token), facts).map(Some),
            None => Ok(None),
        }
    }

    /// The focused pane of the active tab, where a command with no target and no caller acts.
    pub fn current(&self) -> At {
        let space = self.shell.selected;
        let tab = self.shell.spaces[space].active();
        At {
            space,
            tab,
            pane: self.shell.spaces[space].pages[&tab].focus,
        }
    }

    pub fn target(
        &self,
        pane: Option<&PaneAddress>,
        caller: Option<&ControlCaller>,
        facts: &HashMap<String, Facts>,
    ) -> Result<At, ControlError> {
        match pane {
            Some(address) => self.find_pane(address, facts),
            None => Ok(self
                .caller(caller, facts)?
                .unwrap_or_else(|| self.current())),
        }
    }

    pub fn find_tab(&self, address: &str) -> Result<(usize, i64), ControlError> {
        let found = ControlAddress::parse_tab(address)
            .filter(|(w, _)| *w == WINDOW)
            .and_then(|(_, tab)| {
                self.shell
                    .spaces
                    .iter()
                    .position(|s| s.pages.contains_key(&tab))
                    .map(|space| (space, tab))
            })
            .or_else(|| {
                self.shell.spaces.iter().enumerate().find_map(|(space, s)| {
                    s.pages
                        .iter()
                        .find(|(_, p)| p.tab.key.to_string().eq_ignore_ascii_case(address))
                        .map(|(&tab, _)| (space, tab))
                })
            });
        found.ok_or_else(|| error(Code::NotFound, format!("No tab is {address}.")))
    }

    pub fn tab_target(
        &self,
        tab: Option<&str>,
        caller: Option<&ControlCaller>,
        facts: &HashMap<String, Facts>,
    ) -> Result<(usize, i64), ControlError> {
        match tab {
            Some(address) => self.find_tab(address),
            None => {
                let at = self
                    .caller(caller, facts)?
                    .unwrap_or_else(|| self.current());
                Ok((at.space, at.tab))
            }
        }
    }

    pub fn find_workspace(&self, name: &str) -> Result<usize, ControlError> {
        let by_folder: Vec<usize> = (0..self.shell.spaces.len())
            .filter(|&i| {
                let space = &self.shell.spaces[i];
                space.machine.is_none() && space.workspace.folder == name
            })
            .collect();
        let found = if by_folder.is_empty() {
            (0..self.shell.spaces.len())
                .filter(|&i| self.workspace_title(i) == name)
                .collect()
        } else {
            by_folder
        };
        match found.as_slice() {
            [one] => Ok(*one),
            [] => Err(error(Code::NotFound, format!("No workspace is {name}."))),
            _ => Err(error(
                Code::Ambiguous,
                format!("{name} names more than one workspace."),
            )),
        }
    }

    pub fn workspace_target(
        &self,
        workspace: Option<&str>,
        caller: Option<&ControlCaller>,
        facts: &HashMap<String, Facts>,
    ) -> Result<usize, ControlError> {
        match workspace {
            Some(name) => self.find_workspace(name),
            None => Ok(self
                .caller(caller, facts)?
                .map_or(self.shell.selected, |at| at.space)),
        }
    }

    pub fn workspace_title(&self, space: usize) -> String {
        let s = &self.shell.spaces[space];
        let ws = &s.workspace;
        ws.pinned_name
            .clone()
            .or_else(|| ws.name.clone())
            .unwrap_or_else(|| {
                let page = &s.pages[&s.active()];
                let folder = page.terminals[&page.focus]
                    .cwd
                    .clone()
                    .unwrap_or_else(|| ws.folder.clone());
                folder_name(&folder)
            })
    }

    pub fn tab_title(&self, space: usize, tab: i64, facts: &HashMap<String, Facts>) -> String {
        let page = &self.shell.spaces[space].pages[&tab];
        page.tab.name.clone().unwrap_or_else(|| {
            let (_, address) = self.binding(page, page.focus);
            address
                .and_then(|a| facts.get(&a))
                .and_then(|f| f.title.clone())
                .or_else(|| page.terminals[&page.focus].cwd.as_deref().map(folder_name))
                .unwrap_or_default()
        })
    }

    fn frames(&self, page: &Page) -> std::collections::BTreeMap<i64, PaneRect> {
        page.tree
            .root
            .frames(self.canvas(), page.gap)
            .unwrap_or_default()
    }

    pub fn bounds(&self, at: At) -> Option<WireBounds> {
        let page = self.page(at);
        if page.zoom {
            return (page.focus == at.pane).then(|| wire(self.canvas()));
        }
        self.frames(page).get(&at.pane).map(|&r| wire(r))
    }

    pub fn list_pane(&self, at: At, facts: &HashMap<String, Facts>) -> ListPane {
        let page = self.page(at);
        let (token, address) = self.binding(page, at.pane);
        let fact = address.as_ref().and_then(|a| facts.get(a));
        let slot = page.slot(at.pane);
        let drawer = match slot {
            Some(Slot::Bottom) => Some(Drawer::Bottom),
            Some(Slot::Right) => Some(Drawer::Right),
            _ => None,
        };
        let bounds = match slot {
            None => self.bounds(at),
            Some(_) => None,
        };
        let parent = fact
            .and_then(|f| f.labels.get("zen.parent"))
            .and_then(|p| p.parse().ok());
        ListPane {
            token,
            address,
            drawer,
            float: page.in_float_slot(at.pane).then_some(true),
            title: fact.and_then(|f| f.title.clone()).unwrap_or_default(),
            cwd: fact
                .and_then(|f| f.cwd.clone())
                .or_else(|| page.terminals[&at.pane].cwd.clone()),
            busy: fact.is_some_and(|f| f.busy),
            process: fact.and_then(|f| f.process.clone()),
            agent: fact.and_then(|f| f.agent.clone()),
            name: fact.and_then(|f| f.labels.get("zen.name").cloned()),
            parent,
            parent_address: None,
            first_task: None,
            tab_named: page.tab.name.is_some().then_some(true),
            kind: page.terminals[&at.pane]
                .page
                .as_ref()
                .map(|_| "page".to_string()),
            url: page.terminals[&at.pane]
                .page
                .as_ref()
                .map(|shown| shown.url.clone()),
            file: None,
            bounds,
            bounds_in: None::<BoundsSpace>,
            canvas: None,
            viewport: None,
        }
    }

    pub fn tab_panes(&self, space: usize, tab: i64) -> Vec<At> {
        let page = &self.shell.spaces[space].pages[&tab];
        let mut ids = page.tree.leaf_ids();
        ids.extend(page.panels.iter().flatten());
        ids.extend(page.float_panes());
        ids.into_iter()
            .map(|pane| At { space, tab, pane })
            .collect()
    }

    fn view_tab(&self, space: usize, tab: i64, facts: &HashMap<String, Facts>) -> ViewTab {
        let s = &self.shell.spaces[space];
        let page = &s.pages[&tab];
        ViewTab {
            key: page.tab.key,
            id: ControlAddress::tab(WINDOW, tab),
            title: self.tab_title(space, tab, facts),
            active: space == self.shell.selected && s.active() == tab,
            panes: self
                .tab_panes(space, tab)
                .into_iter()
                .map(|at| self.list_pane(at, facts))
                .collect(),
            environment: None,
            size: Some(WireSize {
                width: self.size.0,
                height: self.size.1,
            }),
        }
    }

    pub fn view(
        &self,
        server: ViewServer,
        facts: &HashMap<String, Facts>,
        only: Option<At>,
    ) -> ViewResult {
        let workspaces = (0..self.shell.spaces.len())
            .filter(|&space| only.is_none_or(|at| at.space == space))
            .map(|space| {
                let s = &self.shell.spaces[space];
                let ws = &s.workspace;
                let tabs = s
                    .tabs
                    .order()
                    .iter()
                    .filter(|&&tab| only.is_none_or(|at| at.tab == tab))
                    .map(|&tab| {
                        let mut view = self.view_tab(space, tab, facts);
                        if let Some(at) = only {
                            view.panes = vec![self.list_pane(at, facts)];
                        }
                        view
                    })
                    .collect();
                ViewWorkspace {
                    key: ws.key,
                    title: self.workspace_title(space),
                    folder: ws.folder.clone(),
                    machine: s.machine.as_ref().map(|machine| machine.name.clone()),
                    configured: ws.configured,
                    worktree: None,
                    active: space == self.shell.selected,
                    tabs,
                }
            })
            .collect();
        ViewResult {
            windows: vec![ViewWindow {
                id: ControlAddress::window(WINDOW),
                key: true,
                workspaces,
            }],
            server: Some(server),
        }
    }

    pub fn list_workspace(&self, space: usize, facts: &HashMap<String, Facts>) -> ListWorkspace {
        let s = &self.shell.spaces[space];
        ListWorkspace {
            title: self.workspace_title(space),
            folder: s.workspace.folder.clone(),
            machine: s.machine.as_ref().map(|machine| machine.name.clone()),
            configured: s.workspace.configured,
            worktree: None,
            active: Some(space == self.shell.selected),
            tabs: s
                .tabs
                .order()
                .iter()
                .map(|&tab| {
                    let view = self.view_tab(space, tab, facts);
                    ListTab {
                        id: view.id,
                        title: view.title,
                        active: Some(view.active),
                        panes: view.panes,
                        size: view.size,
                    }
                })
                .collect(),
        }
    }
}

/// A frame as the split view draws it, on whole points.
pub fn wire(r: PaneRect) -> WireBounds {
    WireBounds {
        x: r.x.round(),
        y: r.y.round(),
        width: r.width.round(),
        height: r.height.round(),
    }
}
