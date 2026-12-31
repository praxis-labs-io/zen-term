use super::sidebar::MachineFilter;
use super::workspace_order::{Listed, Refusal};
use crate::machine_appearance::MachineAppearances;
use std::collections::HashMap;
use zenterm_core::{
    commands::CommandId as C,
    config::GeneralConfig,
    keymap::{KeyAction as Action, Keymap, Platform, SCRATCH_FLOAT_ID, default_keymap},
    layout::{Axis, Drawers, Float, LayoutDocument, Pane, Tab, Terminal, Workspace},
    panes::{Direction, PaneFloor, PaneNode, PaneRect, PaneTree, SplitAxis, nearest_leaf},
    tabs::{TabList, TabListState},
    theme::{ChromeTheme, TerminalTheme},
};

// The Mac's `bottom-drawer-fraction` default and the bounds a hand resize keeps the ratio in.
pub const BOTTOM_DRAWER_RATIO: f64 = 0.28;
// The Mac's `right-drawer-fraction` default, for a right drawer the shell has not sized yet.
pub const RIGHT_DRAWER_RATIO: f64 = 0.30;
pub const DRAWER_RATIO_RANGE: (f64, f64) = (0.1, 0.9);
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Slot {
    Bottom,
    Right,
    Scratch,
}
impl Slot {
    pub const ALL: [Self; 3] = [Self::Bottom, Self::Right, Self::Scratch];

    /// The glyph of the slot's toolbar toggle, which its pane header's hide button wears too.
    pub fn icon(self) -> &'static str {
        match self {
            Self::Bottom => "zen-drawer-bottom-symbolic",
            Self::Right => "zen-drawer-right-symbolic",
            Self::Scratch => "zen-float-symbolic",
        }
    }
    /// The keymap action that shows or hides the slot.
    pub fn toggle_action(self) -> Action {
        match self {
            Self::Bottom => Action::Command(C::ToggleBottomDrawer),
            Self::Right => Action::Command(C::ToggleRightDrawer),
            Self::Scratch => Action::ToggleFloat(SCRATCH_FLOAT_ID.into()),
        }
    }
}

#[derive(Default)]
pub(super) struct Ids(i64);
impl Ids {
    pub(super) fn next(&mut self) -> i64 {
        self.0 += 1;
        self.0
    }
}

/// One of a tab's floats: a float pane it shows, or a page float Linux keeps in the document and does not show.
#[derive(Clone, Debug, PartialEq)]
pub enum Floated {
    Pane(i64),
    Page(Box<Terminal>),
}

pub struct Page {
    pub tab: Tab,
    pub tree: PaneTree,
    pub terminals: HashMap<i64, Terminal>,
    pub panels: [Option<i64>; 3],
    /// Whether the bottom and right drawers show.
    pub shown: [bool; 2],
    /// The pane the float slot shows: Scratch's or one of the float panes.
    pub floating: Option<i64>,
    /// The tab's floats in the order it opened them.
    pub floats: Vec<Floated>,
    pub zoom: bool,
    pub focus: i64,
    /// Pixels between tiled panes and between the canvas and a drawer.
    pub gap: f64,
    /// The bottom drawer's share of the tab's height.
    pub bottom_ratio: f64,
    /// The right drawer's share of the tab's width, once the tab has held one.
    pub right_ratio: Option<f64>,
}

#[derive(PartialEq, Eq, Hash)]
enum Identity {
    Terminal(String),
    Page(i64),
    Unserved(Option<String>, usize),
}

fn identities<'a>(terminals: impl Iterator<Item = &'a Terminal>) -> Vec<Identity> {
    let mut unserved: HashMap<Option<String>, usize> = HashMap::new();
    terminals
        .map(|terminal| {
            if let Some(address) = &terminal.terminal {
                return Identity::Terminal(address.clone());
            }
            if let Some(token) = terminal.page.as_ref().and_then(|page| page.token) {
                return Identity::Page(token);
            }
            let index = unserved.entry(terminal.cwd.clone()).or_default();
            *index += 1;
            Identity::Unserved(terminal.cwd.clone(), *index)
        })
        .collect()
}

fn without_tokens(tab: &Tab) -> Tab {
    tab.map_terminals(&mut |terminal| Terminal {
        pane: None,
        ..terminal.clone()
    })
}

pub fn terminal(folder: &str) -> Terminal {
    Terminal {
        cwd: Some(folder.into()),
        terminal: None,
        pane: None,
        record: None,
        page: None,
    }
}
pub fn new_tab(folder: &str) -> Tab {
    Tab {
        key: gtk4::glib::uuid_string_random().parse().unwrap(),
        name: None,
        panes: Pane::Leaf(Box::new(terminal(folder))),
        drawers: Drawers::default(),
        scratch: None,
        floats: vec![],
        recipe: None,
    }
}

