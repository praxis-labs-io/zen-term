use super::{
    ListedWorkspace, MachineSection, WorkspaceEntry as Entry, WorkspaceOrder, WorkspaceRow as Row,
    machines_arranged, machines_moving, workspace_adding, workspace_at, workspace_order,
    workspace_peers, workspace_stays_in_block, workspaces_arranging, workspaces_moving,
};

fn workspace(id: i64) -> ListedWorkspace {
    ListedWorkspace {
        id,
        machine: None,
        folder: format!("/tmp/{id}"),
        configured: false,
        worktree_of: None,
    }
}

fn repo(id: i64, machine: Option<&str>, folder: &str) -> ListedWorkspace {
    ListedWorkspace {
        machine: machine.map(str::to_string),
        folder: folder.into(),
        configured: true,
        ..workspace(id)
    }
}

fn worktree(id: i64, machine: Option<&str>, parent: &str) -> ListedWorkspace {
    ListedWorkspace {
        machine: machine.map(str::to_string),
        folder: format!("{parent}-wt{id}"),
        worktree_of: Some(parent.into()),
        ..workspace(id)
    }
}

fn ids(names: &[&str]) -> Vec<String> {
    names.iter().map(|name| name.to_string()).collect()
}

fn order(workspaces: &[ListedWorkspace], machines: &[&str]) -> WorkspaceOrder {
    workspace_order(workspaces, &ids(machines), &[])
}

fn machines(order: &WorkspaceOrder) -> Vec<Option<&str>> {
    let sections = order.sections.iter();
    sections.map(|section| section.machine.as_deref()).collect()
}

fn skipping(machines: &[Option<&str>]) -> Vec<Option<String>> {
    machines.iter().map(|id| id.map(str::to_string)).collect()
}

fn moving(row: Row, step: i64, workspaces: &[ListedWorkspace]) -> Option<Vec<i64>> {
    workspaces_moving(&row, step, workspaces)
}

fn open(id: i64) -> Row {
    Row::Open { id }
}

fn ghost(folder: &str, machine: Option<&str>) -> Row {
    Row::Ghost {
        folder: folder.into(),
        machine: machine.map(str::to_string),
    }
}

fn added(workspace: ListedWorkspace, list: &[ListedWorkspace]) -> Vec<ListedWorkspace> {
    let mut list = list.to_vec();
    list.insert(workspace_adding(&workspace, &list) as usize, workspace);
    list
}

fn listed(workspaces: &[ListedWorkspace]) -> Vec<i64> {
    workspaces.iter().map(|w| w.id).collect()
}

fn reordered(workspaces: &[ListedWorkspace], ids: &[i64]) -> Vec<ListedWorkspace> {
    let find = |id: &i64| workspaces.iter().find(|w| w.id == *id).unwrap().clone();
    ids.iter().map(find).collect()
}

#[test]
fn this_computer_comes_first_then_each_machine_as_listed_then_one_only_a_workspace_names() {
    let list = [
        repo(1, Some("air"), "/a"),
        repo(2, None, "/b"),
        repo(3, Some("mini"), "/c"),
        repo(4, Some("air"), "/d"),
        repo(5, Some("gone"), "/e"),
    ];
    let order = order(&list, &["mini", "air", "studio"]);
    assert_eq!(
        machines(&order),
        [
            None,
            Some("mini"),
            Some("air"),
            Some("studio"),
            Some("gone")
        ]
    );
    assert_eq!(
        order.sections[2].entries,
        [Entry::Workspace { id: 1 }, Entry::Workspace { id: 4 }]
    );
    assert_eq!(order.sections[3].entries, []);
    assert_eq!(order.navigable(&[]), [2, 3, 1, 4, 5]);
}

#[test]
fn one_machine_is_one_section() {
    assert_eq!(
        order(&[repo(1, None, "/a")], &[]).sections,
        [MachineSection {
            machine: None,
            entries: vec![Entry::Workspace { id: 1 }]
        }]
    );
}

