use super::*;
use std::collections::{HashMap, HashSet};

fn panes(list: &[(i64, Option<i64>, bool)]) -> HashMap<i64, Lineage> {
    list.iter()
        .map(|&(id, parent, runs_agent)| (id, Lineage { parent, runs_agent }))
        .collect()
}

fn losing(closing: i64, parent: Option<i64>, open: &[(i64, Option<i64>, bool)]) -> bool {
    let open = panes(open);
    let closing = HashSet::from([closing]);
    let lost = floats_losing_agents(&[(3, parent)], &closing, |id| open.get(&id).copied());
    lost == [3]
}

#[test]
fn the_agent_above_a_pane_is_found_through_shells_and_loops_end() {
    let open = panes(&[(1, None, true), (2, Some(1), false), (3, Some(2), false)]);
    assert_eq!(agent_pane(3, |id| open.get(&id).copied()), Some(1));
    let looped = panes(&[(4, Some(5), false), (5, Some(4), false)]);
    assert_eq!(agent_pane(4, |id| looped.get(&id).copied()), None);
    assert_eq!(agent_pane(9, |id| open.get(&id).copied()), None);
}

#[test]
fn a_float_closes_once_the_closed_pane_was_the_last_agent_above_it() {
    let open = [(1, None, true), (2, Some(1), false)];
    assert!(losing(1, Some(2), &open));
    assert!(losing(1, Some(2), &[(2, Some(1), false)]));
    assert!(losing(2, Some(2), &open));
}

#[test]
fn a_float_stays_under_a_live_agent_or_when_the_closed_pane_is_not_above_it() {
    assert!(!losing(1, Some(2), &[(1, None, true), (2, Some(1), true)]));
    let elsewhere = [(1, None, true), (2, Some(1), false), (7, None, true)];
    assert!(!losing(7, Some(2), &elsewhere));
    assert!(!losing(7, Some(2), &[(2, None, false), (7, None, true)]));
    assert!(!losing(1, None, &[(1, None, true)]));
}

#[test]
fn an_agent_exiting_closes_the_floats_with_no_agent_left_above() {
    let floats = [(10, Some(2)), (11, Some(1)), (12, None), (13, Some(3))];
    let orphaned = |open: &[(i64, Option<i64>, bool)], exited| {
        let open = panes(open);
        floats_outliving_agents(&floats, exited, |id| open.get(&id).copied())
    };
    let shells = [(2, Some(1), false), (3, None, false)];
    let with = |first| [&[first][..], &shells].concat();
    assert_eq!(orphaned(&with((1, None, true)), None), [13]);
    assert!(orphaned(&with((1, None, true)), Some(1)).is_empty());
    assert_eq!(orphaned(&with((1, None, false)), None), [10, 11, 13]);
    assert_eq!(orphaned(&with((1, None, false)), Some(1)), [10, 11]);
    let above = [(0, None, true), (1, Some(0), false), (2, Some(1), false)];
    assert!(orphaned(&above, Some(1)).is_empty());
}
