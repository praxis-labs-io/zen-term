// zen's page verbs: page.open and page.navigate, pane.close held to the pages its caller reaches, and the route to
// the reads.

use super::{
    handler::{Handler, Main, Server, not_on_linux},
    ops::{self, Terminals, axis, room, shown, tiled},
    scene::{At, Change, Facts, Scene, error},
};
use crate::chrome::state::{Page, Slot, new_tab};
use crate::features::{
    pages::page_surface::{PageLoad, SETTLE, typed_address},
    pages::pages,
};
use serde_json::Value;
use std::{sync::mpsc, time::Duration};
use zenterm_core::{
    control::{
        ControlCommand as Cmd, ControlError, ControlErrorCode as Code, ControlRequest, Drawer,
        PageContainer, PageNavigation, PageOwner, PagePlaceRefusal, PageReach,
        PageReplacementFacts, PageResult, PaneDirection, page_open_refusal, page_reach_refusal,
        page_replacement_refusal,
    },
    layout::{Pane, Record, Terminal},
    panes::Direction,
};

// The GTK thread answers within `SETTLE`, so this only bounds a page whose tab closed before it settled.
const ANSWER: Duration = Duration::from_secs(SETTLE.as_secs() + 5);

/// Runs page.open, page.navigate, pane.close and the page reads, and refuses the commands ZenTerm for Linux does not
/// have yet.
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
            if let Some(refusal) = page_open_refusal(&req.args) {
                return Err(refusal);
            }
            refuse_what_linux_lacks(req)?;
            let (req_held, token) = (req.clone(), handler.tokens.mint());
            let (pane, settled, kill) = handler
                .main
                .call(Box::new(move |sc| open(sc, &req_held, &facts, token)))??;
            for address in &kill {
                if let Err(e) = handler.server.kill(address) {
                    eprintln!("control: ending {address}: {e}");
                }
            }
            answer(pane, &settled)
        }
        Cmd::PageNavigate => {
            let req_held = req.clone();
            let (pane, settled) = handler
                .main
                .call(Box::new(move |sc| navigate(sc, &req_held, &facts)))??;
            answer(pane, &settled)
        }
        Cmd::PageRead => super::page_reads::read(handler, req, facts),
        Cmd::PageEval => super::page_reads::eval(handler, req, facts),
        Cmd::PageConsole => super::page_reads::console(handler, req, facts),
        Cmd::PageWait => super::page_reads::wait(handler, req, facts),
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