#[test]
fn a_worktree_stays_under_its_folder_on_its_own_machine() {
    let list = [
        repo(1, None, "/src/app"),
        worktree(2, Some("air"), "/src/app"),
        repo(3, Some("air"), "/src/app"),
        worktree(4, None, "/src/app"),
    ];
    let order = order(&list, &["air"]);
    assert_eq!(
        order.sections[0].entries,
        [Entry::Workspace { id: 1 }, Entry::Worktree { id: 4 }]
    );
    assert_eq!(
        order.sections[1].entries,
        [Entry::Workspace { id: 3 }, Entry::Worktree { id: 2 }]
    );
}

#[test]
fn a_closed_workspaces_worktrees_sit_under_its_ghost() {
    let list = [
        worktree(1, None, "/a"),
        workspace(2),
        worktree(3, None, "/a"),
    ];
    let order = order(&list, &[]);
    assert_eq!(
        order.sections[0].entries,
        [
            Entry::Ghost { worktree: 1 },
            Entry::Worktree { id: 1 },
            Entry::Worktree { id: 3 },
            Entry::Workspace { id: 2 },
        ]
    );
    assert_eq!(order.navigable(&[]), [1, 3, 2]);
}

#[test]
fn a_machine_with_a_newer_layout_has_a_section_with_or_without_a_workspace() {
    let list = [repo(1, None, "/a"), repo(2, Some("pro"), "/b")];
    let order = workspace_order(&list, &ids(&["pro"]), &ids(&["pro", "mini", "air"]));
    assert_eq!(
        machines(&order),
        [None, Some("pro"), Some("air"), Some("mini")]
    );
    assert_eq!(order.navigable(&[]), [1, 2]);
}

#[test]
fn stepping_wraps_at_each_end_and_the_only_workspace_has_no_neighbor() {
    let two = order(&[workspace(1), workspace(2)], &[]);
    assert_eq!(two.stop(2, 1, &[]), Some(1));
    assert_eq!(two.stop(1, -1, &[]), Some(2));
    assert_eq!(two.stop(1, 0, &[]), None);
    assert_eq!(order(&[workspace(1)], &[]).stop(1, 1, &[]), None);
}

#[test]
fn stepping_skips_machines_and_steps_out_of_a_skipped_one() {
    let list = [
        repo(1, None, "/a"),
        repo(2, Some("air"), "/b"),
        repo(3, Some("air"), "/c"),
        repo(4, Some("mini"), "/d"),
    ];
    let order = order(&list, &["air", "mini"]);
    let steps = |from, skipped: &[Option<&str>]| {
        let skipped = skipping(skipped);
        (
            order.stop(from, 1, &skipped),
            order.stop(from, -1, &skipped),
        )
    };
    let air = [Some("air")];
    assert_eq!(steps(1, &air), (Some(4), Some(4)));
    assert_eq!(steps(4, &air), (Some(1), Some(1)));
    assert_eq!(steps(2, &air), (Some(4), Some(1)));
    assert_eq!(steps(3, &air), (Some(4), Some(1)));
    assert_eq!(steps(1, &[None]), (Some(2), Some(4)));
    assert_eq!(steps(1, &[Some("air"), Some("mini")]), (None, None));
    assert_eq!(steps(2, &[Some("air"), Some("mini")]), (Some(1), Some(1)));
    assert_eq!(steps(2, &[None, Some("air"), Some("mini")]), (None, None));
    assert_eq!(order.navigable(&skipping(&air)), [1, 4]);
    assert_eq!(order.navigable(&skipping(&[None])), [2, 3, 4]);
}

#[test]
fn a_close_lands_on_the_same_machine_then_one_not_skipped_then_any() {
    let list = [
        repo(1, None, "/a"),
        repo(2, None, "/b"),
        repo(3, Some("air"), "/c"),
        repo(4, Some("air"), "/d"),
        repo(5, Some("mini"), "/e"),
    ];
    let all = order(&list, &["air", "mini"]);
    let landing =
        |closing, skipped: &[Option<&str>]| all.landing(closing, &skipping(skipped)).unwrap();
    let each: Vec<i64> = (1..=5).map(|id| landing(id, &[])).collect();
    assert_eq!(each, [2, 1, 4, 3, 4]);
    let (air, mini) = (Some("air"), Some("mini"));
    assert_eq!(landing(2, &[air]), 1);
    assert_eq!(landing(2, &[air, mini]), 1);
    assert_eq!(landing(3, &[air]), 5);
    assert_eq!(landing(3, &[air, mini]), 2);
    assert_eq!(landing(5, &[None, air]), 4);
    assert_eq!(landing(3, &[None, air, mini]), 4);
    assert_eq!(landing(5, &[None, air, mini]), 4);

    let alone = order(&[list[0].clone(), list[2].clone()], &["air"]);
    assert_eq!(alone.landing(1, &skipping(&[air])), Some(3));
    assert_eq!(order(&[workspace(1)], &[]).landing(1, &[]), None);
}

