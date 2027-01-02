use super::*;
use FamilyPlace::{BottomDrawer, Float, RightDrawer, Tree};

fn pane(tab: i64, id: i64, parent: impl Into<Option<i64>>) -> FamilyPane {
    FamilyPane {
        id,
        window: 1,
        tab,
        place: Tree,
        parent: parent.into(),
        outlives_parent: false,
        is_busy: false,
        is_visible: true,
        is_page: false,
        runs_agent: false,
    }
}

fn busy(pane: FamilyPane) -> FamilyPane {
    FamilyPane {
        is_busy: true,
        ..pane
    }
}

fn hidden(pane: FamilyPane) -> FamilyPane {
    FamilyPane {
        is_visible: false,
        ..pane
    }
}

fn outliving(pane: FamilyPane) -> FamilyPane {
    FamilyPane {
        outlives_parent: true,
        ..pane
    }
}

fn agent(pane: FamilyPane) -> FamilyPane {
    FamilyPane {
        runs_agent: true,
        ..pane
    }
}

fn at(place: FamilyPlace, pane: FamilyPane) -> FamilyPane {
    FamilyPane { place, ..pane }
}

fn key(window: i64, tab: i64) -> FamilyTab {
    FamilyTab { window, tab }
}

// Window 1 with every tab the panes name.
fn one_window(panes: &[FamilyPane]) -> Vec<FamilyWindow> {
    let mut tabs: Vec<i64> = panes.iter().map(|p| p.tab).collect();
    tabs.sort();
    tabs.dedup();
    vec![FamilyWindow { id: 1, tabs }]
}

fn closing(panes: &[FamilyPane], ids: &[i64]) -> FamilyStakes {
    sparing(panes, ids, None)
}

fn sparing(panes: &[FamilyPane], ids: &[i64], spared: Option<i64>) -> FamilyStakes {
    let windows = one_window(panes);
    family_stakes(windows, 1, panes.to_vec(), vec![], ids.to_vec(), spared)
}

fn closing_tab(panes: &[FamilyPane], tab: i64) -> FamilyStakes {
    let windows = one_window(panes);
    family_stakes(windows, 1, panes.to_vec(), vec![key(1, tab)], vec![], None)
}

#[test]
fn an_idle_child_cascades_from_a_split_or_a_drawer() {
    for place in [Tree, RightDrawer] {
        let child = at(place, pane(1, 2, 1));
        let stakes = closing(&[pane(1, 1, None), child, pane(2, 3, None)], &[1]);
        assert_eq!((stakes.running, stakes.cascaded), (vec![], vec![2]));
        assert!(!stakes.closes_owner_window);
    }
}

#[test]
fn an_unrelated_idle_drawer_in_a_closing_tab_does_not_cascade() {
    let drawer = at(BottomDrawer, pane(1, 2, None));
    let stakes = closing(&[pane(1, 1, None), drawer, pane(2, 3, None)], &[1]);
    assert_eq!((stakes.running, stakes.cascaded), (vec![], vec![]));
    assert_eq!(stakes.cascaded_tabs, [key(1, 1)]);
}

#[test]
fn a_child_in_another_tab_cascades_and_closes_its_tab() {
    let stakes = closing_tab(&[pane(1, 1, None), pane(2, 2, 1), pane(3, 3, None)], 1);
    assert_eq!((stakes.running, stakes.cascaded), (vec![], vec![2]));
    assert_eq!(stakes.cascaded_tabs, [key(1, 2)]);
    assert!(!stakes.closes_owner_window);
}

#[test]
fn closing_every_tab_closes_the_window() {
    assert!(closing_tab(&[pane(1, 1, None)], 1).closes_owner_window);
    assert!(closing(&[pane(1, 1, None)], &[1]).closes_owner_window);
    assert!(closing_tab(&[pane(1, 1, None), pane(2, 2, 1)], 1).closes_owner_window);
    assert!(!closing_tab(&[pane(1, 1, None), pane(2, 2, None)], 1).closes_owner_window);
}

#[test]
fn grandchildren_cascade_through_hidden_parents_in_any_order() {
    let panes = [
        pane(1, 1, None),
        hidden(at(Float, pane(1, 2, 1))),
        pane(1, 3, 2),
        pane(2, 4, 3),
        pane(2, 5, None),
    ];
    assert_eq!(closing(&panes, &[1]).cascaded, [3, 4]);
    let panes = [
        pane(1, 1, None),
        at(RightDrawer, pane(1, 4, 3)),
        pane(2, 3, 2),
        pane(2, 2, 1),
        pane(2, 5, None),
    ];
    assert_eq!(closing(&panes, &[1]).cascaded, [4, 3, 2]);
}

