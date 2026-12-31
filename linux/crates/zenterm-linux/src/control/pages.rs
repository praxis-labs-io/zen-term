// zen's page verbs: page.open and page.navigate, and pane.close held to the pages its caller reaches.

use super::{
    handler::{Handler, Main, Server, not_on_linux},
    ops::{self, Terminals, axis, room, shown, tiled},
    scene::{At, Change, Facts, Scene, error},
};
use crate::chrome::{
    page_surface::{PageLoad, SETTLE, typed_address},
    pages,
    state::{Page, new_tab},
};
use serde_json::Value;
use std::{sync::mpsc, time::Duration};
use zenterm_core::{
    control::{
        ControlCommand as Cmd, ControlError, ControlErrorCode as Code, ControlRequest,
        PageNavigation, PageResult, PaneDirection, page_reach_refusal,
    },
    layout::{Pane, Record, Terminal},
    panes::Direction,
};

// The GTK thread answers within `SETTLE`, so this only bounds a page whose tab closed before it settled.
const ANSWER: Duration = Duration::from_secs(SETTLE.as_secs() + 5);

/// Runs page.open, page.navigate and pane.close, and refuses the commands ZenTerm for Linux does not have yet.
pub fn handle<S: Server, M: Main>(
    handler: &Handler<S, M>,
    req: &ControlRequest,
    facts: Terminals,
) -> Result<Value, ControlError> {
    match req.cmd {
        Cmd::PaneClose => {
            let (req_held, facts_held) = (req.clone(), facts.clone());
            handler
                .main
                .call(Box::new(move |sc| reach(sc, &req_held, &facts_held)))??;
            handler.apply(req, facts, ops::pane_close)
        }
        Cmd::PageOpen => {
            refuse_unsupported(req)?;
            let (req_held, token) = (req.clone(), handler.tokens.mint());
            let (pane, settled) = handler
                .main
                .call(Box::new(move |sc| open(sc, &req_held, &facts, token)))??;
            answer(pane, &settled)
        }
        Cmd::PageNavigate => {
            let req_held = req.clone();
            let (pane, settled) = handler
                .main
                .call(Box::new(move |sc| navigate(sc, &req_held, &facts)))??;
            answer(pane, &settled)
        }
        cmd => Err(not_on_linux(cmd)),
    }
}

fn answer(pane: i64, settled: &mpsc::Receiver<PageLoad>) -> Result<Value, ControlError> {
    let load = settled.recv_timeout(ANSWER).map_err(|_| {
        error(
            Code::NotFound,
            format!("Page {pane} closed before it loaded."),
        )
    })?;
    let result = PageResult {
        pane,
        url: load.url,
        title: load.title,
        status: load.status,
        error: load.error,
        text: None,
        links: None,
        downloads: None,
        overflow: None,
        bounds: None,
        viewport: None,
    };
    serde_json::to_value(result).map_err(|e| error(Code::Failed, e.to_string()))
}

fn refuse_unsupported(req: &ControlRequest) -> Result<(), ControlError> {
    let args = &req.args;
    if args
        .address
        .as_deref()
        .is_none_or(|address| address.trim().is_empty())
    {
        return Err(error(Code::BadRequest, "page.open needs an address."));
    }
    if args.float == Some(true) || args.drawer.is_some() || args.scratch == Some(true) {
        return Err(error(
            Code::Refused,
            "ZenTerm for Linux opens a page in a tab or a split, not yet in a float, a drawer or Scratch.",
        ));
    }
    if args.width.is_some()
        || args.height.is_some()
        || args.viewport.is_some()
        || args.wait_for.is_some()
    {
        return Err(error(
            Code::Refused,
            "ZenTerm for Linux does not size a page or wait for its text yet.",
        ));
    }
    Ok(())
}

