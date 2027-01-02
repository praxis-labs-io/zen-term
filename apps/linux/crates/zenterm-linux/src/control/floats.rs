// Float panes over the control socket: a `float` placement, `pane.dock`, and `pane.move` with `float`.

use super::ops::{Done, Terminals, layout, remove_tab, shown};
use super::scene::{At, Change, Scene, error};
use crate::chrome::{state::terminal, terminals::parent_address};
use crate::features::{
    agents::lineage::{self, Lineage},
    panes::floats::{DockRefusal, lineage_parent},
};
use std::collections::HashMap;
use zenterm_core::{
    control::{
        ControlError, ControlErrorCode as Code, ControlRequest, PaneAddress, PaneBoundsResult,
    },
    layout::Terminal,
    panes::PaneTree,
};

/// Why the terminal's server did not change whether a terminal ends with its parent.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ParentFailure {
    /// The server is older than the call. The added machine whose server it is, `None` for this one's.
    Unsupported(Option<String>),
    /// The answer was lost and the terminal's record does not show the change.
    Unconfirmed,
    Failed(String),
}

/// A pane whose terminal is about to outlive its parent or end with it again, as the shell held it before the call.
#[derive(Clone, Debug, PartialEq)]
pub struct Lifetime {
    pub token: i64,
    pub address: String,
    /// Whether the layout records it as outliving its parent now.
    pub outlived: bool,
}

fn machine_word(machine: Option<&str>) -> &str {
    machine.unwrap_or("this machine")
}

/// The machine name an address carries, `None` for this server's.
fn address_machine(address: &str) -> Option<&str> {
    address.split_once('/').map(|(machine, _)| machine)
}

fn binding(sc: &Scene, at: At) -> (i64, Option<String>) {
    let (token, address) = sc.binding(sc.page(at), at.pane);
    (token.unwrap_or(at.pane), address)
}

/// Adds a hidden float pane to the tab whose key is `tab_key` in a workspace on the machine named `machine`, `None`
/// for this server, showing what `leaf` gives for its workspace's folder. Answers `None` when no such tab is open.
pub fn place(
    sc: &mut Scene,
    tab_key: &str,
    machine: Option<&str>,
    leaf: impl Fn(&str) -> Terminal,
    focus: bool,
) -> Option<At> {
    let at = sc.panes().into_iter().find(|at| {
        let on = sc.shell.spaces[at.space].machine.as_ref();
        on.map(|m| m.name.as_str()) == machine
            && sc
                .page(*at)
                .tab
                .key
                .to_string()
                .eq_ignore_ascii_case(tab_key)
    })?;
    let folder = sc.shell.spaces[at.space].workspace.folder.clone();
    let id = sc.shell.mint();
    sc.page_mut(at.space, at.tab).add_float(id, leaf(&folder));
    let placed = At { pane: id, ..at };
    if focus {
        shown(sc, placed, true);
    }
    Some(placed)
}

/// The float pane.dock names, checked before its server call.
pub fn dock_target(
    sc: &mut Scene,
    req: &ControlRequest,
    facts: &Terminals,
) -> Result<Lifetime, ControlError> {
    let at = sc.target(req.args.pane.as_ref(), req.caller.as_ref(), facts)?;
    let (token, address) = binding(sc, at);
    let page = sc.page(at);
    if !page.is_float(at.pane) {
        return Err(error(
            Code::BadRequest,
            format!("Pane {token} is not an agent float, and pane.dock docks only those."),
        ));
    }
    let address =
        address.ok_or_else(|| error(Code::Failed, "The float's terminal has not started."))?;
    let space = &sc.shell.spaces[at.space];
    let workspace = space.machine.as_ref().map(|m| m.name.as_str());
    let runs_on = address_machine(&address);
    if runs_on != workspace {
        return Err(error(
            Code::Refused,
            format!(
                "The float runs on {}. A tab's panes all run on its workspace's machine.",
                machine_word(runs_on)
            ),
        ));
    }
    match page.dock_refusal(at.pane, sc.canvas()) {
        Some(refusal) => Err(dock_refusal(refusal, token)),
        None => Ok(Lifetime {
            token,
            address,
            outlived: outlives(&page.terminals[&at.pane]),
        }),
    }
}

fn outlives(terminal: &Terminal) -> bool {
    terminal.record.as_ref().is_some_and(|r| r.outlives_parent)
}

fn dock_refusal(refusal: DockRefusal, token: i64) -> ControlError {
    match refusal {
        DockRefusal::NotFloat => error(
            Code::BadRequest,
            format!("Pane {token} is not an agent float, and pane.dock docks only those."),
        ),
        DockRefusal::FocusMode | DockRefusal::NoRoom => error(Code::Refused, refusal.message()),
    }
}

