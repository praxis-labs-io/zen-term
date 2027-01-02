// A tab's float panes: panes it owns that show in the float slot Scratch uses, one at a time, instead of the layout.

use crate::chrome::state::{Floated, Ids, Page, Shell, Slot};
use std::collections::{HashMap, HashSet};
use zenterm_core::{
    close_stakes::{Lineage, floats_losing_agents, floats_outliving_agents},
    layout::Terminal,
    panes::{PaneDrop, PaneFloor, PaneRect, PaneSlot},
};

/// Why a float pane cannot become a tiled pane.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DockRefusal {
    NotFloat,
    FocusMode,
    NoRoom,
}

impl DockRefusal {
    /// What the Mac's `FloatDock.Refusal` says for this refusal.
    pub fn message(self) -> String {
        match self {
            Self::NotFloat => "Open a float pane, then dock it.".into(),
            Self::FocusMode => {
                "The tab is in Focus Mode. Exit Focus Mode, then dock the float.".into()
            }
            Self::NoRoom => format!(
                "The tab has no room for another pane. Each pane needs {} pt of width and {} pt of height.",
                PaneFloor::WIDTH,
                PaneFloor::HEIGHT
            ),
        }
    }
}

fn machine_of(space: &crate::chrome::state::Space) -> Option<String> {
    space.machine.as_ref().map(|m| m.id.clone())
}

/// The number a float's `parent` names `terminal` by: its `zen.pane` label as `label` reads it, else its own token.
pub fn lineage_token(terminal: &Terminal, label: impl Fn(&str) -> Option<i64>) -> Option<i64> {
    terminal
        .terminal
        .as_deref()
        .and_then(label)
        .or(terminal.pane)
}

/// The lineage token of the pane that started `terminal`, whose terminal is at `address`: its record's parent, else
/// the `zen.pane` label of the terminal its `zen.parent` label names, as `parent_label` reads it for an address.
pub fn lineage_parent(
    terminal: &Terminal,
    address: Option<&str>,
    parent_label: impl Fn(&str) -> Option<i64>,
) -> Option<i64> {
    let recorded = terminal.record.as_ref().and_then(|record| record.parent);
    recorded.or_else(|| {
        address
            .or(terminal.terminal.as_deref())
            .and_then(parent_label)
    })
}

/// A pane by the machine its workspace runs on, `None` for this server's, and its token there.
pub type TokenOn = (Option<String>, i64);

/// Each pane's lineage key as last known. A pane keeps its key while its terminal's label is missing, as during a
/// machine rename or a snapshot that leaves its terminal out, and loses it only when it leaves the shell.
#[derive(Debug, Default)]
pub struct LineageKeys(HashMap<i64, TokenOn>);

impl LineageKeys {
    /// Takes in the key of each pane in `shell` that has one now, and keeps the last key of a pane that has none.
    pub fn refresh(&mut self, shell: &Shell, label: impl Fn(&str) -> Option<i64>) {
        self.0.extend(shell.lineage_keys(label))
    }

    /// Refreshes, forgets the panes that left `shell`, and returns those panes' keys that no open pane carries.
    pub fn settle(
        &mut self,
        shell: &Shell,
        label: impl Fn(&str) -> Option<i64>,
    ) -> HashSet<TokenOn> {
        self.refresh(shell, label);
        let open: HashSet<i64> = shell
            .spaces
            .iter()
            .flat_map(|space| space.pages.values())
            .flat_map(|page| page.terminals.keys().copied())
            .collect();
        let (kept, left) = std::mem::take(&mut self.0)
            .into_iter()
            .partition(|(id, _)| open.contains(id));
        self.0 = kept;
        let left: HashMap<i64, TokenOn> = left;
        self.uncarried(left.into_values().collect())
    }

    /// The keys of `closing` that no pane carries.
    pub fn uncarried(&self, closing: HashSet<TokenOn>) -> HashSet<TokenOn> {
        closing
            .into_iter()
            .filter(|key| !self.0.values().any(|carried| carried == key))
            .collect()
    }