#[test]
fn a_workspace_opening_at_a_folder_joins_that_folders_block_on_its_own_machine_only() {
    let list = [
        repo(1, Some("air"), "/repo"),
        repo(2, None, "/repo"),
        repo(3, None, "/other"),
    ];
    let here = added(worktree(4, None, "/repo"), &list);
    assert_eq!(listed(&here), [1, 2, 4, 3]);
    let air = added(worktree(4, Some("air"), "/repo"), &list);
    assert_eq!(listed(&air), [1, 4, 2, 3]);
    assert_eq!(listed(&added(workspace(4), &list)), [1, 2, 3, 4]);
}

#[test]
fn a_folder_keeps_its_place_when_its_workspace_closes_and_reopens_over_an_open_worktree() {
    let mut list = vec![repo(1, None, "/repo"), repo(2, None, "/other")];
    list = added(worktree(3, None, "/repo"), &list);
    list.remove(0);
    assert_eq!(order(&list, &[]).navigable(&[]), [3, 2]);
    list = added(repo(4, None, "/repo"), &list);
    assert_eq!(
        order(&list, &[]).sections[0].entries,
        [
            Entry::Workspace { id: 4 },
            Entry::Worktree { id: 3 },
            Entry::Workspace { id: 2 }
        ]
    );
}

#[test]
fn a_move_takes_a_workspace_and_its_worktrees_as_one_block() {
    let list = [
        repo(1, None, "/a"),
        worktree(2, None, "/a"),
        repo(3, None, "/b"),
        worktree(4, None, "/b"),
        workspace(5),
    ];
    assert_eq!(moving(open(1), 1, &list).unwrap(), [3, 4, 1, 2, 5]);
    assert_eq!(moving(open(5), -1, &list).unwrap(), [1, 2, 5, 3, 4]);
    assert_eq!(
        workspace_peers(&open(1), &list),
        [vec![1, 2], vec![3, 4], vec![5]]
    );
}

#[test]
fn a_worktree_moves_inside_its_block_and_stops_at_its_ends() {
    let list = [
        repo(1, None, "/a"),
        worktree(2, None, "/a"),
        worktree(3, None, "/a"),
        worktree(4, None, "/a"),
        repo(5, None, "/b"),
        worktree(6, None, "/b"),
    ];
    assert_eq!(moving(open(2), 1, &list).unwrap(), [1, 3, 2, 4, 5, 6]);
    assert_eq!(
        moving(open(2), i64::MAX, &list).unwrap(),
        [1, 3, 4, 2, 5, 6]
    );
    assert_eq!(
        moving(open(4), i64::MIN, &list).unwrap(),
        [1, 4, 2, 3, 5, 6]
    );
    assert_eq!(moving(open(2), -1, &list), None);
    assert_eq!(moving(open(4), 1, &list), None);
    assert_eq!(moving(open(6), -1, &list), None);
    assert_eq!(
        workspace_peers(&open(3), &list),
        [vec![2], vec![3], vec![4]]
    );
}

#[test]
fn a_worktree_under_a_ghost_moves_among_its_peers() {
    let list = [
        worktree(1, None, "/a"),
        workspace(2),
        worktree(3, None, "/a"),
    ];
    assert_eq!(moving(open(3), -1, &list).unwrap(), [3, 2, 1]);
    assert_eq!(moving(open(1), -1, &list), None);
}

#[test]
fn a_ghost_moves_its_worktrees_as_one_block_and_the_order_holds_from_the_layouts_list() {
    let list = [
        workspace(1),
        worktree(2, None, "/a"),
        worktree(3, None, "/a"),
        repo(4, None, "/b"),
        worktree(5, None, "/b"),
    ];
    let down = moving(ghost("/a", None), 1, &list).unwrap();
    assert_eq!(down, [1, 4, 5, 2, 3]);
    assert_eq!(workspaces_arranging(&list, &down), down);
    assert_eq!(
        moving(ghost("/a", None), -1, &list).unwrap(),
        [2, 3, 1, 4, 5]
    );
    assert_eq!(moving(ghost("/a", None), 1, &reordered(&list, &down)), None);
}

