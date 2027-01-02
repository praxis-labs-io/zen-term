// What a close ends in this window, as the core's close rules read it, for `zen` and for a person.

use super::{
    ops::Terminals,
    pages::{listed_name, listed_title},
    scene::{At, Facts, Scene, WINDOW},
};
use crate::chrome::{
    state::{Shell, Slot},
    terminals::{Reported, TerminalReports},
};
use crate::features::tool_floats::tool_floats::Live;
use zenterm_core::{
    close_stakes::{
        CloseFacts, CloseStakes, Closing, FamilyPane, FamilyPlace, FamilyTab, FamilyWindow,
        WarningText, close_consequences, close_refusal, close_warning_text, family_stakes,
        stopped_pane_name,
    },
    control::{ControlError, ControlErrorCode as Code, ControlErrorDetails, ListPane},
};

const SCRATCH: &str = "Scratch";

/// What a close names.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Target {
    Pane(At),
    Tab { space: usize, tab: i64 },
    Workspace(usize),
}

struct Ending {
    busy_named: Vec<At>,
    busy_children: Vec<At>,
    idle_children: Vec<At>,
    closes_window: bool,
}

fn heard(reported: &Reported, name: Option<String>) -> Facts {
    let front = reported.foreground.as_ref();
    let pane = reported.label.map(|label| label.to_string());
    let labels = [
        ("zen.pane", pane),
        ("zen.parent", reported.parent.clone()),
        ("zen.name", name),
    ];
    Facts {
        busy: front.is_some_and(|front| !front.shell),
        title: Some(reported.title.clone()).filter(|title| !title.is_empty()),
        labels: labels
            .into_iter()
            .filter_map(|(key, value)| Some((key.to_string(), value?)))
            .collect(),
        ..Facts::default()
    }
}

/// What the app last heard of each terminal in `shell`, for a close with no time to ask the server.
pub fn last_heard(shell: &Shell, reports: &TerminalReports) -> Terminals {
    let pages = shell.spaces.iter().flat_map(|space| space.pages.values());
    let panes = pages.flat_map(|page| page.terminals.values()).map(|held| {
        let name = held.record.as_ref().and_then(|record| record.name.clone());
        (held.terminal.as_ref(), name)
    });
    let tools = shell.tools.all().iter();
    panes
        .chain(tools.map(|live| (live.address.as_ref(), None)))
        .filter_map(|(address, name)| Some((address?, name)))
        .filter_map(|(address, name)| Some((address.clone(), heard(reports.get(address)?, name))))
        .collect()
}

fn tool_runs(live: &Live, facts: &Terminals) -> bool {
    let fact = live.address.as_ref().and_then(|address| facts.get(address));
    fact.is_some_and(|fact| fact.busy)
}

impl Shell {
    /// Closes every workspace, on every machine, and leaves one new one here.
    pub fn start_over(&mut self) {
        self.spaces.clear();
        self.selected = 0;
        _ = self.open_workspace(None)
    }
}