/// What a refused `terminal.outlive_parent` means for pane.dock.
pub fn dock_failure(failure: ParentFailure) -> ControlError {
    match failure {
        ParentFailure::Unsupported(machine) => error(
            Code::Refused,
            format!(
                "ZenTerm Server on {} is older than this app. Update it, then dock the float.",
                machine_word(machine.as_deref())
            ),
        ),
        ParentFailure::Unconfirmed => error(
            Code::Failed,
            "The server did not answer. The float may already outlive its parent.",
        ),
        ParentFailure::Failed(detail) => error(
            Code::Failed,
            format!("The server did not let the float outlive its parent: {detail}"),
        ),
    }
}

/// Docks the float the server now lets outlive its parent, and answers its new bounds.
pub fn dock(sc: &mut Scene, target: &Lifetime, focus: bool) -> Result<Done, ControlError> {
    let found = sc.find_pane(&PaneAddress::Token(target.token), &Default::default());
    let at = found.map_err(|_| {
        error(
            Code::NotFound,
            format!("Pane {} closed before it docked.", target.token),
        )
    })?;
    let canvas = sc.canvas();
    sc.shell
        .dock((at.space, at.tab), at.pane, canvas, focus)
        .map_err(|refusal| dock_refusal(refusal, target.token))?;
    if focus {
        shown(sc, at, true);
    }
    sc.changes.push(Change::Render);
    let bounds = sc.bounds(at).ok_or_else(|| {
        let message = format!(
            "Pane {} docked, and its tab has not drawn it.",
            target.token
        );
        error(Code::Failed, message)
    })?;
    Done::of(&PaneBoundsResult {
        pane: target.token,
        address: Some(target.address.clone()),
        bounds,
    })
}

/// Records that pane `token` outlives its parent, after a set-back that failed.
pub fn record_outlives(sc: &mut Scene, token: i64, outlives: bool) {
    if let Ok(at) = sc.find_pane(&PaneAddress::Token(token), &Default::default()) {
        sc.page_mut(at.space, at.tab)
            .outlive_parent(at.pane, outlives);
        sc.changes.push(Change::Render);
    }
}

fn moved(token: i64, code: Code, why: &str) -> ControlError {
    error(code, format!("Pane {token} did not move. {why}"))
}

// The `zen.pane` label of the terminal that the `zen.parent` label of the terminal at `address` names.
fn parent_label(facts: &Terminals, address: &str) -> Option<i64> {
    let parent = facts.get(address)?.labels.get("zen.parent")?;
    let named = parent_address(address, parent);
    facts.get(&named)?.labels.get("zen.pane")?.parse().ok()
}

// Each open pane on the machine `machine` by its lineage token: its parent, whether an agent runs in it, and where it is.
fn lineage_of(sc: &Scene, facts: &Terminals, machine: Option<&str>) -> HashMap<i64, (Lineage, At)> {
    let mut all: HashMap<i64, (Lineage, At)> = HashMap::new();
    for at in sc.panes() {
        let space = &sc.shell.spaces[at.space];
        if space.machine.as_ref().map(|m| m.id.as_str()) != machine {
            continue;
        }
        let Some(token) = sc.lineage_token(at, facts) else {
            continue;
        };
        let (_, address) = sc.binding(sc.page(at), at.pane);
        let held = &sc.page(at).terminals[&at.pane];
        let parent = lineage_parent(held, address.as_deref(), |a| parent_label(facts, a));
        let runs_agent = address
            .and_then(|a| facts.get(&a))
            .is_some_and(|f| f.agent.is_some());
        let own = Lineage { parent, runs_agent };
        let shared = all.get(&token).map(|&(other, _)| other.shared_with(own));
        all.insert(token, (shared.unwrap_or(own), at));
    }
    all
}

