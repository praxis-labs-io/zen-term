use super::scene::{At, Change, Facts, Scene, WINDOW, error, wire};
use crate::chrome::state::{Slot, new_tab, terminal};
use serde::Serialize;
use serde_json::{Value, json};
use std::collections::HashMap;
use zenterm_core::{
    commands::{CommandId as C, LinuxParity, RegistryCommand},
    control::{
        ControlAddress, ControlError, ControlErrorCode as Code, ControlErrorDetails,
        ControlRequest, Drawer, PaneAddress, PaneArrangement, PaneBoundsResult, PaneDirection,
        PaneExtent, PaneLayoutResult, PaneSide, TabMoveEntry, TabMoveResult, WireSize,
        WorkspaceMoveEntry, WorkspaceMoveResult, WorkspaceResult,
    },
    keymap::KeyAction,
    layout::{LayoutDocument, Pane, Record, Terminal, Workspace},
    panes::{PaneFloor, PaneTree, SplitAxis},
};

pub type Terminals = HashMap<String, Facts>;

/// A command's answer and the terminals it leaves for the worker to end.
#[derive(Debug, Default, PartialEq)]
pub struct Done {
    pub value: Value,
    pub kill: Vec<String>,
}

impl Done {
    pub fn of<T: Serialize>(value: &T) -> Result<Self, ControlError> {
        serde_json::to_value(value)
            .map(|value| Self {
                value,
                kill: vec![],
            })
            .map_err(|e| error(Code::Failed, e.to_string()))
    }
    pub fn empty() -> Result<Self, ControlError> {
        Ok(Self {
            value: json!({}),
            kill: vec![],
        })
    }
}

fn required<'a, T>(value: Option<&'a T>, name: &str, cmd: &str) -> Result<&'a T, ControlError>
where
    T: ?Sized,
{
    value.ok_or_else(|| error(Code::BadRequest, format!("{cmd} needs {name}.")))
}

fn select(sc: &mut Scene, at: At) {
    sc.shell.selected = at.space;
    sc.shell.spaces[at.space].tabs.select(at.tab);
}

pub fn shown(sc: &mut Scene, at: At, present: bool) {
    select(sc, at);
    sc.page_mut(at.space, at.tab).show(at.pane);
    sc.changes.push(Change::Render);
    if present {
        sc.changes.push(Change::Present);
    }
}

pub fn busy(sc: &Scene, panes: &[At], facts: &Terminals, spared: &[i64]) -> Option<ControlError> {
    let running: Vec<_> = panes
        .iter()
        .filter(|at| !spared.contains(&at.pane))
        .map(|&at| sc.list_pane(at, facts))
        .filter(|p| p.busy)
        .collect();
    let first = running.first()?;
    let what = if first.title.is_empty() {
        first
            .process
            .as_ref()
            .map_or("a program".to_string(), |p| p.program.clone())
    } else {
        first.title.clone()
    };
    Some(ControlError::with_details(
        Code::Refused,
        format!("Closing it would stop {what}."),
        ControlErrorDetails {
            panes: running,
            floats: vec![],
            closes_window: false,
            files: None,
            lost_commits: None,
        },
    ))
}

pub fn release(sc: &mut Scene, panes: &[At]) -> Vec<String> {
    let mut kill = vec![];
    for &at in panes {
        let (_, address) = sc.binding(sc.page(at), at.pane);
        kill.extend(address);
        sc.changes.push(Change::Release(at.pane));
    }
    sc.changes.push(Change::Render);
    kill
}

fn all_tabs(sc: &Scene) -> usize {
    sc.shell.spaces.iter().map(|s| s.tabs.order().len()).sum()
}

pub(super) fn remove_tab(sc: &mut Scene, space: usize, tab: i64) {
    let s = &mut sc.shell.spaces[space];
    s.pages.remove(&tab);
    if !s.tabs.close(tab) {
        sc.shell.spaces.remove(space);
        if sc.shell.selected >= space && sc.shell.selected > 0 {
            sc.shell.selected -= 1;
        }
    }
}

pub fn workspace_open(
    sc: &mut Scene,
    req: &ControlRequest,
    facts: &Terminals,
) -> Result<Done, ControlError> {
    let name = required(req.args.workspace.as_ref(), "workspace", "workspace.open")?;
    let space = sc.find_workspace(name)?;
    if req.args.focus == Some(true) {
        sc.shell.selected = space;
        sc.changes.extend([Change::Render, Change::Present]);
    }
    Done::of(&WorkspaceResult {
        window: Some(ControlAddress::window(WINDOW)),
        workspace: sc.list_workspace(space, facts),
    })
}

