// What zen-server last reported about each terminal, whether or not a pane shows it, as the Mac's `TerminalServer` keeps.

use super::attention::{AttentionTracker, Report, Update};
use super::state::Shell;
use serde_json::Value;
use std::collections::HashMap;
use zenterm_server_client::ServerEvent;

/// The program a terminal runs in front.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Foreground {
    pub name: String,
    pub argv: Vec<String>,
    pub cwd: String,
    pub shell: bool,
}

impl Foreground {
    fn read(value: &Value) -> Option<Self> {
        value.as_object()?;
        let text = |key: &str| value[key].as_str().unwrap_or_default().to_string();
        let argv = value["argv"].as_array().into_iter().flatten();
        Some(Self {
            name: text("name"),
            argv: argv.filter_map(|a| Some(a.as_str()?.to_string())).collect(),
            cwd: text("cwd"),
            shell: value["shell"].as_bool() == Some(true),
        })
    }
}

/// One terminal's last report.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Reported {
    pub status: Option<Report>,
    pub title: String,
    /// The last title with no spinner of its own, whose task a working title repeats.
    pub resting: Option<String>,
    pub foreground: Option<Foreground>,
    /// The pane token its `zen.pane` label names, given by the app that started it.
    pub label: Option<i64>,
    /// The address its `zen.parent` label names: the terminal that started it, on the same machine.
    pub parent: Option<String>,
}

fn label(terminal: &Value) -> Option<i64> {
    terminal["labels"]["zen.pane"].as_str()?.parse().ok()
}

fn parent(terminal: &Value) -> Option<String> {
    terminal["labels"]["zen.parent"]
        .as_str()
        .map(str::to_string)
}

/// The address that reaches `parent`, a `zen.parent` label, from where `child`'s address does: a bare label names a
/// terminal on the child's own machine.
pub fn parent_address(child: &str, parent: &str) -> String {
    match child.split_once('/') {
        Some((machine, _)) if !parent.contains('/') => format!("{machine}/{parent}"),
        _ => parent.to_string(),
    }
}

impl Reported {
    fn read(terminal: &Value) -> Self {
        let mut reported = Self {
            status: status(terminal).flatten(),
            foreground: Foreground::read(&terminal["foreground"]),
            label: label(terminal),
            parent: parent(terminal),
            ..Self::default()
        };
        reported.retitle(terminal["title"].as_str().unwrap_or_default());
        reported
    }

    fn retitle(&mut self, title: &str) {
        self.title = title.to_string();
        if !zenterm_core::naming::is_working_title(title) {
            self.resting = Some(title.to_string())
        }
    }
}

// A finished terminal stays listed until the server drops it, but its program has no status left.
fn status(terminal: &Value) -> Option<Option<Report>> {
    if terminal["state"].as_str() != Some("live") {
        return Some(None);
    }
    report(&terminal["status"])
}

// None for a state this app does not know, which leaves the status as it was; Some(None) for no state.
fn report(status: &Value) -> Option<Option<Report>> {
    let text = |key: &str| status[key].as_str().unwrap_or_default();
    let Some(state) = status["state"].as_str() else {
        return Some(None);
    };
    match Update::server(state, text("app"), text("msg"), text("title"))? {
        Update::Report(report) => Some(Some(report)),
        Update::Clear => Some(None),
    }
}

/// One change read off zen-server's event stream.
#[derive(Clone, Debug, PartialEq)]
pub enum Fact {
    /// Every terminal the server lists, which replaces what was kept, and its machines by id when it lists them.
    Snapshot {
        terminals: Vec<(String, Reported)>,
        machines: Option<Vec<(String, String)>>,
        /// The listed terminals whose status is in a state this app does not know, which keep the status they had.
        unknown_status: Vec<String>,
        /// The listed terminals whose program finished.
        ended: Vec<String>,
    },
    Status(String, Option<Report>),
    Title(String, String),
    Foreground(String, Option<Foreground>),
    Removed(String),
    Label(String, i64),
    Parent(String, String),
    /// The terminal's program finished.
    Ended(String),
    Machine {
        id: String,
        name: String,
        removed: bool,
    },
}