impl Scene<'_> {
    fn fact<'f>(&self, at: At, facts: &'f Terminals) -> Option<&'f Facts> {
        let (_, address) = self.binding(self.page(at), at.pane);
        facts.get(&address?)
    }

    fn is_busy(&self, at: At, facts: &Terminals) -> bool {
        self.fact(at, facts).is_some_and(|fact| fact.busy)
    }

    fn family_place(&self, at: At) -> FamilyPlace {
        let page = self.page(at);
        match page.slot(at.pane) {
            Some(Slot::Bottom) => FamilyPlace::BottomDrawer,
            Some(Slot::Right) => FamilyPlace::RightDrawer,
            Some(Slot::Scratch) => FamilyPlace::Scratch,
            None if page.is_float(at.pane) => FamilyPlace::Float,
            None => FamilyPlace::Tree,
        }
    }

    fn parent(&self, at: At, facts: &Terminals) -> Option<At> {
        let (_, address) = self.binding(self.page(at), at.pane);
        let recorded = |other: &At| self.started(*other, at, facts);
        self.starter(address.as_ref(), self.fact(at, facts))
            .or_else(|| self.panes().into_iter().find(recorded))
    }

    // A page here stays open when the pane that opened it closes.
    fn family_pane(&self, at: At, facts: &Terminals) -> FamilyPane {
        let page = self.page(at);
        let held = &page.terminals[&at.pane];
        let is_page = held.page.is_some();
        let recorded = held.record.as_ref().is_some_and(|r| r.outlives_parent);
        let reports_agent = self
            .fact(at, facts)
            .is_some_and(|fact| fact.agent.is_some());
        FamilyPane {
            id: at.pane,
            window: WINDOW,
            tab: at.tab,
            place: self.family_place(at),
            parent: self.parent(at, facts).map(|parent| parent.pane),
            outlives_parent: is_page || recorded,
            is_busy: self.is_busy(at, facts),
            is_visible: !page.in_float_slot(at.pane) || page.floating == Some(at.pane),
            is_page,
            runs_agent: reports_agent || self.names.attention.report(at.pane).is_some(),
        }
    }

    fn named_by(&self, target: Target) -> Vec<At> {
        match target {
            Target::Pane(at) => vec![at],
            Target::Tab { space, tab } => self.tab_panes(space, tab),
            Target::Workspace(space) => {
                let tabs = self.shell.spaces[space].tabs.order().iter();
                tabs.flat_map(|&tab| self.tab_panes(space, tab)).collect()
            }
        }
    }

    fn ending(&self, target: Target, facts: &Terminals, spared: Option<i64>) -> Ending {
        let panes = self.panes();
        let tabs_of = |space: usize| self.shell.spaces[space].tabs.order().to_vec();
        let tabs = match target {
            Target::Pane(_) => vec![],
            Target::Tab { tab, .. } => vec![tab],
            Target::Workspace(space) => tabs_of(space),
        };
        let window = WINDOW;
        let stakes = family_stakes(
            vec![FamilyWindow {
                id: window,
                tabs: (0..self.shell.spaces.len()).flat_map(tabs_of).collect(),
            }],
            window,
            panes
                .iter()
                .map(|&at| self.family_pane(at, facts))
                .collect(),
            tabs.into_iter()
                .map(|tab| FamilyTab { window, tab })
                .collect(),
            match target {
                Target::Pane(at) => vec![at.pane],
                _ => vec![],
            },
            spared,
        );
        let places = |ids: Vec<i64>| {
            let at = |id| panes.iter().find(|at| at.pane == id).copied();
            ids.into_iter().filter_map(at).collect()
        };
        let named = self.named_by(target).into_iter();
        Ending {
            busy_named: named
                .filter(|at| self.is_busy(*at, facts) && spared != Some(at.pane))
                .collect(),
            busy_children: places(stakes.running),
            idle_children: places(stakes.cascaded),
            closes_window: stakes.closes_owner_window,
        }
    }

    /// Whether closing `target`, which a refusal calls `name`, closes the window too. Refused without `force` when it
    /// does, or when it stops something other than `spared`, a pane its own parent closes.
    pub fn close_for_zen(
        &self,
        target: Target,
        name: &str,
        force: bool,
        facts: &Terminals,
        spared: Option<i64>,
    ) -> Result<bool, ControlError> {
        let ending = self.ending(target, facts, spared);
        match self.close_refusal(name, &ending, facts) {
            Some(refusal) if !force => Err(refusal),
            _ => Ok(ending.closes_window),
        }
    }

    /// Whether closing `target` leaves the window no tab.
    pub fn closes_window(&self, target: Target, facts: &Terminals) -> bool {
        self.ending(target, facts, None).closes_window
    }

    fn close_refusal(
        &self,
        name: &str,
        ending: &Ending,
        facts: &Terminals,
    ) -> Option<ControlError> {
        let running = ending.busy_named.iter().chain(&ending.busy_children);
        let panes: Vec<ListPane> = running.map(|&at| self.list_pane(at, facts)).collect();
        let floats = match ending.closes_window {
            true => self.running_tools(facts, |_| true),
            false => vec![],
        };
        let stakes = CloseStakes {
            closes_window: ending.closes_window,
            closes_other_windows: 0,
            is_running: !panes.is_empty(),
        };
        let named = panes.iter().map(|pane| {
            let title = Some(pane.title.clone()).filter(|title| !title.is_empty());
            let token = pane.token.map(|token| token.to_string());
            let address = pane.address.clone().or(token).unwrap_or_default();
            let name = pane.name.clone().or(title);
            name.unwrap_or_else(|| format!("pane {address}"))
        });
        let stopping = named.chain(floats.iter().cloned()).collect();
        let message = close_refusal(name.to_string(), stakes, stopping)?;
        let details = ControlErrorDetails {
            panes,
            floats,
            closes_window: ending.closes_window,
            files: None,
            lost_commits: None,
        };
        Some(ControlError::with_details(Code::Refused, message, details))
    }

    /// What a person confirms before closing `target`, or `None` when it stops nothing and keeps the window.
    pub fn close_warning(&self, target: Target, facts: &Terminals) -> Option<WarningText> {
        let ending = self.ending(target, facts, None);
        let (closing, is_running, inside) = match target {
            Target::Pane(at) => {
                let tiled = self.page(at).tree.leaf_ids();
                let is_last = tiled == [at.pane];
                let busy = self.is_busy(at, facts);
                let (_, address) = self.binding(self.page(at), at.pane);
                let program = address.filter(|_| busy);
                let closing = Closing::Pane {
                    place: self.family_place(at),
                    program: program.and_then(|address| self.names.running_program(&address)),
                    is_last,
                };
                let runs = match is_last {
                    true => self.tab_runs(at.space, at.tab, facts),
                    false => busy,
                };
                (closing, runs, vec![])
            }
            Target::Tab { space, tab } => (
                Closing::Tab,
                self.tab_runs(space, tab, facts),
                self.hidden_running(space, tab, facts),
            ),
            Target::Workspace(space) => (
                Closing::Workspace {
                    name: self.workspace_title(space),
                },
                self.space_runs(space, facts),
                self.running_tabs(space, facts),
            ),
        };
        let named = |panes: &[At]| -> Vec<String> {
            panes
                .iter()
                .map(|&at| self.stopped_name(at, facts))
                .collect()
        };
        let stops = match ending.closes_window {
            true => self.running_in_window(facts),
            false => [inside, named(&ending.busy_children)].concat(),
        };
        let spaces = 0..self.shell.spaces.len();
        let window_is_running = spaces
            .into_iter()
            .any(|space| self.space_runs(space, facts))
            || !self.running_tools(facts, |_| true).is_empty();
        let consequences = close_consequences(CloseFacts {
            closing,
            is_running,
            closes_window: ending.closes_window,
            window_is_running,
            stops,
            also_closes: named(&ending.idle_children),
            other_windows: 0,
        })?;
        Some(close_warning_text(consequences))
    }

    /// What a person confirms before closing the tool float in `pane`, or `None` while it runs nothing.
    pub fn tool_warning(&self, pane: i64, facts: &Terminals) -> Option<WarningText> {
        let live = self.shell.tools.live(pane)?;
        let is_running = tool_runs(live, facts);
        let program = live.address.as_deref();
        let consequences = close_consequences(CloseFacts {
            closing: Closing::Pane {
                place: FamilyPlace::Float,
                program: program.and_then(|address| self.names.running_program(address)),
                is_last: false,
            },
            is_running,
            closes_window: false,
            window_is_running: is_running,
            stops: vec![],
            also_closes: vec![],
            other_windows: 0,
        })?;
        Some(close_warning_text(consequences))
    }

    fn tab_runs(&self, space: usize, tab: i64, facts: &Terminals) -> bool {
        let mut panes = self.tab_panes(space, tab).into_iter();
        panes.any(|at| self.is_busy(at, facts))
    }

    fn space_runs(&self, space: usize, facts: &Terminals) -> bool {
        let mut tabs = self.shell.spaces[space].tabs.order().iter();
        tabs.any(|&tab| self.tab_runs(space, tab, facts))
    }

    fn running_tools(&self, facts: &Terminals, include: impl Fn(&Live) -> bool) -> Vec<String> {
        let running = self.shell.tools.all().iter();
        let mut titles: Vec<String> = running
            .filter(|live| tool_runs(live, facts) && include(live))
            .map(|live| live.float.title.clone())
            .collect();
        titles.sort();
        titles
    }

    fn running_tabs(&self, space: usize, facts: &Terminals) -> Vec<String> {
        let tabs = self.shell.spaces[space].tabs.order().iter();
        tabs.filter(|&&tab| self.tab_runs(space, tab, facts))
            .map(|&tab| self.tab_title(space, tab))
            .collect()
    }

    fn hidden_running(&self, space: usize, tab: i64, facts: &Terminals) -> Vec<String> {
        let page = &self.shell.spaces[space].pages[&tab];
        let drawers = [Slot::Bottom, Slot::Right]
            .into_iter()
            .filter(|&slot| !page.shown[slot as usize])
            .filter_map(|slot| page.panels[slot as usize]);
        let hidden = |pane: &i64| page.floating != Some(*pane);
        let scratch = page.panels[Slot::Scratch as usize].filter(hidden);
        let panes = drawers.chain(page.float_panes().filter(hidden));
        let runs = |pane: &i64| {
            self.is_busy(
                At {
                    space,
                    tab,
                    pane: *pane,
                },
                facts,
            )
        };
        panes
            .filter(runs)
            .map(|pane| match page.slot(pane) {
                Some(_) => self.drawer_name(At { space, tab, pane }),
                None => self.stopped_name(At { space, tab, pane }, facts),
            })
            .chain(scratch.filter(runs).map(|_| SCRATCH.to_string()))
            .collect()
    }

    fn running_in_window(&self, facts: &Terminals) -> Vec<String> {
        let spaces = self.shell.spaces.len();
        let named = if spaces > 1 {
            (0..spaces)
                .filter(|&space| self.space_runs(space, facts))
                .map(|space| self.workspace_title(space))
                .collect()
        } else if self.shell.space().tabs.order().len() > 1 {
            self.running_tabs(self.shell.selected, facts)
        } else {
            self.hidden_running(self.shell.selected, self.shell.space().active(), facts)
        };
        let shown = self.shell.tools.shown().map(|shown| shown.pane);
        [
            named,
            self.running_tools(facts, |live| Some(live.pane) != shown),
        ]
        .concat()
    }

    fn drawer_name(&self, at: At) -> String {
        stopped_pane_name(None, self.family_place(at), String::new(), at.pane)
    }

    fn stopped_name(&self, at: At, facts: &Terminals) -> String {
        let held = &self.page(at).terminals[&at.pane];
        let fact = self.fact(at, facts);
        let (token, _) = self.binding(self.page(at), at.pane);
        stopped_pane_name(
            listed_name(fact, held),
            self.family_place(at),
            listed_title(fact, at.pane),
            token.unwrap_or(at.pane),
        )
    }
}