pub fn workspace_switch(
    sc: &mut Scene,
    req: &ControlRequest,
    facts: &Terminals,
) -> Result<Done, ControlError> {
    let space = sc.workspace_target(req.args.workspace.as_deref(), req.caller.as_ref(), facts)?;
    sc.shell.selected = space;
    sc.changes.extend([Change::Render, Change::Present]);
    Done::empty()
}

pub fn workspace_rename(
    sc: &mut Scene,
    req: &ControlRequest,
    facts: &Terminals,
) -> Result<Done, ControlError> {
    let title = required(req.args.title.as_ref(), "title", "workspace.rename")?;
    let space = sc.workspace_target(req.args.workspace.as_deref(), req.caller.as_ref(), facts)?;
    sc.shell.spaces[space].workspace.pinned_name = LayoutDocument::given_name(title);
    sc.changes.push(Change::Render);
    Done::empty()
}

pub fn workspace_move(
    sc: &mut Scene,
    req: &ControlRequest,
    facts: &Terminals,
) -> Result<Done, ControlError> {
    let step = *required(req.args.step.as_ref(), "step", "workspace.move")?;
    if step == 0 {
        return Err(error(
            Code::BadRequest,
            "workspace.move needs a step other than 0.",
        ));
    }
    let space = sc.workspace_target(req.args.workspace.as_deref(), req.caller.as_ref(), facts)?;
    sc.refuse_offline(space)?;
    let machine = sc.shell.spaces[space]
        .machine
        .as_ref()
        .map(|m| m.id.clone());
    let peers = sc
        .shell
        .sections()
        .into_iter()
        .find(|s| s.id() == machine.as_deref());
    let peers = peers.map_or_else(|| vec![space], |section| section.rows);
    let (first, last) = (peers[0] as i64, peers[peers.len() - 1] as i64);
    let target = (space as i64 + step).clamp(first, last) as usize;
    if target == space {
        return Err(error(
            Code::Refused,
            format!("{} is already at that end.", sc.workspace_title(space)),
        ));
    }
    let active = sc.shell.spaces[sc.shell.selected].workspace.key;
    let moved = sc.shell.spaces.remove(space);
    sc.shell.spaces.insert(target, moved);
    sc.shell.selected = sc
        .shell
        .spaces
        .iter()
        .position(|s| s.workspace.key == active)
        .unwrap_or(0);
    sc.changes.push(Change::Render);
    Done::of(&WorkspaceMoveResult {
        window: ControlAddress::window(WINDOW),
        machine: None,
        workspaces: (0..sc.shell.spaces.len())
            .map(|i| WorkspaceMoveEntry {
                title: sc.workspace_title(i),
                folder: sc.shell.spaces[i].workspace.folder.clone(),
                worktree: None,
            })
            .collect(),
    })
}

fn no_fallback(req: &ControlRequest, target: bool) -> Result<(), ControlError> {
    let caller = req
        .caller
        .as_ref()
        .is_some_and(|c| c.pane.is_some() || c.terminal.is_some());
    if target || caller {
        Ok(())
    } else {
        Err(error(
            Code::BadRequest,
            format!(
                "{} needs its target named: outside a pane it closes nothing.",
                req.cmd.wire_name()
            ),
        ))
    }
}

pub fn workspace_close(
    sc: &mut Scene,
    req: &ControlRequest,
    facts: &Terminals,
) -> Result<Done, ControlError> {
    no_fallback(req, req.args.workspace.is_some())?;
    let space = sc.workspace_target(req.args.workspace.as_deref(), req.caller.as_ref(), facts)?;
    if sc.shell.spaces.len() == 1 {
        return Err(error(Code::Refused, "It is the window's last workspace."));
    }
    let tabs = sc.shell.spaces[space].tabs.order().to_vec();
    let panes: Vec<At> = tabs
        .iter()
        .flat_map(|&tab| sc.tab_panes(space, tab))
        .collect();
    if req.args.force != Some(true)
        && let Some(refusal) = busy(sc, &panes, facts, &[])
    {
        return Err(refusal);
    }
    let kill = release(sc, &panes);
    sc.shell.spaces.remove(space);
    if sc.shell.selected >= sc.shell.spaces.len() || sc.shell.selected > space {
        sc.shell.selected = sc.shell.selected.saturating_sub(1);
    }
    Ok(Done {
        value: json!({}),
        kill,
    })
}

