// What closing some panes and tabs also closes: their children, floats left with no agent, and emptied tabs and windows.

use super::lineage::{Lineage, floats_losing_agents};
use std::collections::{HashMap, HashSet};

/// A tab, by its window.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct FamilyTab {
    pub window: i64,
    pub tab: i64,
}

/// A window and every tab it holds.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FamilyWindow {
    pub id: i64,
    pub tabs: Vec<i64>,
}

/// Where a pane sits in its tab.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FamilyPlace {
    Tree,
    BottomDrawer,
    RightDrawer,
    Float,
    Scratch,
}

/// An open pane, as a close reads it.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct FamilyPane {
    pub id: i64,
    pub window: i64,
    pub tab: i64,
    pub place: FamilyPlace,
    pub parent: Option<i64>,
    /// Whether it stays open when its parent closes.
    pub outlives_parent: bool,
    pub is_busy: bool,
    /// Whether a person can see it, or would on switching to its tab.
    pub is_visible: bool,
    pub is_page: bool,
    pub runs_agent: bool,
}

impl FamilyPane {
    fn key(&self) -> FamilyTab {
        FamilyTab {
            window: self.window,
            tab: self.tab,
        }
    }

    fn closes_with(&self, closing: &HashSet<i64>) -> bool {
        !self.outlives_parent && self.parent.is_some_and(|parent| closing.contains(&parent))
    }
}

/// What a close takes besides the panes and tabs it names.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct FamilyStakes {
    /// The other panes it closes with a program running.
    pub running: Vec<i64>,
    /// The idle panes a person sees close with their parent or agent.
    pub cascaded: Vec<i64>,
    /// The other tabs it empties.
    pub cascaded_tabs: Vec<FamilyTab>,
    /// Whether no tab is left in the window the close starts in.
    pub closes_owner_window: bool,
    pub other_emptied_windows: Vec<i64>,
}

/// What closing `closing_tabs` and `closing_panes` in the window `owner` takes with it, across every window.
/// The work of `sparing_work_of`, a pane its own parent closes, and of the children under it isn't counted as running.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn family_stakes(
    windows: Vec<FamilyWindow>,
    owner: i64,
    panes: Vec<FamilyPane>,
    closing_tabs: Vec<FamilyTab>,
    closing_panes: Vec<i64>,
    sparing_work_of: Option<i64>,
) -> FamilyStakes {
    let closing_tabs: HashSet<FamilyTab> = closing_tabs.into_iter().collect();
    let in_closing_tabs = panes.iter().filter(|p| closing_tabs.contains(&p.key()));
    let named: HashSet<i64> = closing_panes
        .into_iter()
        .chain(in_closing_tabs.map(|p| p.id))
        .collect();
    let mut closing = named.clone();
    let mut spared: HashSet<i64> = sparing_work_of.into_iter().collect();
    let mut losing_agents = HashSet::new();
    let mut cascaded_tabs: Vec<FamilyTab> = vec![];
    let mut open: HashMap<i64, Lineage> = HashMap::new();
    for pane in &panes {
        open.entry(pane.id).or_insert(Lineage {
            parent: pane.parent,
            runs_agent: pane.runs_agent,
        });
    }
    let floats: Vec<(i64, Option<i64>)> = panes
        .iter()
        .filter(|p| p.place == FamilyPlace::Float && !p.is_page)
        .map(|p| (p.id, p.parent))
        .collect();
    let tab_closes = |key: FamilyTab, closing: &HashSet<i64>| {
        let mut tiled = panes
            .iter()
            .filter(|p| p.key() == key && p.place == FamilyPlace::Tree)
            .peekable();
        closing_tabs.contains(&key)
            || (tiled.peek().is_some() && tiled.all(|p| closing.contains(&p.id)))
    };
    let tabs_of = |window: &FamilyWindow| {
        let id = window.id;
        let tabs = window.tabs.clone();
        tabs.into_iter()
            .map(move |tab| FamilyTab { window: id, tab })
    };

    let mut grew = true;
    while grew {
        grew = false;
        for pane in &panes {
            if !closing.contains(&pane.id) && pane.closes_with(&closing) {
                closing.insert(pane.id);
                grew = true;
            }
        }
        for id in floats_losing_agents(&floats, &closing, |id| open.get(&id).copied()) {
            if closing.insert(id) {
                losing_agents.insert(id);
                grew = true;
            }
        }
        for key in windows.iter().flat_map(tabs_of) {
            if !closing_tabs.contains(&key)
                && !cascaded_tabs.contains(&key)
                && tab_closes(key, &closing)
            {
                cascaded_tabs.push(key);
                closing.extend(panes.iter().filter(|p| p.key() == key).map(|p| p.id));
                grew = true;
            }
        }
        for pane in &panes {
            if closing.contains(&pane.id) && !spared.contains(&pane.id) && pane.closes_with(&spared)
            {
                spared.insert(pane.id);
                grew = true;
            }
        }
    }

    let added = || {
        panes
            .iter()
            .filter(|p| closing.contains(&p.id) && !named.contains(&p.id))
    };
    let empties = |window: &FamilyWindow| {
        !window.tabs.is_empty() && tabs_of(window).all(|key| tab_closes(key, &closing))
    };
    let emptied: Vec<i64> = windows
        .iter()
        .filter(|w| empties(w))
        .map(|w| w.id)
        .collect();
    FamilyStakes {
        running: added()
            .filter(|p| p.is_busy && !spared.contains(&p.id))
            .map(|p| p.id)
            .collect(),
        cascaded: added()
            .filter(|p| p.closes_with(&closing) || losing_agents.contains(&p.id))
            .filter(|p| p.is_visible && !p.is_busy)
            .map(|p| p.id)
            .collect(),
        closes_owner_window: emptied.contains(&owner),
        other_emptied_windows: emptied.into_iter().filter(|&id| id != owner).collect(),
        cascaded_tabs,
    }
}
