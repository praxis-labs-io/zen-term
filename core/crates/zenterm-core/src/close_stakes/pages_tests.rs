use super::*;

fn page(id: i64, parent: Option<&str>, outlives_parent: bool) -> OpenedPage {
    OpenedPage {
        id,
        parent: parent.map(str::to_string),
        outlives_parent,
    }
}

#[test]
fn only_the_ended_parents_pages_close_and_none_that_outlives_it_or_names_no_parent() {
    let pages = vec![
        page(40, Some("id-air/t7"), false),
        page(41, Some("id-desk/t7"), false),
        page(42, Some("id-air/t7"), true),
        page(43, None, false),
        page(44, Some("id-air/t7"), false),
        page(45, Some("id-air/t9"), true),
    ];
    assert_eq!(
        pages_closing_with(vec!["id-air/t7".into()], pages.clone()),
        [40, 44]
    );
    assert!(pages_closing_with(vec![], pages.clone()).is_empty());
    assert_eq!(parents_closing_pages(pages), ["id-air/t7", "id-desk/t7"]);
}

#[test]
fn only_a_finished_record_or_a_removed_one_says_a_terminal_ended() {
    let record = |state: &str| server_says_ended(Some(state.into()), None, false);
    assert!(record("finished"));
    assert!(!record("live"));
    assert!(!record("paused"));
    let refused = |kind: &str, removed| server_says_ended(None, Some(kind.into()), removed);
    assert!(refused("not_found", true));
    for kind in [
        "not_found",
        "unavailable",
        "machine_unknown",
        "needs_update",
    ] {
        assert!(!refused(kind, false), "{kind} was taken for an ending");
    }
    assert!(!server_says_ended(None, None, false));
}