impl Page {
    fn load(tab: Tab, ids: &mut Ids, gap: f64) -> Self {
        Self::build(tab, ids, gap, &mut Vec::new().into_iter())
    }
    // Each terminal, tree first and then the panels, takes the next of `reused` that holds an id.
    fn build(
        tab: Tab,
        ids: &mut Ids,
        gap: f64,
        reused: &mut dyn Iterator<Item = Option<i64>>,
    ) -> Self {
        fn decode(
            p: &Pane,
            ids: &mut Ids,
            terms: &mut HashMap<i64, Terminal>,
            reused: &mut dyn Iterator<Item = Option<i64>>,
        ) -> PaneNode {
            match p {
                Pane::Leaf(t) => {
                    let id = reused.next().flatten().unwrap_or_else(|| ids.next());
                    terms.insert(id, *t.clone());
                    PaneNode::Leaf(id)
                }
                Pane::Split { axis, ratio, a, b } => PaneNode::split(
                    ids.next(),
                    match axis {
                        Axis::Vertical => SplitAxis::Vertical,
                        Axis::Horizontal => SplitAxis::Horizontal,
                    },
                    *ratio,
                    decode(a, ids, terms, reused),
                    decode(b, ids, terms, reused),
                ),
            }
        }
        let mut terminals = HashMap::new();
        let root = decode(&tab.panes, ids, &mut terminals, reused);
        let focus = root.first_leaf();
        let mut hold = |t: &Terminal| {
            let id = reused.next().flatten().unwrap_or_else(|| ids.next());
            terminals.insert(id, t.clone());
            id
        };
        let panels = [&tab.drawers.bottom, &tab.drawers.right, &tab.scratch]
            .map(|panel| panel.as_ref().map(&mut hold));
        let floats = tab
            .floats
            .iter()
            .map(|float| match float.pane.page {
                Some(_) => Floated::Page(Box::new(float.pane.clone())),
                None => Floated::Pane(hold(&float.pane)),
            })
            .collect();
        Self {
            tab,
            tree: PaneTree::new(root, focus),
            terminals,
            panels,
            shown: [false; 2],
            floating: None,
            floats,
            zoom: false,
            focus,
            gap,
            bottom_ratio: BOTTOM_DRAWER_RATIO,
            right_ratio: None,
        }
    }
    fn pane_ids(&self) -> Vec<i64> {
        let mut ids = self.tree.root.leaf_ids();
        ids.extend(self.panels.iter().flatten());
        ids.extend(self.float_panes());
        ids
    }
    // Takes another writer's version of the tab. A terminal both versions hold keeps its pane, so its view stays
    // attached, and `released` gets the panes the new version dropped.
    fn update(&mut self, tab: Tab, ids: &mut Ids, released: &mut Vec<i64>) {
        if without_tokens(&self.snapshot()) == without_tokens(&tab) {
            return;
        }
        let held = self.pane_ids();
        let mut kept: HashMap<Identity, i64> = HashMap::new();
        for (identity, id) in identities(held.iter().map(|id| &self.terminals[id]))
            .into_iter()
            .zip(&held)
        {
            kept.entry(identity).or_insert(*id);
        }
        let mut arriving: Vec<&Terminal> = tab.panes.terminals();
        arriving.extend(
            [&tab.drawers.bottom, &tab.drawers.right, &tab.scratch]
                .into_iter()
                .flatten(),
        );
        arriving.extend(
            tab.floats
                .iter()
                .map(|float| &float.pane)
                .filter(|pane| pane.page.is_none()),
        );
        let reused: Vec<Option<i64>> = identities(arriving.into_iter())
            .iter()
            .map(|identity| kept.remove(identity))
            .collect();
        let mut next = Self::build(tab, ids, self.gap, &mut reused.into_iter());
        next.bottom_ratio = self.bottom_ratio;
        next.right_ratio = self.right_ratio;
        for (id, terminal) in &mut next.terminals {
            if let Some(before) = self.terminals.get(id) {
                terminal.pane = before.pane;
            }
        }
        released.extend(held.iter().filter(|id| !next.terminals.contains_key(id)));
        for (shown, (was, panel)) in next
            .shown
            .iter_mut()
            .zip(self.shown.iter().zip(next.panels))
        {
            *shown = *was && panel.is_some();
        }
        next.floating = self.floating.filter(|&id| next.in_float_slot(id));
        if next.tree.contains(self.tree.focused_leaf) {
            next.tree.focused_leaf = self.tree.focused_leaf;
        }
        next.focus = next.tree.focused_leaf;
        if next.terminals.contains_key(&self.focus) && next.visible(self.focus) {
            next.focus = self.focus;
            next.zoom = self.zoom;
        }
        *self = next;
    }
    fn snapshot(&self) -> Tab {
        fn encode(node: &PaneNode, terms: &HashMap<i64, Terminal>) -> Pane {
            match node {
                PaneNode::Leaf(id) => Pane::Leaf(Box::new(terms[id].clone())),
                PaneNode::Split {
                    axis, ratio, a, b, ..
                } => Pane::Split {
                    axis: match axis {
                        SplitAxis::Vertical => Axis::Vertical,
                        SplitAxis::Horizontal => Axis::Horizontal,
                    },
                    ratio: *ratio,
                    a: Box::new(encode(a, terms)),
                    b: Box::new(encode(b, terms)),
                },
            }
        }
        let [bottom, right, scratch] = self
            .panels
            .map(|id| id.map(|id| self.terminals[&id].clone()));
        let floats = self.floats.iter().map(|float| Float {
            pane: match float {
                Floated::Pane(id) => self.terminals[id].clone(),
                Floated::Page(page) => (**page).clone(),
            },
        });
        Tab {
            panes: encode(&self.tree.root, &self.terminals),
            drawers: Drawers { bottom, right },
            scratch,
            floats: floats.collect(),
            ..self.tab.clone()
        }
    }
    /// The folder a pane this tab opens starts in, as the Mac's `TabController.sessionCWD`: a focused drawer's, else
    /// the focused tiled pane's. `None` before either has one.
    pub fn session_folder(&self) -> Option<&str> {
        let drawer = matches!(self.slot(self.focus), Some(Slot::Bottom | Slot::Right));
        let pane = if drawer {
            self.focus
        } else {
            self.tree.focused_leaf
        };
        self.terminals.get(&pane)?.cwd.as_deref()
    }
    pub fn slot(&self, id: i64) -> Option<Slot> {
        Slot::ALL
            .into_iter()
            .find(|s| self.panels[*s as usize] == Some(id))
    }
    pub fn visible(&self, id: i64) -> bool {
        if self.zoom {
            self.focus == id
        } else if self.in_float_slot(id) {
            self.floating == Some(id)
        } else {
            self.slot(id)
                .map_or_else(|| self.tree.contains(id), |s| self.shown[s as usize])
        }
    }
    /// Whether the toolbar's toggle for `slot` takes the active fill, as the Mac's toggle dock decides: Scratch while it
    /// shows, and a drawer while it shows with no float over the tab, or while it is the pane in focus mode.
    pub fn toggled(&self, slot: Slot) -> bool {
        match slot {
            Slot::Scratch => {
                self.floating.is_some() && self.floating == self.panels[Slot::Scratch as usize]
            }
            Slot::Bottom | Slot::Right if self.floating.is_some() => false,
            Slot::Bottom | Slot::Right if self.zoom => self.slot(self.focus) == Some(slot),
            Slot::Bottom | Slot::Right => self.shown[slot as usize],
        }
    }
    pub fn shared(&self) -> bool {
        !self.zoom
            && (self.shown[0] || self.shown[1] || matches!(self.tree.root, PaneNode::Split { .. }))
    }
    pub fn focus(&mut self, id: i64) {
        if self.visible(id) {
            self.focus = id;
            if self.tree.contains(id) {
                self.tree.focused_leaf = id;
            }
            if self.floating != Some(id) {
                self.floating = None;
            }
        }
    }
    /// Shows pane `id` wherever it lives: its drawer opens, and Scratch or a float takes the float slot.
    pub fn show(&mut self, id: i64) {
        match self.slot(id) {
            Some(s @ (Slot::Bottom | Slot::Right)) => self.shown[s as usize] = true,
            Some(Slot::Scratch) => self.floating = Some(id),
            None if self.is_float(id) => self.floating = Some(id),
            None => (),
        }
        self.zoom &= self.focus == id;
        self.focus(id);
    }
    /// Takes pane `id` out of the drawer or float slot that shows it, giving the keyboard back to the layout.
    pub fn hide(&mut self, id: i64) {
        match self.slot(id) {
            Some(s @ (Slot::Bottom | Slot::Right)) => self.shown[s as usize] = false,
            _ if self.floating == Some(id) => self.floating = None,
            _ => return,
        }
        if self.focus == id {
            self.focus(self.tree.focused_leaf)
        }
    }
    fn toggle(&mut self, slot: Slot, ids: &mut Ids, folder: &str) {
        let i = slot as usize;
        let id = match self.panels[i] {
            Some(id) => id,
            None => {
                let id = ids.next();
                let opened = terminal(self.session_folder().unwrap_or(folder));
                self.terminals.insert(id, opened);
                self.panels[i] = Some(id);
                id
            }
        };
        self.zoom = false;
        if self.visible(id) {
            self.hide(id)
        } else {
            self.show(id)
        }
    }
    /// Moves the bottom drawer's top edge by `delta` pixels of a tab `height` tall.
    pub fn resize_bottom(&mut self, delta: f64, height: f64) {
        if height > 0. {
            let (low, high) = DRAWER_RATIO_RANGE;
            self.bottom_ratio = (self.bottom_ratio - delta / height).clamp(low, high);
        }
    }
    /// Moves the right drawer's left edge by `delta` pixels of a tab `width` wide.
    pub fn resize_right(&mut self, delta: f64, width: f64) {
        if width > 0. {
            let (low, high) = DRAWER_RATIO_RANGE;
            let ratio = self.right_ratio.unwrap_or(RIGHT_DRAWER_RATIO);
            self.right_ratio = Some((ratio - delta / width).clamp(low, high));
        }
    }
    /// True when no pane sits left of the focused one in a tab whose canvas is `rect`.
    pub fn at_left_edge(&self, rect: PaneRect) -> bool {
        if self.zoom {
            return true;
        }
        match self.slot(self.focus) {
            Some(Slot::Bottom) => true,
            Some(_) => false,
            None if self.is_float(self.focus) => false,
            None => {
                self.tree.root.frames(rect, self.gap).is_some_and(|frames| {
                    nearest_leaf(self.focus, &frames, Direction::Left).is_none()
                })
            }
        }
    }
    pub fn resize(&mut self, split: i64, delta: f64, rect: PaneRect) {
        let gap = self.gap;
        let Some(frames) = self.tree.root.frames(rect, gap) else {
            return;
        };
        let mut spans = HashMap::new();
        measure(&self.tree.root, &frames, &mut spans);
        let extent = |id| spans.get(&id).copied();
        if let Some(shown) = self.tree.shown_split(split, gap, extent)
            && let Some(tree) =
                self.tree
                    .moving_divider(split, shown.ratio + delta / shown.extent, gap, extent)
        {
            self.tree = tree;
        }
    }
    fn arrange(&mut self, cmd: C, rect: PaneRect, ids: &mut Ids, folder: &str) {
        if self.zoom || !self.tree.contains(self.focus) {
            return;
        }
        let gap = self.gap;
        let Some(frames) = self.tree.root.frames(rect, gap) else {
            return;
        };
        let leaf = self.focus;
        let frame = frames[&leaf];
        let tree = &self.tree;
        let mut mint = || ids.next();
        let next = match cmd {
            C::SplitVertical | C::SplitHorizontal | C::SplitBestFit => {
                let axis = match cmd {
                    C::SplitVertical => SplitAxis::Vertical,
                    C::SplitHorizontal => SplitAxis::Horizontal,
                    _ => PaneFloor::best_fit_axis(frame.width, frame.height, gap),
                };
                if !PaneFloor::has_room_to_split(frame.width, frame.height, axis, gap) {
                    return;
                }
                let id = mint();
                Some(tree.splitting(leaf, axis, id, mint(), false))
            }
            C::EqualizeAllPanes => tree.equalizing_all_runs(&mut mint),
            C::EqualizePanes => tree.equalizing_run(leaf, &mut mint),
            C::FlipVertical | C::FlipHorizontal => tree.flipping_run(
                if cmd == C::FlipVertical {
                    SplitAxis::Horizontal
                } else {
                    SplitAxis::Vertical
                },
                leaf,
                &mut mint,
            ),
            C::NextPane | C::PrevPane => {
                let leaves = tree.leaf_ids();
                let i = leaves.iter().position(|&id| id == leaf).unwrap();
                self.focus(leaves[cycle(i, leaves.len(), cmd == C::NextPane)]);
                return;
            }
            _ => {
                let direction = match cmd {
                    C::NavLeft | C::MovePaneLeft | C::ResizeLeft => Direction::Left,
                    C::NavRight | C::MovePaneRight | C::ResizeRight => Direction::Right,
                    C::NavUp | C::MovePaneUp | C::ResizeUp => Direction::Up,
                    _ => Direction::Down,
                };
                match cmd {
                    C::MovePaneLeft | C::MovePaneRight | C::MovePaneUp | C::MovePaneDown => {
                        tree.moving(leaf, direction, &frames, &mut mint)
                    }
                    C::ResizeLeft | C::ResizeRight | C::ResizeUp | C::ResizeDown => {
                        let positive = matches!(direction, Direction::Right | Direction::Down);
                        let axis = if matches!(direction, Direction::Left | Direction::Right) {
                            SplitAxis::Vertical
                        } else {
                            SplitAxis::Horizontal
                        };
                        if let Some(split) = tree.edge_split_id(leaf, axis, positive) {
                            self.resize(split, if positive { 24. } else { -24. }, rect)
                        }
                        return;
                    }
                    _ => {
                        if let Some(id) = nearest_leaf(leaf, &frames, direction) {
                            self.focus(id)
                        }
                        return;
                    }
                }
            }
        };
        if let Some(next) = next
            && next.root.keeps_floors(rect.size(), gap, &tree.root)
        {
            let folder = self.terminals[&leaf].cwd.as_deref().unwrap_or(folder);
            let opened = terminal(folder);
            self.terminals.entry(next.focused_leaf).or_insert(opened);
            self.focus = next.focused_leaf;
            self.tree = next;
        }
    }
}