/// The pane `pane.move` with `float` names and the tab of the agent's pane that started it, checked before and again
/// after its server call.
pub fn float_target(
    sc: &mut Scene,
    req: &ControlRequest,
    facts: &Terminals,
) -> Result<(Lifetime, At, At), ControlError> {
    let a = &req.args;
    let others = [
        a.toward.is_some(),
        a.beside.is_some(),
        a.between.is_some(),
        a.swap.is_some(),
        a.layout_edge.is_some(),
        a.tab.is_some(),
        a.edge.is_some(),
        a.scratch.is_some(),
        a.new_tab.is_some(),
        a.workspace.is_some(),
    ];
    if others.contains(&true) {
        return Err(error(
            Code::BadRequest,
            "pane.move takes float alone, with no other place.",
        ));
    }
    let at = sc.target(a.pane.as_ref(), req.caller.as_ref(), facts)?;
    sc.refuse_offline(at.space)?;
    let (token, address) = binding(sc, at);
    let page = sc.page(at);
    let held = &page.terminals[&at.pane];
    if page.is_float(at.pane) {
        let why = "A float stays with the pane that started it. Move a pane from the tab's layout, a drawer or \
                   Scratch.";
        return Err(moved(token, Code::BadRequest, why));
    }
    if held.page.is_some() {
        return Err(moved(
            token,
            Code::BadRequest,
            "A page cannot move to a float.",
        ));
    }
    let outlived = outlives(held);
    let parent = lineage_parent(held, address.as_deref(), |a| parent_label(facts, a));
    let Some(parent) = parent else {
        let why = "No agent started this pane, so it has no float to move to.";
        return Err(moved(token, Code::Refused, why));
    };
    let machine = sc.shell.spaces[at.space]
        .machine
        .as_ref()
        .map(|m| m.id.clone());
    let open = lineage_of(sc, facts, machine.as_deref());
    let Some(&(_, over)) = open.get(&parent) else {
        let why = "The pane that started this one is closed, so it has no float to move to.";
        return Err(moved(token, Code::Refused, why));
    };
    let pane = |t: i64| open.get(&t).map(|&(lineage, _)| lineage);
    if lineage::agent_pane(parent, pane).is_none() {
        let why = "The agent that started this pane has ended, so it has no float to move to.";
        return Err(moved(token, Code::Refused, why));
    }
    let address = address.ok_or_else(|| {
        let why = "The pane has not started. Move it once it has.";
        moved(token, Code::Failed, why)
    })?;
    let target = Lifetime {
        token,
        address,
        outlived,
    };
    Ok((target, at, over))
}

/// What a refused `terminal.end_with_parent` means for a move to a float.
pub fn float_failure(failure: ParentFailure, token: i64) -> ControlError {
    match failure {
        ParentFailure::Unsupported(machine) => {
            let why = format!(
                "ZenTerm Server on {} is older than this app. Update it, then move the pane.",
                machine_word(machine.as_deref())
            );
            moved(token, Code::Refused, &why)
        }
        ParentFailure::Unconfirmed => moved(
            token,
            Code::Failed,
            "The server did not answer. The pane may already end with its parent.",
        ),
        ParentFailure::Failed(detail) => {
            let why = format!("The server did not let the pane end with its parent: {detail}");
            moved(token, Code::Failed, &why)
        }
    }
}

/// Moves the pane into its agent's tab as a hidden float that ends with its parent, and answers that tab's layout.
pub fn float_back(
    sc: &mut Scene,
    req: &ControlRequest,
    facts: &Terminals,
) -> Result<Done, ControlError> {
    let (_, at, over) = float_target(sc, req, facts)?;
    let held = sc.page(at).terminals[&at.pane].clone();
    let folder = sc.shell.spaces[at.space].workspace.folder.clone();
    let last = sc
        .shell
        .spaces
        .iter()
        .map(|s| s.tabs.order().len())
        .sum::<usize>()
        == 1;
    let fresh = sc.shell.mint();
    let page = sc.page_mut(at.space, at.tab);
    let alone = page.tree.contains(at.pane) && page.tree.leaf_ids().len() == 1;
    let closes =
        alone && !last && page.terminals.len() == 1 && (at.space, at.tab) != (over.space, over.tab);
    if let Some(slot) = page.slot(at.pane) {
        page.hide(at.pane);
        page.panels[slot as usize] = None;
    } else if alone && !closes {
        let cwd = held.cwd.clone().unwrap_or(folder);
        page.tree = PaneTree::single_leaf(fresh);
        page.terminals.insert(fresh, terminal(&cwd));
    } else if let Some(tree) = page.tree.closing(at.pane) {
        page.tree = tree;
    }
    page.terminals.remove(&at.pane);
    page.zoom &= page.focus != at.pane;
    if page.focus == at.pane {
        page.focus = page.tree.focused_leaf;
    }
    let over_key = sc.shell.spaces[over.space].pages[&over.tab].tab.key;
    if closes {
        remove_tab(sc, at.space, at.tab);
    }
    let (space, tab) = sc.find_tab(&over_key.to_string())?;
    let id = at.pane;
    let page = sc.page_mut(space, tab);
    page.add_float(id, held);
    page.outlive_parent(id, false);
    let landed = At {
        space,
        tab,
        pane: id,
    };
    if req.args.focus == Some(true) {
        shown(sc, landed, true);
    }
    sc.changes.push(Change::Render);
    layout(sc, space, tab)
}