#[test]
fn a_child_that_outlives_its_parent_stays_with_its_own_children() {
    let panes = [
        pane(1, 1, None),
        outliving(pane(1, 2, 1)),
        pane(1, 3, 2),
        outliving(at(RightDrawer, pane(1, 6, 1))),
        pane(2, 4, 1),
    ];
    let stakes = closing(&panes, &[1]);
    assert_eq!((stakes.running, stakes.cascaded), (vec![], vec![4]));
    assert_eq!(stakes.cascaded_tabs, [key(1, 2)]);
}

#[test]
fn a_hidden_float_counts_only_while_it_runs_something() {
    let with = |float| closing(&[pane(1, 1, None), float, pane(2, 3, None)], &[1]);
    let float = at(Float, pane(1, 2, 1));
    let idle = with(hidden(float));
    assert_eq!((idle.running, idle.cascaded), (vec![], vec![]));
    let running = with(busy(hidden(float)));
    assert_eq!((running.running, running.cascaded), (vec![2], vec![]));
    let shown = with(float);
    assert_eq!((shown.running, shown.cascaded), (vec![], vec![2]));
}

#[test]
fn a_busy_child_counts_as_running_and_not_as_cascaded() {
    let panes = [
        pane(1, 1, None),
        at(BottomDrawer, pane(1, 2, None)),
        pane(1, 3, 2),
        busy(pane(2, 4, 2)),
        pane(2, 5, None),
    ];
    let stakes = closing(&panes, &[2]);
    assert_eq!((stakes.running, stakes.cascaded), (vec![4], vec![3]));
}

#[test]
fn closing_a_window_empties_the_one_that_holds_its_child() {
    let child = FamilyPane {
        window: 2,
        ..pane(1, 2, 1)
    };
    let windows = [1, 2].map(|id| FamilyWindow { id, tabs: vec![1] }).to_vec();
    let panes = vec![pane(1, 1, None), child];
    let stakes = family_stakes(windows, 1, panes, vec![key(1, 1)], vec![], None);
    assert_eq!((stakes.running, stakes.cascaded), (vec![], vec![2]));
    assert_eq!(stakes.other_emptied_windows, [2]);
}

#[test]
fn a_spared_pane_takes_its_children_work_with_it() {
    let panes = [
        pane(1, 1, None),
        busy(pane(1, 2, 1)),
        busy(pane(2, 3, 2)),
        pane(2, 4, None),
    ];
    assert_eq!(closing(&panes, &[1]).running, [2, 3]);
    assert!(sparing(&panes, &[1], Some(1)).running.is_empty());
}

// An agent in pane 1 started shell 2, which was docked, and float 3 hangs under that shell.
fn docked(float: FamilyPane, above: bool, shell_runs_agent: bool) -> Vec<FamilyPane> {
    let shell = busy(outliving(pane(1, 2, 1)));
    vec![
        FamilyPane {
            runs_agent: above,
            ..pane(1, 9, None)
        },
        agent(pane(1, 1, 9)),
        FamilyPane {
            runs_agent: shell_runs_agent,
            ..shell
        },
        float,
        busy(pane(2, 4, 3)),
        pane(2, 5, None),
    ]
}

#[test]
fn closing_an_agent_counts_the_float_under_its_docked_shell_and_not_the_shell() {
    let float = at(Float, pane(1, 3, 2));
    for above in [false, true] {
        let running = docked(busy(float), above, false);
        assert_eq!(closing(&running, &[1]).running, [3, 4]);
        assert_eq!(
            closing(&docked(float, above, false), &[1]).cascaded,
            vec![3]
        );
        assert!(sparing(&running, &[1], Some(1)).running.contains(&3));
        assert_eq!(closing(&running, &[2]).running, [3, 4]);
    }
}

#[test]
fn a_float_an_agent_below_keeps_and_a_page_float_are_not_counted() {
    let float = busy(at(Float, pane(1, 3, 2)));
    let kept = docked(float, false, true);
    assert!(closing(&kept, &[1]).running.is_empty());
    let page = FamilyPane {
        is_page: true,
        ..float
    };
    assert!(
        closing(&docked(page, false, false), &[1])
            .running
            .is_empty()
    );
    assert!(
        closing(&docked(float, false, false), &[5])
            .running
            .is_empty()
    );
}
