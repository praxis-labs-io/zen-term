// The window's pages: where a new one opens, how a pane's page is made and found, and its address kept in the layout.

use super::page_surface::{PageLoad, PageSurface};
use crate::chrome::{
    state::{Page, Shell, new_tab, terminal},
    window::Window,
};
use gtk4::glib;
use std::{
    cell::RefCell,
    collections::{BTreeMap, HashMap},
    rc::{Rc, Weak},
    sync::mpsc::Sender,
};
use zenterm_core::{
    commands::CommandId as C,
    keymap::KeyAction as Action,
    layout::{self, Pane, Record, Terminal},
    notices::{Notice, NoticeVariant},
    pages::{PageDeliveryRefusal, page_theme_variables},
    panes::{Direction, PaneFloor, SplitAxis},
};

thread_local! {
    static SHOWN: RefCell<HashMap<i64, Weak<PageSurface>>> = RefCell::default();
    static AWAITED: RefCell<HashMap<i64, Vec<Sender<PageLoad>>>> = RefCell::default();
}

/// The page pane `id` shows, while it shows one.
pub fn shown(id: i64) -> Option<Rc<PageSurface>> {
    SHOWN.with_borrow(|shown| shown.get(&id)?.upgrade())
}

/// The tabs of `shell` that hold a page `zen` waits on, which load before they show, with their workspace folder.
pub fn awaited(shell: &Shell) -> Vec<(i64, &Page, &str)> {
    AWAITED.with_borrow(|awaited| {
        let pages = shell.spaces.iter().flat_map(|space| {
            let folder = space.workspace.folder.as_str();
            space
                .pages
                .iter()
                .map(move |(tab, page)| (*tab, page, folder))
        });
        pages
            .filter(|(_, page, _)| page.terminals.keys().any(|id| awaited.contains_key(id)))
            .collect()
    })
}

/// Why a page in another machine's workspace does not load here.
pub const LOCAL_ONLY: &str = "ZenTerm for Linux opens pages only in workspaces on this machine.";
const NO_SIDE: &str = "A page can't open beside this pane now. Open it in a new tab.";

/// Sends pane `id`'s first load to `done` once it settles, as soon as its page is made.
pub fn await_first_load(id: i64, done: Sender<PageLoad>) {
    match shown(id) {
        Some(page) => page.when_settled(move |load| _ = done.send(load)),
        None => AWAITED.with_borrow_mut(|awaited| awaited.entry(id).or_default().push(done)),
    }
}

/// A page terminal for `address`, which an empty address leaves blank, in `folder`. `agent_id` names the store it
/// keeps its site data in, none being the person's, and `parent` the terminal that opened it.
pub fn page_terminal(
    address: &str,
    folder: &str,
    token: i64,
    record: Option<Record>,
    (agent_id, parent): (Option<String>, Option<String>),
) -> Terminal {
    Terminal {
        pane: Some(token),
        record,
        page: Some(layout::Page {
            url: address.to_string(),
            token: Some(token),
            session_state: None,
            served_folders: None,
            agent_id,
            parent,
            agent_navigation: None,
        }),
        ..terminal(folder)
    }
}

/// Splits `beside` in `page` toward `side` and puts `opened` in the new pane, which it answers.
pub fn place_beside(
    page: &mut Page,
    beside: i64,
    side: Direction,
    (new_leaf, new_split): (i64, i64),
    opened: Terminal,
) -> i64 {
    let first = matches!(side, Direction::Left | Direction::Up);
    let focused = page.tree.focused_leaf;
    page.tree = page
        .tree
        .splitting(beside, axis(side), new_leaf, new_split, first);
    page.tree.focused_leaf = focused;
    page.terminals.insert(new_leaf, opened);
    new_leaf
}

fn axis(side: Direction) -> SplitAxis {
    match side {
        Direction::Left | Direction::Right => SplitAxis::Vertical,
        Direction::Up | Direction::Down => SplitAxis::Horizontal,
    }
}