pub(super) fn open(
    sc: &mut Scene,
    req: &ControlRequest,
    facts: &Terminals,
    token: i64,
) -> Result<(i64, mpsc::Receiver<PageLoad>), ControlError> {
    let caller = sc.caller(req.caller.as_ref(), facts)?;
    let anchor = match &req.args.pane {
        Some(address) => sc.find_pane(address, facts)?,
        None => caller.unwrap_or_else(|| sc.current()),
    };
    if sc.shell.spaces[anchor.space].machine.is_some() {
        return Err(error(Code::Refused, pages::LOCAL_ONLY));
    }
    sc.refuse_offline(anchor.space)?;
    let address = req.args.address.as_deref().unwrap_or_default();
    let address = typed_address(address).map_err(|why| error(Code::BadRequest, why))?;
    let opener = caller.map(|at| opener_address(sc, at)).transpose()?;
    let parent = caller.and_then(|at| sc.binding(sc.page(at), at.pane).0);
    let record = Record {
        name: req.args.name.clone(),
        parent,
        outlives_parent: req.args.outlive_parent == Some(true),
    };
    let record = (record.name.is_some() || record.parent.is_some() || record.outlives_parent)
        .then_some(record);
    let folder = sc.shell.spaces[anchor.space].workspace.folder.clone();
    let store = opener.as_ref().map(|opener| format!("server:{opener}"));
    let opened = pages::page_terminal(&address, &folder, token, record, (store, opener));
    let at = match req.args.dir.filter(|_| req.args.new_tab != Some(true)) {
        None => {
            let mut tab = new_tab(&folder);
            tab.panes = Pane::Leaf(Box::new(opened));
            let tab = sc.shell.add_tab(anchor.space, tab);
            let pane = sc.shell.spaces[anchor.space].pages[&tab].focus;
            At {
                space: anchor.space,
                tab,
                pane,
            }
        }
        Some(dir) => {
            let (_, anchor_token) = (
                tiled(sc, anchor, "A page split")?,
                sc.binding(sc.page(anchor), anchor.pane).0,
            );
            room(sc, anchor, axis(dir)).map_err(|refusal| match anchor_token {
                Some(token) if refusal.code == Code::Failed => {
                    error(Code::Refused, format!("Pane {token} has no room to split."))
                }
                _ => refusal,
            })?;
            let ids = (sc.shell.mint(), sc.shell.mint());
            let side = match dir {
                PaneDirection::Right => Direction::Right,
                PaneDirection::Down => Direction::Down,
            };
            let page = sc.page_mut(anchor.space, anchor.tab);
            let pane = pages::place_beside(page, anchor.pane, side, ids, opened);
            At { pane, ..anchor }
        }
    };
    sc.changes.push(Change::Render);
    if req.args.focus == Some(true) {
        shown(sc, at, true)
    }
    let (done, settled) = mpsc::channel();
    pages::await_first_load(at.pane, done);
    Ok((token, settled))
}

// A page an agent opens never shares the person's sign-ins. ZenTerm for Linux can't tell an agent's pane from a
// shell's yet, so every calling pane keeps its own store, named as the Mac's `pageAgent` names an agent's by the
// address `persistentAddress` gives its terminal.
fn opener_address(sc: &Scene, caller: At) -> Result<String, ControlError> {
    let (token, address) = sc.binding(sc.page(caller), caller.pane);
    let terminal = address
        .as_deref()
        .and_then(|address| address.rsplit('/').next());
    match (sc.shell.core.as_deref(), terminal) {
        (Some(server), Some(terminal)) => Ok(format!("{server}/{terminal}")),
        _ => Err(error(
            Code::Refused,
            format!(
                "Pane {} runs no terminal of zen-server's, so a page it opens has no store of its own.",
                token.unwrap_or_default()
            ),
        )),
    }
}

fn find_page(
    sc: &Scene,
    req: &ControlRequest,
    facts: &Terminals,
) -> Result<(At, i64), ControlError> {
    let missing = || error(Code::NotFound, "No page answers to that address.");
    let at = match &req.args.pane {
        Some(address) => sc.find_pane(address, facts).map_err(|_| missing())?,
        None => sc.caller(req.caller.as_ref(), facts)?.ok_or_else(missing)?,
    };
    let page = sc.page(at);
    if page.terminals[&at.pane].page.is_none() {
        return Err(missing());
    }
    let token = sc.binding(page, at.pane).0.ok_or_else(missing)?;
    Ok((at, token))
}

