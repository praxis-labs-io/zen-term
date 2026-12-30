// The sidebar's machine tiles, Agents list and keyboard cursor, as plain data the window draws.

use super::workspace_order::Section;
use super::{
    attention::AgentState,
    names::Names,
    state::{Shell, Space},
};
use crate::{machine_appearance::default_icon, sync::Reach};
use std::collections::{HashMap, HashSet};
use zenterm_core::keymap::KeyAction;

/// Which machine's workspaces and agents the sidebar lists.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub enum MachineFilter {
    #[default]
    All,
    /// The server this app connects to.
    Local,
    /// An added machine, by its server's permanent id.
    Peer(String),
}

impl MachineFilter {
    pub fn shows(&self, space: &Space) -> bool {
        self.includes(space.machine.as_ref().map(|machine| machine.id.as_str()))
    }

    /// Whether it lists the machine `id`. `None` is the server this app connects to.
    pub fn includes(&self, id: Option<&str>) -> bool {
        match self {
            Self::All => true,
            Self::Local => id.is_none(),
            Self::Peer(peer) => id == Some(peer.as_str()),
        }
    }
}

/// One machine tile above the workspaces.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Tile {
    pub filter: MachineFilter,
    /// The title under the icon, when tiles show titles.
    pub name: String,
    /// The bundled icon it draws.
    pub icon: String,
    pub reach: Reach,
    pub tip: String,
}

// The All tile's words on the Mac: `SidebarMachineViews` titles it All and names it All Machines in its tooltip.
const ALL: &str = "All";
const WORKSPACES: &str = "Workspaces";
const ALL_MACHINES: &str = "All Machines";
const ALL_ICON: &str = "zen-machines-all-symbolic";

// The Mac's machine symbols, from its icon picker's Machines section, and the mark each draws on Linux.
const MACHINE_MARKS: &[(&str, &str)] = &[
    ("laptopcomputer", "zen-machine-laptop-symbolic"),
    ("desktopcomputer", "zen-machine-desktop-symbolic"),
    ("server.rack", "zen-machine-server-symbolic"),
    ("macmini", "zen-machine-mini-symbolic"),
    ("display", "zen-machine-display-symbolic"),
    ("network", "zen-machine-network-symbolic"),
    ("briefcase", "zen-machine-briefcase-symbolic"),
    ("house", "zen-machine-house-symbolic"),
    ("square.grid.2x2", ALL_ICON),
];

// `IconCatalog.brands` on the Mac, each bundled as `zen-brand-<name>-symbolic`.
const BRANDS: &[&str] = &[
    "git",
    "github",
    "linear",
    "neovim",
    "vim",
    "emacs",
    "helix",
    "claude",
    "openai",
    "antigravity",
    "gemini",
    "copilot",
    "opencode",
    "ollama",
    "docker",
    "kubernetes",
    "postgres",
    "sqlite",
    "slack",
    "spotify",
    "cursor",
    "grok",
];

/// The mark a machine's saved symbol draws, or `None` for one Linux does not bundle.
pub fn machine_mark(symbol: &str) -> Option<String> {
    let machine = MACHINE_MARKS.iter().find(|(name, _)| *name == symbol);
    let brand = BRANDS
        .contains(&symbol)
        .then(|| ["zen-brand", symbol, "symbolic"].join("-"));
    machine.map(|(_, mark)| (*mark).to_string()).or(brand)
}

/// The action whose shortcut tile `index`'s tooltip shows as a keycap.
pub fn tile_shortcut(index: usize) -> Option<KeyAction> {
    u8::try_from(index).ok().map(KeyAction::SelectMachine)
}