/// Makes pane `id`'s page and loads the address its layout holds. A blank one waits for an address.
pub fn mount(ui: &Rc<Window>, id: i64, terminal: &Terminal) -> Rc<PageSurface> {
    let stored = terminal.page.as_ref();
    let page = PageSurface::new(
        stored.and_then(|page| page.agent_id.clone()),
        ui.host.page_folders(),
        terminal.cwd.clone(),
    );
    page.restyle(theme_of(&ui.shell.borrow()));
    let opener = Rc::downgrade(ui);
    page.bridge()
        .on_message(move |json, answer| match opener.upgrade() {
            Some(ui) => super::page_delivery::deliver(&ui, id, json, answer),
            None => answer(Some(PageDeliveryRefusal::PageClosed.message().to_string())),
        });
    SHOWN.with_borrow_mut(|shown| {
        shown.retain(|_, page| page.strong_count() > 0);
        shown.insert(id, Rc::downgrade(&page))
    });
    let wanted = claimed_token(terminal);
    let token = ui
        .host
        .claim_page_token(wanted, held_tokens(&ui.shell.borrow(), id));
    let weak = Rc::downgrade(ui);
    glib::idle_add_local_once(move || {
        if let Some(ui) = weak.upgrade() {
            keep_token(&ui, id, token)
        }
    });
    let remote = ui.shell.borrow().spaces.iter().any(|space| {
        space.machine.is_some()
            && space
                .pages
                .values()
                .any(|page| page.terminals.contains_key(&id))
    });
    if remote {
        page.hold(LOCAL_ONLY)
    }
    if let Some(address) = stored.map(|page| &page.url).filter(|url| !url.is_empty()) {
        page.load_address(address)
    }
    for done in AWAITED.with_borrow_mut(|awaited| awaited.remove(&id).unwrap_or_default()) {
        page.when_settled(move |load| _ = done.send(load))
    }
    page
}

/// The `--zen-*` variables a served page takes from the window's theme and the terminal's font.
pub fn theme_of(shell: &Shell) -> BTreeMap<String, String> {
    page_theme_variables(
        &shell.theme,
        &shell.config.font_name,
        shell.config.font_size,
    )
}

/// Gives every page the window's theme, as after the config or the terminal's theme changed.
pub fn restyle(shell: &Shell) {
    let theme = theme_of(shell);
    let pages: Vec<_> =
        SHOWN.with_borrow(|shown| shown.values().filter_map(Weak::upgrade).collect());
    for page in pages {
        page.restyle(theme.clone())
    }
}

// The token a pane already holds wins over the one its page saved, which `claim_unshown` may have found taken.
fn claimed_token(terminal: &Terminal) -> Option<i64> {
    terminal
        .pane
        .or_else(|| terminal.page.as_ref().and_then(|page| page.token))
}

/// Keeps the address pane `id` shows in the layout, so a relaunch loads it again.
pub fn keep_address(ui: &Rc<Window>, id: i64, page: &PageSurface) {
    let Some(address) = page.url().filter(|address| !address.starts_with("about:")) else {
        return;
    };
    let mut shell = ui.shell.borrow_mut();
    if keep(&mut shell, id, &address) {
        ui.host.layout_changed(&shell)
    }
}

/// Puts `address` in pane `id`'s page in `shell`, and drops a saved history the page no longer matches, as the Mac's
/// `takingPageSessionStates` does. Every other field stays as it was written. Answers whether anything changed.
pub fn keep(shell: &mut Shell, id: i64, address: &str) -> bool {
    let mut changed = false;
    for stored in terminals_mut(shell, id).filter_map(|t| t.page.as_mut()) {
        if stored.url == address {
            continue;
        }
        let saved = stored.clone();
        stored.url = address.to_string();
        if !stored.matches_session(&saved) {
            stored.session_state = None
        }
        changed = true;
    }
    changed
}

/// Gives each page in `shell` that no pane shows yet the token its layout saved, so `zen` reaches it before its tab
/// shows.
pub fn claim_unshown(shell: &mut Shell, host: &dyn crate::features::panes::pane_view::PaneHost) {
    let unclaimed: Vec<(i64, Option<i64>)> = shell
        .spaces
        .iter()
        .flat_map(|space| space.pages.values())
        .flat_map(|page| page.terminals.iter())
        .filter(|(_, terminal)| terminal.pane.is_none())
        .filter_map(|(id, terminal)| Some((*id, terminal.page.as_ref()?.token)))
        .collect();
    for (id, saved) in unclaimed {
        let token = host.claim_page_token(saved, held_tokens(shell, id));
        for held in terminals_mut(shell, id) {
            held.pane = Some(token)
        }
    }
}

fn keep_token(ui: &Rc<Window>, id: i64, token: i64) {
    let Ok(mut shell) = ui.shell.try_borrow_mut() else {
        return;
    };
    let mut changed = false;
    for held in terminals_mut(&mut shell, id) {
        changed |= held.pane != Some(token);
        held.pane = Some(token);
        if let Some(page) = held.page.as_mut() {
            changed |= page.token != Some(token);
            page.token = Some(token)
        }
    }
    if changed {
        ui.host.layout_changed(&shell)
    }
}

