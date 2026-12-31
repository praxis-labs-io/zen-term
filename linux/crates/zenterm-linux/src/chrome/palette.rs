// The command palette, workspace picker and agent picker: one card over the window, the rows each lists, and how a query ranks them.

use super::{
    attention::AgentState,
    brand::{self, Brand},
    chip, keycap,
    names::Names,
    sidebar,
    sidebar_view::NEST_STEP,
    state::Shell,
    state_mark,
    window::{self, Window},
};
use crate::machine_appearance::default_title;
use gtk4::{gdk, glib, prelude::*};
use std::{cell::RefCell, rc::Rc};
use zenterm_core::{
    commands::{CommandId as C, RegistryCommand as R, RegistryCommand::Plain as P},
    keymap::{KeyAction, KeyChord, Keymap, Modifiers, SCRATCH_FLOAT_ID},
    theme::{ZEN_INK_NAME, ZEN_PAPER_NAME},
    tokens::{Border, Height, IconBadgeSize, Modal, Spacing, WindowMetrics},
};

// `PaletteOverlay`'s list height on the Mac: its rows and insets fit up to this, and it is this tall when empty.
const MAX_LIST_HEIGHT: i32 = 320;
const EMPTY_LIST_HEIGHT: i32 = Height::XL;
const LIST_INSET: i32 = Spacing::S8;
pub(super) const SEARCH_ROW_HEIGHT: i32 = Height::XL;
pub(super) const FOOTER_HEIGHT: i32 = Height::LG;
// The card's height with a full list, which places its top: `PaletteOverlay.fullHeight` on the Mac.
const FULL_HEIGHT: i32 =
    SEARCH_ROW_HEIGHT + Border::WIDTH + MAX_LIST_HEIGHT + Border::WIDTH + FOOTER_HEIGHT;
// The most of its area a card fills: `ModalShell.fillFraction` on the Mac.
const FILL_FRACTION: f64 = 0.92;
const RUN: &str = "Run";
const SWITCH: &str = "Switch";
const FOCUS: &str = "Focus";
const CURRENT: &str = "Current";
// The workspace picker's one heading while only this machine lists workspaces: `SidebarSectionItem.workspacesTitle`.
const WORKSPACES: &str = "Workspaces";

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Commands,
    Workspaces,
    Agents,
}

impl Kind {
    pub fn of(cmd: C) -> Option<Self> {
        match cmd {
            C::ToggleCommandPalette => Some(Self::Commands),
            C::ToggleWorkspacePicker => Some(Self::Workspaces),
            C::ToggleAgentPicker => Some(Self::Agents),
            _ => None,
        }
    }
    fn placeholder(self) -> &'static str {
        match self {
            Self::Commands => "Search commands",
            Self::Workspaces => "Search workspaces",
            Self::Agents => "Search agents",
        }
    }
    /// What Enter does to the selected row, as the footer names it.
    pub fn return_action(self) -> &'static str {
        match self {
            Self::Commands => RUN,
            Self::Workspaces => SWITCH,
            Self::Agents => FOCUS,
        }
    }
    fn empty(self, query: &str) -> &'static str {
        match self {
            Self::Commands => "No matching commands",
            Self::Workspaces => "No matching workspaces",
            Self::Agents if query.trim().is_empty() => "No agents running",
            Self::Agents => "No matching agents",
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Category {
    Workspaces,
    Tabs,
    Panes,
    Tools,
    Window,
    App,
}

impl Category {
    fn title(self) -> &'static str {
        match self {
            Self::Workspaces => "Workspaces",
            Self::Tabs => "Tabs",
            Self::Panes => "Panes",
            Self::Tools => "Tools",
            Self::Window => "Window",
            Self::App => "App",
        }
    }
    fn icon(self) -> Brand {
        match self {
            Self::Workspaces => brand::WORKSPACE,
            Self::Tabs => brand::TAB,
            Self::Panes => brand::PANE,
            Self::Tools => brand::TOOL,
            Self::Window => brand::WINDOW,
            Self::App => brand::APP,
        }
    }
}