fn machine(value: &Value) -> Option<(String, String)> {
    Some((
        value["id"].as_str()?.to_string(),
        value["name"].as_str()?.to_string(),
    ))
}

fn snapshot(params: &Value, seen: &mut u64) -> Vec<Fact> {
    *seen = params["seq"].as_u64().unwrap_or(0);
    let listed = params["terminals"].as_array().into_iter().flatten();
    let terminals: Vec<(String, Reported)> = listed
        .clone()
        .filter_map(|t| Some((t["address"].as_str()?.to_string(), Reported::read(t))))
        .collect();
    let ended = listed
        .clone()
        .filter(|t| t["state"].as_str() == Some("finished"))
        .filter_map(|t| Some(t["address"].as_str()?.to_string()))
        .collect();
    let unknown_status = listed
        .filter(|t| status(t).is_none())
        .filter_map(|t| Some(t["address"].as_str()?.to_string()))
        .collect();
    let machines = params["machines"]
        .as_array()
        .map(|machines| machines.iter().filter_map(machine).collect());
    vec![Fact::Snapshot {
        terminals,
        machines,
        unknown_status,
        ended,
    }]
}

/// The facts in `event`. `seen` is the `seq` of the last snapshot, which an event at or below is already part of.
pub fn read(event: &ServerEvent, seen: &mut u64) -> Vec<Fact> {
    let message = match event {
        ServerEvent::Snapshot(params) => return snapshot(params, seen),
        ServerEvent::Event(message) => message,
        ServerEvent::Disconnected | ServerEvent::Stopped => return vec![],
    };
    let params = &message["params"];
    match message["method"].as_str() {
        Some("missed") => return snapshot(params, seen),
        Some("event") => (),
        _ => return vec![],
    }
    if params["seq"].as_u64().unwrap_or(u64::MAX) <= *seen {
        return vec![];
    }
    let data = &params["data"];
    let kind = params["type"].as_str();
    if kind == Some("machine") {
        return machine(data)
            .map(|(id, name)| Fact::Machine {
                id,
                name,
                removed: data["state"].as_str() == Some("removed"),
            })
            .into_iter()
            .collect();
    }
    let Some(address) = params["terminal"].as_str().map(str::to_string) else {
        return vec![];
    };
    match kind {
        Some("status") => report(&data["status"])
            .map(|status| Fact::Status(address, status))
            .into_iter()
            .collect(),
        Some("title") => vec![Fact::Title(
            address,
            data["title"].as_str().unwrap_or_default().into(),
        )],
        Some("foreground") => vec![Fact::Foreground(address, Foreground::read(data))],
        Some("created" | "restarted") => {
            let mut facts = vec![];
            if let Some(label) = label(data) {
                facts.push(Fact::Label(address.clone(), label))
            }
            if let Some(parent) = parent(data) {
                facts.push(Fact::Parent(address.clone(), parent))
            }
            facts.push(Fact::Foreground(
                address.clone(),
                Foreground::read(&data["foreground"]),
            ));
            if let Some(status) = report(&data["status"]) {
                facts.push(Fact::Status(address.clone(), status))
            }
            if let Some(title) = data["title"].as_str() {
                facts.push(Fact::Title(address, title.into()))
            }
            facts
        }
        Some("lost") => vec![
            Fact::Foreground(address.clone(), None),
            Fact::Status(address, None),
        ],
        Some("finished") => vec![
            Fact::Foreground(address.clone(), None),
            Fact::Status(address.clone(), None),
            Fact::Ended(address),
        ],
        Some("removed") => vec![Fact::Removed(address)],
        Some("labels") => {
            let parent = parent(data).map(|parent| Fact::Parent(address.clone(), parent));
            let label = label(data).map(|label| Fact::Label(address, label));
            label.into_iter().chain(parent).collect()
        }
        _ => vec![],
    }
}

