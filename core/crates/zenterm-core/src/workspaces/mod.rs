//! The order of machines and workspaces, worked out from the list each time.

#[cfg(test)]
mod tests;

use crate::layout::merge::normalize_posix_path;
use std::collections::{HashMap, HashSet};

/// An open workspace, in the order its window lists them.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ListedWorkspace {
    pub id: i64,
    /// Its machine's id. `None` is this computer.
    pub machine: Option<String>,
    pub folder: String,
    pub configured: bool,
    /// The folder of the workspace a worktree comes from.
    pub worktree_of: Option<String>,
}

impl ListedWorkspace {
    fn group_folder(&self) -> Option<String> {
        group_folder(self.worktree_of.as_deref(), self.configured, &self.folder)
    }

    fn is_worktree(&self) -> bool {
        self.worktree_of.is_some()
    }
}

/// A row of a machine's section.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum WorkspaceEntry {
    Workspace {
        id: i64,
    },
    Worktree {
        id: i64,
    },
    /// The closed workspace that the worktrees under it come from. `worktree` is the first of them.
    Ghost {
        worktree: i64,
    },
}

impl WorkspaceEntry {
    /// The open workspace it lists. `None` for a ghost.
    pub fn id(&self) -> Option<i64> {
        match self {
            Self::Workspace { id } | Self::Worktree { id } => Some(*id),
            Self::Ghost { .. } => None,
        }
    }
}

/// The row a person moves.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum WorkspaceRow {
    Open {
        id: i64,
    },
    /// A closed workspace's row, which stands for the worktrees under it.
    Ghost {
        folder: String,
        machine: Option<String>,
    },
}

/// One machine's rows.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MachineSection {
    /// Its id. `None` is this computer.
    pub machine: Option<String>,
    pub entries: Vec<WorkspaceEntry>,
}

/// Every machine's section, this computer's first.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct WorkspaceOrder {
    pub sections: Vec<MachineSection>,
}

/// Orders `workspaces` by machine: this computer, then `machines`, then one only a workspace or a newer app's layout
/// names. In a section a folder's workspace and its worktrees stay together, where the first of them is listed.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn workspace_order(
    workspaces: &[ListedWorkspace],
    machines: &[String],
    newer_layout: &[String],
) -> WorkspaceOrder {
    let mut newer = newer_layout.to_vec();
    newer.sort();
    let named = workspaces.iter().filter_map(|w| w.machine.clone());
    let mut ids = vec![None];
    for id in machines.iter().cloned().chain(named).chain(newer) {
        if !ids.contains(&Some(id.clone())) {
            ids.push(Some(id))
        }
    }
    let sections = ids.into_iter().map(|machine| MachineSection {
        entries: entries(workspaces, machine.as_deref()),
        machine,
    });
    WorkspaceOrder {
        sections: sections.collect(),
    }
}

#[cfg_attr(feature = "ffi", uniffi::export)]
impl WorkspaceOrder {
    /// The open workspaces from top to bottom, without those on the `skipping` machines.
    pub fn navigable(&self, skipping: &[Option<String>]) -> Vec<i64> {
        let shown = self
            .sections
            .iter()
            .filter(|section| !skipping.contains(&section.machine));
        shown
            .flat_map(|section| &section.entries)
            .filter_map(WorkspaceEntry::id)
            .collect()
    }

    /// The next workspace down from `current`, or up when `delta` is negative, past the end to the other. `None` when
    /// there is no other.
    pub fn stop(&self, current: i64, delta: i64, skipping: &[Option<String>]) -> Option<i64> {
        let all = self.navigable(&[]);
        let start = all.iter().position(|&id| id == current)?;
        let shown = self.navigable(skipping);
        let mut others = [&all[start + 1..], &all[..start]].concat();
        match delta.signum() {
            0 => return None,
            -1 => others.reverse(),
            _ => (),
        }
        others.into_iter().find(|id| shown.contains(id))
    }