/// What choosing a row does.
#[derive(Clone, Debug, PartialEq)]
pub enum Target {
    Action(KeyAction),
    Theme(&'static str),
    PaneHeaders,
    /// The workspace's key, which outlasts its place in a list another machine can change.
    Workspace(String),
    Pane(i64),
}

/// One row: its title and the words beside it, what it marks, and what it runs.
#[derive(Clone, Debug, PartialEq)]
pub struct Item {
    pub title: String,
    /// The agent's name beside a title it differs from.
    pub label: String,
    /// The row on screen: the current workspace, or the agent in the focused pane.
    pub current: bool,
    /// The group an unfiltered list heads it with, and that a filtered list names beside it.
    pub section: String,
    /// The workspace an agent's group is, so two places with one name head apart.
    pub group: usize,
    /// A command's shortcut, drawn as a keycap.
    pub shortcut: Option<KeyChord>,
    pub icon: Option<Brand>,
    pub state: AgentState,
    /// How many agents up the helper an agent row lists is from the agent that heads its family.
    pub level: usize,
    pub target: Target,
    /// Text a query also matches, ranked below a title match.
    pub also: Vec<String>,
}

impl Item {
    /// The words after the title: the agent's name, then Current.
    pub fn suffix(&self) -> String {
        let current = self.current.then_some(CURRENT);
        [
            (!self.label.is_empty()).then_some(self.label.as_str()),
            current,
        ]
        .into_iter()
        .flatten()
        .collect::<Vec<_>>()
        .join(" · ")
    }
    fn new(title: impl Into<String>, target: Target) -> Self {
        Self {
            title: title.into(),
            label: String::new(),
            current: false,
            group: 0,
            section: String::new(),
            shortcut: None,
            icon: None,
            state: AgentState::Idle,
            level: 0,
            target,
            also: vec![],
        }
    }
}

// The Mac's `CommandCatalog` titles, grouped and ordered as its palette lists them.
const CATALOG: &[(R, &str, Category)] = {
    use Category::*;
    &[
        (
            P(C::ToggleWorkspacePicker),
            "Open Workspace Picker",
            Workspaces,
        ),
        (P(C::NewWorkspace), "New Workspace", Workspaces),
        (P(C::PrevWorkspace), "Previous Workspace", Workspaces),
        (P(C::NextWorkspace), "Next Workspace", Workspaces),
        (P(C::PrevMachine), "Previous Machine", Workspaces),
        (P(C::NextMachine), "Next Machine", Workspaces),
        (R::SelectMachine, "Select Machine", Workspaces),
        (R::SelectWorkspace, "Select Workspace", Workspaces),
        (P(C::RenameWorkspace), "Rename Workspace", Workspaces),
        (P(C::NextWaitingAgent), "Jump to Waiting Agent", Workspaces),
        (P(C::ToggleAgentPicker), "Open Agent Picker", Workspaces),
        (P(C::CloseWorkspace), "Close Workspace", Workspaces),
        (P(C::NewTab), "New Tab", Tabs),
        (P(C::PrevTab), "Previous Tab", Tabs),
        (P(C::NextTab), "Next Tab", Tabs),
        (R::SelectTab, "Select Tab", Tabs),
        (P(C::MoveTabLeft), "Move Tab Left", Tabs),
        (P(C::MoveTabRight), "Move Tab Right", Tabs),
        (P(C::RenameTab), "Rename Tab", Tabs),
        (P(C::ToggleBottomDrawer), "Toggle Bottom Drawer", Tabs),
        (P(C::ToggleRightDrawer), "Toggle Right Drawer", Tabs),
        (P(C::CloseTab), "Close Tab", Tabs),
        (P(C::SplitHorizontal), "Split Horizontally", Panes),
        (P(C::SplitVertical), "Split Vertically", Panes),
        (P(C::SplitBestFit), "Split Best Fit", Panes),
        (P(C::NavLeft), "Focus Pane Left", Panes),
        (P(C::NavDown), "Focus Pane Down", Panes),
        (P(C::NavUp), "Focus Pane Up", Panes),
        (P(C::NavRight), "Focus Pane Right", Panes),
        (P(C::PrevPane), "Focus Previous Pane", Panes),
        (P(C::NextPane), "Focus Next Pane", Panes),
        (P(C::ResizeLeft), "Resize Pane Left", Panes),
        (P(C::ResizeDown), "Resize Pane Down", Panes),
        (P(C::ResizeUp), "Resize Pane Up", Panes),
        (P(C::ResizeRight), "Resize Pane Right", Panes),
        (P(C::MovePaneLeft), "Move Pane Left", Panes),
        (P(C::MovePaneRight), "Move Pane Right", Panes),
        (P(C::MovePaneUp), "Move Pane Up", Panes),
        (P(C::MovePaneDown), "Move Pane Down", Panes),
        (P(C::FlipVertical), "Flip Vertical", Panes),
        (P(C::FlipHorizontal), "Flip Horizontal", Panes),
        (P(C::EqualizePanes), "Equalize Panes", Panes),
        (P(C::EqualizeAllPanes), "Equalize All Panes", Panes),
        (P(C::ToggleFocusMode), "Focus Mode", Panes),
        (P(C::ClosePane), "Close Pane", Panes),
        (R::ToggleToolFloat, "Scratch", Tools),
        (P(C::FillScreen), "Fill Screen", Window),
        (P(C::ToggleSidebar), "Toggle Sidebar", Window),
        (P(C::FocusSidebar), "Focus Sidebar", Window),
        (P(C::CloseWindow), "Close Window", Window),
        (P(C::ReloadConfig), "Reload Config", App),
    ]
};

/// How well `query` matches `candidate` as an in-order subsequence, ignoring case: the Mac's `FuzzyMatch.score`.
/// `None` when it does not match; an empty query matches with 0.
pub fn score(query: &str, candidate: &str) -> Option<i32> {
    let query: Vec<char> = query.to_lowercase().chars().collect();
    if query.is_empty() {
        return Some(0);
    }
    let candidate: Vec<char> = candidate.to_lowercase().chars().collect();
    let boundary = |c: char| matches!(c, ' ' | '-' | '_' | '/' | '.');
    let (mut next, mut total) = (0, 0);
    let (mut last, mut first) = (None, None);
    for (at, &c) in candidate.iter().enumerate() {
        if next == query.len() || c != query[next] {
            continue;
        }
        first.get_or_insert(at as i32);
        total += 1;
        if at > 0 && last == Some(at - 1) {
            total += 5
        }
        if at == 0 || boundary(candidate[at - 1]) {
            total += 8
        }
        last = Some(at);
        next += 1;
    }
    (next == query.len()).then(|| total - first.unwrap_or(0))
}

/// The indexes of `items` that `query` keeps, best first: a title match above any other match, then by score, then
/// in the items' own order.
pub fn rank(items: &[Item], query: &str) -> Vec<usize> {
    let query = query.trim();
    let mut kept: Vec<(usize, bool, i32)> = items
        .iter()
        .enumerate()
        .filter_map(|(index, item)| {
            if let Some(hit) = score(query, &item.title) {
                return Some((index, true, hit));
            }
            let other = item.also.iter().filter_map(|text| score(query, text));
            other.max().map(|hit| (index, false, hit))
        })
        .collect();
    if !query.is_empty() {
        kept.sort_by_key(|&(index, title, hit)| (!title, -hit, index))
    }
    kept.into_iter().map(|(index, _, _)| index).collect()
}

// A matched helper keeps the agents above it, as `AgentPickerOverlay.matchesWithAncestors` keeps them on the Mac.
fn with_ancestors(items: &[Item], kept: &[usize]) -> Vec<usize> {
    let mut shown: std::collections::BTreeSet<usize> = kept.iter().copied().collect();
    for &at in kept {
        let mut level = items[at].level;
        for above in (0..at).rev() {
            if level == 0 {
                break;
            }
            if items[above].level < level {
                shown.insert(above);
                level = items[above].level;
            }
        }
    }
    shown.into_iter().collect()
}

/// A chord as the chrome names it, such as Ctrl+Shift+P or Ctrl+Page Up.
pub fn chord_label(chord: &KeyChord) -> String {
    let mut parts: Vec<String> = keycap::held(chord.modifiers)
        .map(|(word, _)| word.to_string())
        .collect();
    parts.push(keycap::key_text(&chord.key));
    parts.join("+")
}

fn command(keymap: &Keymap, title: String, category: Category, action: KeyAction) -> Item {
    let mut item = Item::new(title, Target::Action(action.clone()));
    item.shortcut = keymap.chords(&action).first().map(|&chord| chord.clone());
    item.icon = Some(category.icon());
    item.section = category.title().into();
    item.also = vec![category.title().into(), action.token()];
    item
}

/// Every command Linux ships, as the palette lists them, with the shortcut `shell`'s keymap binds to each.
pub fn commands(shell: &Shell) -> Vec<Item> {
    let keymap = &shell.keymap;
    let tabs = shell.space().tabs.order().len().min(9) as u8;
    let spaces = shell.visible().len().min(9) as u8;
    let machines = shell.tiles().len().min(10) as u8;
    let mut items = vec![];
    for &(cmd, title, category) in CATALOG {
        let numbered = |count: u8, action: fn(u8) -> KeyAction| {
            (1..=count).map(move |n| (format!("{title} {n}"), action(n)))
        };
        let actions: Vec<(String, KeyAction)> = match cmd {
            R::SelectTab => numbered(tabs, KeyAction::SelectTab).collect(),
            R::SelectWorkspace => numbered(spaces, KeyAction::SelectWorkspace).collect(),
            R::SelectMachine => (0..machines)
                .map(|n| match n {
                    0 => ("Show All Machines".into(), KeyAction::SelectMachine(0)),
                    n => (format!("{title} {n}"), KeyAction::SelectMachine(n)),
                })
                .collect(),
            R::ToggleToolFloat => vec![(
                title.into(),
                KeyAction::ToggleFloat(SCRATCH_FLOAT_ID.into()),
            )],
            P(cmd) => vec![(title.into(), KeyAction::Command(cmd))],
            R::PaletteOnly(_) => vec![],
        };
        let row = |(title, action)| command(keymap, title, category, action);
        items.extend(actions.into_iter().map(row));
        if cmd == R::ToggleToolFloat {
            for keyed in &shell.config.floats {
                let float = &keyed.float;
                let action = KeyAction::ToggleFloat(float.id.clone());
                let mut item = command(keymap, float.title.clone(), category, action);
                item.icon = Brand::of_tool_icon(&float.icon).or(item.icon);
                items.push(item)
            }
        }
    }
    for (title, target) in [
        ("Toggle Pane Headers", Target::PaneHeaders),
        ("Theme: Zen Ink", Target::Theme(ZEN_INK_NAME)),
        ("Theme: Zen Paper", Target::Theme(ZEN_PAPER_NAME)),
    ] {
        let mut item = Item::new(title, target);
        item.icon = Some(Category::App.icon());
        item.section = Category::App.title().into();
        item.also = vec![Category::App.title().into()];
        items.push(item)
    }
    items
}

/// Every workspace on every machine, in the sidebar's order, under its machine, with the current one marked.
pub fn workspaces(shell: &Shell, names: &Names) -> Vec<Item> {
    let peers = shell.spaces.iter().any(|space| space.machine.is_some());
    shell
        .spaces
        .iter()
        .enumerate()
        .map(|(index, space)| {
            let key = space.workspace.key.to_string();
            let mut item = Item::new(names.workspace(space), Target::Workspace(key));
            let machine = space.machine.as_ref().map(|m| m.name.clone());
            item.section = if peers {
                default_title(machine.as_deref()).into()
            } else {
                WORKSPACES.into()
            };
            item.current = index == shell.selected;
            item.icon = Some(Category::Workspaces.icon());
            item.also = machine.into_iter().collect();
            item
        })
        .collect()
}

fn waiting(state: AgentState) -> bool {
    sidebar::rank(state) < 2
}

/// Every pane an agent reports from, on every machine, under its place in the sidebar's order, each agent's helpers
/// under it: blocked first in each place, then done, then working, then idle.
pub fn agents(shell: &Shell, names: &Names, brand: impl Fn(i64, &str) -> Brand) -> Vec<Item> {
    let attention = names.attention;
    let on_screen = shell.page().focus;
    let named = shell.sections().len() > 1;
    let mut families = sidebar::agent_families(shell, names, 0..shell.spaces.len(), named);
    families.sort_by_key(|rows| {
        let urgent = rows.iter().map(|row| sidebar::rank(row.state)).min();
        (rows[0].space, urgent)
    });
    let mut items = vec![];
    for family in families {
        let (group, place) = (family[0].space, family[0].place.clone());
        for row in family {
            let Some(report) = attention.report(row.pane) else {
                continue;
            };
            let app = (!report.app.is_empty()).then_some(report.app.as_str());
            let title = [report.title.as_str(), app.unwrap_or_default()]
                .into_iter()
                .find(|text| !text.is_empty())
                .unwrap_or("Agent");
            let mut item = Item::new(title, Target::Pane(row.pane));
            item.label = app.filter(|app| *app != title).unwrap_or_default().into();
            item.current = row.space == shell.selected && row.pane == on_screen;
            item.section = place.clone();
            item.group = group;
            item.level = row.level;
            item.state = row.state;
            item.icon = Some(brand(row.pane, app.unwrap_or_default()));
            item.also = [
                app.unwrap_or_default(),
                report.message.as_str(),
                row.place.as_str(),
            ]
            .into_iter()
            .filter(|text| !text.is_empty())
            .map(String::from)
            .collect();
            items.push(item)
        }
    }
    items
}

/// The waiting agent after `focused` among `agents`, blocked before done, wrapping to the first; `None` when no agent
/// waits.
pub fn next_waiting(agents: &[Item], focused: i64) -> Option<i64> {
    let mut waiting_first: Vec<&Item> = agents.iter().collect();
    waiting_first.sort_by_key(|item| sidebar::rank(item.state));
    let panes: Vec<i64> = waiting_first
        .into_iter()
        .filter(|item| waiting(item.state))
        .filter_map(|item| match item.target {
            Target::Pane(pane) => Some(pane),
            _ => None,
        })
        .collect();
    let at = panes.iter().position(|&pane| pane == focused);
    let next = at.map_or(0, |at| (at + 1) % panes.len());
    panes.get(next).copied()
}

/// An open palette's rows, the ones its query keeps and the one the keyboard is on.
pub struct Session {
    kind: Kind,
    items: Vec<Item>,
    shown: Vec<usize>,
    selected: usize,
    query: String,
}

impl Session {
    pub fn new(kind: Kind, items: Vec<Item>) -> Self {
        let mut session = Self {
            kind,
            items,
            shown: vec![],
            selected: 0,
            query: String::new(),
        };
        session.filter("");
        session
    }
    pub fn filter(&mut self, query: &str) {
        let matched = rank(&self.items, query);
        self.shown = matched.clone();
        match self.kind {
            Kind::Agents => {
                self.shown = with_ancestors(&self.items, &matched);
            }
            Kind::Workspaces => {
                let items = &self.items;
                let group_start = |at: &usize| {
                    let item = &items[*at];
                    items.iter().position(|other| other.section == item.section)
                };
                self.shown.sort_by_key(group_start)
            }
            Kind::Commands => {}
        }
        self.query = query.into();
        self.selected = if self.filtering() {
            let first_match = self.shown.iter().position(|at| matched.contains(at));
            first_match.unwrap_or(0)
        } else {
            self.first_choice()
        }
    }
    // An unfiltered agent picker starts on the first agent waiting elsewhere than on screen, blocked before done.
    fn first_choice(&self) -> usize {
        if self.kind != Kind::Agents || self.filtering() {
            return 0;
        }
        let elsewhere = |at: &usize| !self.items[self.shown[*at]].current;
        let waiting_at = |rank: u8| {
            (0..self.shown.len())
                .filter(elsewhere)
                .find(|&at| sidebar::rank(self.items[self.shown[at]].state) == rank)
        };
        waiting_at(0)
            .or_else(|| waiting_at(1))
            .or_else(|| (0..self.shown.len()).find(elsewhere))
            .unwrap_or(0)
    }
    /// Moves the selection by `delta` rows, stopping at either end.
    pub fn step(&mut self, delta: i32) {
        let last = self.shown.len().saturating_sub(1) as i64;
        self.selected = (self.selected as i64 + i64::from(delta)).clamp(0, last) as usize
    }
    pub fn chosen(&self) -> Option<&Item> {
        self.items.get(*self.shown.get(self.selected)?)
    }
    fn filtering(&self) -> bool {
        !self.query.trim().is_empty()
    }
    /// The heading above the `at`th shown row: its section where the group changes. A query hides a command's.
    pub fn heading(&self, at: usize) -> Option<&str> {
        let item = &self.items[self.shown[at]];
        let previous = at
            .checked_sub(1)
            .map(|before| &self.items[self.shown[before]]);
        let starts = previous.is_none_or(|p| (&p.section, p.group) != (&item.section, item.group));
        let grouped = !self.filtering() || self.kind != Kind::Commands;
        (grouped && !item.section.is_empty() && starts).then_some(item.section.as_str())
    }
    /// The words in a row's detail column: a command's section while a query hides its heading.
    pub fn detail<'a>(&self, item: &'a Item) -> &'a str {
        let named = self.filtering() && self.kind == Kind::Commands;
        if named { &item.section } else { "" }
    }
}

