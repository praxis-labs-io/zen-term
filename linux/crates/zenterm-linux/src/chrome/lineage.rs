// Which float panes still have an agent above them, as the Mac's `AgentLineage` decides.

use std::collections::HashSet;

/// One open pane as the lineage reads it: the token of the pane that started it, and whether an agent runs in it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Lineage {
    pub parent: Option<i64>,
    pub runs_agent: bool,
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

/// The floats, each a token and its parent's, that no agent runs at or above any more.
pub fn floats_outliving_agents(
    floats: &[(i64, Option<i64>)],
    pane: impl Fn(i64) -> Option<Lineage>,
) -> Vec<i64> {
    let orphaned = |parent: &Option<i64>| parent.is_some_and(|p| agent_pane(p, &pane).is_none());
    floats
        .iter()
        .filter(|(_, parent)| orphaned(parent))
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
    fn a_float_outlives_its_agents_once_none_runs_at_or_above_its_parent() {
        let mut open = panes(&[(1, None, true), (2, Some(1), false)]);
        let floats = [(10, Some(2)), (11, Some(1)), (12, None)];
        assert!(floats_outliving_agents(&floats, |t| open.get(&t).copied()).is_empty());
        open.get_mut(&1).unwrap().runs_agent = false;
        let outliving = floats_outliving_agents(&floats, |t| open.get(&t).copied());
        assert_eq!(outliving, [10, 11]);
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