pub fn tab_select(
    sc: &mut Scene,
    req: &ControlRequest,
    facts: &Terminals,
) -> Result<Done, ControlError> {
    let (space, tab) = sc.tab_target(req.args.tab.as_deref(), req.caller.as_ref(), facts)?;
    sc.shell.selected = space;
    sc.shell.spaces[space].tabs.select(tab);
    sc.changes.extend([Change::Render, Change::Present]);
    Done::empty()
}

pub fn tab_rename(
    sc: &mut Scene,
    req: &ControlRequest,
    facts: &Terminals,
) -> Result<Done, ControlError> {
    let title = required(req.args.title.as_ref(), "title", "tab.rename")?;
    let (space, tab) = sc.tab_target(req.args.tab.as_deref(), req.caller.as_ref(), facts)?;
    sc.page_mut(space, tab).tab.name = LayoutDocument::given_name(title);
    sc.changes.push(Change::Render);
    Done::empty()
}

pub fn tab_move(
    sc: &mut Scene,
    req: &ControlRequest,
    facts: &Terminals,
) -> Result<Done, ControlError> {
    let (space, tab) = sc.tab_target(req.args.tab.as_deref(), req.caller.as_ref(), facts)?;
    sc.refuse_offline(space)?;
    let id = ControlAddress::tab(WINDOW, tab);
    let landed = match (req.args.step, req.args.workspace.as_deref()) {
        (Some(step), None) if step != 0 => {
            if !sc.shell.spaces[space].tabs.move_by(tab, step) {
                return Err(error(
                    Code::Refused,
                    format!("Tab {id} is already at that end."),
                ));
            }
            space
        }
        (None, Some(workspace)) => {
            let into = sc.find_workspace(workspace)?;
            if into == space {
                return Err(error(
                    Code::Refused,
                    format!("Tab {id} is already in {}.", sc.workspace_title(into)),
                ));
            }
            if sc.shell.spaces[into].machine != sc.shell.spaces[space].machine {
                return Err(error(
                    Code::Refused,
                    format!(
                        "Tab {id} runs on another machine than {}.",
                        sc.workspace_title(into)
                    ),
                ));
            }
            let into_key = sc.shell.spaces[into].workspace.key;
            let page = sc.shell.spaces[space].pages.remove(&tab).unwrap();
            let target = &mut sc.shell.spaces[into];
            target.tabs.append(tab);
            target.pages.insert(tab, page);
            let active = sc.shell.spaces[sc.shell.selected].workspace.key;
            if !sc.shell.spaces[space].tabs.close(tab) {
                sc.shell.spaces.remove(space);
            }
            sc.shell.selected = sc
                .shell
                .spaces
                .iter()
                .position(|s| s.workspace.key == active)
                .unwrap_or(into.min(sc.shell.spaces.len() - 1));
            let into = sc
                .shell
                .spaces
                .iter()
                .position(|s| s.workspace.key == into_key)
                .unwrap();
            if req.args.focus == Some(true) {
                sc.shell.selected = into;
                sc.shell.spaces[into].tabs.select(tab);
            }
            into
        }
        _ => {
            return Err(error(
                Code::BadRequest,
                "tab.move needs exactly one of step and workspace.",
            ));
        }
    };
    sc.changes.push(Change::Render);
    let s = &sc.shell.spaces[landed];
    Done::of(&TabMoveResult {
        window: ControlAddress::window(WINDOW),
        workspace: sc.workspace_title(landed),
        folder: s.workspace.folder.clone(),
        tabs: s
            .tabs
            .order()
            .iter()
            .map(|&t| TabMoveEntry {
                id: ControlAddress::tab(WINDOW, t),
                title: sc.tab_title(landed, t),
            })
            .collect(),
    })
}

fn close_tab(
    sc: &mut Scene,
    req: &ControlRequest,
    facts: &Terminals,
    space: usize,
    tab: i64,
    spared: &[i64],
) -> Result<Done, ControlError> {
    if all_tabs(sc) == 1 {
        return Err(error(Code::Refused, "It is the window's last tab."));
    }
    let panes = sc.tab_panes(space, tab);
    if req.args.force != Some(true)
        && let Some(refusal) = busy(sc, &panes, facts, spared)
    {
        return Err(refusal);
    }
    if req.args.dry_run == Some(true) {
        return Done::empty();
    }
    let kill = release(sc, &panes);
    remove_tab(sc, space, tab);
    Ok(Done {
        value: json!({}),
        kill,
    })
}