/// The card and the layer that holds it over the window's other content.
pub struct Palette {
    pub layer: gtk4::Box,
    card: gtk4::Box,
    entry: gtk4::Entry,
    scroller: gtk4::ScrolledWindow,
    list: gtk4::Box,
    empty: gtk4::Label,
    footer: gtk4::Box,
    rows: RefCell<Vec<gtk4::Button>>,
    session: RefCell<Option<Session>>,
    pointer: std::cell::Cell<Option<(f64, f64)>>,
    rest: std::cell::Cell<Rest>,
}

// Where the pointer must move off before it selects a row again: `PointerRest` on the Mac, set by each key and open.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
enum Rest {
    #[default]
    Free,
    Unplaced,
    At(f64, f64),
}

/// The card's frame in an area `width` by `height`, as `(x, y, width, tallest)`: centered across at the palette's
/// width or the fill fraction, its top where a full card would center, and its bottom no nearer the area's edge than
/// its top's least margin, as `ModalShell` pins a palette on the Mac.
pub fn frame(width: i32, height: i32) -> (i32, i32, i32, i32) {
    let card = Modal::PALETTE.min((f64::from(width) * FILL_FRACTION) as i32);
    let margin = f64::from(height) * (1. - FILL_FRACTION) / 2.;
    let top = (f64::from(height - FULL_HEIGHT) / 2.).max(margin);
    let tallest = f64::from(height) - margin - top;
    (
        (width - card) / 2,
        top.round() as i32,
        card,
        tallest.round() as i32,
    )
}

