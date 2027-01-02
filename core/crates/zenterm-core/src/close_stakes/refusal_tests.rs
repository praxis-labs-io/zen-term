use super::*;

fn names(names: &[&str]) -> Vec<String> {
    names.iter().map(|name| name.to_string()).collect()
}

#[test]
fn a_refusal_lists_what_the_close_would_end_in_one_sentence() {
    let refusal = |stakes, stops: &[&str]| {
        close_refusal("tab w1.t3".to_string(), stakes, names(stops)).unwrap_or_default()
    };
    let all = CloseStakes {
        closes_window: true,
        closes_other_windows: 2,
        is_running: true,
    };
    assert_eq!(
        refusal(all, &["npm run dev", "pane 32", "Scratch"]),
        "Closing tab w1.t3 would close the window, close 2 other windows and stop npm run dev, pane 32 and Scratch."
    );
    let other = CloseStakes {
        closes_other_windows: 1,
        ..CloseStakes::default()
    };
    assert_eq!(
        refusal(other, &[]),
        "Closing tab w1.t3 would close another window."
    );
    let unnamed = CloseStakes {
        is_running: true,
        ..CloseStakes::default()
    };
    assert_eq!(
        refusal(unnamed, &[]),
        "Closing tab w1.t3 would stop what it is running."
    );
}

#[test]
fn a_close_that_stops_nothing_and_closes_no_window_is_not_refused() {
    assert_eq!(
        close_refusal("pane 3".to_string(), CloseStakes::default(), vec![]),
        None
    );
}

#[test]
fn a_moved_last_pane_keeps_its_tab_only_when_closing_it_would_stop_something() {
    let stakes = |is_running, closes_other_windows, closes_window| CloseStakes {
        closes_window,
        closes_other_windows,
        is_running,
    };
    use LastPaneMove::*;
    for (beside, stakes, expected) in [
        (true, stakes(true, 0, false), KeepsTab),
        (false, stakes(true, 0, false), KeepsTab),
        (true, stakes(false, 1, false), KeepsTab),
        (true, stakes(false, 0, false), Refused),
        (false, stakes(false, 0, false), ClosesTab),
        (true, stakes(false, 0, true), Refused),
    ] {
        assert_eq!(last_pane_move(beside, false, Some(stakes)), expected);
    }
    assert_eq!(
        last_pane_move(false, true, Some(CloseStakes::default())),
        KeepsTab
    );
}