pub fn tab_close(
    sc: &mut Scene,
    req: &ControlRequest,
    facts: &Terminals,
) -> Result<Done, ControlError> {
    no_fallback(req, req.args.tab.is_some())?;
    let (space, tab) = sc.tab_target(req.args.tab.as_deref(), req.caller.as_ref(), facts)?;
    close_tab(sc, req, facts, space, tab, &[])
}

pub(super) fn tiled(sc: &Scene, at: At, cmd: &str) -> Result<(), ControlError> {
    let page = sc.page(at);
    if page.slot(at.pane).is_some() || page.is_float(at.pane) {
        return Err(error(
            Code::BadRequest,
            format!("{cmd} takes a pane of the layout, not a drawer, Scratch or a float."),
        ));
    }
    Ok(())
}

pub(super) fn axis(dir: PaneDirection) -> SplitAxis {
    match dir {
        PaneDirection::Right => SplitAxis::Vertical,
        PaneDirection::Down => SplitAxis::Horizontal,
    }
}

pub(super) fn room(sc: &Scene, at: At, split: SplitAxis) -> Result<(), ControlError> {
    if sc.page(at).zoom {
        return Err(error(Code::Refused, "Its tab is in Focus Mode."));
    }
    let frame = sc
        .bounds(at)
        .ok_or_else(|| error(Code::Failed, "The pane has no frame."))?;
    if !PaneFloor::has_room_to_split(frame.width, frame.height, split, sc.page(at).gap) {
        return Err(error(Code::Failed, "The pane is too small to split."));
    }
    Ok(())
}

pub fn pane_can_split(
    sc: &mut Scene,
    req: &ControlRequest,
    facts: &Terminals,
) -> Result<Done, ControlError> {
    let dir = *required(req.args.dir.as_ref(), "dir", "pane.can_split")?;
    let at = sc.target(req.args.pane.as_ref(), req.caller.as_ref(), facts)?;
    tiled(sc, at, "pane.can_split")?;
    room(sc, at, axis(dir))?;
    Done::empty()
}

pub fn pane_focus(
    sc: &mut Scene,
    req: &ControlRequest,
    facts: &Terminals,
) -> Result<Done, ControlError> {
    let at = sc.target(req.args.pane.as_ref(), req.caller.as_ref(), facts)?;
    shown(sc, at, true);
    Done::empty()
}

pub fn pane_close(
    sc: &mut Scene,
    req: &ControlRequest,
    facts: &Terminals,
) -> Result<Done, ControlError> {
    no_fallback(req, req.args.pane.is_some())?;
    let at = sc.target(req.args.pane.as_ref(), req.caller.as_ref(), facts)?;
    let caller = sc.caller(req.caller.as_ref(), facts).ok().flatten();
    let machine = |at: At| {
        sc.shell.spaces[at.space]
            .machine
            .as_ref()
            .map(|m| m.id.as_str())
    };
    let parented = caller
        .filter(|&c| machine(c) == machine(at))
        .is_some_and(|c| {
            let record = sc.page(at).terminals[&at.pane].record.as_ref();
            record
                .and_then(|r| r.parent)
                .is_some_and(|p| Some(p) == sc.lineage_token(c, facts))
        });
    let spared = if parented { vec![at.pane] } else { vec![] };
    let slot = sc.page(at).slot(at.pane);
    if slot.is_some_and(|s| s != Slot::Scratch) {
        let (token, _) = sc.binding(sc.page(at), at.pane);
        return Err(error(
            Code::BadRequest,
            format!(
                "Pane {} is a drawer, which pane.close leaves open.",
                token.unwrap_or(at.pane)
            ),
        ));
    }
    let page = sc.page(at);
    let float = page.is_float(at.pane);
    if slot.is_none() && !float && page.tree.leaf_ids().len() == 1 {
        return close_tab(sc, req, facts, at.space, at.tab, &spared);
    }
    if req.args.force != Some(true)
        && let Some(refusal) = busy(sc, &[at], facts, &spared)
    {
        return Err(refusal);
    }
    if req.args.dry_run == Some(true) {
        return Done::empty();
    }
    let kill = release(sc, &[at]);
    let page = sc.page_mut(at.space, at.tab);
    if float {
        page.remove_float(at.pane);
    } else if let Some(slot) = slot {
        page.hide(at.pane);
        page.panels[slot as usize] = None;
    } else if let Some(tree) = page.tree.closing(at.pane) {
        page.tree = tree;
    }
    page.terminals.remove(&at.pane);
    page.zoom = false;
    if page.focus == at.pane {
        page.focus = page.tree.focused_leaf;
    }
    Ok(Done {
        value: json!({}),
        kill,
    })
}