impl Palette {
    pub fn new() -> Self {
        let layer = gtk4::Box::new(gtk4::Orientation::Vertical, 0);
        layer.set_visible(false);
        let card = gtk4::Box::new(gtk4::Orientation::Vertical, 0);
        card.add_css_class("palette");
        card.set_visible(false);
        let search = gtk4::Box::new(gtk4::Orientation::Horizontal, Spacing::S8);
        search.add_css_class("search");
        search.append(&gtk4::Image::from_icon_name("zen-search-symbolic"));
        let entry = gtk4::Entry::new();
        entry.set_hexpand(true);
        search.append(&entry);
        card.append(&search);
        let list = gtk4::Box::new(gtk4::Orientation::Vertical, 0);
        for set in [
            gtk4::Box::set_margin_top,
            gtk4::Box::set_margin_bottom,
            gtk4::Box::set_margin_start,
            gtk4::Box::set_margin_end,
        ] {
            set(&list, LIST_INSET)
        }
        let scroller = gtk4::ScrolledWindow::builder()
            .child(&list)
            .hscrollbar_policy(gtk4::PolicyType::Never)
            .propagate_natural_height(true)
            .max_content_height(MAX_LIST_HEIGHT)
            .build();
        card.append(&scroller);
        let empty = gtk4::Label::new(None);
        empty.add_css_class("empty");
        empty.set_height_request(EMPTY_LIST_HEIGHT);
        empty.set_yalign(0.);
        empty.set_wrap(true);
        empty.set_justify(gtk4::Justification::Center);
        card.append(&empty);
        let footer = gtk4::Box::new(gtk4::Orientation::Horizontal, Spacing::S16);
        footer.add_css_class("hints");
        footer.set_halign(gtk4::Align::End);
        let bar = gtk4::Box::new(gtk4::Orientation::Horizontal, 0);
        bar.add_css_class("footer");
        bar.append(&footer);
        footer.set_hexpand(true);
        card.append(&bar);
        Self {
            layer,
            card,
            entry,
            scroller,
            list,
            empty,
            footer,
            rows: RefCell::default(),
            session: RefCell::default(),
            pointer: std::cell::Cell::default(),
            rest: std::cell::Cell::default(),
        }
    }
    /// Puts the backdrop over `frame`'s float area, the window's width inside its gutters by `canvas`'s height, and
    /// the card in it, placed again at each allocation.
    // The backdrop covers the whole window, wider than the Mac's float area, so a click on the tab bar closes the palette instead of changing the tab under it.
    pub fn mount(&self, frame: &gtk4::Overlay, canvas: &gtk4::Stack) {
        frame.add_overlay(&self.layer);
        frame.add_overlay(&self.card);
        let (layer, card, canvas) = (
            self.layer.downgrade(),
            self.card.downgrade(),
            canvas.downgrade(),
        );
        frame.connect_get_child_position(move |frame, child| {
            let is = |weak: &glib::WeakRef<gtk4::Box>| weak.upgrade().is_some_and(|w| w == *child);
            if !is(&layer) && !is(&card) {
                return None;
            }
            let bounds = canvas.upgrade()?.compute_bounds(frame)?;
            let gutter = WindowMetrics::WINDOW_GUTTER;
            let (top, height) = (bounds.y() as i32, bounds.height() as i32);
            let width = frame.width() - 2 * gutter;
            if is(&layer) {
                return Some(gdk::Rectangle::new(0, 0, frame.width(), frame.height()));
            }
            let (x, y, card, tallest) = super::palette::frame(width, height);
            let natural = child.measure(gtk4::Orientation::Vertical, card).1;
            Some(gdk::Rectangle::new(
                gutter + x,
                top + y,
                card,
                natural.min(tallest),
            ))
        });
    }
    pub fn kind(&self) -> Option<Kind> {
        self.session.borrow().as_ref().map(|s| s.kind)
    }
    pub fn rows(&self) -> Vec<gtk4::Button> {
        self.rows.borrow().clone()
    }
    pub fn entry(&self) -> &gtk4::Entry {
        &self.entry
    }
    pub fn chosen(&self) -> Option<Item> {
        self.session.borrow().as_ref()?.chosen().cloned()
    }
    fn render(&self, ui: &Rc<Window>) {
        let session = self.session.borrow();
        let Some(session) = session.as_ref() else {
            return;
        };
        while let Some(child) = self.list.first_child() {
            self.list.remove(&child)
        }
        let mut rows = self.rows.borrow_mut();
        rows.clear();
        for (at, &index) in session.shown.iter().enumerate() {
            if let Some(heading) = session.heading(at) {
                let label = gtk4::Label::new(Some(heading));
                label.add_css_class("heading");
                label.set_ellipsize(gtk4::pango::EllipsizeMode::End);
                if at > 0 {
                    label.add_css_class("later")
                }
                label.set_xalign(0.);
                label.set_yalign(1.);
                self.list.append(&label)
            }
            let item = &session.items[index];
            let row = row(ui, item, session.detail(item), at);
            if at == session.selected {
                row.add_css_class("selected")
            }
            self.list.append(&row);
            rows.push(row)
        }
        self.scroller.set_visible(!rows.is_empty());
        self.empty.set_visible(rows.is_empty());
        self.empty.set_text(session.kind.empty(&session.query));
        drop(rows);
        self.show_hints(session);
        self.reveal_selected()
    }
    fn select(&self, selected: usize, reveal: bool) {
        for (at, row) in self.rows.borrow().iter().enumerate() {
            if at == selected {
                row.add_css_class("selected")
            } else {
                row.remove_css_class("selected")
            }
        }
        if let Some(session) = self.session.borrow().as_ref() {
            self.show_hints(session)
        }
        if reveal {
            self.reveal_selected()
        }
    }
    fn show_hints(&self, session: &Session) {
        window::clear(&self.footer);
        for (label, keys) in hints(session) {
            let pair = gtk4::Box::new(gtk4::Orientation::Horizontal, Spacing::S6);
            let words = gtk4::Label::new(Some(label));
            words.add_css_class("hint");
            words.set_ellipsize(gtk4::pango::EllipsizeMode::End);
            pair.append(&words);
            pair.append(&keycap::keycap(&keys));
            self.footer.append(&pair)
        }
    }
    fn reveal_selected(&self) {
        let selected = self.session.borrow().as_ref().map_or(0, |s| s.selected);
        let Some(row) = self.rows.borrow().get(selected).cloned() else {
            return;
        };
        let scroller = self.scroller.clone();
        let list = self.list.clone();
        row.add_tick_callback(move |row, _| {
            let Some(bounds) = row.compute_bounds(&list).filter(|b| b.height() > 0.) else {
                return glib::ControlFlow::Continue;
            };
            let adjustment = scroller.vadjustment();
            let top = f64::from(bounds.y());
            let bottom = f64::from(bounds.y() + bounds.height()) + f64::from(2 * LIST_INSET);
            let page = adjustment.page_size();
            if top < adjustment.value() {
                adjustment.set_value(top)
            } else if bottom > adjustment.value() + page {
                adjustment.set_value(bottom - page)
            }
            glib::ControlFlow::Break
        });
    }
}

