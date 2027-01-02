// Which float panes still have an agent above them.

use std::collections::{HashMap, HashSet};

/// What a pane is to the floats below it: the pane that started it, and whether an agent runs in it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Lineage {
    pub parent: Option<i64>,
    pub runs_agent: bool,
}

impl Lineage {
    /// The lineage of two panes under one number. They run an agent while either does, and parents that disagree count
    /// as one, which keeps the floats below.
    pub fn shared_with(self, other: Lineage) -> Lineage {
        Lineage {
            parent: self.parent.filter(|_| self.parent == other.parent),
            runs_agent: self.runs_agent || other.runs_agent || self.parent != other.parent,
        }
    }
}

/// One open pane and its [`Lineage`], as Swift lists them.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct LineagePane {
    pub id: i64,
    pub parent: Option<i64>,
    pub runs_agent: bool,
}

// The panes from `start` up through the parents, until a loop or a pane that isn't open, which the climb still names.
fn climb(
    start: i64,
    pane: impl Fn(i64) -> Option<Lineage>,
) -> impl Iterator<Item = (i64, Option<Lineage>)> {
    let mut seen = HashSet::new();
    let mut next = Some(start);
    std::iter::from_fn(move || {
        let current = next.take().filter(|&current| seen.insert(current))?;
        let found = pane(current);
        next = found.and_then(|found| found.parent);
        Some((current, found))
    })
}

/// The first pane at or above `start` that runs an agent.
pub fn agent_pane(start: i64, pane: impl Fn(i64) -> Option<Lineage>) -> Option<i64> {
    climb(start, pane).find_map(|(id, found)| found.filter(|found| found.runs_agent).map(|_| id))
}

/// The `floats`, each a pane and its parent, with no agent at or above their parent. With `exited`, only those whose
/// climb passes that pane, whose agent just left.
pub fn floats_outliving_agents(
    floats: &[(i64, Option<i64>)],
    exited: Option<i64>,
    pane: impl Fn(i64) -> Option<Lineage>,
) -> Vec<i64> {
    let passes = |parent, target| climb(parent, &pane).any(|(id, _)| id == target);
    let orphaned = |&parent: &i64| {
        agent_pane(parent, &pane).is_none() && exited.is_none_or(|exited| passes(parent, exited))
    };
    floats
        .iter()
        .filter(|(_, parent)| parent.as_ref().is_some_and(orphaned))
        .map(|&(id, _)| id)
        .collect()
}

/// The `floats` that closing the panes `closing` leaves with no agent above: their climb reaches a closing pane with
/// no agent on the way.
pub fn floats_losing_agents(
    floats: &[(i64, Option<i64>)],
    closing: &HashSet<i64>,
    pane: impl Fn(i64) -> Option<Lineage>,
) -> Vec<i64> {
    let losing = |&parent: &i64| {
        climb(parent, &pane)
            .find(|(id, found)| closing.contains(id) || found.is_some_and(|found| found.runs_agent))
            .is_some_and(|(id, _)| closing.contains(&id))
    };
    floats
        .iter()
        .filter(|(_, parent)| parent.as_ref().is_some_and(losing))
        .map(|&(id, _)| id)
        .collect()
}

fn listed(panes: &[LineagePane]) -> HashMap<i64, Lineage> {
    let mut open = HashMap::new();
    for pane in panes {
        open.entry(pane.id).or_insert(Lineage {
            parent: pane.parent,
            runs_agent: pane.runs_agent,
        });
    }
    open
}

fn with_parents(floats: Vec<i64>, open: &HashMap<i64, Lineage>) -> Vec<(i64, Option<i64>)> {
    let parent = |float| open.get(&float).and_then(|found| found.parent);
    floats
        .into_iter()
        .map(|float| (float, parent(float)))
        .collect()
}

/// [`agent_pane`] for Swift, over every open pane.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn agent_at_or_above(pane: i64, panes: Vec<LineagePane>) -> Option<i64> {
    let open = listed(&panes);
    agent_pane(pane, |id| open.get(&id).copied())
}

/// [`floats_outliving_agents`] for Swift, over every open pane.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn floats_outliving_exited_agents(floats: Vec<i64>, panes: Vec<LineagePane>) -> Vec<i64> {
    let open = listed(&panes);
    let floats = with_parents(floats, &open);
    floats_outliving_agents(&floats, None, |id| open.get(&id).copied())
}

/// [`floats_losing_agents`] for Swift, over every open pane.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn floats_losing_closed_agents(
    floats: Vec<i64>,
    closing: Vec<i64>,
    panes: Vec<LineagePane>,
) -> Vec<i64> {
    let open = listed(&panes);
    let floats = with_parents(floats, &open);
    floats_losing_agents(&floats, &closing.into_iter().collect(), |id| {
        open.get(&id).copied()
    })
}