/// Removes a pane whose program ended, closing its tab when it was the last. The window's last pane gets a new shell.
pub fn remove_ended(sc: &mut Scene, id: i64) {
    let Some(at) = sc.panes().into_iter().find(|at| at.pane == id) else {
        return;
    };
    sc.changes.push(Change::Release(id));
    sc.changes.push(Change::Render);
    let last = all_tabs(sc) == 1;
    let folder = sc.shell.spaces[at.space].workspace.folder.clone();
    let fresh = sc.shell.mint();
    let page = sc.page_mut(at.space, at.tab);
    let cwd = page.terminals[&id].cwd.clone().unwrap_or(folder);
    if page.is_float(id) {
        page.remove_float(id);
        return;
    } else if let Some(slot) = page.slot(id) {
        page.hide(id);
        page.panels[slot as usize] = None;
    } else if page.tree.leaf_ids().len() > 1 {
        if let Some(tree) = page.tree.closing(id) {
            page.tree = tree;
        }
    } else if last {
        page.tree = PaneTree::single_leaf(fresh);
        page.terminals.insert(fresh, terminal(&cwd));
    } else {
        remove_tab(sc, at.space, at.tab);
        return;
    }
    page.terminals.remove(&id);
    page.zoom = false;
    if page.focus == id {
        page.focus = page.tree.focused_leaf;
    }
}

pub(super) fn layout(sc: &Scene, space: usize, tab: i64) -> Result<Done, ControlError> {
    let page = &sc.shell.spaces[space].pages[&tab];
    let frames = page
        .tree
        .root
        .frames(sc.canvas(), page.gap)
        .unwrap_or_default();
    Done::of(&PaneLayoutResult {
        tab: ControlAddress::tab(WINDOW, tab),
        size: Some(WireSize {
            width: sc.size.0,
            height: sc.size.1,
        }),
        panes: page
            .tree
            .leaf_ids()
            .into_iter()
            .filter_map(|id| {
                let (token, address) = sc.binding(page, id);
                Some(PaneBoundsResult {
                    pane: token?,
                    address,
                    bounds: wire(*frames.get(&id)?),
                })
            })
            .collect(),
    })
}

fn rearrange(sc: &mut Scene, at: At, cmd: C, focus: bool) -> Result<Done, ControlError> {
    sc.refuse_offline(at.space)?;
    tiled(sc, at, "This command")?;
    if sc.page(at).zoom {
        return Err(error(Code::Refused, "Its tab is in Focus Mode."));
    }
    let before = sc.page(at).tree.clone();
    let focused = sc.page(at).focus;
    let page = sc.page_mut(at.space, at.tab);
    page.focus = at.pane;
    let rect = sc.canvas();
    sc.shell.arrange(at.space, at.tab, cmd, rect);
    let page = sc.page_mut(at.space, at.tab);
    if page.tree.root == before.root {
        page.focus = focused;
        return Err(error(
            Code::Refused,
            "The pane has nothing to change there.",
        ));
    }
    page.focus = if focus { at.pane } else { focused };
    page.tree.focused_leaf = if page.tree.contains(page.focus) {
        page.focus
    } else {
        before.focused_leaf
    };
    sc.changes.push(Change::Render);
    layout(sc, at.space, at.tab)
}

pub fn pane_arrange(
    sc: &mut Scene,
    req: &ControlRequest,
    facts: &Terminals,
) -> Result<Done, ControlError> {
    let arrangement = *required(req.args.arrangement.as_ref(), "arrangement", "pane.arrange")?;
    let at = sc.target(req.args.pane.as_ref(), req.caller.as_ref(), facts)?;
    let cmd = match arrangement {
        PaneArrangement::FlipVertical => C::FlipVertical,
        PaneArrangement::FlipHorizontal => C::FlipHorizontal,
        PaneArrangement::Equalize => C::EqualizePanes,
        PaneArrangement::EqualizeAll => C::EqualizeAllPanes,
    };
    rearrange(sc, at, cmd, req.args.focus == Some(true))
}