// Until ZenTerm for Linux tells agents from shells, a page verb from a pane acts only on a page it or a pane below it
// opened, as the Mac's `PageCallerScope` holds an agent's pane.
fn reach(sc: &Scene, req: &ControlRequest, facts: &Terminals) -> Result<(), ControlError> {
    let Some(target) = req
        .args
        .pane
        .as_ref()
        .and_then(|address| sc.find_pane(address, facts).ok())
    else {
        return Ok(());
    };
    let held = &sc.page(target).terminals[&target.pane];
    if held.page.is_none() {
        return Ok(());
    }
    let Some(caller) = sc.caller(req.caller.as_ref(), facts)? else {
        return Ok(());
    };
    let Some(caller) = sc.binding(sc.page(caller), caller.pane).0 else {
        return Ok(());
    };
    let parent_of = |token: i64| {
        let at = sc
            .find_pane(&zenterm_core::control::PaneAddress::Token(token), facts)
            .ok()?;
        sc.page(at).terminals[&at.pane].record.as_ref()?.parent
    };
    let opener = held.record.as_ref().and_then(|record| record.parent);
    match page_reach_refusal(req.cmd, caller, opener, parent_of) {
        Some(refusal) => Err(refusal),
        None => Ok(()),
    }
}

fn navigate(
    sc: &mut Scene,
    req: &ControlRequest,
    facts: &Terminals,
) -> Result<(i64, mpsc::Receiver<PageLoad>), ControlError> {
    reach(sc, req, facts)?;
    let (at, token) = find_page(sc, req, facts)?;
    if req.args.wait_for.is_some() {
        return Err(error(
            Code::Refused,
            "ZenTerm for Linux does not wait for a page's text yet.",
        ));
    }
    let page = pages::shown(at.pane).ok_or_else(|| {
        error(
            Code::Refused,
            format!("Page {token} has not loaded yet. Show its tab, then navigate it."),
        )
    })?;
    match (req.args.address.as_deref(), req.args.navigation) {
        (Some(address), None) => {
            let address = typed_address(address).map_err(|why| error(Code::BadRequest, why))?;
            page.load_address(&address)
        }
        (None, Some(PageNavigation::Back | PageNavigation::Forward)) => {
            let back = req.args.navigation == Some(PageNavigation::Back);
            if !(if back { page.back() } else { page.forward() }) {
                let direction = if back { "back" } else { "forward" };
                return Err(error(
                    Code::Refused,
                    format!("Page {token} has nothing to go {direction} to."),
                ));
            }
        }
        (None, Some(PageNavigation::Reload)) => page.reload(),
        _ => {
            return Err(error(
                Code::BadRequest,
                "page.navigate takes an address or one navigation.",
            ));
        }
    }
    let (done, settled) = mpsc::channel();
    page.when_settled(move |load| _ = done.send(load));
    Ok((token, settled))
}

/// The title `zen list` gives a pane: its terminal's, or a page's, as the Mac lists `page.title`.
pub(super) fn listed_title(fact: Option<&Facts>, id: i64) -> String {
    match fact {
        Some(fact) => fact.title.clone().unwrap_or_default(),
        None => pages::shown(id)
            .map(|page| page.title())
            .unwrap_or_default(),
    }
}

/// The folder `zen list` gives a pane: its terminal's, or the saved one, and none for a page, as on the Mac.
pub(super) fn listed_cwd(fact: Option<&Facts>, terminal: &Terminal) -> Option<String> {
    let saved = || {
        terminal
            .page
            .is_none()
            .then(|| terminal.cwd.clone())
            .flatten()
    };
    fact.and_then(|fact| fact.cwd.clone()).or_else(saved)
}

/// The name `zen list` gives a pane: its terminal's label, or the one a page was opened with, as the Mac lists
/// `record.name`.
pub(super) fn listed_name(fact: Option<&Facts>, terminal: &Terminal) -> Option<String> {
    match fact {
        Some(fact) => fact.labels.get("zen.name").cloned(),
        None => terminal
            .page
            .as_ref()
            .and(terminal.record.as_ref()?.name.clone()),
    }
}

/// The pane `zen list` names as a pane's parent: its terminal's label, or the pane that opened a page.
pub(super) fn listed_parent(fact: Option<&Facts>, terminal: &Terminal) -> Option<i64> {
    match fact {
        Some(fact) => fact.labels.get("zen.parent")?.parse().ok(),
        None => terminal.page.as_ref().and(terminal.record.as_ref()?.parent),
    }
}

/// Whether pane `id` in `page` is a page opened with the name `name`.
pub(super) fn page_named(page: &Page, id: i64, name: &str) -> bool {
    let terminal = &page.terminals[&id];
    terminal.page.is_some() && listed_name(None, terminal).as_deref() == Some(name)
}