/// What applying facts changed: each terminal's status, and whether a title or a foreground did.
#[derive(Debug, Default, PartialEq)]
pub struct Applied {
    /// By address. `kept` marks a status from before this app saw it: a snapshot's, not a live event's.
    pub statuses: Vec<Status>,
    pub renamed: bool,
    /// The terminals whose program is gone: a foreground the server reads back at the shell, and a program that
    /// finished. A terminal a snapshot leaves out or the server removes, a `lost` or restarted program and a machine
    /// renamed or removed are not, since the Mac ends an agent only from its own pane's terminal.
    pub exits: Vec<String>,
}

#[derive(Debug, PartialEq)]
pub struct Status {
    pub address: String,
    pub update: Update,
    pub kept: bool,
}

/// Every terminal's last report, on this machine and every added one.
#[derive(Default)]
pub struct TerminalReports {
    terminals: HashMap<String, Reported>,
    machines: HashMap<String, String>,
}

impl TerminalReports {
    pub fn get(&self, address: &str) -> Option<&Reported> {
        self.terminals.get(address)
    }

    /// The `zen.pane` label of the terminal at `address`.
    pub fn label(&self, address: &str) -> Option<i64> {
        self.get(address)?.label
    }

    /// The `zen.pane` label of the terminal that started the one at `address`, by its `zen.parent` label.
    pub fn parent_label(&self, address: &str) -> Option<i64> {
        let parent = self.get(address)?.parent.as_deref()?;
        self.label(&parent_address(address, parent))
    }

    /// The folder the terminal at `address` last reported, `None` while it reports none, as before it starts.
    pub fn folder(&self, address: &str) -> Option<&str> {
        let front = self.get(address)?.foreground.as_ref()?;
        Some(front.cwd.as_str()).filter(|cwd| !cwd.is_empty())
    }

    /// The status kept for `address`, for a pane that shows it from now on.
    pub fn status(&self, address: &str) -> Option<&Report> {
        self.get(address)?.status.as_ref()
    }

    fn set_title(&mut self, address: &str, title: &str) -> bool {
        let reported = self.terminals.entry(address.to_string()).or_default();
        let changed = reported.title != title;
        reported.retitle(title);
        changed
    }

    pub fn apply(&mut self, facts: Vec<Fact>) -> Applied {
        let mut applied = Applied::default();
        for fact in facts {
            self.apply_one(fact, &mut applied)
        }
        applied
    }

    fn set_status(&mut self, address: &str, status: Option<Report>, kept: bool, out: &mut Applied) {
        let reported = self.terminals.entry(address.to_string()).or_default();
        if reported.status == status {
            return;
        }
        reported.status = status.clone();
        out.statuses.push(Status {
            address: address.to_string(),
            update: status.map_or(Update::Clear, Update::Report),
            kept,
        })
    }

    fn drop_where(&mut self, gone: impl Fn(&str) -> bool, out: &mut Applied) {
        let addresses: Vec<String> = self.terminals.keys().filter(|a| gone(a)).cloned().collect();
        for address in addresses {
            self.set_status(&address, None, true, out);
            self.terminals.remove(&address);
            out.renamed = true;
        }
    }