impl Shell {
    /// The heading over `sections`, the ones the machine filter shows: the picked machine's name while tiles show
    /// no titles, else Workspaces.
    pub fn workspaces_heading<'a>(&self, sections: &'a [Section]) -> &'a str {
        let picked = self.filter != MachineFilter::All && !self.config.machine_tile_titles;
        match sections {
            [only] if picked => only.name(),
            _ => WORKSPACES,
        }
    }

    /// All, then a tile for each machine in `machine_order`, with or without workspaces.
    pub fn tiles(&self) -> Vec<Tile> {
        let all = Tile {
            filter: MachineFilter::All,
            name: ALL.into(),
            icon: ALL_ICON.into(),
            reach: Reach::Connected,
            tip: ALL_MACHINES.into(),
        };
        let sections = self.sections().into_iter().map(|section| {
            let (id, reach) = (section.id(), section.reach);
            let icon = machine_mark(self.appearances.icon(id))
                .or_else(|| machine_mark(default_icon(id)))
                .unwrap_or_default();
            Tile {
                tip: match reach {
                    Reach::Connecting => format!("Connecting to {}", section.name()),
                    _ => section.name().to_string(),
                },
                name: section.name().to_string(),
                icon,
                reach,
                filter: id.map_or(MachineFilter::Local, |id| MachineFilter::Peer(id.into())),
            }
        });
        std::iter::once(all).chain(sections).collect()
    }

    /// The workspaces the machine filter lists, as indexes into `spaces`.
    pub fn visible(&self) -> Vec<usize> {
        let spaces = self.spaces.iter().enumerate();
        spaces
            .filter(|(_, space)| self.filter.shows(space))
            .map(|(index, _)| index)
            .collect()
    }

    /// Picks the `n`th tile, and moves the selection to that machine's first workspace when it left the list.
    pub(super) fn select_machine(&mut self, n: usize) {
        let Some(tile) = self.tiles().into_iter().nth(n) else {
            return;
        };
        self.filter = tile.filter;
        self.settle_filter();
        let visible = self.visible();
        self.empty_pick = visible.is_empty().then(|| self.space().active());
        if !visible.contains(&self.selected)
            && let Some(&first) = visible.first()
        {
            self.selected = first
        }
    }

    pub(super) fn step_machine(&mut self, forward: bool) {
        let tiles = self.tiles();
        let at = tiles.iter().position(|tile| tile.filter == self.filter);
        let step = if forward { 1 } else { tiles.len() - 1 };
        self.select_machine((at.unwrap_or(0) + step) % tiles.len())
    }

    /// Lists every machine again when the filter hides the selected workspace, unless it names a machine picked
    /// with no workspace while the workspace it was picked over still shows. Once that machine has one, it is selected.
    pub fn show_selected(&mut self) {
        let visible = self.visible();
        if visible.contains(&self.selected) {
            self.empty_pick = None;
            return;
        }
        let held = self.empty_pick.take();
        let held = held.filter(|tab| self.space().pages.contains_key(tab));
        match (held, visible.first()) {
            (Some(tab), None) => self.empty_pick = Some(tab),
            (Some(_), Some(&first)) => self.selected = first,
            (None, _) => self.filter = MachineFilter::All,
        }
    }

    /// Lists every machine again when the filtered one no longer shows a workspace.
    pub(super) fn settle_filter(&mut self) {
        let shown = self.config.machine_tiles;
        if !shown || self.tiles().iter().all(|tile| tile.filter != self.filter) {
            self.filter = MachineFilter::All
        }
    }

    /// Moves the keyboard cursor over `entries`, or leaves the sidebar. Activating a row shows what it names.
    pub fn sidebar_key(&mut self, key: Key, entries: &[Entry]) {
        let Some(cursor) = self.sidebar_cursor else {
            return;
        };
        let last = entries.len().saturating_sub(1);
        let cursor = cursor.min(last);
        match key {
            Key::Up => self.sidebar_cursor = Some(cursor.saturating_sub(1)),
            Key::Down => self.sidebar_cursor = Some((cursor + 1).min(last)),
            Key::Leave => self.sidebar_cursor = None,
            Key::Activate => {
                self.sidebar_cursor = None;
                match entries.get(cursor) {
                    Some(&Entry::Workspace(index)) => self.selected = index,
                    Some(&Entry::Agent(pane)) => {
                        let page = self.page_mut();
                        if page.is_float(pane) && page.floating == Some(pane) {
                            page.hide(pane)
                        } else {
                            self.reveal(pane);
                        }
                    }
                    None => (),
                }
            }
        }
    }
}

/// One row of the Agents list. A helper sits under the agent that started it, one `level` deeper.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AgentRow {
    pub pane: i64,
    /// The index in `spaces` of the workspace it runs in.
    pub space: usize,
    pub level: usize,
    pub state: AgentState,
    pub app: String,
    pub title: String,
    /// The workspace the agent runs in, and its machine's shown name once the list holds a second machine.
    pub place: String,
    /// A float pane no agent runs in, listed under its agent while it is open since its row is the way to show it. It
    /// has no state.
    pub float: bool,
}

/// How urgent an agent in `state` is: 0 for one that waits on a person, then done, working and idle.
pub fn rank(state: AgentState) -> u8 {
    match state {
        AgentState::Blocked | AgentState::Error => 0,
        AgentState::Done => 1,
        AgentState::Working => 2,
        AgentState::Idle => 3,
    }
}

/// Where an agent in `space` runs: the workspace, and with `named` its machine's shown name, as the Mac's
/// `AgentGroups.placeTitle` does once a list holds a second machine.
pub fn place(shell: &Shell, names: &Names, space: &Space, named: bool) -> String {
    if !named {
        return names.workspace(space);
    }
    let machine = shell.machine_title(space.machine.as_ref());
    format!("{} · {machine}", names.workspace(space))
}

/// The agents in the workspaces the machine filter lists: each with its helpers under it, the most urgent family
/// first, blocked before done before working.
pub fn agents(shell: &Shell, names: &Names) -> Vec<AgentRow> {
    let named = shell
        .sections()
        .iter()
        .filter(|s| shell.filter.includes(s.id()))
        .count()
        > 1;
    let mut families = agent_families(shell, names, shell.visible(), named);
    families.sort_by_key(|rows| rows.iter().map(|row| rank(row.state)).min());
    families.into_iter().flatten().collect()
}

