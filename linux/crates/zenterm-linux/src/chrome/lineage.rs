// Which float panes still have an agent above them, as the Mac's `AgentLineage` decides.

use std::collections::HashSet;

/// The panes an agent runs in, as the Mac's `AgentRoster` keeps them: an agent joins with its first report and leaves
/// only when its program leaves the front, never when it clears its status.
#[derive(Clone, Debug, Default)]
pub struct LiveAgents(HashSet<i64>);

impl LiveAgents {
    pub fn reported(&mut self, pane: i64) {
        self.0.insert(pane);
    }
    /// Answers whether an agent ran in `pane`, whose program left the front.
    pub fn exited(&mut self, pane: i64) -> bool {
        self.0.remove(&pane)
    }
    pub fn runs(&self, pane: i64) -> bool {
        self.0.contains(&pane)
    }
}

/// One open pane as the lineage reads it: the token of the pane that started it, and whether an agent runs in it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Lineage {
    pub parent: Option<i64>,
    pub runs_agent: bool,
}

impl Lineage {
    // Two panes on one key: an agent runs there while either runs one, and parents that disagree leave the climb
    // unknown, so it counts as an agent and keeps the floats below it.
    pub fn shared_with(self, other: Lineage) -> Lineage {
        Lineage {
            parent: self.parent.filter(|_| self.parent == other.parent),
            runs_agent: self.runs_agent || other.runs_agent || self.parent != other.parent,
        }
    }
}

/// The first pane at or above `token` that runs an agent, climbing through every open pane.
pub fn agent_pane(token: i64, pane: impl Fn(i64) -> Option<Lineage>) -> Option<i64> {
    let mut seen = HashSet::new();
    let mut next = Some(token);
    while let Some(current) = next {
        if !seen.insert(current) {
            return None;
        }
        let found = pane(current)?;
        if found.runs_agent {
            return Some(current);
        }
        next = found.parent;
    }
    None
}

// Whether the climb from `token` through its parents passes pane `target`.
fn climbs_to(token: i64, target: i64, pane: impl Fn(i64) -> Option<Lineage>) -> bool {
    let mut seen = HashSet::new();
    let mut next = Some(token);
    while let Some(current) = next.filter(|current| seen.insert(*current)) {
        if current == target {
            return true;
        }
        next = pane(current).and_then(|found| found.parent);
    }
    false
}

/// The floats, each a token and its parent's, that the agent in pane `ended` exiting leaves with no agent at or above
/// their parent: their climb passes `ended`.
pub fn floats_outliving_agent(
    floats: &[(i64, Option<i64>)],
    ended: i64,
    pane: impl Fn(i64) -> Option<Lineage>,
) -> Vec<i64> {
    let orphaned =
        |parent: i64| agent_pane(parent, &pane).is_none() && climbs_to(parent, ended, &pane);
    floats
        .iter()
        .filter(|(_, parent)| parent.is_some_and(orphaned))
        .map(|&(token, _)| token)
        .collect()
}

/// The floats that closing the panes `closing` leaves with no agent above: their climb reaches a closing pane,
/// and no agent sits below it.
pub fn floats_losing_agents(
    floats: &[(i64, Option<i64>)],
    closing: &HashSet<i64>,
    pane: impl Fn(i64) -> Option<Lineage>,
) -> Vec<i64> {
    let losing = |parent: i64| {
        let reaches = std::cell::Cell::new(false);
        let agent = agent_pane(parent, |token| {
            if closing.contains(&token) {
                reaches.set(true);
                return None;
            }
            pane(token)
        });
        reaches.get() && agent.is_none()
    };
    floats
        .iter()
        .filter(|(_, parent)| parent.is_some_and(losing))
        .map(|&(token, _)| token)
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashMap;

    fn panes(list: &[(i64, Option<i64>, bool)]) -> HashMap<i64, Lineage> {
        list.iter()
            .map(|&(token, parent, runs_agent)| (token, Lineage { parent, runs_agent }))
            .collect()
    }

    #[test]
    fn the_agent_above_a_pane_is_found_through_shells_and_loops_end() {
        let open = panes(&[(1, None, true), (2, Some(1), false), (3, Some(2), false)]);
        assert_eq!(agent_pane(3, |t| open.get(&t).copied()), Some(1));
        let looped = panes(&[(4, Some(5), false), (5, Some(4), false)]);
        assert_eq!(agent_pane(4, |t| looped.get(&t).copied()), None);
        assert_eq!(agent_pane(9, |t| open.get(&t).copied()), None);
    }

    #[test]
    fn an_agent_exiting_closes_only_the_floats_under_it_with_no_agent_left_above() {
        let mut open = panes(&[(1, None, true), (2, Some(1), false), (3, None, false)]);
        let floats = [(10, Some(2)), (11, Some(1)), (12, None), (13, Some(3))];
        let outliving = |open: &HashMap<i64, Lineage>| {
            floats_outliving_agent(&floats, 1, |t| open.get(&t).copied())
        };
        assert!(outliving(&open).is_empty());
        open.get_mut(&1).unwrap().runs_agent = false;
        assert_eq!(outliving(&open), [10, 11]);
        let above = panes(&[(0, None, true), (1, Some(0), false), (2, Some(1), false)]);
        let kept = floats_outliving_agent(&floats, 1, |t| above.get(&t).copied());
        assert!(kept.is_empty());
    }

    #[test]
    fn closing_the_last_agent_above_a_float_closes_it_even_under_a_pane_that_stays() {
        let open = panes(&[(1, None, true), (2, Some(1), false), (3, None, true)]);
        let floats = [(10, Some(2)), (11, Some(3))];
        let closing = HashSet::from([1]);
        let losing = floats_losing_agents(&floats, &closing, |t| open.get(&t).copied());
        assert_eq!(losing, [10]);
        let nested = panes(&[(1, None, true), (2, Some(1), true)]);
        let kept = floats_losing_agents(&[(10, Some(2))], &closing, |t| nested.get(&t).copied());
        assert!(kept.is_empty());
    }
}