fn measure(
    node: &PaneNode,
    frames: &std::collections::BTreeMap<i64, PaneRect>,
    spans: &mut HashMap<i64, f64>,
) -> PaneRect {
    match node {
        PaneNode::Leaf(id) => frames[id],
        PaneNode::Split { id, axis, a, b, .. } => {
            let rect = measure(a, frames, spans).union(measure(b, frames, spans));
            spans.insert(
                *id,
                if *axis == SplitAxis::Vertical {
                    rect.width
                } else {
                    rect.height
                },
            );
            rect
        }
    }
}
fn cycle(index: usize, len: usize, forward: bool) -> usize {
    (index + if forward { 1 } else { len - 1 }) % len
}

/// The added machine a workspace runs on, by its server's permanent id and the name this server gives it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Machine {
    pub id: String,
    pub name: String,
}

pub struct Space {
    pub workspace: Workspace,
    pub tabs: TabList,
    pub pages: HashMap<i64, Page>,
    /// `None` for a workspace on the server this app connects to.
    pub machine: Option<Machine>,
}
impl Space {
    fn load(mut workspace: Workspace, machine: Option<Machine>, ids: &mut Ids, gap: f64) -> Self {
        let mut tabs = std::mem::take(&mut workspace.tabs).into_iter();
        let tab = tabs.next().unwrap_or_else(|| new_tab(&workspace.folder));
        let id = ids.next();
        let mut space = Self {
            workspace,
            tabs: TabList::new(id),
            pages: HashMap::from([(id, Page::load(tab, ids, gap))]),
            machine,
        };
        for tab in tabs {
            space.append(tab, ids, gap)
        }
        space
    }
    fn snapshot(&self) -> Workspace {
        Workspace {
            tabs: self
                .tabs
                .order()
                .iter()
                .map(|id| self.pages[id].snapshot())
                .collect(),
            ..self.workspace.clone()
        }
    }
    fn pane_ids(&self) -> Vec<i64> {
        let pages = self.pages.values();
        pages
            .flat_map(|page| page.terminals.keys().copied())
            .collect()
    }
    fn update(
        &mut self,
        mut workspace: Workspace,
        ids: &mut Ids,
        gap: f64,
        released: &mut Vec<i64>,
    ) {
        let tabs = std::mem::take(&mut workspace.tabs);
        if tabs.is_empty() {
            return;
        }
        self.workspace = workspace;
        let active = self.active();
        let mut pages = std::mem::take(&mut self.pages);
        let held: HashMap<_, i64> = pages.iter().map(|(&id, page)| (page.tab.key, id)).collect();
        let mut order = vec![];
        for tab in tabs {
            let kept = held
                .get(&tab.key)
                .and_then(|id| Some((*id, pages.remove(id)?)));
            let (id, page) = match kept {
                Some((id, mut page)) => {
                    page.update(tab, ids, released);
                    (id, page)
                }
                None => (ids.next(), Page::load(tab, ids, gap)),
            };
            order.push(id);
            self.pages.insert(id, page);
        }
        released.extend(
            pages
                .values()
                .flat_map(|page| page.terminals.keys().copied()),
        );
        let active_index = order.iter().position(|&id| id == active).unwrap_or(0) as u64;
        self.tabs = TabList::from_state(TabListState {
            order,
            active_index,
        });
    }
    fn append(&mut self, tab: Tab, ids: &mut Ids, gap: f64) {
        let id = ids.next();
        self.tabs.append(id);
        self.pages.insert(id, Page::load(tab, ids, gap));
    }
    pub fn active(&self) -> i64 {
        self.tabs.active_id().unwrap()
    }
    pub fn runs_on(&self, machine: Option<&str>) -> bool {
        self.machine.as_ref().map(|machine| machine.id.as_str()) == machine
    }
}