    /// The workspace to show once `closing`, which is showing, closes: the one below it on its machine, or above it
    /// at the end. Then the nearest on another machine. `None` when it is the only one.
    pub fn landing(&self, closing: i64, skipping: &[Option<String>]) -> Option<i64> {
        let beside = |peers: &[i64], shows: &dyn Fn(i64) -> bool| {
            let at = peers.iter().position(|&id| id == closing)?;
            let mut below = peers[at + 1..].iter();
            let mut above = peers[..at].iter().rev();
            below
                .find(|&&id| shows(id))
                .or_else(|| above.find(|&&id| shows(id)))
                .copied()
        };
        let shown = self.navigable(skipping);
        let peers = self.sections.iter().find_map(|section| {
            let peers: Vec<i64> = section
                .entries
                .iter()
                .filter_map(WorkspaceEntry::id)
                .collect();
            peers.contains(&closing).then_some(peers)
        })?;
        let all = self.navigable(&[]);
        beside(&peers, &|id| shown.contains(&id))
            .or_else(|| beside(&all, &|id| shown.contains(&id)))
            .or_else(|| beside(&all, &|_| true))
    }
}

/// Where in `workspaces` to insert one that opens: after its folder's block, so the block keeps its place as members
/// close, or at the end.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn workspace_adding(workspace: &ListedWorkspace, workspaces: &[ListedWorkspace]) -> u32 {
    let folder = workspace.group_folder();
    let blocks = machine_blocks(workspaces, workspace.machine.as_deref());
    let block = folder.and_then(|folder| {
        blocks
            .into_iter()
            .find(|block| block[0].group_folder().as_ref() == Some(&folder))
    });
    let last = block.and_then(|block| block.last().map(|w| w.id));
    let at = workspaces.iter().rposition(|w| Some(w.id) == last);
    at.map_or(workspaces.len(), |at| at + 1) as u32
}

/// The open workspace `row` stands for. A ghost stands for the first worktree under it.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn workspace_at(row: &WorkspaceRow, workspaces: &[ListedWorkspace]) -> Option<i64> {
    member(row, workspaces).map(|workspace| workspace.id)
}

/// Whether `row` is an open worktree, which never leaves its block.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn workspace_stays_in_block(row: &WorkspaceRow, workspaces: &[ListedWorkspace]) -> bool {
    matches!(row, WorkspaceRow::Open { .. })
        && member(row, workspaces).is_some_and(ListedWorkspace::is_worktree)
}

/// What `row` moves among: its block's worktrees for a worktree, and its machine's blocks for any other.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn workspace_peers(row: &WorkspaceRow, workspaces: &[ListedWorkspace]) -> Vec<Vec<i64>> {
    let Some(moved) = member(row, workspaces) else {
        return vec![];
    };
    let blocks = machine_blocks(workspaces, moved.machine.as_deref());
    if !workspace_stays_in_block(row, workspaces) {
        let ids = |block: Vec<&ListedWorkspace>| block.into_iter().map(|w| w.id).collect();
        return blocks.into_iter().map(ids).collect();
    }
    let block = blocks
        .into_iter()
        .find(|block| block.iter().any(|w| w.id == moved.id));
    let worktrees = block.into_iter().flatten().filter(|w| w.is_worktree());
    worktrees.map(|w| vec![w.id]).collect()
}

/// The ids of `workspaces` once `row` moves `step` places down among its peers, up when negative, as far as the last
/// of them. `None` when it is already there.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn workspaces_moving(
    row: &WorkspaceRow,
    step: i64,
    workspaces: &[ListedWorkspace],
) -> Option<Vec<i64>> {
    let member = workspace_at(row, workspaces)?;
    let mut peers = workspace_peers(row, workspaces);
    let from = peers.iter().position(|block| block.contains(&member))?;
    let last = (peers.len() - 1) as i64;
    let to = (from as i64).saturating_add(step).clamp(0, last) as usize;
    if to == from {
        return None;
    }
    let moved = peers.remove(from);
    peers.insert(to, moved);
    Some(replacing(&peers.concat(), workspaces))
}

/// The ids of `workspaces` with those `order` names in its order. The rest keep their places.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn workspaces_arranging(workspaces: &[ListedWorkspace], order: &[i64]) -> Vec<i64> {
    let place = |w: &&ListedWorkspace| order.iter().position(|id| *id == w.id);
    let mut named: Vec<&ListedWorkspace> =
        workspaces.iter().filter(|w| place(w).is_some()).collect();
    named.sort_by_key(place);
    let blocks = blocks(&named, |w| w.group_folder(), |w| w.is_worktree());
    let ordered: Vec<i64> = blocks.into_iter().flatten().map(|w| w.id).collect();
    replacing(&ordered, workspaces)
}