/// Each agent in `spaces` with its helpers under it, a level deeper for each, in the order the spaces and their panes
/// come. `named` puts each machine's name in an agent's place.
pub fn agent_families(
    shell: &Shell,
    names: &Names,
    spaces: impl IntoIterator<Item = usize>,
    named: bool,
) -> Vec<Vec<AgentRow>> {
    let attention = names.attention;
    let mut by_token = HashMap::new();
    let mut parent_token = HashMap::new();
    for space in &shell.spaces {
        let machine = space.machine.as_ref().map(|machine| machine.id.as_str());
        for (&pane, terminal) in space.pages.values().flat_map(|page| &page.terminals) {
            if let Some(token) = super::floats::lineage_token(terminal, |a| names.label(a)) {
                by_token.insert((machine, token), pane);
            }
            let recorded = terminal.record.as_ref().and_then(|record| record.parent);
            let labeled = || names.parent_label(terminal.terminal.as_deref()?);
            if let Some(parent) = recorded.or_else(labeled) {
                parent_token.insert(pane, (machine, parent));
            }
        }
    }
    let parent = |pane: i64| {
        parent_token
            .get(&pane)
            .and_then(|token| by_token.get(token))
    };
    let mut members = vec![];
    for index in spaces {
        let space = &shell.spaces[index];
        let place = place(shell, names, space, named);
        for tab in space.tabs.order() {
            let page = &space.pages[tab];
            let mut panes = page.tree.root.leaf_ids();
            panes.extend(page.panels.iter().flatten());
            panes.extend(page.float_panes());
            for pane in panes {
                if let Some(report) = attention.report(pane) {
                    let detail = [&report.title, &report.message];
                    let title = detail.into_iter().find(|text| !text.is_empty());
                    members.push(AgentRow {
                        pane,
                        space: index,
                        level: 0,
                        state: attention.shown(pane),
                        app: report.app.clone(),
                        title: title.cloned().unwrap_or_default(),
                        place: place.clone(),
                        float: false,
                    })
                } else if page.is_float(pane) {
                    let record = page.terminals[&pane].record.as_ref();
                    members.push(AgentRow {
                        pane,
                        space: index,
                        level: 0,
                        state: AgentState::Idle,
                        app: String::new(),
                        title: record.and_then(|r| r.name.clone()).unwrap_or_default(),
                        place: place.clone(),
                        float: true,
                    })
                }
            }
        }
    }
    let listed: HashSet<i64> = members
        .iter()
        .filter(|member| !member.float)
        .map(|member| member.pane)
        .collect();
    let starter = |pane: i64| {
        let mut seen = HashSet::from([pane]);
        let mut next = parent(pane);
        while let Some(&above) = next {
            if !seen.insert(above) {
                return None;
            }
            if listed.contains(&above) {
                return Some(above);
            }
            next = parent(above)
        }
        None
    };
    let mut helpers: HashMap<i64, Vec<usize>> = HashMap::new();
    let mut roots = vec![];
    for (at, member) in members.iter().enumerate() {
        match starter(member.pane) {
            Some(above) => helpers.entry(above).or_default().push(at),
            None if !member.float => roots.push(at),
            None => (),
        }
    }
    fn family(
        at: usize,
        level: usize,
        members: &[AgentRow],
        helpers: &HashMap<i64, Vec<usize>>,
        rows: &mut Vec<AgentRow>,
    ) {
        rows.push(AgentRow {
            level,
            ..members[at].clone()
        });
        for &helper in helpers.get(&members[at].pane).into_iter().flatten() {
            family(helper, level + 1, members, helpers, rows)
        }
    }
    roots
        .into_iter()
        .map(|root| {
            let mut rows = vec![];
            family(root, 0, &members, &helpers, &mut rows);
            rows
        })
        .collect()
}

/// The deepest level a helper row indents to: deeper helpers keep their level and indent no further than the
/// sidebar has width for.
pub const MAX_INDENT_LEVEL: usize = 2;

/// What one sidebar row shows when it is activated.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Entry {
    Workspace(usize),
    Agent(i64),
}

/// Where the cursor at `cursor` of `before` sits in `after`: on the same row when it is still listed.
pub fn follow(cursor: usize, before: &[Entry], after: &[Entry]) -> usize {
    let held = before.get(cursor);
    let moved = held.and_then(|entry| after.iter().position(|next| next == entry));
    moved.unwrap_or(cursor.min(after.len().saturating_sub(1)))
}