pub fn pane_move(
    sc: &mut Scene,
    req: &ControlRequest,
    facts: &Terminals,
) -> Result<Done, ControlError> {
    let a = &req.args;
    let others = [
        a.beside.is_some(),
        a.between.is_some(),
        a.swap.is_some(),
        a.layout_edge.is_some(),
        a.tab.is_some(),
        a.edge.is_some(),
        a.scratch.is_some(),
        a.float.is_some(),
        a.new_tab.is_some(),
    ];
    let Some(toward) = a.toward.filter(|_| !others.contains(&true)) else {
        return Err(error(
            Code::Refused,
            "ZenTerm for Linux moves a pane with toward or float only.",
        ));
    };
    let at = sc.target(a.pane.as_ref(), req.caller.as_ref(), facts)?;
    let cmd = match toward {
        PaneSide::Left => C::MovePaneLeft,
        PaneSide::Right => C::MovePaneRight,
        PaneSide::Up => C::MovePaneUp,
        PaneSide::Down => C::MovePaneDown,
    };
    rearrange(sc, at, cmd, a.focus == Some(true))
}

pub fn pane_resize(
    sc: &mut Scene,
    req: &ControlRequest,
    facts: &Terminals,
) -> Result<Done, ControlError> {
    let (extent, split_axis) = match (req.args.width, req.args.height) {
        (Some(w), None) => (w, SplitAxis::Vertical),
        (None, Some(h)) => (h, SplitAxis::Horizontal),
        _ => {
            return Err(error(
                Code::BadRequest,
                "pane.resize needs exactly one of width and height.",
            ));
        }
    };
    if !extent.is_valid() {
        return Err(error(
            Code::BadRequest,
            "A size is a fraction above 0 and at most 1, or points above 0.",
        ));
    }
    let at = sc.target(req.args.pane.as_ref(), req.caller.as_ref(), facts)?;
    tiled(sc, at, "pane.resize")?;
    if sc.page(at).zoom {
        return Err(error(Code::Refused, "Its tab is in Focus Mode."));
    }
    let canvas = sc.canvas();
    let vertical = split_axis == SplitAxis::Vertical;
    let whole = if vertical {
        canvas.width
    } else {
        canvas.height
    };
    let wanted = match extent {
        PaneExtent::Fraction(f) => f * whole,
        PaneExtent::Points(p) => p,
    };
    let page = sc.page(at);
    let split = page
        .tree
        .enclosing_split(at.pane, split_axis)
        .ok_or_else(|| error(Code::Failed, "The pane has no split on that axis."))?;
    let frame = sc
        .bounds(at)
        .ok_or_else(|| error(Code::Failed, "The pane has no frame."))?;
    let now = if vertical { frame.width } else { frame.height };
    let delta = if split.on_side_a {
        wanted - now
    } else {
        now - wanted
    };
    sc.page_mut(at.space, at.tab)
        .resize(split.split, delta, canvas);
    sc.changes.push(Change::Render);
    let (token, address) = sc.binding(sc.page(at), at.pane);
    Done::of(&PaneBoundsResult {
        pane: token.unwrap_or_default(),
        address,
        bounds: sc
            .bounds(at)
            .ok_or_else(|| error(Code::Failed, "The pane has no frame."))?,
    })
}

pub fn action(sc: &mut Scene, req: &ControlRequest, _: &Terminals) -> Result<Done, ControlError> {
    let name = required(req.args.name.as_ref(), "name", "action")?;
    let Some(action) = KeyAction::parse(name) else {
        let names = RegistryCommand::ALL
            .iter()
            .filter(|c| !matches!(c, RegistryCommand::PaletteOnly(_)))
            .filter(|c| c.linux_parity() == LinuxParity::Shipped)
            .map(|c| c.action_token())
            .collect::<Vec<_>>()
            .join(", ");
        return Err(error(
            Code::NotFound,
            format!("There is no action named {name}. The actions are {names}."),
        ));
    };
    if action
        .registry_command()
        .is_some_and(|c| c.linux_parity() != LinuxParity::Shipped)
    {
        return Err(error(
            Code::Refused,
            format!("ZenTerm for Linux does not have {name} yet."),
        ));
    }
    sc.changes.push(Change::Run(action));
    Done::empty()
}