    fn apply_one(&mut self, fact: Fact, out: &mut Applied) {
        match fact {
            Fact::Snapshot {
                terminals,
                machines,
                unknown_status,
                ended,
            } => {
                if let Some(machines) = machines {
                    for (id, name) in &machines {
                        self.name_machine(id, name, out)
                    }
                }
                let listed: std::collections::HashSet<String> = terminals
                    .iter()
                    .map(|(address, _)| address.clone())
                    .collect();
                self.drop_where(|address| !listed.contains(address), out);
                out.exits.extend(ended);
                for (address, mut reported) in terminals {
                    if reported.foreground.as_ref().is_some_and(|f| f.shell) {
                        out.exits.push(address.clone())
                    }
                    if unknown_status.contains(&address) {
                        reported.status = self.status(&address).cloned();
                    }
                    self.set_status(&address, reported.status.clone(), true, out);
                    let kept = self.terminals.entry(address).or_default();
                    out.renamed |=
                        kept.title != reported.title || kept.foreground != reported.foreground;
                    let resting = reported.resting.clone().or(kept.resting.take());
                    *kept = Reported {
                        resting,
                        ..reported
                    };
                }
            }
            Fact::Status(address, status) => self.set_status(&address, status, false, out),
            Fact::Title(address, title) => out.renamed |= self.set_title(&address, &title),
            Fact::Foreground(address, foreground) => {
                if foreground.as_ref().is_some_and(|f| f.shell) {
                    out.exits.push(address.clone())
                }
                let reported = self.terminals.entry(address).or_default();
                out.renamed |= reported.foreground != foreground;
                reported.foreground = foreground;
            }
            Fact::Ended(address) => out.exits.push(address),
            Fact::Label(address, label) => {
                self.terminals.entry(address).or_default().label = Some(label)
            }
            Fact::Parent(address, parent) => {
                self.terminals.entry(address).or_default().parent = Some(parent)
            }
            Fact::Removed(address) => self.drop_where(|a| a == address, out),
            Fact::Machine { id, name, removed } => {
                if removed {
                    let prefix = format!("{name}/");
                    self.drop_where(|address| address.starts_with(&prefix), out);
                    self.machines.remove(&id);
                } else {
                    self.name_machine(&id, &name, out)
                }
            }
        }
    }

    // A rename keeps the machine's id, and its terminals follow it to their new addresses.
    fn name_machine(&mut self, id: &str, name: &str, out: &mut Applied) {
        let Some(old) = self.machines.insert(id.to_string(), name.to_string()) else {
            return;
        };
        if old == name {
            return;
        }
        let prefix = format!("{old}/");
        let moved: Vec<String> = self
            .terminals
            .keys()
            .filter(|a| a.starts_with(&prefix))
            .cloned()
            .collect();
        for address in moved {
            let reported = self.terminals.remove(&address).unwrap_or_default();
            let renamed = format!("{name}/{}", &address[prefix.len()..]);
            if let Some(status) = reported.status.clone() {
                out.statuses.push(Status {
                    address: renamed.clone(),
                    update: Update::Report(status),
                    kept: true,
                })
            }
            self.terminals.insert(renamed, reported);
            out.renamed = true;
        }
    }
}

/// The kept status of each terminal a pane shows that has no report yet, by pane.
pub fn unshown(
    shell: &Shell,
    reports: &TerminalReports,
    attention: &AttentionTracker,
) -> Vec<(i64, Update)> {
    let pages = shell.spaces.iter().flat_map(|space| space.pages.values());
    let panes = pages.flat_map(|page| page.terminals.iter());
    panes
        .filter(|(pane, _)| attention.report(**pane).is_none())
        .filter_map(|(&pane, terminal)| {
            let report = reports.status(terminal.terminal.as_deref()?)?;
            Some((pane, Update::Report(report.clone())))
        })
        .collect()
}

/// Keeps each pane's folder at the one its terminal last reported, as the Mac reads `currentDirectory` before its
/// stored folder. A terminal that reports none, as while its machine is away, keeps the folder it had. Answers whether
/// any changed.
pub fn follow_folders(shell: &mut Shell, reports: &TerminalReports) -> bool {
    let pages = shell
        .spaces
        .iter_mut()
        .flat_map(|space| space.pages.values_mut());
    let mut changed = false;
    for terminal in pages.flat_map(|page| page.terminals.values_mut()) {
        let reported = terminal.terminal.as_deref().and_then(|a| reports.folder(a));
        if let Some(folder) = reported.filter(|folder| terminal.cwd.as_deref() != Some(folder)) {
            terminal.cwd = Some(folder.to_string());
            changed = true
        }
    }
    changed
}

#[cfg(test)]
#[path = "terminals_tests.rs"]
mod tests;