#[test]
fn a_ghost_moves_only_the_block_on_its_own_machine() {
    let list = [
        worktree(1, Some("air"), "/a"),
        worktree(2, None, "/a"),
        workspace(3),
        repo(4, Some("air"), "/b"),
    ];
    assert_eq!(moving(ghost("/a", None), 1, &list).unwrap(), [1, 3, 2, 4]);
    assert_eq!(
        moving(ghost("/a", Some("air")), 1, &list).unwrap(),
        [4, 2, 3, 1]
    );
}

#[test]
fn a_ghost_names_nothing_once_its_last_worktree_closes() {
    let list = [workspace(1), workspace(2)];
    assert_eq!(workspace_at(&ghost("/a", None), &list), None);
    assert_eq!(moving(ghost("/a", None), 1, &list), None);
}

#[test]
fn only_an_open_worktree_stays_in_its_block() {
    let list = [
        repo(1, None, "/a"),
        worktree(2, None, "/a"),
        worktree(3, None, "/b"),
    ];
    assert!(workspace_stays_in_block(&open(2), &list));
    assert!(workspace_stays_in_block(&open(3), &list));
    assert!(!workspace_stays_in_block(&open(1), &list));
    assert!(!workspace_stays_in_block(&ghost("/b", None), &list));
}

#[test]
fn a_second_workspace_at_a_folder_opens_beside_the_first_and_moves_as_a_row_of_its_own() {
    let list = [
        repo(1, None, "/a"),
        worktree(2, None, "/a"),
        repo(3, None, "/b"),
    ];
    let list = added(repo(4, None, "/a"), &list);
    assert_eq!(order(&list, &[]).navigable(&[]), [1, 2, 4, 3]);
    assert_eq!(moving(open(4), 1, &list).unwrap(), [1, 2, 3, 4]);
}

#[test]
fn a_move_stops_at_the_ends_of_its_machine_and_leaves_the_others_alone() {
    let list = [
        repo(1, Some("air"), "/a"),
        repo(2, None, "/b"),
        repo(3, Some("air"), "/c"),
        repo(4, None, "/d"),
        repo(5, Some("air"), "/e"),
    ];
    assert_eq!(moving(open(2), -1, &list), None);
    assert_eq!(moving(open(5), 1, &list), None);
    assert_eq!(moving(open(2), 1, &list).unwrap(), [1, 4, 3, 2, 5]);
    assert_eq!(moving(open(1), i64::MAX, &list).unwrap(), [3, 2, 5, 4, 1]);
    assert_eq!(moving(open(5), i64::MIN, &list).unwrap(), [5, 2, 1, 4, 3]);
}

#[test]
fn another_writers_order_leaves_a_workspace_it_does_not_name_in_its_place() {
    let list = [workspace(1), workspace(2), workspace(3)];
    assert_eq!(workspaces_arranging(&list, &[3, 9, 1]), [3, 2, 1]);
}

#[test]
fn a_machines_move_is_kept_and_one_added_later_comes_last() {
    let listed = ids(&["a", "b", "c"]);
    assert_eq!(machines_arranged(&listed, &[]), listed);
    let saved = machines_moving("c", -1, &listed, &[]).unwrap();
    let saved = machines_moving("c", -1, &listed, &saved).unwrap();
    assert_eq!(saved, ids(&["c", "a", "b"]));
    assert_eq!(
        machines_arranged(&ids(&["new", "a", "b", "c"]), &saved),
        ids(&["c", "a", "b", "new"])
    );
    assert_eq!(
        machines_arranged(&ids(&["a", "c"]), &saved),
        ids(&["c", "a"])
    );
}

#[test]
fn a_machine_moved_past_either_end_changes_nothing() {
    let listed = ids(&["a", "b"]);
    assert_eq!(machines_moving("a", -1, &listed, &[]), None);
    assert_eq!(machines_moving("b", 1, &listed, &[]), None);
    assert_eq!(machines_moving("gone", 1, &listed, &[]), None);
}