fn terminals_mut(shell: &mut Shell, id: i64) -> impl Iterator<Item = &mut Terminal> {
    shell
        .spaces
        .iter_mut()
        .flat_map(|space| space.pages.values_mut())
        .filter_map(move |page| page.terminals.get_mut(&id))
}

fn held_tokens(shell: &Shell, except: i64) -> Vec<i64> {
    let pages = shell.spaces.iter().flat_map(|space| space.pages.values());
    pages
        .flat_map(|page| page.terminals.iter())
        .filter(|(id, _)| **id != except)
        .filter_map(|(_, terminal)| terminal.pane)
        .collect()
}

/// Whether the window runs `cmd` on a page.
pub fn runs(cmd: C) -> bool {
    matches!(
        cmd,
        C::NewPageTab
            | C::NewPageLeft
            | C::NewPageRight
            | C::NewPageUp
            | C::NewPageDown
            | C::EditAddress
    )
}

/// Whether Edit Address goes on to the focused program: with a tool float open or no page in focus, as on the Mac.
pub fn passes(ui: &Window, action: &Action) -> bool {
    *action == Action::Command(C::EditAddress)
        && (ui.shown_tool().is_some() || shown(ui.shell.borrow().page().focus).is_none())
}

/// Runs a page command: a New Page command opens a blank page with its address field open, and Edit Address opens
/// the field of the page in focus.
pub fn run(ui: &Rc<Window>, cmd: C) {
    if cmd == C::EditAddress {
        let focus = ui.shell.borrow().page().focus;
        return edit_address(ui, focus);
    }
    open(ui, cmd, "")
}

/// The folder a relative path typed in `shell`'s current tab starts from, or none in another machine's workspace,
/// where no page opens.
pub fn typing_folder(shell: &Shell) -> Option<String> {
    let space = shell.space();
    let session = shell.page().session_folder();
    let folder = session.unwrap_or(&space.workspace.folder);
    space.machine.is_none().then(|| folder.to_string())
}

/// Opens `address` where the New Page command `cmd` opens its page, or shows a notice when it can't open there. An
/// empty one opens a blank page with its address field open.
pub fn open(ui: &Rc<Window>, cmd: C, address: &str) {
    let side = match cmd {
        C::NewPageLeft => Some(Direction::Left),
        C::NewPageRight => Some(Direction::Right),
        C::NewPageUp => Some(Direction::Up),
        C::NewPageDown => Some(Direction::Down),
        _ => None,
    };
    let refuse = |message: &str| {
        ui.notices.refuse(Notice {
            variant: NoticeVariant::Warning,
            title: "Can't Open a Page".to_string(),
            message: message.to_string(),
        })
    };
    let refuse_side = || {
        if !address.is_empty() {
            refuse(NO_SIDE)
        }
    };
    if side.is_some() && ui.shown_tool().is_some() {
        return refuse_side();
    }
    let Some(folder) = typing_folder(&ui.shell.borrow()) else {
        return refuse(LOCAL_ONLY);
    };
    let rect = ui.rect();
    let mut shell = ui.shell.borrow_mut();
    let token = ui.host.claim_page_token(None, held_tokens(&shell, -1));
    let space = shell.selected;
    let opened = page_terminal(address, &folder, token, None, (None, None));
    let pane = match side {
        None => {
            let mut tab = new_tab(&folder);
            tab.panes = Pane::Leaf(Box::new(opened));
            let tab = shell.add_tab(space, tab);
            let s = &mut shell.spaces[space];
            s.tabs.select_index(s.tabs.order().len() as i64 - 1);
            Some(s.pages[&tab].focus)
        }
        Some(side) => {
            let gap = shell.config.pane_gap;
            let ids = (shell.mint(), shell.mint());
            let page = shell.page_mut();
            let beside = page.tree.focused_leaf;
            let frame = page
                .tree
                .root
                .frames(rect, gap)
                .and_then(|frames| frames.get(&beside).copied());
            let roomy = frame.is_some_and(|frame| {
                PaneFloor::has_room_to_split(frame.width, frame.height, axis(side), gap)
            });
            let covered = page.zoom || page.in_float_slot(page.focus);
            (roomy && !covered).then(|| place_beside(page, beside, side, ids, opened))
        }
    };
    let Some(pane) = pane else {
        return refuse_side();
    };
    shell.sidebar_cursor = None;
    shell.page_mut().focus(pane);
    drop(shell);
    ui.refresh();
    if address.is_empty() {
        edit_address(ui, pane)
    }
}

