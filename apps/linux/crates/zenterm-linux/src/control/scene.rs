use crate::chrome::state::{Page, Shell, Slot};
use crate::chrome::terminals::parent_address;
use crate::features::{
    agents::lineage::LiveAgents, machines::offline_gate::OfflineAction, tabs::names::Names,
};
use serde_json::Value;
use std::collections::HashMap;
use zenterm_core::{
    control::{
        AgentKey, AgentNeed, AgentState, AgentStatus, BoundsSpace, ControlAddress, ControlCaller,
        ControlCommand as Cmd, ControlError, ControlErrorCode as Code, ControlRequest, Drawer,
        ListAgent, ListPane, ListProcess, ListTab, ListWorkspace, PAGE_COMMANDS, TargetPane,
        TargetTab, TargetWorkspace, ViewResult, ViewServer, ViewTab, ViewWindow, ViewWorkspace,
        WireBounds, WireSize, page_target, page_target_refusal, pane_target, tab_target,
        workspace_target,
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
    /// The command ends everything in the window.
    CloseWindow,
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
    pub names: Names<'a>,
    pub agents: &'a LiveAgents,
    pub size: (f64, f64),
    pub changes: Vec<Change>,
}

pub fn error(code: Code, message: impl Into<String>) -> ControlError {
    ControlError::new(code, message)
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

    /// The number a float's recorded parent names the pane at `at` by: its terminal's `zen.pane` label, else its
    /// token.
    pub fn lineage_token(&self, at: At, facts: &HashMap<String, Facts>) -> Option<i64> {
        let (token, address) = self.binding(self.page(at), at.pane);
        let label = address.and_then(|a| facts.get(&a)?.labels.get("zen.pane")?.parse().ok());
        label.or(token)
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

    /// The open pane the app calls `token`.
    pub fn pane_of(&self, token: i64) -> Option<At> {
        let is = |at: &At| self.binding(self.page(*at), at.pane).0 == Some(token);
        self.panes().into_iter().find(is)
    }

    /// The open pane that shows the terminal at `address`.
    pub fn pane_at(&self, address: &str) -> Option<At> {
        let shows = |at: &At| self.binding(self.page(*at), at.pane).1.as_deref() == Some(address);
        self.panes().into_iter().find(shows)
    }

    /// The caller's pane, `None` without one, and `not_found` for a caller no pane shows.
    pub fn caller(&self, caller: Option<&ControlCaller>) -> Result<Option<At>, ControlError> {
        let Some(token) = caller.and_then(|caller| caller.pane) else {
            return Ok(None);
        };
        let missing = || error(Code::NotFound, format!("There is no pane {token}."));
        self.pane_of(token).ok_or_else(missing).map(Some)
    }

    /// Whether the pane at `caller` started the one at `at`.
    pub fn started(&self, caller: At, at: At, facts: &HashMap<String, Facts>) -> bool {
        let machine = |at: At| self.shell.spaces[at.space].machine.as_ref().map(|m| &m.id);
        let held = &self.page(at).terminals[&at.pane];
        let caller_token = match held.page {
            Some(_) => self.binding(self.page(caller), caller.pane).0,
            None if machine(caller) == machine(at) => self.lineage_token(caller, facts),
            None => None,
        };
        caller_token.is_some() && caller_token == held.record.as_ref().and_then(|r| r.parent)
    }

    // The open pane a terminal's `zen.parent` label names, which `zen pane run --machine` writes after this server's id.
    pub(super) fn starter(&self, address: Option<&String>, fact: Option<&Facts>) -> Option<At> {
        let label = fact?.labels.get("zen.parent")?;
        let core = self.shell.core.as_ref();
        let here = core.and_then(|core| label.strip_prefix(core)?.strip_prefix('/'));
        self.pane_at(here.unwrap_or(&parent_address(address?, label)))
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

    /// Refuses a change to the workspace at `space` while its machine is offline, as the Mac's control verbs do.
    pub fn refuse_offline(&self, space: usize) -> Result<(), ControlError> {
        match self.shell.offline_refusal(space, OfflineAction::Move) {
            Some(refusal) => Err(error(Code::Refused, refusal.message)),
            None => Ok(()),
        }
    }

    fn listed(
        &self,
        caller: Option<&ControlCaller>,
        facts: &HashMap<String, Facts>,
    ) -> Vec<TargetPane> {
        let caller = self.caller(caller).ok().flatten();
        let listed = |at: At| {
            let held = &self.page(at).terminals[&at.pane];
            let (token, address) = self.binding(self.page(at), at.pane);
            let fact = address.as_ref().and_then(|address| facts.get(address));
            let starter = self.starter(address.as_ref(), fact);
            TargetPane {
                token,
                name: super::pages::listed_name(fact, held),
                address,
                started_by_caller: caller.is_some_and(|caller| {
                    self.started(caller, at, facts) || starter == Some(caller)
                }),
                page: held.page.as_ref().map(|_| super::pages::owner(held)),
            }
        };
        self.panes().into_iter().map(listed).collect()
    }

    /// The page a request names, `None` when it names none, and refused when its caller may not reach it.
    pub fn named_page(
        &self,
        req: &ControlRequest,
        facts: &HashMap<String, Facts>,
    ) -> Result<Option<At>, ControlError> {
        let Some(address) = &req.args.pane else {
            return Ok(None);
        };
        let listed = self.listed(req.caller.as_ref(), facts);
        if page_target(req.cmd, address, &listed, None).is_none() {
            return Ok(None);
        }
        let caller = match PAGE_COMMANDS.contains(&req.cmd) {
            true => self.caller(req.caller.as_ref())?,
            false => None,
        };
        let reach = caller.and_then(|caller| super::pages::page_reach(self, caller));
        match page_target_refusal(req.cmd, address, &listed, reach.as_ref(), None) {
            Some(refusal) => Err(refusal),
            None => Ok(page_target(req.cmd, address, &listed, reach.as_ref())
                .map(|index| self.panes()[index])),
        }
    }

    /// The pane a request names, its caller's without one, and the focused pane without either.
    pub fn target(
        &self,
        req: &ControlRequest,
        facts: &HashMap<String, Facts>,
    ) -> Result<At, ControlError> {
        let Some(address) = &req.args.pane else {
            let caller = self.caller(req.caller.as_ref())?;
            return Ok(caller.unwrap_or_else(|| self.current()));
        };
        if let Some(page) = self.named_page(req, facts)? {
            return Ok(page);
        }
        let listed = self.listed(req.caller.as_ref(), facts);
        pane_target(address, &listed, req.cmd == Cmd::PaneClose).map(|index| self.panes()[index])
    }

    pub fn tab_at(&self, address: &str) -> Result<(usize, i64), ControlError> {
        let spaces = self.shell.spaces.iter().enumerate();
        let open: Vec<(usize, i64)> = spaces
            .flat_map(|(space, s)| s.tabs.order().iter().map(move |&tab| (space, tab)))
            .collect();
        let listed: Vec<TargetTab> = open
            .iter()
            .map(|&(_, tab)| TargetTab {
                window: WINDOW,
                tab,
            })
            .collect();
        tab_target(address, &listed).map(|index| open[index])
    }

    pub fn tab_target(
        &self,
        tab: Option<&str>,
        caller: Option<&ControlCaller>,
    ) -> Result<(usize, i64), ControlError> {
        match tab {
            Some(address) => self.tab_at(address),
            None => {
                let at = self.caller(caller)?.unwrap_or_else(|| self.current());
                Ok((at.space, at.tab))
            }
        }
    }

    pub fn workspace_at(&self, address: &str) -> Result<usize, ControlError> {
        let listed: Vec<TargetWorkspace> = (0..self.shell.spaces.len())
            .map(|space| TargetWorkspace {
                title: self.workspace_title(space),
                folder: self.shell.spaces[space].workspace.folder.clone(),
                is_elsewhere: self.shell.spaces[space].machine.is_some(),
            })
            .collect();
        workspace_target(address, address, &listed)
    }

    pub fn workspace_target(
        &self,
        workspace: Option<&str>,
        caller: Option<&ControlCaller>,
    ) -> Result<usize, ControlError> {
        match workspace {
            Some(address) => self.workspace_at(address),
            None => Ok(self
                .caller(caller)?
                .map_or(self.shell.selected, |at| at.space)),
        }
    }

    pub fn workspace_title(&self, space: usize) -> String {
        self.names.workspace(&self.shell.spaces[space])
    }

    pub fn tab_title(&self, space: usize, tab: i64) -> String {
        self.names.tab(&self.shell.spaces[space].pages[&tab])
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
        let parent = match self.starter(address.as_ref(), fact) {
            Some(starter) => self.binding(self.page(starter), starter.pane).0,
            None => super::pages::opener(&page.terminals[&at.pane]),
        };
        ListPane {
            token,
            address,
            drawer,
            float: page.in_float_slot(at.pane).then_some(true),
            title: super::pages::listed_title(fact, at.pane),
            cwd: super::pages::listed_cwd(fact, &page.terminals[&at.pane]),
            busy: fact.is_some_and(|f| f.busy),
            process: fact.and_then(|f| f.process.clone()),
            agent: fact.and_then(|f| f.agent.clone()),
            name: super::pages::listed_name(fact, &page.terminals[&at.pane]),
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
            title: self.tab_title(space, tab),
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
        let workspaces = self.shell.in_order().into_iter();
        let workspaces = workspaces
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