/// The footer's hints for `session`'s selected row, as label and keys; none when no row is selected.
pub fn hints(session: &Session) -> Vec<(&'static str, KeyChord)> {
    let enter = KeyChord::pressed(Modifiers::default(), "enter");
    session
        .chosen()
        .and(enter)
        .map(|enter| vec![(session.kind.return_action(), enter)])
        .unwrap_or_default()
}

// `SelectableRowView`'s detail column on the Mac: it ends past this and yields to the title first.
const DETAIL_WIDTH: i32 = 220;

fn row(ui: &Rc<Window>, item: &Item, detail: &str, at: usize) -> gtk4::Button {
    let content = gtk4::Box::new(gtk4::Orientation::Horizontal, 0);
    if let Some(icon) = item.icon {
        let badge = chip::new(IconBadgeSize::Small);
        chip::show(&badge, IconBadgeSize::Small, icon);
        badge.set_margin_end(Spacing::S6);
        content.append(&badge)
    }
    let line = gtk4::Box::new(gtk4::Orientation::Horizontal, Spacing::S6);
    line.set_valign(gtk4::Align::Center);
    line.set_baseline_child(0);
    content.set_margin_start(NEST_STEP * item.level.min(sidebar::MAX_INDENT_LEVEL) as i32);
    let title = gtk4::Label::new(Some(&item.title));
    if item.level > 0 {
        title.add_css_class("nested")
    }
    title.set_xalign(0.);
    title.set_ellipsize(gtk4::pango::EllipsizeMode::End);
    title.set_valign(gtk4::Align::Center);
    line.append(&title);
    let suffix = item.suffix();
    if !suffix.is_empty() {
        let label = gtk4::Label::new(Some(&suffix));
        label.add_css_class("suffix");
        label.set_ellipsize(gtk4::pango::EllipsizeMode::End);
        label.set_valign(gtk4::Align::Baseline);
        line.append(&label);
    }
    content.append(&line);
    let spacer = gtk4::Box::new(gtk4::Orientation::Horizontal, 0);
    spacer.set_hexpand(true);
    content.append(&spacer);
    if !detail.is_empty() {
        let label = gtk4::Label::new(Some(detail));
        label.add_css_class("detail");
        label.set_xalign(1.);
        label.set_ellipsize(gtk4::pango::EllipsizeMode::End);
        label.set_margin_start(Spacing::S8);
        window::fit_width(&label, |_| DETAIL_WIDTH);
        content.append(&label);
    }
    if let Some(chord) = &item.shortcut {
        let cap = keycap::keycap(chord);
        cap.set_margin_start(Spacing::S6);
        content.append(&cap);
    }
    if matches!(item.target, Target::Pane(_)) {
        let (slot, dot) = state_mark::state_mark(ui.spin.clone());
        slot.set_margin_start(Spacing::S6);
        state_mark::show_agent(&dot, item.state);
        content.append(&slot);
    }
    let button = window::button(ui, "", &item.title, move |ui| {
        if let Some(session) = ui.palette.session.borrow_mut().as_mut() {
            session.selected = at
        }
        activate(ui)
    });
    button.set_child(Some(&content));
    button.add_css_class("item");
    if item.shortcut.is_some() {
        button.add_css_class("keyed")
    }
    button.set_focusable(false);
    button.set_has_tooltip(false);
    button
}

/// Wires the card's search field and backdrop to `ui`.
pub fn connect(ui: &Rc<Window>) {
    let weak = Rc::downgrade(ui);
    ui.palette.entry.connect_changed(move |entry| {
        let Some(ui) = weak.upgrade() else { return };
        let filtered = ui
            .palette
            .session
            .borrow_mut()
            .as_mut()
            .map(|s| s.filter(&entry.text()));
        if filtered.is_some() {
            ui.palette.rest_pointer();
            ui.palette.render(&ui)
        }
    });
    let click = gtk4::GestureClick::new();
    let weak = Rc::downgrade(ui);
    click.connect_pressed(move |_, _, _, _| {
        if let Some(ui) = weak.upgrade() {
            close(&ui)
        }
    });
    ui.palette.layer.add_controller(click);
    let motion = gtk4::EventControllerMotion::new();
    let weak = Rc::downgrade(ui);
    motion.connect_motion(move |_, x, y| {
        if let Some(ui) = weak.upgrade() {
            point(&ui, x, y)
        }
    });
    ui.palette.card.add_controller(motion);
}

const POINTER_REST: f64 = Spacing::S4 as f64;

impl Palette {
    fn rest_pointer(&self) {
        let rest = self
            .pointer
            .get()
            .map_or(Rest::Unplaced, |(x, y)| Rest::At(x, y));
        self.rest.set(rest)
    }
}

fn point(ui: &Rc<Window>, x: f64, y: f64) {
    let palette = &ui.palette;
    palette.pointer.set(Some((x, y)));
    match palette.rest.get() {
        Rest::Unplaced => return palette.rest.set(Rest::At(x, y)),
        Rest::At(rx, ry) if (x - rx).hypot(y - ry) <= POINTER_REST => return,
        Rest::At(..) => palette.rest.set(Rest::Free),
        Rest::Free => {}
    }
    let Some(hit) = palette.card.pick(x, y, gtk4::PickFlags::DEFAULT) else {
        return;
    };
    let rows = palette.rows.borrow().clone();
    let Some(at) = rows
        .iter()
        .position(|row| hit == *row || hit.is_ancestor(row))
    else {
        return;
    };
    let moved = {
        let mut session = palette.session.borrow_mut();
        let Some(session) = session.as_mut() else {
            return;
        };
        let moved = session.selected != at;
        session.selected = at;
        moved
    };
    if moved {
        palette.select(at, false)
    }
}

/// Opens the `kind` palette, or closes it when it is the one open. Another open palette gives way to it.
pub fn toggle(ui: &Rc<Window>, kind: Kind) {
    if ui.palette.kind() == Some(kind) {
        return close(ui);
    }
    let items = {
        let shell = ui.shell.borrow();
        let (terminals, attention) = (ui.terminals.borrow(), ui.attention.borrow());
        let names = Names::new(&terminals, &attention);
        match kind {
            Kind::Commands => commands(&shell),
            Kind::Workspaces => workspaces(&shell, &names),
            Kind::Agents => agents(&shell, &names, |pane, app| ui.brand_of(pane, Some(app))),
        }
    };
    let palette = &ui.palette;
    palette.session.replace(Some(Session::new(kind, items)));
    palette.entry.set_placeholder_text(Some(kind.placeholder()));
    palette.entry.set_text("");
    palette.pointer.set(None);
    palette.rest.set(Rest::Unplaced);
    palette.render(ui);
    palette.layer.set_visible(true);
    palette.card.set_visible(true);
    palette.entry.grab_focus();
}