// Floats, sizes and waiting for a page's text are the Mac's alone so far.
fn refuse_what_linux_lacks(req: &ControlRequest) -> Result<(), ControlError> {
    let args = &req.args;
    if args.float == Some(true) {
        return Err(error(
            Code::Refused,
            "ZenTerm for Linux opens a page in a tab, a split, a drawer or Scratch, not yet in a float.",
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

type Opened = (i64, mpsc::Receiver<PageLoad>, Vec<String>);

pub(super) fn open(
    sc: &mut Scene,
    req: &ControlRequest,
    facts: &Terminals,
    token: i64,
) -> Result<Opened, ControlError> {
    let caller = sc.caller(req.caller.as_ref(), facts)?;
    let anchor = match &req.args.pane {
        Some(address) => sc.find_pane(address, facts)?,
        None => caller.unwrap_or_else(|| sc.current()),
    };
    if sc.shell.spaces[anchor.space].machine.is_some() {
        return Err(error(Code::Refused, pages::LOCAL_ONLY));
    }
    sc.refuse_offline(anchor.space)?;
    let folder = req
        .caller
        .as_ref()
        .and_then(|caller| caller.cwd.clone())
        .unwrap_or_else(|| sc.shell.spaces[anchor.space].workspace.folder.clone());
    let address = req.args.address.as_deref().unwrap_or_default();
    let address =
        typed_address(address, Some(&folder)).map_err(|why| error(Code::BadRequest, why))?;
    let opener = caller.map(|at| opener_address(sc, at)).transpose()?;
    let parent = caller.and_then(|at| sc.binding(sc.page(at), at.pane).0);
    let record = Record {
        name: req.args.name.clone(),
        parent,
        outlives_parent: req.args.outlive_parent == Some(true),
    };
    let record = (record.name.is_some() || record.parent.is_some() || record.outlives_parent)
        .then_some(record);
    let store = opener.as_ref().map(|opener| format!("server:{opener}"));
    let opened = pages::page_terminal(&address, &folder, token, record, (store, opener));
    if let Some(container) = container_of(req) {
        return contained(sc, req, facts, (anchor, caller), container, opened);
    }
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
    Ok((token, settled, vec![]))
}

fn container_of(req: &ControlRequest) -> Option<PageContainer> {
    match (req.args.drawer, req.args.scratch) {
        (Some(Drawer::Bottom), _) => Some(PageContainer::BottomDrawer),
        (Some(Drawer::Right), _) => Some(PageContainer::RightDrawer),
        (None, Some(true)) => Some(PageContainer::Scratch),
        _ => None,
    }
}

// A page takes the place of an idle shell in a drawer or Scratch, and of one running a program only with `force`. A
// page there from the same store loads the new address in its place, as the Mac's `PaneHandle.takes` does.
fn contained(
    sc: &mut Scene,
    req: &ControlRequest,
    facts: &Terminals,
    (anchor, caller): (At, Option<At>),
    container: PageContainer,
    opened: Terminal,
) -> Result<Opened, ControlError> {
    let slot = match container {
        PageContainer::BottomDrawer => Slot::Bottom,
        PageContainer::RightDrawer => Slot::Right,
        PageContainer::Scratch => Slot::Scratch,
    };
    let token = opened.pane.unwrap_or_default();
    let (space, tab) = (anchor.space, anchor.tab);
    let shows_scratch = sc.page(anchor).toggled(Slot::Scratch);
    let mut kill = vec![];
    if let Some(held) = sc.page(anchor).panels[slot as usize] {
        let at = At {
            space,
            tab,
            pane: held,
        };
        let held_terminal = &sc.page(at).terminals[&held];
        let holds_page = held_terminal.page.is_some();
        let opener = held_terminal
            .record
            .as_ref()
            .and_then(|record| record.parent);
        let held_token = sc.binding(sc.page(at), held).0.unwrap_or(held);
        let caller_token = caller.and_then(|c| sc.binding(sc.page(c), c.pane).0);
        let owner = PageOwner {
            agent: None,
            opener,
        };
        let reach_refuses = caller_token.is_some_and(|caller| {
            page_reach_refusal(Cmd::PaneClose, &owner, &page_reach(sc, caller)).is_some()
        });
        let needs_force = !holds_page && ops::busy(sc, &[at], facts, &[]).is_some();
        let facts_of_place = PageReplacementFacts {
            container,
            held: held_token,
            holds_page,
            opener,
            caller: caller_token,
            caller_is_remote: false,
            names_pane: req.args.pane.is_some(),
            reach_refuses,
            in_callers_tab: caller.is_some_and(|c| (c.space, c.tab) == (space, tab)),
            force: req.args.force == Some(true),
            needs_force,
        };
        match page_replacement_refusal(facts_of_place) {
            Some(PagePlaceRefusal::Refused { code, message }) => {
                let code = serde_json::from_value(Value::String(code)).unwrap_or(Code::BadRequest);
                return Err(error(code, message));
            }
            Some(PagePlaceRefusal::ProgramRuns) => {
                let mut refusal = ops::busy(sc, &[at], facts, &[])
                    .unwrap_or_else(|| error(Code::Refused, "Closing it would stop a program."));
                refusal.message = refusal.message.replacen("it", container.name(), 1);
                return Err(refusal);
            }
            None => {}
        }
        let stored = |terminal: &Terminal| terminal.page.as_ref().map(|page| page.agent_id.clone());
        let same_store = holds_page && stored(held_terminal) == stored(&opened);
        if same_store {
            return reload_held(sc, at, held_token, opened, req.args.focus == Some(true));
        }
        kill = ops::release(sc, &[at]);
        let page = sc.page_mut(space, tab);
        page.hide(held);
        page.panels[slot as usize] = None;
        page.terminals.remove(&held);
    }
    let id = sc.shell.mint();
    let page = sc.page_mut(space, tab);
    page.terminals.insert(id, opened);
    page.panels[slot as usize] = Some(id);
    let at = At {
        space,
        tab,
        pane: id,
    };
    if req.args.focus == Some(true) {
        shown(sc, at, true)
    } else if container != PageContainer::Scratch || shows_scratch {
        reveal(sc, at)
    }
    sc.changes.push(Change::Render);
    let (done, settled) = mpsc::channel();
    pages::await_first_load(id, done);
    Ok((token, settled, kill))
}

// A drawer opens, and Scratch shows only where it showed already, leaving the keyboard, a float and focus mode as
// they were.
fn reveal(sc: &mut Scene, at: At) {
    let page = sc.page_mut(at.space, at.tab);
    match page.slot(at.pane) {
        Some(slot @ (Slot::Bottom | Slot::Right)) => page.shown[slot as usize] = true,
        Some(Slot::Scratch) => page.floating = Some(at.pane),
        None => {}
    }
}

fn reload_held(
    sc: &mut Scene,
    at: At,
    token: i64,
    opened: Terminal,
    focus: bool,
) -> Result<Opened, ControlError> {
    let address = opened
        .page
        .as_ref()
        .map(|page| page.url.clone())
        .unwrap_or_default();
    let terminal = sc.page_mut(at.space, at.tab).terminals.get_mut(&at.pane);
    if let Some(terminal) = terminal {
        if let Some(page) = terminal.page.as_mut() {
            page.url = address.clone();
        }
        terminal.record = opened.record;
    }
    if focus {
        shown(sc, at, true)
    } else if sc.page(at).slot(at.pane) != Some(Slot::Scratch) {
        reveal(sc, at)
    }
    sc.changes.push(Change::Render);
    let (done, settled) = mpsc::channel();
    match pages::shown(at.pane) {
        Some(page) => {
            page.load_address(&address);
            page.when_settled(move |load| _ = done.send(load));
        }
        None => pages::await_first_load(at.pane, done),
    }
    Ok((token, settled, vec![]))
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

pub(super) fn find_page(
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
// opened.
pub(super) fn reach(
    sc: &Scene,
    req: &ControlRequest,
    facts: &Terminals,
) -> Result<(), ControlError> {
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
    let owner = PageOwner {
        agent: None,
        opener: held.record.as_ref().and_then(|record| record.parent),
    };
    match page_reach_refusal(req.cmd, &owner, &page_reach(sc, caller)) {
        Some(refusal) => Err(refusal),
        None => Ok(()),
    }
}

fn page_reach(sc: &Scene, caller: i64) -> PageReach {
    let parent = |at: At| {
        let record = sc.page(at).terminals[&at.pane].record.as_ref()?;
        Some((sc.binding(sc.page(at), at.pane).0?, record.parent?))
    };
    PageReach {
        caller,
        agent: None,
        parents: sc.panes().into_iter().filter_map(parent).collect(),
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
            let folder = req.caller.as_ref().and_then(|caller| caller.cwd.as_deref());
            let address =
                typed_address(address, folder).map_err(|why| error(Code::BadRequest, why))?;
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