fn edit_address(ui: &Rc<Window>, id: i64) {
    let tab = ui.shell.borrow().space().active();
    if let Some(view) = ui
        .views
        .borrow()
        .get(&tab)
        .and_then(|view| view.panes.get(&id))
    {
        view.edit_address()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use zenterm_core::layout::LayoutDocument;

    const MAC_LAYOUT: &str = r#"{"schema":4,"core":"core-1","workspaces":[{"key":"8A5B2B66-1C1F-4E0E-9D64-3D4E5F607182",
      "folder":"/repo","configured":true,"tabs":[{"key":"1E1B2C3D-0000-4000-8000-000000000000","drawers":{},"floats":[],
      "panes":{"leaf":{"cwd":"/repo","record":{"name":"docs","parent":3,"outlivesParent":false},
        "page":{"url":"http://localhost:3000/a","token":12,"sessionState":"AAH/",
          "servedFolders":["file:///repo/docs","http://127.0.0.1:4000/abc"],"agentID":"server:core-1/t9",
          "parent":"core-1/t9","agentNavigation":{"id":"2E1B2C3D-0000-4000-8000-000000000000",
          "url":"http://localhost:3000/b"}}}}}]}]}"#;

    fn mac_shell() -> Shell {
        Shell::load(
            LayoutDocument::decode(MAC_LAYOUT.as_bytes()).unwrap(),
            "/home".into(),
        )
    }

    #[test]
    fn a_typed_path_starts_from_the_tabs_folder_and_from_none_on_another_machine() {
        let mut shell = mac_shell();
        assert_eq!(typing_folder(&shell).as_deref(), Some("/repo"));
        shell.spaces[0].machine = Some(crate::chrome::state::Machine {
            id: "peer".into(),
            name: "peer".into(),
        });
        assert_eq!(typing_folder(&shell), None);
    }

    fn pages_of(document: &LayoutDocument) -> Vec<serde_json::Value> {
        let raw: serde_json::Value = serde_json::from_slice(&document.encode().unwrap()).unwrap();
        let tabs = raw["workspaces"][0]["tabs"].as_array().unwrap().clone();
        tabs.iter()
            .map(|tab| tab["panes"]["leaf"].clone())
            .collect()
    }

    fn page_pane(shell: &Shell) -> i64 {
        *shell.page().terminals.keys().next().unwrap()
    }

    #[test]
    fn a_layout_a_mac_wrote_saves_every_page_field_unchanged() {
        let written = LayoutDocument::decode(MAC_LAYOUT.as_bytes()).unwrap();
        assert_eq!(pages_of(&mac_shell().snapshot()), pages_of(&written));
    }

    #[test]
    fn a_page_no_pane_shows_yet_answers_to_its_saved_token() {
        let mut shell = mac_shell();
        let id = page_pane(&shell);
        assert_eq!(shell.page().terminals[&id].pane, None);
        claim_unshown(&mut shell, &crate::features::panes::pane_view::Preview);
        assert_eq!(shell.page().terminals[&id].pane, Some(12));
    }

    #[test]
    fn a_page_shown_after_its_saved_token_was_taken_keeps_the_token_it_was_given() {
        let mut shell = mac_shell();
        let id = page_pane(&shell);
        let terminal = shell.page_mut().terminals.get_mut(&id).unwrap();
        assert_eq!(claimed_token(terminal), Some(12));
        terminal.pane = Some(20);
        assert_eq!(claimed_token(terminal), Some(20));
    }

    #[test]
    fn a_new_address_drops_only_the_saved_history_it_no_longer_matches() {
        let mut shell = mac_shell();
        let id = page_pane(&shell);
        assert!(!keep(&mut shell, id, "http://localhost:3000/a"));
        assert!(keep(&mut shell, id, "http://localhost:3000/c"));
        let mut expected = pages_of(&LayoutDocument::decode(MAC_LAYOUT.as_bytes()).unwrap());
        expected[0]["page"]["url"] = "http://localhost:3000/c".into();
        expected[0]["page"]
            .as_object_mut()
            .unwrap()
            .remove("sessionState");
        assert_eq!(pages_of(&shell.snapshot()), expected);
    }
}