pub fn close(ui: &Rc<Window>) {
    if ui.palette.session.take().is_none() {
        return;
    }
    ui.palette.layer.set_visible(false);
    ui.palette.card.set_visible(false);
    ui.grab()
}

fn activate(ui: &Rc<Window>) {
    let Some(item) = ui.palette.chosen() else {
        return;
    };
    close(ui);
    match item.target {
        Target::Action(action) => ui.run(action),
        Target::Theme(name) => {
            ui.theme(name);
            ui.grab()
        }
        Target::PaneHeaders => {
            let mut shell = ui.shell.borrow_mut();
            shell.config.pane_headers = !shell.config.pane_headers;
            drop(shell);
            ui.refresh()
        }
        Target::Workspace(key) => {
            let mut shell = ui.shell.borrow_mut();
            let found = shell
                .spaces
                .iter()
                .position(|space| space.workspace.key.to_string() == key);
            if let Some(index) = found {
                shell.selected = index;
                drop(shell);
                ui.refresh()
            }
        }
        Target::Pane(pane) => ui.reveal(pane),
    }
}

/// Answers a key for the open palette: Escape closes it, Up, Down, Ctrl+P and Ctrl+N move the selection, Enter
/// runs the selected row, and Tab does nothing, so focus stays in the search field. False when no palette is open or
/// the key is none of these.
pub fn key(ui: &Rc<Window>, key: gdk::Key, flags: gdk::ModifierType) -> bool {
    use gdk::{Key as K, ModifierType as M};
    if ui.palette.kind().is_none() {
        return false;
    }
    ui.palette.rest_pointer();
    let held = flags & (M::CONTROL_MASK | M::SHIFT_MASK | M::ALT_MASK | M::SUPER_MASK);
    let ctrl = held == M::CONTROL_MASK;
    let delta = match key {
        K::Escape => {
            close(ui);
            return true;
        }
        K::Return | K::KP_Enter | K::ISO_Enter => {
            activate(ui);
            return true;
        }
        K::Tab | K::ISO_Left_Tab | K::KP_Tab => return true,
        K::Up | K::KP_Up => -1,
        K::Down | K::KP_Down => 1,
        _ if ctrl && key.to_lower() == K::p => -1,
        _ if ctrl && key.to_lower() == K::n => 1,
        _ => return false,
    };
    let selected = {
        let mut session = ui.palette.session.borrow_mut();
        let Some(session) = session.as_mut() else {
            return false;
        };
        session.step(delta);
        session.selected
    };
    ui.palette.select(selected, true);
    true
}

/// True for an action an open palette lets through: opening, closing or switching a palette.
pub fn passes(action: &KeyAction) -> bool {
    matches!(action, KeyAction::Command(cmd) if Kind::of(*cmd).is_some())
}