/// The machines in the order a person gave them. One that `saved` doesn't name comes last, as `listed` has it.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn machines_arranged(listed: &[String], saved: &[String]) -> Vec<String> {
    let mut arranged = listed.to_vec();
    arranged.sort_by_key(|id| {
        let place = saved.iter().position(|named| named == id);
        place.unwrap_or(saved.len())
    });
    arranged
}

/// The order to save once `id` trades places with the machine `delta` below it. `None` when there is none.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn machines_moving(
    id: &str,
    delta: i64,
    listed: &[String],
    saved: &[String],
) -> Option<Vec<String>> {
    let mut ids = machines_arranged(listed, saved);
    let from = ids.iter().position(|listed| listed == id)?;
    let to = from.checked_add_signed(delta as isize)?;
    if to >= ids.len() {
        return None;
    }
    ids.swap(from, to);
    Some(ids)
}

pub(crate) fn group_folder(
    worktree_of: Option<&str>,
    configured: bool,
    folder: &str,
) -> Option<String> {
    let folder = worktree_of.or(configured.then_some(folder))?;
    Some(normalize_posix_path(folder))
}

// A second workspace at a folder is a block of its own.
pub(crate) fn blocks<T: Clone>(
    items: &[T],
    folder: impl Fn(&T) -> Option<String>,
    is_worktree: impl Fn(&T) -> bool,
) -> Vec<Vec<T>> {
    let mut blocks: Vec<Vec<T>> = Vec::new();
    let mut by_folder: HashMap<String, usize> = HashMap::new();
    let mut led: HashSet<String> = HashSet::new();
    for item in items {
        let Some(folder) = folder(item) else {
            blocks.push(vec![item.clone()]);
            continue;
        };
        if !is_worktree(item) && !led.insert(folder.clone()) {
            blocks.push(vec![item.clone()]);
            continue;
        }
        if let Some(&at) = by_folder.get(&folder) {
            blocks[at].push(item.clone());
        } else {
            by_folder.insert(folder, blocks.len());
            blocks.push(vec![item.clone()]);
        }
    }
    blocks
}

fn machine_blocks<'a>(
    workspaces: &'a [ListedWorkspace],
    machine: Option<&str>,
) -> Vec<Vec<&'a ListedWorkspace>> {
    let here: Vec<&ListedWorkspace> = workspaces
        .iter()
        .filter(|w| w.machine.as_deref() == machine)
        .collect();
    blocks(&here, |w| w.group_folder(), |w| w.is_worktree())
}

fn entries(workspaces: &[ListedWorkspace], machine: Option<&str>) -> Vec<WorkspaceEntry> {
    let mut entries = vec![];
    for block in machine_blocks(workspaces, machine) {
        entries.push(match block.iter().find(|w| !w.is_worktree()) {
            Some(lead) => WorkspaceEntry::Workspace { id: lead.id },
            None => WorkspaceEntry::Ghost {
                worktree: block[0].id,
            },
        });
        let worktrees = block.iter().filter(|w| w.is_worktree());
        entries.extend(worktrees.map(|w| WorkspaceEntry::Worktree { id: w.id }));
    }
    entries
}

fn member<'a>(
    row: &WorkspaceRow,
    workspaces: &'a [ListedWorkspace],
) -> Option<&'a ListedWorkspace> {
    workspaces.iter().find(|w| match row {
        WorkspaceRow::Open { id } => w.id == *id,
        WorkspaceRow::Ghost { folder, machine } => {
            w.machine == *machine && w.group_folder().as_ref() == Some(folder)
        }
    })
}

fn replacing(ordered: &[i64], workspaces: &[ListedWorkspace]) -> Vec<i64> {
    let mut next = ordered.iter();
    let ids = workspaces.iter().map(|w| w.id);
    ids.map(|id| match ordered.contains(&id) {
        true => *next.next().unwrap_or(&id),
        false => id,
    })
    .collect()
}