/// Where a drawer or Scratch command puts its pane.
#[derive(Clone, Debug, PartialEq)]
pub struct SlotTarget {
    pub space: usize,
    pub tab: i64,
    pub slot: Slot,
    pub existing: Option<At>,
    pub cwd: String,
    pub tab_key: String,
    pub workspace_key: String,
    /// The added machine the tab's workspace runs on, where the slot's terminal starts.
    pub on: Option<String>,
}

pub fn slot_of(req: &ControlRequest) -> Result<Slot, ControlError> {
    if req.cmd == zenterm_core::control::ControlCommand::PaneScratch {
        return Ok(Slot::Scratch);
    }
    match req.args.edge.or(req.args.drawer) {
        Some(Drawer::Bottom) => Ok(Slot::Bottom),
        Some(Drawer::Right) => Ok(Slot::Right),
        None => Err(error(
            Code::BadRequest,
            "pane.drawer needs edge, bottom or right.",
        )),
    }
}

pub fn slot_target(
    sc: &mut Scene,
    req: &ControlRequest,
    facts: &Terminals,
) -> Result<SlotTarget, ControlError> {
    let slot = slot_of(req)?;
    let (space, tab) = match (req.args.tab.as_deref(), req.args.workspace.as_deref()) {
        (Some(tab), _) => sc.find_tab(tab)?,
        (None, Some(workspace)) => {
            let space = sc.find_workspace(workspace)?;
            (space, sc.shell.spaces[space].active())
        }
        (None, None) => sc.tab_target(None, req.caller.as_ref(), facts)?,
    };
    let existing = sc.shell.spaces[space].pages[&tab].panels[slot as usize];
    if existing.is_none() {
        sc.refuse_offline(space)?;
    }
    let s = &sc.shell.spaces[space];
    let page = &s.pages[&tab];
    Ok(SlotTarget {
        space,
        tab,
        slot,
        existing: existing.map(|pane| At { space, tab, pane }),
        cwd: req.args.cwd.clone().unwrap_or_else(|| {
            let folder = page.session_folder();
            folder.unwrap_or(&s.workspace.folder).to_string()
        }),
        tab_key: page.tab.key.to_string().to_uppercase(),
        workspace_key: s.workspace.key.to_string().to_uppercase(),
        on: s.machine.as_ref().map(|machine| machine.id.clone()),
    })
}

/// Puts a started terminal in an empty drawer or Scratch, or answers false when one filled it first.
pub fn fill_slot(
    sc: &mut Scene,
    target: &SlotTarget,
    token: i64,
    address: &str,
    focus: bool,
) -> bool {
    let Some(space) = sc
        .shell
        .spaces
        .iter()
        .position(|s| s.pages.contains_key(&target.tab))
    else {
        return false;
    };
    if sc.shell.spaces[space].pages[&target.tab].panels[target.slot as usize].is_some() {
        return false;
    }
    let id = sc.shell.mint();
    let page = sc.page_mut(space, target.tab);
    page.terminals.insert(
        id,
        Terminal {
            terminal: Some(address.to_string()),
            pane: Some(token),
            ..terminal(&target.cwd)
        },
    );
    page.panels[target.slot as usize] = Some(id);
    if focus {
        shown(
            sc,
            At {
                space,
                tab: target.tab,
                pane: id,
            },
            true,
        );
    }
    sc.changes.push(Change::Render);
    true
}