/// Shows the waiting agent after the focused pane, blocked before done; does nothing when no agent waits.
pub fn jump_to_waiting(ui: &Rc<Window>) {
    let next = {
        let shell = ui.shell.borrow();
        let (terminals, attention) = (ui.terminals.borrow(), ui.attention.borrow());
        let names = Names::new(&terminals, &attention);
        let agents = agents(&shell, &names, |pane, app| ui.brand_of(pane, Some(app)));
        next_waiting(&agents, shell.page().focus)
    };
    if let Some(pane) = next {
        ui.reveal(pane)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn keys(item: &Item) -> String {
        item.shortcut.as_ref().map_or_else(String::new, chord_label)
    }

    fn shortcut(keymap: &Keymap, action: &KeyAction) -> String {
        keymap
            .chords(action)
            .first()
            .map_or_else(String::new, |chord| chord_label(chord))
    }
    use crate::chrome::{
        attention::{AttentionTracker, Report, Update},
        state::{Effect, Machine, Space},
        terminals::TerminalReports,
    };
    use zenterm_core::{
        commands::LinuxParity,
        keymap::{Platform, RefusedChords, assemble_keymap, default_keymap, parse_keybind},
        layout::{LayoutDocument, Workspace},
        panes::PaneRect,
    };

    fn shell() -> Shell {
        Shell::load(
            LayoutDocument {
                workspaces: vec![],
                core: None,
            },
            "/work".into(),
        )
    }
    fn rect() -> PaneRect {
        PaneRect::new(0., 0., 1200., 900.)
    }
    #[test]
    fn a_query_keeps_every_agent_above_a_helper_past_the_indent_cap() {
        let items: Vec<Item> = ["lead", "scout", "mapper", "indexer", "other"]
            .into_iter()
            .zip([0, 1, 2, 3, 0])
            .map(|(title, level)| Item {
                level,
                ..item(title, &[])
            })
            .collect();
        let mut session = Session::new(Kind::Agents, items);
        session.filter("indexer");
        let mut shown = vec![];
        for _ in 0..5 {
            shown.push(session.chosen().unwrap().title.clone());
            session.step(-1);
        }
        assert_eq!(shown, ["indexer", "mapper", "scout", "lead", "lead"]);
    }

    fn item(title: &str, also: &[&str]) -> Item {
        let mut item = Item::new(title, Target::PaneHeaders);
        item.also = also.iter().map(|s| s.to_string()).collect();
        item
    }
    fn titles(items: &[Item], query: &str) -> Vec<String> {
        let order = rank(items, query);
        order.into_iter().map(|i| items[i].title.clone()).collect()
    }
    fn report(state: AgentState, app: &str, title: &str) -> Update {
        Update::Report(Report {
            state,
            app: app.into(),
            message: String::new(),
            title: title.into(),
        })
    }
    fn workspace(name: &str) -> Workspace {
        Workspace {
            key: glib::uuid_string_random().parse().unwrap(),
            folder: "/work".into(),
            configured: false,
            name: None,
            pinned_name: Some(name.into()),
            worktree: None,
            tabs: vec![],
        }
    }

    #[test]
    fn a_query_ranks_word_starts_and_runs_above_scattered_letters() {
        assert_eq!(score("", "anything"), Some(0));
        assert_eq!(score("xyz", "Split Vertically"), None);
        assert_eq!(score("sv", "Split Vertically"), Some(18));
        assert!(score("split", "Split Vertically") > score("split", "Equalize Split Panes"));
        let items = [
            item("Close Pane", &["Panes"]),
            item("New Tab", &["Tabs"]),
            item("Split Vertically", &["Panes"]),
            item("Next Tab", &["Tabs"]),
        ];
        assert_eq!(
            titles(&items, "  "),
            ["Close Pane", "New Tab", "Split Vertically", "Next Tab"]
        );
        assert_eq!(titles(&items, "nt"), ["New Tab", "Next Tab"]);
        assert_eq!(titles(&items, "pane"), ["Close Pane", "Split Vertically"]);
        assert_eq!(titles(&items, "tabs"), ["New Tab", "Next Tab"]);
        assert_eq!(titles(&items, "zzz"), Vec::<String>::new());
    }

    #[test]
    fn a_shortcut_chip_reads_the_live_keymap() {
        let palette = KeyAction::Command(C::ToggleCommandPalette);
        let defaults = default_keymap(Platform::Linux);
        assert_eq!(shortcut(&defaults, &palette), "Ctrl+Shift+P");
        assert_eq!(shortcut(&defaults, &KeyAction::Command(C::RenameTab)), "F2");
        assert_eq!(
            shortcut(&defaults, &KeyAction::Command(C::NextTab)),
            "Ctrl+Page Down"
        );
        assert_eq!(
            shortcut(&defaults, &KeyAction::Command(C::ToggleRightDrawer)),
            "Ctrl+Shift+\\"
        );
        assert_eq!(
            shortcut(&defaults, &KeyAction::Command(C::ResizeLeft)),
            "Ctrl+Alt+Left"
        );
        let lines = ["toggle_command_palette=super+alt+space", "rename_tab=none"]
            .map(|line| parse_keybind(line, Platform::Linux).unwrap());
        let rebound =
            assemble_keymap(Platform::Linux, &[], &lines, &RefusedChords::default()).keymap;
        assert_eq!(shortcut(&rebound, &palette), "Super+Alt+Space");
        assert_eq!(shortcut(&rebound, &KeyAction::Command(C::RenameTab)), "");
        let mut s = shell();
        s.keymap = rebound;
        let listed = commands(&s);
        let palette_row = listed
            .iter()
            .find(|i| i.title == "Open Agent Picker")
            .unwrap();
        assert_eq!(keys(palette_row), "Ctrl+Shift+O");
        let rename = listed.iter().find(|i| i.title == "Rename Tab").unwrap();
        assert_eq!(rename.shortcut, None);
    }

    #[test]
    fn each_tool_float_has_an_entry_with_its_shortcut_and_its_chip() {
        let mut s = shell();
        let text = "float = title:Lazygit command:lazygit key:ctrl+alt+g icon:git\n\
                    float = title:Top command:btop key:ctrl+alt+t icon:htop";
        let config =
            zenterm_core::config::parse_config(text, None, Platform::Linux, "/home/d").config;
        s.configure(config, zenterm_core::theme::TerminalTheme::zen_ink());
        let items = commands(&s);
        let entry = |title: &str| items.iter().find(|i| i.title == title).unwrap();
        let git = entry("Lazygit");
        assert_eq!(keys(git), "Ctrl+Alt+G");
        assert_eq!(
            git.target,
            Target::Action(KeyAction::ToggleFloat("lazygit".into()))
        );
        assert_eq!(git.section, "Tools");
        assert_eq!(git.icon.map(|b| b.name), Some("Git"));
        assert_eq!(
            entry("Top").icon,
            entry("Scratch").icon,
            "an unknown icon keeps the group's chip"
        );
    }

    #[test]
    fn the_palette_lists_every_shipped_command_and_each_runs_in_the_chrome() {
        let mut s = shell();
        s.dispatch(KeyAction::Command(C::NewTab), rect());
        s.dispatch(KeyAction::Command(C::NewWorkspace), rect());
        let items = commands(&s);
        let mut listed: Vec<R> = items
            .iter()
            .filter_map(|item| match &item.target {
                Target::Action(action) => action.registry_command(),
                _ => None,
            })
            .collect();
        listed.dedup();
        let mut shipped: Vec<R> = R::ALL
            .iter()
            .copied()
            .filter(|c| {
                c.linux_parity() == LinuxParity::Shipped && *c != P(C::ToggleCommandPalette)
            })
            .collect();
        shipped.push(R::ToggleToolFloat);
        for cmd in &shipped {
            assert!(listed.contains(cmd), "{cmd:?} is not listed");
        }
        for cmd in &listed {
            assert!(shipped.contains(cmd), "{cmd:?} is not shipped");
        }
        let numbered: Vec<_> = items
            .iter()
            .filter(|i| i.title.starts_with("Select ") || i.title.starts_with("Show "))
            .map(|i| format!("{}: {}", i.title, keys(i)))
            .collect();
        assert_eq!(
            numbered,
            [
                "Show All Machines: Alt+Shift+0",
                "Select Machine 1: Alt+Shift+1",
                "Select Workspace 1: Alt+1",
                "Select Workspace 2: Alt+2",
                "Select Tab 1: Ctrl+1",
            ]
        );
        for item in &items {
            assert!(
                item.icon.is_some() && !item.section.is_empty(),
                "{}",
                item.title
            );
            let Target::Action(action) = &item.target else {
                continue;
            };
            let effect = shell().dispatch(action.clone(), rect());
            assert!(
                !matches!(effect, Effect::Host(_)),
                "{} runs nothing",
                item.title
            );
        }
        let split = &items[rank(&items, "split vert")[0]];
        assert_eq!(
            split.target,
            Target::Action(KeyAction::Command(C::SplitVertical))
        );
        let mut run = shell();
        let before = run.page().tree.leaf_ids().len();
        let Target::Action(action) = split.target.clone() else {
            unreachable!()
        };
        assert_eq!(run.dispatch(action, rect()), Effect::Render);
        assert_eq!(run.page().tree.leaf_ids().len(), before + 1);
    }

    #[test]
    fn the_workspace_picker_names_each_machine_and_marks_the_current_workspace() {
        let mut s = shell();
        s.rename(true, "Home").unwrap();
        s.dispatch(KeyAction::Command(C::NewTab), rect());
        let peer = Machine {
            id: "desk-id".into(),
            name: "desk".into(),
        };
        s.reconcile(Some(peer), vec![workspace("Api"), workspace("Docs")]);
        let api_pane = *s.spaces[1]
            .pages
            .values()
            .next()
            .unwrap()
            .terminals
            .keys()
            .next()
            .unwrap();
        let mut attention = AttentionTracker::default();
        attention.ingest(api_pane, report(AgentState::Blocked, "claude", ""), false);
        let items = workspaces(&s, &Names::new(&TerminalReports::default(), &attention));
        let rows: Vec<_> = items
            .iter()
            .map(|i| (i.title.as_str(), i.section.as_str(), i.suffix()))
            .collect();
        assert_eq!(
            rows,
            [
                ("Home", "This Machine", "Current".to_string()),
                ("Api", "desk", String::new()),
                ("Docs", "desk", String::new()),
            ]
        );
        let mut session = Session::new(Kind::Workspaces, items.clone());
        let headings: Vec<_> = (0..3).map(|at| session.heading(at)).collect();
        assert_eq!(headings, [Some("This Machine"), Some("desk"), None]);
        assert_eq!(session.detail(&items[0]), "");
        session.filter("o");
        let shown: Vec<_> = (0..session.shown.len())
            .map(|at| (session.heading(at), items[session.shown[at]].title.as_str()))
            .collect();
        assert_eq!(
            shown,
            [(Some("This Machine"), "Home"), (Some("desk"), "Docs")]
        );
        assert_eq!(session.detail(&items[0]), "");
        assert!(
            workspaces(
                &shell(),
                &Names::new(&TerminalReports::default(), &attention)
            )
            .iter()
            .all(|i| i.section == "Workspaces")
        );
        assert_eq!(titles(&items, "desk"), ["Api", "Docs"]);
        assert_eq!(titles(&items, "do"), ["Docs"]);
        let api = Target::Workspace(s.spaces[1].workspace.key.to_string());
        assert_eq!(items[rank(&items, "api")[0]].target, api);
    }

    #[test]
    fn the_agent_picker_shows_display_names_and_the_workspace_picker_the_servers_names() {
        let mut s = shell();
        let peer = Machine {
            id: "air-id".into(),
            name: "air".into(),
        };
        s.reconcile(Some(peer), vec![workspace("Remote")]);
        s.appearances.set_name(Some("air-id"), "Air");
        s.appearances.set_name(None, "Desk");
        let pane = |space: &Space| {
            *space
                .pages
                .values()
                .next()
                .unwrap()
                .terminals
                .keys()
                .next()
                .unwrap()
        };
        let mut attention = AttentionTracker::default();
        for space in &s.spaces {
            attention.ingest(
                pane(space),
                report(AgentState::Working, "claude", "Go"),
                false,
            );
        }
        let places: Vec<_> = agents(
            &s,
            &Names::new(&TerminalReports::default(), &attention),
            |_, app| Brand::of_agent(app),
        )
        .into_iter()
        .map(|i| i.section)
        .collect();
        assert_eq!(places, ["work · Desk", "Remote · Air"]);
        let sections: Vec<_> = workspaces(&s, &Names::new(&TerminalReports::default(), &attention))
            .into_iter()
            .map(|i| i.section)
            .collect();
        assert_eq!(sections, ["This Machine", "air"]);
    }

    #[test]
    fn the_agent_picker_groups_by_place_starts_on_the_waiting_and_cycles_it() {
        let mut s = shell();
        for _ in 0..2 {
            s.dispatch(KeyAction::Command(C::SplitVertical), rect());
        }
        let peer = Machine {
            id: "air-id".into(),
            name: "air".into(),
        };
        s.reconcile(Some(peer), vec![workspace("Remote")]);
        let panes = s.spaces[0].pages.values().next().unwrap().tree.leaf_ids();
        let remote = *s.spaces[1]
            .pages
            .values()
            .next()
            .unwrap()
            .terminals
            .keys()
            .next()
            .unwrap();
        let mut attention = AttentionTracker::default();
        attention.ingest(
            panes[0],
            report(AgentState::Working, "codex", "Refactor"),
            false,
        );
        attention.ingest(panes[1], report(AgentState::Done, "claude", ""), false);
        attention.ingest(
            remote,
            report(AgentState::Blocked, "claude", "Approve"),
            false,
        );
        attention.ingest(panes[2], report(AgentState::Done, "pi", "Seen"), true);
        let items = agents(
            &s,
            &Names::new(&TerminalReports::default(), &attention),
            |_, app| Brand::of_agent(app),
        );
        let rows: Vec<_> = items
            .iter()
            .map(|i| {
                (
                    i.title.as_str(),
                    i.label.as_str(),
                    i.section.as_str(),
                    i.target.clone(),
                )
            })
            .collect();
        assert_eq!(
            rows,
            [
                ("claude", "", "work · This Machine", Target::Pane(panes[1])),
                (
                    "Refactor",
                    "codex",
                    "work · This Machine",
                    Target::Pane(panes[0])
                ),
                ("Seen", "pi", "work · This Machine", Target::Pane(panes[2])),
                ("Approve", "claude", "Remote · air", Target::Pane(remote)),
            ]
        );
        let on_screen: Vec<_> = items.iter().filter(|i| i.current).collect();
        assert_eq!(on_screen.len(), 1);
        assert_eq!(on_screen[0].target, Target::Pane(s.page().focus));
        assert!(on_screen[0].suffix().ends_with("Current"));
        let mut session = Session::new(Kind::Agents, items.clone());
        assert_eq!(
            session.chosen().map(|i| &i.target),
            Some(&Target::Pane(remote))
        );
        assert_eq!(session.heading(0), Some("work · This Machine"));
        assert_eq!(session.heading(3), Some("Remote · air"));
        session.filter("e");
        assert_eq!(session.heading(0), Some("work · This Machine"));
        assert_eq!(session.detail(&items[0]), "");
        assert_eq!(titles(&items, "codex"), ["Refactor"]);
        assert_eq!(titles(&items, "air"), ["Approve"]);
        assert_eq!(next_waiting(&items, panes[0]), Some(remote));
        assert_eq!(next_waiting(&items, remote), Some(panes[1]));
        assert_eq!(next_waiting(&items, panes[1]), Some(remote));
        assert_eq!(next_waiting(&items[1..3], panes[0]), None);
        assert_eq!(next_waiting(&[], panes[0]), None);
        assert!(s.reveal(remote));
        assert_eq!((s.selected, s.page().focus), (1, remote));
    }

    #[test]
    fn an_agent_picker_heads_each_workspace_and_starts_on_a_failed_agent_like_a_blocked_one() {
        let agent = |title: &str, group: usize, state: AgentState| {
            let mut item = item(title, &[]);
            item.section = "api".into();
            item.group = group;
            item.state = state;
            item
        };
        let items = vec![
            agent("Done", 0, AgentState::Done),
            agent("Failed", 1, AgentState::Error),
        ];
        let session = Session::new(Kind::Agents, items);
        assert_eq!(session.chosen().map(|i| i.title.as_str()), Some("Failed"));
        assert_eq!(
            (session.heading(0), session.heading(1)),
            (Some("api"), Some("api"))
        );
    }

    #[test]
    fn the_card_sits_where_the_mac_pins_a_palette() {
        assert_eq!(frame(1584, 952), (512, 275, 560, 639));
        assert_eq!(frame(784, 552), (112, 75, 560, 455));
        assert_eq!(frame(1000, 402), (220, 16, 560, 370));
        assert_eq!(frame(600, 900), (24, 249, 552, 615));
    }

    #[test]
    fn the_footer_names_what_enter_does_to_the_selected_row() {
        let items = vec![item("Split", &[])];
        let hints_for = |kind: Kind, query: &str| {
            let mut session = Session::new(kind, items.clone());
            session.filter(query);
            hints(&session)
                .into_iter()
                .map(|(label, chord)| (label, chord_label(&chord)))
                .collect::<Vec<_>>()
        };
        assert_eq!(
            hints_for(Kind::Commands, ""),
            [("Run", "Enter".to_string())]
        );
        assert_eq!(
            hints_for(Kind::Workspaces, ""),
            [("Switch", "Enter".to_string())]
        );
        assert_eq!(
            hints_for(Kind::Agents, ""),
            [("Focus", "Enter".to_string())]
        );
        assert!(hints_for(Kind::Commands, "zzqxv").is_empty());
    }

    #[test]
    fn the_selection_stops_at_either_end_and_a_new_query_resets_it() {
        let items = vec![item("One", &[]), item("Two", &[]), item("Three", &[])];
        let mut session = Session::new(Kind::Commands, items);
        session.step(-1);
        assert_eq!(session.selected, 0);
        session.step(1);
        session.step(1);
        session.step(1);
        assert_eq!(session.chosen().unwrap().title, "Three");
        session.filter("t");
        assert_eq!((session.selected, session.shown.len()), (0, 2));
        assert_eq!(session.chosen().unwrap().title, "Two");
        session.filter("zzz");
        session.step(1);
        assert!(session.chosen().is_none());
        assert_eq!(Kind::Agents.empty(""), "No agents running");
        assert_eq!(Kind::Agents.empty("x"), "No matching agents");
    }

    #[test]
    fn only_the_palette_chords_reach_past_an_open_palette() {
        for cmd in [
            C::ToggleCommandPalette,
            C::ToggleWorkspacePicker,
            C::ToggleAgentPicker,
        ] {
            assert!(passes(&KeyAction::Command(cmd)));
            assert!(Kind::of(cmd).is_some());
        }
        for action in [
            KeyAction::Command(C::NewTab),
            KeyAction::Command(C::NextWaitingAgent),
            KeyAction::SelectTab(1),
            KeyAction::CopyToClipboard,
        ] {
            assert!(!passes(&action));
        }
    }
}