/// The rows the keyboard cursor moves over, top to bottom.
pub fn entries(shell: &Shell, agents: &[AgentRow]) -> Vec<Entry> {
    let workspaces = shell.visible().into_iter().map(Entry::Workspace);
    workspaces
        .chain(agents.iter().map(|row| Entry::Agent(row.pane)))
        .collect()
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Key {
    Up,
    Down,
    Activate,
    Leave,
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::chrome::palette::chord_label;
    use crate::chrome::{
        attention::{AttentionTracker, Report, Update},
        state::{Effect, Machine, Slot},
        terminals::TerminalReports,
        workspace_order::Listed,
    };
    use crate::machine_appearance::MachineAppearances;
    use zenterm_core::keymap::Keymap;
    use zenterm_core::{
        commands::CommandId as C,
        keymap::{KeyAction as Action, KeyChord, KeybindLine, SCRATCH_FLOAT_ID},
        layout::{LayoutDocument, Record, Terminal, Workspace},
        panes::PaneRect,
    };

    fn rect() -> PaneRect {
        PaneRect::new(0., 0., 1200., 900.)
    }
    fn workspace(name: &str) -> Workspace {
        Workspace {
            key: gtk4::glib::uuid_string_random().parse().unwrap(),
            folder: "/work".into(),
            configured: false,
            name: Some(name.into()),
            pinned_name: None,
            worktree: None,
            tabs: vec![],
        }
    }
    fn machine(name: &str) -> Machine {
        Machine {
            id: format!("core-{name}"),
            name: name.into(),
        }
    }
    fn shell() -> Shell {
        let doc = LayoutDocument {
            core: None,
            workspaces: vec![workspace("notes"), workspace("site")],
        };
        let mut shell = Shell::load(doc, "/work".into());
        shell.reconcile(Some(machine("desk")), vec![workspace("sync")]);
        let air = vec![workspace("film"), workspace("web")];
        shell.reconcile(Some(machine("air")), air);
        shell
    }
    fn run(shell: &mut Shell, action: Action) {
        assert_eq!(shell.dispatch(action, rect()), Effect::Render)
    }
    fn command(shell: &mut Shell, cmd: C) {
        run(shell, Action::Command(cmd))
    }
    fn listed(shell: &Shell) -> Vec<String> {
        let visible = shell.visible().into_iter();
        let (reports, attention) = (TerminalReports::default(), AttentionTracker::default());
        let names = Names::new(&reports, &attention);
        visible.map(|i| names.workspace(&shell.spaces[i])).collect()
    }
    fn selected(shell: &Shell) -> String {
        Names::new(&TerminalReports::default(), &AttentionTracker::default())
            .workspace(shell.space())
    }
    fn report(state: AgentState, app: &str, title: &str) -> Update {
        Update::Report(Report {
            state,
            app: app.into(),
            message: String::new(),
            title: title.into(),
        })
    }
    fn focus_of(shell: &Shell, space: usize) -> i64 {
        let space = &shell.spaces[space];
        space.pages[&space.active()].focus
    }

    #[test]
    fn the_tiles_are_all_this_machine_and_each_peer_in_order() {
        let shell = shell();
        let names: Vec<_> = shell.tiles().into_iter().map(|tile| tile.name).collect();
        assert_eq!(names, ["All", "This Machine", "desk", "air"]);
        assert_eq!(shell.filter, MachineFilter::All);
        assert_eq!(listed(&shell), ["notes", "site", "sync", "film", "web"]);
        let alone = Shell::load(
            LayoutDocument {
                core: None,
                workspaces: vec![],
            },
            "/work".into(),
        );
        assert_eq!(alone.tiles().len(), 2);
    }

    #[test]
    fn with_tiles_off_every_machine_shows_and_no_machine_can_be_picked() {
        let mut shell = shell();
        run(&mut shell, Action::SelectMachine(3));
        assert_eq!(shell.filter, MachineFilter::Peer("core-air".into()));
        let mut config = shell.config.clone();
        config.machine_tiles = false;
        shell.configure(config, zenterm_core::theme::TerminalTheme::zen_ink());
        assert_eq!(shell.filter, MachineFilter::All);
        run(&mut shell, Action::SelectMachine(3));
        assert_eq!(shell.filter, MachineFilter::All);
    }

    #[test]
    fn a_saved_symbol_draws_its_mark_and_anything_else_draws_none() {
        let mark = |symbol| machine_mark(symbol);
        assert_eq!(
            mark("server.rack").as_deref(),
            Some("zen-machine-server-symbolic")
        );
        assert_eq!(
            mark("square.grid.2x2").as_deref(),
            Some("zen-machines-all-symbolic")
        );
        let brand = ["zen-brand", "github", "symbolic"].join("-");
        assert_eq!(mark("github"), Some(brand));
        assert_eq!(mark("cpu"), None);
        assert_eq!(MACHINE_MARKS.len(), 9);
        assert_eq!(BRANDS.len(), 22);
    }

    #[test]
    fn tiles_draw_each_machines_icon_and_name_its_shortcut_from_the_keymap() {
        let mut shell = shell();
        let dir = std::env::temp_dir().join(format!("zen-tiles-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let file = dir.join("machines.json");
        std::fs::write(
            &file,
            br#"{"core-desk": {"icon": "house"}, "core-air": {"icon": "cpu"}}"#,
        )
        .unwrap();
        shell.appearances = MachineAppearances::load(&file);
        std::fs::remove_dir_all(&dir).unwrap();
        let tiles = shell.tiles();
        let icons: Vec<_> = tiles.iter().map(|tile| tile.icon.as_str()).collect();
        assert_eq!(
            icons,
            [
                "zen-machines-all-symbolic",
                "zen-machine-laptop-symbolic",
                "zen-machine-house-symbolic",
                "zen-machine-desktop-symbolic"
            ]
        );
        assert_eq!(
            [&tiles[0].tip, &tiles[1].tip],
            ["All Machines", "This Machine"]
        );
        assert_eq!(tiles[2].reach, Reach::Offline);
        let chord = |keymap: &Keymap, index| {
            let action = tile_shortcut(index).unwrap();
            keymap
                .chords(&action)
                .first()
                .map(|&chord| chord_label(chord))
        };
        assert_eq!(chord(&shell.keymap, 0).as_deref(), Some("Alt+Shift+0"));
        let line = KeybindLine::parse("select_machine_1=ctrl+alt+m").unwrap();
        shell.keymap = Keymap::linux_defaults().assemble(&[], &[line]).keymap;
        assert_eq!(chord(&shell.keymap, 1).as_deref(), Some("Ctrl+Alt+M"));
    }

    #[test]
    fn a_connecting_machine_says_so_and_a_picked_one_heads_its_workspaces_without_titles() {
        let mut shell = shell();
        let desk = shell.sections()[1].machine.clone().unwrap();
        shell.list_machines(vec![Listed {
            machine: desk,
            reach: Reach::Connecting,
            home: None,
            newer_layout: false,
        }]);
        assert_eq!(shell.tiles()[2].tip, "Connecting to desk");
        let shown = |shell: &Shell| {
            let mut sections = shell.sections();
            sections.retain(|listed| shell.filter.includes(listed.id()));
            shell.workspaces_heading(&sections).to_string()
        };
        assert_eq!(shown(&shell), "Workspaces");
        run(&mut shell, Action::SelectMachine(3));
        assert_eq!(shown(&shell), "air");
        shell.config.machine_tile_titles = true;
        assert_eq!(shown(&shell), "Workspaces");
    }

    #[test]
    fn selecting_a_machine_filters_the_workspaces_and_moves_the_selection_into_it() {
        let mut shell = shell();
        run(&mut shell, Action::SelectMachine(1));
        assert_eq!(shell.filter, MachineFilter::Local);
        assert_eq!(listed(&shell), ["notes", "site"]);
        assert_eq!(selected(&shell), "notes");
        run(&mut shell, Action::SelectMachine(3));
        assert_eq!(shell.filter, MachineFilter::Peer("core-air".into()));
        assert_eq!(listed(&shell), ["film", "web"]);
        assert_eq!(selected(&shell), "film");
        run(&mut shell, Action::SelectMachine(2));
        assert_eq!(listed(&shell), ["sync"]);
        assert_eq!(selected(&shell), "sync");
        run(&mut shell, Action::SelectMachine(9));
        assert_eq!(listed(&shell), ["sync"]);
        run(&mut shell, Action::SelectMachine(0));
        assert_eq!(shell.filter, MachineFilter::All);
        assert_eq!(listed(&shell).len(), 5);
        assert_eq!(selected(&shell), "sync");
    }

    #[test]
    fn the_machine_chords_step_through_the_tiles_and_wrap() {
        let mut shell = shell();
        let chord = |shell: &mut Shell, key: &str| {
            let chord = KeyChord::parse(key).unwrap();
            let action = shell.keymap.lookup(&chord).unwrap().clone();
            run(shell, action)
        };
        chord(&mut shell, "alt+shift+]");
        assert_eq!(shell.filter, MachineFilter::Local);
        chord(&mut shell, "alt+shift+[");
        chord(&mut shell, "alt+shift+[");
        assert_eq!(shell.filter, MachineFilter::Peer("core-air".into()));
        command(&mut shell, C::NextMachine);
        assert_eq!(shell.filter, MachineFilter::All);
        chord(&mut shell, "alt+shift+2");
        assert_eq!(shell.filter, MachineFilter::Peer("core-desk".into()));
        chord(&mut shell, "alt+shift+0");
        assert_eq!(shell.filter, MachineFilter::All);
    }

    #[test]
    fn workspace_commands_stay_inside_the_filtered_machine() {
        let mut shell = shell();
        run(&mut shell, Action::SelectMachine(3));
        command(&mut shell, C::NextWorkspace);
        assert_eq!(selected(&shell), "web");
        command(&mut shell, C::NextWorkspace);
        assert_eq!(selected(&shell), "film");
        command(&mut shell, C::PrevWorkspace);
        assert_eq!(selected(&shell), "web");
        run(&mut shell, Action::SelectWorkspace(1));
        assert_eq!(selected(&shell), "film");
        run(&mut shell, Action::SelectWorkspace(3));
        assert_eq!(selected(&shell), "film");
    }

    #[test]
    fn a_selection_outside_the_filter_and_a_machine_that_leaves_list_every_machine() {
        let mut shell = shell();
        run(&mut shell, Action::SelectMachine(3));
        let notes = focus_of(&shell, 0);
        assert!(shell.reveal(notes));
        assert_eq!(shell.filter, MachineFilter::All);
        run(&mut shell, Action::SelectMachine(2));
        shell.forget("core-desk");
        assert_eq!(shell.filter, MachineFilter::All);
        assert_eq!(shell.tiles().len(), 3);
    }

    fn working_agents() -> (Shell, AttentionTracker, [i64; 4]) {
        let mut shell = shell();
        command(&mut shell, C::SplitVertical);
        let helper = focus_of(&shell, 0);
        let lead = shell.spaces[0].pages[&shell.spaces[0].active()]
            .tree
            .leaf_ids()[0];
        let site = focus_of(&shell, 1);
        let film = focus_of(&shell, 3);
        let page = shell.page_mut();
        page.terminals.get_mut(&lead).unwrap().pane = Some(31);
        page.terminals.get_mut(&helper).unwrap().record = Some(Record {
            name: Some("index".into()),
            parent: Some(31),
            outlives_parent: false,
        });
        let mut attention = AttentionTracker::default();
        let reports = [
            (lead, AgentState::Working, "claude", "Find old notes"),
            (helper, AgentState::Working, "claude", "Build the index"),
            (site, AgentState::Working, "codex", "Check the links"),
            (film, AgentState::Working, "pi", "Speed up sync"),
        ];
        for (pane, state, app, title) in reports {
            attention.ingest(pane, report(state, app, title), false);
        }
        (shell, attention, [lead, helper, site, film])
    }
    fn shape(rows: &[AgentRow]) -> Vec<(i64, usize)> {
        rows.iter().map(|row| (row.pane, row.level)).collect()
    }

    #[test]
    fn agents_list_in_place_order_with_each_helper_under_its_starter() {
        let (shell, attention, [lead, helper, site, film]) = working_agents();
        let rows = agents(&shell, &Names::new(&TerminalReports::default(), &attention));
        assert_eq!(shape(&rows), [(lead, 0), (helper, 1), (site, 0), (film, 0)]);
        assert_eq!(rows[0].title, "Find old notes");
        assert_eq!(rows[0].place, "notes · This Machine");
        assert_eq!(rows[3].place, "film · air");
        assert_eq!(rows[2].app, "codex");
    }

    #[test]
    fn the_agent_picker_nests_helpers_and_a_query_keeps_the_agent_above_a_match() {
        use crate::chrome::palette::{self, Kind, Session, Target};
        let (shell, attention, [lead, helper, site, film]) = working_agents();
        let reports = TerminalReports::default();
        let names = Names::new(&reports, &attention);
        let items = palette::agents(&shell, &names, |_, app| {
            crate::chrome::brand::Brand::of_agent(app)
        });
        let shape: Vec<_> = items
            .iter()
            .map(|item| (item.target.clone(), item.level))
            .collect();
        let pane = Target::Pane;
        assert_eq!(
            shape,
            [
                (pane(lead), 0),
                (pane(helper), 1),
                (pane(site), 0),
                (pane(film), 0)
            ]
        );
        let mut session = Session::new(Kind::Agents, items);
        let chosen = |session: &Session| session.chosen().map(|item| item.target.clone());
        session.filter("build the index");
        assert_eq!(chosen(&session), Some(pane(helper)));
        session.step(-1);
        assert_eq!(chosen(&session), Some(pane(lead)));
        session.step(-1);
        assert_eq!(chosen(&session), Some(pane(lead)));
    }

    #[test]
    fn agents_name_their_machine_by_its_display_name_until_one_machine_is_picked() {
        let (mut shell, attention, _) = working_agents();
        shell.appearances.set_name(Some("core-air"), "Air");
        shell.appearances.set_name(None, "Desk");
        let rows = agents(&shell, &Names::new(&TerminalReports::default(), &attention));
        assert_eq!(
            (rows[0].place.as_str(), rows[3].place.as_str()),
            ("notes · Desk", "film · Air")
        );
        shell.filter = MachineFilter::Peer("core-air".into());
        assert_eq!(
            agents(&shell, &Names::new(&TerminalReports::default(), &attention))[0].place,
            "film"
        );
    }

    #[test]
    fn the_most_urgent_family_leads_blocked_then_done_then_working() {
        let (shell, mut attention, [lead, helper, site, film]) = working_agents();
        attention.ingest(film, report(AgentState::Done, "pi", ""), false);
        let rows = agents(&shell, &Names::new(&TerminalReports::default(), &attention));
        assert_eq!(rows[0].pane, film);
        assert_eq!(rows[0].state, AgentState::Done);
        attention.ingest(helper, report(AgentState::Blocked, "claude", ""), false);
        let rows = agents(&shell, &Names::new(&TerminalReports::default(), &attention));
        assert_eq!(shape(&rows), [(lead, 0), (helper, 1), (film, 0), (site, 0)]);
        attention.see(film);
        let rows = agents(&shell, &Names::new(&TerminalReports::default(), &attention));
        assert_eq!(rows.last().unwrap().pane, film);
        assert_eq!(rows.last().unwrap().state, AgentState::Idle);
        attention.ingest(site, Update::Clear, false);
        assert_eq!(
            agents(&shell, &Names::new(&TerminalReports::default(), &attention)).len(),
            3
        );
    }

    #[test]
    fn the_cursor_stays_on_its_agent_when_a_report_reorders_the_list() {
        let (shell, mut attention, [lead, _, site, film]) = working_agents();
        let before = entries(
            &shell,
            &agents(&shell, &Names::new(&TerminalReports::default(), &attention)),
        );
        let cursor = before.iter().position(|e| *e == Entry::Agent(site));
        attention.ingest(film, report(AgentState::Blocked, "pi", ""), false);
        let after = entries(
            &shell,
            &agents(&shell, &Names::new(&TerminalReports::default(), &attention)),
        );
        assert_eq!(after[5], Entry::Agent(film));
        let moved = follow(cursor.unwrap(), &before, &after);
        assert_eq!(after[moved], Entry::Agent(site));
        attention.ingest(site, Update::Clear, false);
        let gone = entries(
            &shell,
            &agents(&shell, &Names::new(&TerminalReports::default(), &attention)),
        );
        assert_eq!(follow(moved, &after, &gone), 7);
        assert_eq!(follow(0, &after, &gone), 0);
        assert_eq!(gone[6], Entry::Agent(lead));
    }

    #[test]
    fn a_helper_never_lists_under_another_machines_agent() {
        let (mut shell, mut attention, [_, _, _, film]) = working_agents();
        let page = shell.spaces[3].pages.values_mut().next().unwrap();
        page.terminals.get_mut(&film).unwrap().record = Some(Record {
            name: None,
            parent: Some(31),
            outlives_parent: false,
        });
        attention.ingest(film, report(AgentState::Working, "pi", ""), false);
        let rows = agents(&shell, &Names::new(&TerminalReports::default(), &attention));
        assert!(rows.iter().any(|row| row.pane == film && row.level == 0));
    }

    #[test]
    fn closing_a_filtered_machines_last_workspace_lists_every_machine() {
        let mut shell = shell();
        run(&mut shell, Action::SelectMachine(2));
        command(&mut shell, C::CloseWorkspace);
        assert_eq!(shell.filter, MachineFilter::All);
        assert_eq!(listed(&shell).len(), 4);
    }

    #[test]
    fn the_agents_list_follows_the_machine_filter() {
        let (mut shell, attention, [lead, helper, _, film]) = working_agents();
        run(&mut shell, Action::SelectMachine(3));
        assert_eq!(
            shape(&agents(
                &shell,
                &Names::new(&TerminalReports::default(), &attention)
            )),
            [(film, 0)]
        );
        run(&mut shell, Action::SelectMachine(2));
        assert!(agents(&shell, &Names::new(&TerminalReports::default(), &attention)).is_empty());
        run(&mut shell, Action::SelectMachine(1));
        assert_eq!(
            agents(&shell, &Names::new(&TerminalReports::default(), &attention)).len(),
            3
        );
        assert_eq!(
            agents(&shell, &Names::new(&TerminalReports::default(), &attention))[..2].len(),
            [lead, helper].len()
        );
    }

    #[test]
    fn a_float_lists_under_its_agent_without_a_state_and_its_row_shows_and_hides_it() {
        let (mut shell, attention, _) = working_agents();
        let float = shell.mint();
        let held = Terminal {
            record: Some(Record {
                name: Some("dev".into()),
                parent: Some(31),
                outlives_parent: false,
            }),
            ..crate::chrome::state::terminal("/work")
        };
        shell.page_mut().add_float(float, held);
        let reports = TerminalReports::default();
        let names = Names::new(&reports, &attention);
        let rows = agents(&shell, &names);
        let row = rows.iter().find(|row| row.pane == float).unwrap();
        assert!(row.float && row.level == 1 && row.state == AgentState::Idle);
        assert_eq!(row.title, "dev");
        assert_eq!(row.place, rows[0].place);
        assert_eq!(row.place, "notes · This Machine");
        assert_eq!(rows.iter().position(|row| row.pane == float), Some(2));
        let entries = entries(&shell, &rows);
        let at = entries.iter().position(|e| *e == Entry::Agent(float));
        command(&mut shell, C::FocusSidebar);
        shell.sidebar_cursor = at;
        shell.sidebar_key(Key::Activate, &entries);
        assert_eq!(shell.page().floating, Some(float));
        command(&mut shell, C::FocusSidebar);
        shell.sidebar_cursor = at;
        shell.sidebar_key(Key::Activate, &entries);
        assert_eq!(shell.page().floating, None);
        assert!(shell.page().terminals.contains_key(&float));
    }

    fn reported(label: i64, parent: Option<&str>) -> crate::chrome::terminals::Reported {
        crate::chrome::terminals::Reported {
            label: Some(label),
            parent: parent.map(str::to_string),
            ..Default::default()
        }
    }
    fn served(terminals: Vec<(&str, crate::chrome::terminals::Reported)>) -> TerminalReports {
        let mut reports = TerminalReports::default();
        reports.apply(vec![crate::chrome::terminals::Fact::Snapshot {
            terminals: terminals
                .into_iter()
                .map(|(a, r)| (a.to_string(), r))
                .collect(),
            machines: None,
            unknown_status: vec![],
            ended: vec![],
        }]);
        reports
    }

    #[test]
    fn a_helper_with_no_layout_record_nests_by_its_parent_label_here_and_on_a_peer() {
        let (mut shell, mut attention, [lead, helper, _, film]) = working_agents();
        let page = shell.page_mut();
        page.terminals.get_mut(&helper).unwrap().record = None;
        page.terminals.get_mut(&lead).unwrap().terminal = Some("t1".into());
        page.terminals.get_mut(&helper).unwrap().terminal = Some("t2".into());
        shell.selected = 3;
        command(&mut shell, C::SplitVertical);
        let scout = shell.page().focus;
        let page = shell.page_mut();
        page.terminals.get_mut(&film).unwrap().terminal = Some("air/t1".into());
        page.terminals.get_mut(&scout).unwrap().terminal = Some("air/t2".into());
        attention.ingest(scout, report(AgentState::Working, "claude", "Scout"), false);
        let rows = |reports: &TerminalReports| {
            let names = Names::new(reports, &attention);
            let families = agent_families(&shell, &names, 0..shell.spaces.len(), false);
            shape(&families.concat())
        };
        assert!(
            rows(&TerminalReports::default())
                .iter()
                .all(|&(_, level)| level == 0)
        );
        let reports = served(vec![
            ("t1", reported(31, None)),
            ("t2", reported(32, Some("t1"))),
            ("air/t1", reported(31, None)),
            ("air/t2", reported(33, Some("t1"))),
        ]);
        let shown = rows(&reports);
        for (pane, level) in [(lead, 0), (helper, 1), (film, 0), (scout, 1)] {
            assert!(
                shown.contains(&(pane, level)),
                "{pane} at {level} in {shown:?}"
            );
        }
        let gone = served(vec![
            ("t2", reported(32, Some("t1"))),
            ("air/t2", reported(33, Some("t1"))),
        ]);
        assert!(rows(&gone).iter().all(|&(_, level)| level == 0));
    }

    #[test]
    fn a_helper_whose_starter_is_no_agent_lists_under_the_agent_above_it() {
        let (mut shell, mut attention, [lead, helper, ..]) = working_agents();
        command(&mut shell, C::SplitHorizontal);
        let nested = shell.page().focus;
        let page = shell.page_mut();
        page.terminals.get_mut(&helper).unwrap().pane = Some(32);
        page.terminals.get_mut(&nested).unwrap().record = Some(Record {
            name: None,
            parent: Some(32),
            outlives_parent: false,
        });
        attention.ingest(nested, report(AgentState::Working, "claude", ""), false);
        let rows = agents(&shell, &Names::new(&TerminalReports::default(), &attention));
        assert_eq!(shape(&rows)[..3], [(lead, 0), (helper, 1), (nested, 2)]);
        attention.ingest(helper, Update::Clear, false);
        let rows = agents(&shell, &Names::new(&TerminalReports::default(), &attention));
        assert_eq!(shape(&rows)[..2], [(lead, 0), (nested, 1)]);
        let page = shell.page_mut();
        page.terminals.get_mut(&lead).unwrap().record = Some(Record {
            name: None,
            parent: Some(32),
            outlives_parent: false,
        });
        let rows = agents(&shell, &Names::new(&TerminalReports::default(), &attention));
        assert_eq!(rows.len(), 4);
        assert!(rows.iter().any(|row| row.pane == lead && row.level == 0));
    }

    #[test]
    fn focus_sidebar_puts_the_cursor_on_the_selected_workspace_and_gives_it_back() {
        let mut shell = shell();
        run(&mut shell, Action::SelectWorkspace(2));
        shell.sidebar = false;
        command(&mut shell, C::FocusSidebar);
        assert!(shell.sidebar);
        assert_eq!(shell.sidebar_cursor, Some(1));
        command(&mut shell, C::FocusSidebar);
        assert_eq!(shell.sidebar_cursor, None);
        let chord = KeyChord::parse("ctrl+alt+b");
        let bound = chord.and_then(|chord| shell.keymap.lookup(&chord).cloned());
        if let Some(action) = bound {
            assert_eq!(action, Action::Command(C::FocusSidebar))
        }
    }

    #[test]
    fn nav_left_from_the_leftmost_pane_enters_the_sidebar_and_nav_right_leaves_it() {
        let mut shell = shell();
        command(&mut shell, C::SplitVertical);
        let right = shell.page().focus;
        command(&mut shell, C::NavLeft);
        let left = shell.page().focus;
        assert_ne!(left, right);
        assert_eq!(shell.sidebar_cursor, None);
        command(&mut shell, C::NavLeft);
        assert_eq!(shell.sidebar_cursor, Some(0));
        assert_eq!(shell.page().focus, left);
        command(&mut shell, C::NavRight);
        assert_eq!(shell.sidebar_cursor, None);
        assert_eq!(shell.page().focus, left);
        command(&mut shell, C::NavRight);
        assert_eq!(shell.page().focus, right);

        shell.sidebar = false;
        command(&mut shell, C::NavLeft);
        command(&mut shell, C::NavLeft);
        assert_eq!(shell.sidebar_cursor, None);
        shell.sidebar = true;
        command(&mut shell, C::ToggleRightDrawer);
        command(&mut shell, C::NavLeft);
        assert_eq!(shell.sidebar_cursor, None);
        command(&mut shell, C::ToggleBottomDrawer);
        command(&mut shell, C::NavLeft);
        assert_eq!(shell.sidebar_cursor, Some(0));
        command(&mut shell, C::ToggleSidebar);
        assert_eq!(shell.sidebar_cursor, None);
        assert!(!shell.sidebar);
    }

    #[test]
    fn the_cursor_moves_over_workspaces_then_agents_and_activating_jumps_there() {
        let (mut shell, attention, [lead, helper, site, film]) = working_agents();
        let rows = agents(&shell, &Names::new(&TerminalReports::default(), &attention));
        let entries = entries(&shell, &rows);
        assert_eq!(entries.len(), 9);
        assert_eq!(entries[4], Entry::Workspace(4));
        assert_eq!(entries[5..7], [Entry::Agent(lead), Entry::Agent(helper)]);
        shell.sidebar_key(Key::Down, &entries);
        assert_eq!(shell.sidebar_cursor, None);
        command(&mut shell, C::FocusSidebar);
        shell.sidebar_key(Key::Up, &entries);
        assert_eq!(shell.sidebar_cursor, Some(0));
        shell.sidebar_key(Key::Down, &entries);
        shell.sidebar_key(Key::Activate, &entries);
        assert_eq!(shell.sidebar_cursor, None);
        assert_eq!(selected(&shell), "site");
        assert_eq!(shell.page().focus, site);

        command(&mut shell, C::FocusSidebar);
        for _ in 0..20 {
            shell.sidebar_key(Key::Down, &entries)
        }
        assert_eq!(shell.sidebar_cursor, Some(8));
        shell.sidebar_key(Key::Activate, &entries);
        assert_eq!(selected(&shell), "film");
        assert_eq!(shell.page().focus, film);

        command(&mut shell, C::FocusSidebar);
        run(&mut shell, Action::SelectMachine(1));
        assert_eq!(shell.sidebar_cursor, Some(3));
        shell.sidebar_key(Key::Leave, &entries);
        assert_eq!(shell.sidebar_cursor, None);
        assert_eq!(selected(&shell), "notes");
    }

    #[test]
    fn activating_an_agent_in_scratch_opens_scratch_on_its_tab() {
        let (mut shell, mut attention, _) = working_agents();
        run(&mut shell, Action::ToggleFloat(SCRATCH_FLOAT_ID.into()));
        let scratch = shell.page().focus;
        run(&mut shell, Action::ToggleFloat(SCRATCH_FLOAT_ID.into()));
        command(&mut shell, C::NewTab);
        run(&mut shell, Action::SelectWorkspace(2));
        attention.ingest(scratch, report(AgentState::Blocked, "claude", ""), false);
        let rows = agents(&shell, &Names::new(&TerminalReports::default(), &attention));
        assert_eq!(rows[0].pane, scratch);
        let entries = entries(&shell, &rows);
        command(&mut shell, C::FocusSidebar);
        for _ in 0..4 {
            shell.sidebar_key(Key::Down, &entries)
        }
        shell.sidebar_key(Key::Activate, &entries);
        assert_eq!(selected(&shell), "notes");
        assert_eq!(shell.page().focus, scratch);
        assert_eq!(
            shell.page().floating,
            shell.page().panels[Slot::Scratch as usize]
        );
    }
}