/// What showing one machine's workspaces changed besides them.
#[derive(Debug, Default, PartialEq, Eq)]
pub struct Reconciled {
    /// The panes that left the shell, whose terminals keep running.
    pub released: Vec<i64>,
    /// The machines that lost a workspace to the one shown, by id. `None` is the server this app connects to.
    pub displaced: Vec<Option<String>>,
}

pub struct Shell {
    pub spaces: Vec<Space>,
    pub selected: usize,
    pub sidebar: bool,
    /// The machine tile that picks which workspaces and agents the sidebar lists.
    pub filter: MachineFilter,
    /// The tab on the canvas when a machine with no workspace was picked, which keeps the pick while it shows.
    pub(super) empty_pick: Option<i64>,
    /// The sidebar row the keyboard is on, while the sidebar has the keyboard.
    pub sidebar_cursor: Option<usize>,
    pub config: GeneralConfig,
    pub theme: ChromeTheme,
    pub keymap: Keymap,
    /// The machines the server lists, in its order.
    pub machines: Vec<Listed>,
    /// The display names a person gave machines on this computer.
    pub appearances: MachineAppearances,
    pub(super) ids: Ids,
    pub(super) folder: String,
    core: Option<String>,
    /// The window's tool floats, which no layout document holds.
    pub tools: super::tool_floats::ToolFloats,
}
#[derive(Debug, PartialEq)]
pub enum Effect {
    Render,
    Window(C),
    Host(Action),
    Reload,
    Refused(Refusal),
    /// Shows or hides the config's tool float with this id, which needs what the window knows of the pane in focus.
    ToolFloat(String),
}
impl Effect {
    /// True for an action Linux has no handler for yet, whose key belongs to the terminal program.
    pub fn unhandled(&self) -> bool {
        matches!(self, Self::Host(action) if !matches!(action, Action::CopyToClipboard | Action::PasteFromClipboard))
    }
}
// The config's `accent-color` overrides the theme's own, and a theme that names none takes the default slot.
fn chrome_theme(config: &GeneralConfig, theme: &TerminalTheme) -> ChromeTheme {
    ChromeTheme::derive(theme, config.accent_color.or(theme.accent))
}
impl Shell {
    pub fn load(doc: LayoutDocument, folder: String) -> Self {
        let mut shell = Self {
            spaces: vec![],
            selected: 0,
            sidebar: true,
            filter: MachineFilter::All,
            empty_pick: None,
            sidebar_cursor: None,
            config: GeneralConfig::default(),
            theme: chrome_theme(&GeneralConfig::default(), &TerminalTheme::zen_ink()),
            keymap: default_keymap(Platform::Linux),
            machines: vec![],
            appearances: MachineAppearances::default(),
            ids: Ids::default(),
            folder,
            core: doc.core,
            tools: Default::default(),
        };
        for ws in doc.workspaces {
            shell.add(ws, None);
        }
        if shell.spaces.is_empty() {
            shell.new_workspace()
        }
        shell.selected = 0;
        shell
    }
    /// Adds `workspace` after its machine's others, and answers where it went. The selection stays on its workspace.
    pub(super) fn add(&mut self, workspace: Workspace, machine: Option<Machine>) -> usize {
        let gap = self.gap();
        let space = Space::load(workspace, machine, &mut self.ids, gap);
        let tab = space.active();
        self.spaces.push(space);
        self.group_by_machine();
        self.spaces
            .iter()
            .position(|s| s.pages.contains_key(&tab))
            .unwrap()
    }
    fn new_workspace(&mut self) {
        self.open_workspace(None).unwrap()
    }
    pub fn snapshot(&self) -> LayoutDocument {
        LayoutDocument {
            core: self.core.clone(),
            workspaces: self.spaces.iter().map(Space::snapshot).collect(),
        }
    }
    /// The workspaces of one machine as the app shows them now. `None` is the server this app connects to.
    pub fn workspaces_of(&self, machine: Option<&str>) -> Vec<Workspace> {
        let owned = self.spaces.iter().filter(|space| space.runs_on(machine));
        owned.map(Space::snapshot).collect()
    }
    /// The machine whose workspace holds `pane`. `None` is the server this app connects to, or no workspace.
    pub fn machine_of(&self, pane: i64) -> Option<&Machine> {
        let mut spaces = self.spaces.iter();
        let space = spaces.find(|s| s.pages.values().any(|p| p.terminals.contains_key(&pane)))?;
        space.machine.as_ref()
    }
    /// Shows `workspaces` as all of one machine's, in their order. A terminal shown before and after keeps its
    /// pane. Another machine's workspace changes only when one of `workspaces` has its key, which takes it over.
    pub fn reconcile(
        &mut self,
        machine: Option<Machine>,
        workspaces: Vec<Workspace>,
    ) -> Reconciled {
        let id = machine.as_ref().map(|machine| machine.id.clone());
        let selected = self
            .spaces
            .get(self.selected)
            .map(|space| space.workspace.key);
        let mut released = vec![];
        let mut displaced = vec![];
        let arriving: Vec<_> = workspaces.iter().map(|workspace| workspace.key).collect();
        let mut held = HashMap::new();
        let mut rest = vec![];
        for space in std::mem::take(&mut self.spaces) {
            let key = space.workspace.key;
            if space.runs_on(id.as_deref()) {
                rest.push(None);
                held.insert(key, space);
            } else if arriving.contains(&key) {
                released.extend(space.pane_ids());
                displaced.push(space.machine.map(|machine| machine.id));
            } else {
                rest.push(Some(space));
            }
        }
        let gap = self.gap();
        let mut shown = workspaces
            .into_iter()
            .map(|workspace| match held.remove(&workspace.key) {
                Some(mut space) => {
                    space.update(workspace, &mut self.ids, gap, &mut released);
                    space.machine = machine.clone();
                    space
                }
                None => Space::load(workspace, machine.clone(), &mut self.ids, gap),
            });
        let mut spaces = vec![];
        for place in rest {
            spaces.extend(place.or_else(|| shown.next()));
        }
        let last = spaces
            .iter()
            .rposition(|space: &Space| space.runs_on(id.as_deref()));
        let at = last.map_or(spaces.len(), |last| last + 1);
        spaces.splice(at..at, shown);
        released.extend(held.values().flat_map(Space::pane_ids));
        self.spaces = spaces;
        if self.spaces.is_empty() {
            self.new_workspace()
        }
        let kept = selected.and_then(|key| self.spaces.iter().position(|s| s.workspace.key == key));
        self.selected = kept.unwrap_or(self.selected.min(self.spaces.len() - 1));
        self.group_by_machine();
        self.settle_filter();
        Reconciled {
            released,
            displaced,
        }
    }
    /// Hides every workspace of the machine `id`.
    pub fn forget(&mut self, id: &str) -> Reconciled {
        let name = String::new();
        let machine = Machine {
            id: id.to_string(),
            name,
        };
        self.reconcile(Some(machine), vec![])
    }
    pub fn configure(&mut self, config: GeneralConfig, theme: TerminalTheme) {
        let ids: Vec<&str> = config
            .floats
            .iter()
            .map(|keyed| keyed.float.id.as_str())
            .collect();
        self.tools.prune(&ids);
        self.theme = chrome_theme(&config, &theme);
        self.keymap = config.keymap().keymap;
        self.config = config;
        let gap = self.gap();
        for page in self.spaces.iter_mut().flat_map(|s| s.pages.values_mut()) {
            page.gap = gap
        }
        self.settle_filter();
    }
    pub fn gap(&self) -> f64 {
        self.config.pane_gap.into()
    }
    pub fn mint(&mut self) -> i64 {
        self.ids.next()
    }
    pub fn add_tab(&mut self, space: usize, tab: Tab) -> i64 {
        let id = self.ids.next();
        let gap = self.gap();
        let s = &mut self.spaces[space];
        s.tabs.append(id);
        s.pages.insert(id, Page::load(tab, &mut self.ids, gap));
        id
    }
    pub fn add_workspace(&mut self, workspace: Workspace) -> usize {
        self.add(workspace, None)
    }
    pub fn arrange(&mut self, space: usize, tab: i64, cmd: C, rect: PaneRect) {
        let s = &mut self.spaces[space];
        let page = s.pages.get_mut(&tab).unwrap();
        page.arrange(cmd, rect, &mut self.ids, &s.workspace.folder)
    }
    pub fn space(&self) -> &Space {
        &self.spaces[self.selected]
    }
    pub fn page(&self) -> &Page {
        &self.space().pages[&self.space().active()]
    }
    pub fn page_mut(&mut self) -> &mut Page {
        let s = &mut self.spaces[self.selected];
        s.pages.get_mut(&s.active()).unwrap()
    }
    pub fn pane_at(&self, address: &str) -> Option<i64> {
        let mut pages = self.spaces.iter().flat_map(|space| space.pages.values());
        pages.find_map(|page| {
            let mut terminals = page.terminals.iter();
            terminals.find_map(|(&id, t)| (t.terminal.as_deref() == Some(address)).then_some(id))
        })
    }
    pub fn holds(&self, pane: i64) -> bool {
        let mut pages = self.spaces.iter().flat_map(|space| space.pages.values());
        pages.any(|page| page.terminals.contains_key(&pane))
    }
    pub fn reveal(&mut self, pane: i64) -> bool {
        let found = self.spaces.iter().enumerate().find_map(|(index, space)| {
            let mut pages = space.pages.iter();
            pages
                .find_map(|(&tab, page)| page.terminals.contains_key(&pane).then_some((index, tab)))
        });
        let Some((index, tab)) = found else {
            return false;
        };
        self.selected = index;
        self.spaces[index].tabs.select(tab);
        self.page_mut().show(pane);
        self.sidebar_cursor = None;
        self.show_selected();
        true
    }
    /// Names the selected workspace, or its tab, `text`, unless its machine went offline while the name was typed.
    pub fn rename(&mut self, workspace: bool, text: &str) -> Result<(), Refusal> {
        let gated = super::offline_gate::OfflineAction::Rename;
        if let Some(refusal) = self.offline_refusal(self.selected, gated) {
            return Err(refusal);
        }
        let name = LayoutDocument::given_name(text);
        if workspace {
            self.spaces[self.selected].workspace.pinned_name = name
        } else {
            self.page_mut().tab.name = name
        }
        Ok(())
    }
    fn close_workspace(&mut self) {
        self.spaces.remove(self.selected);
        if self.spaces.is_empty() {
            self.new_workspace()
        }
        self.selected = self.selected.min(self.spaces.len() - 1);
    }
    fn close_tab(&mut self) {
        let space = &mut self.spaces[self.selected];
        let id = space.active();
        space.pages.remove(&id);
        if !space.tabs.close(id) {
            self.close_workspace()
        }
    }
    fn close_pane(&mut self) {
        let p = self.page_mut();
        let id = p.focus;
        p.zoom = false;
        if p.is_float(id) {
            p.hide(id);
            return;
        }
        if let Some(slot) = p.slot(id) {
            p.hide(id);
            p.panels[slot as usize] = None;
        } else if let Some(tree) = p.tree.closing(id) {
            p.tree = tree;
        } else {
            self.close_tab();
            return;
        }
        p.terminals.remove(&id);
        p.focus = p.tree.focused_leaf;
    }
    /// Runs `action` in a tab whose canvas is `rect`. An action the chrome runs takes the keyboard out of the sidebar,
    /// except the ones that move it there or pick a machine.
    pub fn dispatch(&mut self, action: Action, rect: PaneRect) -> Effect {
        let cursor = self.sidebar_cursor.take();
        let effect = self.perform(action, rect, cursor);
        if matches!(effect, Effect::Host(_) | Effect::Window(_)) {
            self.sidebar_cursor = cursor
        }
        effect
    }
    fn perform(&mut self, action: Action, rect: PaneRect, cursor: Option<usize>) -> Effect {
        let gated = self.gated(&action);
        if let Some(refusal) = gated.and_then(|gated| self.offline_refusal(self.selected, gated)) {
            return Effect::Refused(refusal);
        }
        let visible = self.visible();
        let shown = visible.iter().position(|&index| index == self.selected);
        let gap = self.gap();
        let tab_folder = self.new_tab_folder(self.selected);
        let s = &mut self.spaces[self.selected];
        let id = s.active();
        let page = s.pages.get_mut(&id).unwrap();
        let at_left_edge = page.at_left_edge(rect);
        let mut toggle = |slot| page.toggle(slot, &mut self.ids, &s.workspace.folder);
        match action {
            Action::SelectWorkspace(n) => {
                if let Some(&index) = (n as usize).checked_sub(1).and_then(|n| visible.get(n)) {
                    self.selected = index
                }
            }
            Action::SelectMachine(n) => {
                self.select_machine(n as usize);
                self.sidebar_cursor = cursor;
                return Effect::Render;
            }
            Action::SelectTab(n) => {
                if (1..=s.tabs.order().len()).contains(&(n as usize)) {
                    s.tabs.select_index(n as i64 - 1)
                }
            }
            Action::ToggleFloat(ref name) if name == SCRATCH_FLOAT_ID => toggle(Slot::Scratch),
            Action::ToggleFloat(name) => return Effect::ToolFloat(name),
            Action::Command(cmd) => match cmd {
                C::ToggleFocusMode
                | C::SplitVertical
                | C::SplitHorizontal
                | C::SplitBestFit
                | C::NavLeft
                | C::NavRight
                | C::NavUp
                | C::NavDown
                | C::PrevPane
                | C::NextPane
                | C::ResizeLeft
                | C::ResizeRight
                | C::ResizeUp
                | C::ResizeDown
                | C::MovePaneLeft
                | C::MovePaneRight
                | C::MovePaneUp
                | C::MovePaneDown
                | C::EqualizePanes
                | C::EqualizeAllPanes
                | C::FlipHorizontal
                | C::FlipVertical
                    if self.tools.shown().is_some() => {}
                C::NewWorkspace => {
                    if let Err(refusal) =
                        self.open_workspace(self.new_workspace_machine().as_deref())
                    {
                        return Effect::Refused(refusal);
                    }
                }
                C::CloseWorkspace => self.close_workspace(),
                C::NextWorkspace | C::PrevWorkspace => {
                    if !visible.is_empty() {
                        let next =
                            shown.map_or(0, |at| cycle(at, visible.len(), cmd == C::NextWorkspace));
                        self.selected = visible[next]
                    }
                }
                C::NextMachine | C::PrevMachine => {
                    self.step_machine(cmd == C::NextMachine);
                    self.sidebar_cursor = cursor;
                    return Effect::Render;
                }
                C::FocusSidebar => {
                    if cursor.is_none() {
                        self.sidebar = true;
                        self.sidebar_cursor = Some(shown.unwrap_or(0))
                    }
                }
                C::NavLeft if self.sidebar && cursor.is_none() && at_left_edge => {
                    self.sidebar_cursor = Some(shown.unwrap_or(0))
                }
                C::NavRight if cursor.is_some() => (),
                C::NewTab => {
                    s.append(new_tab(&tab_folder), &mut self.ids, gap);
                    s.tabs.select_index(s.tabs.order().len() as i64 - 1)
                }
                C::CloseTab => self.close_tab(),
                C::ClosePane if self.tools.shown().is_some() => {
                    self.tools.hide();
                }
                C::ClosePane => self.close_pane(),
                C::NextTab | C::PrevTab => s.tabs.select_index(cycle(
                    s.tabs.active_index(),
                    s.tabs.order().len(),
                    cmd == C::NextTab,
                ) as i64),
                C::MoveTabLeft | C::MoveTabRight => {
                    s.tabs
                        .move_by(id, if cmd == C::MoveTabLeft { -1 } else { 1 });
                }
                C::ToggleSidebar => self.sidebar = !self.sidebar,
                C::ToggleBottomDrawer => toggle(Slot::Bottom),
                C::ToggleRightDrawer => toggle(Slot::Right),
                C::ToggleFocusMode => {
                    if !page.in_float_slot(page.focus) && (page.zoom || page.shared()) {
                        page.zoom = !page.zoom
                    }
                }
                C::SplitVertical
                | C::SplitHorizontal
                | C::SplitBestFit
                | C::NavLeft
                | C::NavRight
                | C::NavUp
                | C::NavDown
                | C::PrevPane
                | C::NextPane
                | C::ResizeLeft
                | C::ResizeRight
                | C::ResizeUp
                | C::ResizeDown
                | C::MovePaneLeft
                | C::MovePaneRight
                | C::MovePaneUp
                | C::MovePaneDown
                | C::EqualizePanes
                | C::EqualizeAllPanes
                | C::FlipHorizontal
                | C::FlipVertical => page.arrange(cmd, rect, &mut self.ids, &s.workspace.folder),
                C::ReloadConfig => return Effect::Reload,
                C::NewWindow
                | C::CloseWindow
                | C::RenameTab
                | C::RenameWorkspace
                | C::FillScreen
                | C::ToggleCommandPalette
                | C::ToggleWorkspacePicker
                | C::ToggleAgentPicker
                | C::NextWaitingAgent => return Effect::Window(cmd),
                _ => return Effect::Host(action),
            },
            _ => return Effect::Host(action),
        }
        self.show_selected();
        self.size_new_drawers();
        self.settle_tool_float();
        Effect::Render
    }
    /// Gives each right drawer that has no size yet the config's `right-drawer-fraction`.
    pub fn size_new_drawers(&mut self) {
        let fraction = self.config.right_drawer_fraction;
        for page in self.spaces.iter_mut().flat_map(|s| s.pages.values_mut()) {
            if page.panels[Slot::Right as usize].is_some() {
                page.right_ratio.get_or_insert(fraction);
            }
        }
    }
}