    /// The key of pane `id`, as last known.
    pub fn get(&self, id: i64) -> Option<&TokenOn> {
        self.0.get(&id)
    }
}

/// What took agents away from the floats under them.
#[derive(Clone, Copy, Debug)]
pub enum Ending<'a> {
    /// The agent in this pane exited, and the pane stays.
    Agent(&'a TokenOn),
    /// These panes closed.
    Closed(&'a HashSet<TokenOn>),
}

// A float pane's token, its parent's token and its pane id.
type FloatAt = (i64, Option<i64>, i64);

impl Page {
    pub fn is_float(&self, id: i64) -> bool {
        self.floats.contains(&Floated::Pane(id))
    }
    /// True for Scratch's pane and the float panes, which show in the float slot's card.
    pub fn in_float_slot(&self, id: i64) -> bool {
        self.slot(id) == Some(Slot::Scratch) || self.is_float(id)
    }
    pub fn float_panes(&self) -> impl Iterator<Item = i64> + '_ {
        self.floats.iter().filter_map(|float| match float {
            Floated::Pane(id) => Some(*id),
            Floated::Page(_) => None,
        })
    }
    /// Adds a hidden float pane at the end of the tab's floats.
    pub fn add_float(&mut self, id: i64, terminal: Terminal) {
        self.terminals.insert(id, terminal);
        self.floats.push(Floated::Pane(id));
    }
    /// Takes float pane `id` out of the tab, and the float slot when it shows there.
    pub fn remove_float(&mut self, id: i64) -> Option<Terminal> {
        if !self.is_float(id) {
            return None;
        }
        self.hide(id);
        self.floats.retain(|float| *float != Floated::Pane(id));
        let terminal = self.terminals.remove(&id);
        if self.focus == id {
            self.focus = self.tree.focused_leaf;
        }
        terminal
    }
    /// Why float pane `id` cannot dock into a canvas of `rect`, or `None` when it can.
    pub fn dock_refusal(&self, id: i64, rect: PaneRect) -> Option<DockRefusal> {
        if !self.is_float(id) || self.terminals[&id].page.is_some() {
            return Some(DockRefusal::NotFloat);
        }
        if self.zoom {
            return Some(DockRefusal::FocusMode);
        }
        let lands = self.tree.drop(id, PaneSlot::RootEnd, rect, self.gap);
        (!matches!(lands, Some(PaneDrop::Lands { .. }))).then_some(DockRefusal::NoRoom)
    }
    // Focus moves to the docked pane only with `focus`.
    pub(super) fn dock(
        &mut self,
        id: i64,
        rect: PaneRect,
        ids: &mut Ids,
        focus: bool,
    ) -> Result<(), DockRefusal> {
        if let Some(refusal) = self.dock_refusal(id, rect) {
            return Err(refusal);
        }
        let tree = self.tree.placing(id, PaneSlot::RootEnd, &mut || ids.next());
        self.tree = tree.ok_or(DockRefusal::NoRoom)?;
        self.hide(id);
        self.floats.retain(|float| *float != Floated::Pane(id));
        self.outlive_parent(id, true);
        if focus {
            self.focus(id)
        }
        Ok(())
    }
    /// Records in the layout whether pane `id`'s terminal stays open when its parent closes.
    pub fn outlive_parent(&mut self, id: i64, outlives: bool) {
        let record = self.terminals.get_mut(&id).and_then(|t| t.record.as_mut());
        if let Some(record) = record {
            record.outlives_parent = outlives
        }
    }
}