/// Shows a terminal zen started where its `zen.place` label asks, and answers the pane's token.
pub fn place(
    sc: &mut Scene,
    address: &str,
    labels: &HashMap<String, String>,
    cwd: Option<String>,
    token: i64,
    focus: bool,
    facts: &Terminals,
) -> Result<i64, ControlError> {
    if let Ok(at) = sc.find_pane(&PaneAddress::Name(address.to_string()), facts) {
        let (shown_token, _) = sc.binding(sc.page(at), at.pane);
        if focus {
            shown(sc, at, true);
        }
        return Ok(shown_token.unwrap_or(token));
    }
    let machine = address.split_once('/').map(|(machine, _)| machine);
    let parent = labels.get("zen.parent").and_then(|parent| {
        let named = crate::chrome::terminals::parent_address(address, parent);
        let at = sc.find_pane(&PaneAddress::Name(named), facts).ok()?;
        sc.lineage_token(at, facts)
    });
    let name = labels.get("zen.name").cloned();
    let outlives_parent = labels.contains_key("zen.outlive-parent");
    let record = (name.is_some() || parent.is_some() || outlives_parent).then_some(Record {
        name,
        parent,
        outlives_parent,
    });
    let leaf = |folder: &str| Terminal {
        terminal: Some(address.to_string()),
        pane: Some(token),
        record: record.clone(),
        ..terminal(cwd.as_deref().unwrap_or(folder))
    };
    let tab_key = labels.get("zen.tab").and_then(|k| k.parse().ok());
    let workspace_of = |sc: &Scene| -> Option<usize> {
        let key = labels.get("zen.workspace")?;
        sc.shell
            .spaces
            .iter()
            .position(|s| s.workspace.key.to_string().eq_ignore_ascii_case(key))
    };
    let place = labels.get("zen.place").map(String::as_str).unwrap_or("tab");
    let float_tab = labels.get("zen.tab").filter(|_| place == "float");
    let placed = |sc: &mut Scene, key: &String| super::floats::place(sc, key, machine, leaf, focus);
    if float_tab.is_some_and(|key| placed(sc, key).is_some()) {
        sc.changes.push(Change::Render);
        return Ok(token);
    }
    let at = if let Some((dir, beside)) = place.split_once(':') {
        let dir = match dir {
            "right" => PaneDirection::Right,
            "down" => PaneDirection::Down,
            _ => return Err(error(Code::Refused, format!("{address} asks for {place}."))),
        };
        let beside = match address.split_once('/') {
            Some((machine, _)) => format!("{machine}/{beside}"),
            None => beside.to_string(),
        };
        let next_to = sc.find_pane(&PaneAddress::Name(beside), facts)?;
        tiled(sc, next_to, "A split")?;
        room(sc, next_to, axis(dir))?;
        let (new_leaf, new_split) = (sc.shell.mint(), sc.shell.mint());
        let folder = sc.shell.spaces[next_to.space].workspace.folder.clone();
        let page = sc.page_mut(next_to.space, next_to.tab);
        let focused = page.tree.focused_leaf;
        page.tree = page
            .tree
            .splitting(next_to.pane, axis(dir), new_leaf, new_split, false);
        page.tree.focused_leaf = focused;
        page.terminals.insert(new_leaf, leaf(&folder));
        At {
            space: next_to.space,
            tab: next_to.tab,
            pane: new_leaf,
        }
    } else if place == "workspace" {
        let folder = cwd
            .clone()
            .unwrap_or_else(|| sc.shell.spaces[sc.shell.selected].workspace.folder.clone());
        let mut tab = new_tab(&folder);
        tab.key = tab_key.unwrap_or(tab.key);
        tab.panes = Pane::Leaf(Box::new(leaf(&folder)));
        let key = labels
            .get("zen.workspace")
            .and_then(|k| k.parse().ok())
            .unwrap_or(tab.key);
        let space = sc.shell.add_workspace(Workspace {
            key,
            folder,
            configured: false,
            name: labels
                .get("zen.title")
                .and_then(|t| LayoutDocument::given_name(t)),
            pinned_name: None,
            worktree: None,
            tabs: vec![tab],
        });
        let tab = sc.shell.spaces[space].active();
        let pane = sc.shell.spaces[space].pages[&tab].focus;
        At { space, tab, pane }
    } else {
        let caller_tab = labels.get("zen.tab").and_then(|key| {
            sc.panes()
                .into_iter()
                .find(|at| sc.page(*at).tab.key.to_string().eq_ignore_ascii_case(key))
        });
        let space = workspace_of(sc)
            .or(caller_tab.map(|at| at.space))
            .unwrap_or(sc.shell.selected);
        let folder = sc.shell.spaces[space].workspace.folder.clone();
        let mut tab = new_tab(&folder);
        if place == "tab" && caller_tab.is_none() {
            tab.key = tab_key.unwrap_or(tab.key);
        }
        tab.panes = Pane::Leaf(Box::new(leaf(&folder)));
        let id = sc.shell.add_tab(space, tab);
        let pane = sc.shell.spaces[space].pages[&id].focus;
        At {
            space,
            tab: id,
            pane,
        }
    };
    if focus {
        shown(sc, at, true);
    }
    sc.changes.push(Change::Render);
    Ok(token)
}