impl Shell {
    /// Turns float pane `id` of the tab `tab` into a tiled pane at the end of the root run of a canvas of `rect`, one
    /// that outlives its parent. Focus moves to it only with `focus`.
    pub fn dock(
        &mut self,
        (space, tab): (usize, i64),
        id: i64,
        rect: PaneRect,
        focus: bool,
    ) -> Result<(), DockRefusal> {
        let page = self.spaces[space].pages.get_mut(&tab);
        let page = page.ok_or(DockRefusal::NotFloat)?;
        page.dock(id, rect, &mut self.ids, focus)
    }

    fn lineage_keys(&self, label: impl Fn(&str) -> Option<i64>) -> HashMap<i64, TokenOn> {
        let mut keys = HashMap::new();
        for space in &self.spaces {
            for (&id, terminal) in space.pages.values().flat_map(|page| &page.terminals) {
                if let Some(own) = lineage_token(terminal, &label) {
                    keys.insert(id, (machine_of(space), own));
                }
            }
        }
        keys
    }

    /// The tab and the space holding pane `id`.
    pub fn place_of(&self, id: i64) -> Option<(usize, i64)> {
        self.spaces.iter().enumerate().find_map(|(index, space)| {
            let mut pages = space.pages.iter();
            pages.find_map(|(&tab, page)| page.terminals.contains_key(&id).then_some((index, tab)))
        })
    }

    /// The pane ids of the float panes `ending` leaves with no agent at or above their parent, among those whose climb
    /// passes the panes it names. `runs_agent` says whether an agent runs in a pane, and `parent_label` reads a
    /// terminal's parent as `lineage_parent` does.
    pub fn floats_without_agents(
        &self,
        ending: Ending,
        runs_agent: impl Fn(i64) -> bool,
        keys: &LineageKeys,
        parent_label: impl Fn(&str) -> Option<i64>,
    ) -> Vec<i64> {
        let mut panes: HashMap<TokenOn, Lineage> = HashMap::new();
        let mut floats: HashMap<Option<String>, Vec<FloatAt>> = HashMap::new();
        for space in &self.spaces {
            let machine = space.machine.as_ref().map(|m| m.id.clone());
            for page in space.pages.values() {
                let float_panes: HashSet<i64> = page.float_panes().collect();
                for (&id, terminal) in &page.terminals {
                    let Some(&(_, token)) = keys.get(id) else {
                        continue;
                    };
                    let parent = lineage_parent(terminal, None, &parent_label);
                    let own = Lineage {
                        parent,
                        runs_agent: runs_agent(id),
                    };
                    let shared = panes.get(&(machine.clone(), token)).copied();
                    panes.insert(
                        (machine.clone(), token),
                        shared.map_or(own, |other| other.shared_with(own)),
                    );
                    if float_panes.contains(&id) {
                        floats
                            .entry(machine.clone())
                            .or_default()
                            .push((token, parent, id));
                    }
                }
            }
        }
        let mut gone = vec![];
        for (machine, listed) in floats {
            let pane = |token| panes.get(&(machine.clone(), token)).copied();
            let pairs: Vec<_> = listed.iter().map(|&(t, p, _)| (t, p)).collect();
            let tokens = match ending {
                Ending::Agent((on, ended)) if *on == machine => {
                    floats_outliving_agents(&pairs, Some(*ended), pane)
                }
                Ending::Agent(_) => vec![],
                Ending::Closed(closing) => {
                    let mine = closing.iter().filter(|(m, _)| *m == machine);
                    let closing = mine.map(|&(_, token)| token).collect();
                    floats_losing_agents(&pairs, &closing, pane)
                }
            };
            gone.extend(listed.iter().filter(|f| tokens.contains(&f.0)).map(|f| f.2));
        }
        gone.sort();
        gone
    }

    /// Takes each float pane of `ids` out of its tab, so its terminal ends.
    pub fn close_floats(&mut self, ids: &[i64]) {
        for &id in ids {
            if let Some((space, tab)) = self.place_of(id)
                && let Some(page) = self.spaces[space].pages.get_mut(&tab)
            {
                page.remove_float(id);
            }
        }
    }
}
