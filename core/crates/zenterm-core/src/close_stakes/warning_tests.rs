use super::*;
use CloseSubject as Subject;

fn facts(closing: Closing) -> CloseFacts {
    CloseFacts {
        closing,
        is_running: false,
        closes_window: false,
        window_is_running: false,
        stops: vec![],
        also_closes: vec![],
        other_windows: 0,
    }
}

fn vim(place: FamilyPlace, is_last: bool) -> Closing {
    Closing::Pane {
        place,
        program: Some("vim".to_string()),
        is_last,
    }
}

fn idle(is_last: bool) -> Closing {
    Closing::Pane {
        place: FamilyPlace::Tree,
        program: None,
        is_last,
    }
}

fn subject(facts: CloseFacts) -> Option<Subject> {
    close_consequences(facts).map(|consequences| consequences.subject)
}

#[test]
fn a_close_that_ends_nothing_else_asks_nothing() {
    let window = CloseFacts {
        closes_window: true,
        ..facts(Closing::Window)
    };
    assert_eq!(close_consequences(window), None);
    for closing in [idle(false), idle(true), Closing::Tab, Closing::OtherTabs] {
        assert_eq!(close_consequences(facts(closing)), None);
    }
}

#[test]
fn each_consequence_alone_is_enough_to_ask() {
    let asked = |change: fn(&mut CloseFacts)| {
        let mut facts = facts(idle(false));
        change(&mut facts);
        subject(facts)
    };
    let pane = Some(Subject::Pane { running: None });
    assert_eq!(asked(|facts| facts.is_running = true), pane);
    let child = asked(|facts| facts.stops = vec!["review".to_string()]);
    assert_eq!(child, Some(Subject::IdlePane));
    let idle_child = asked(|facts| facts.also_closes = vec!["preview".to_string()]);
    assert_eq!(idle_child, Some(Subject::IdlePane));
    let window = asked(|facts| facts.other_windows = 1);
    assert_eq!(window, Some(Subject::IdlePane));
    let last = asked(|facts| facts.closes_window = true);
    assert_eq!(last, Some(Subject::LastPane { running: false }));
}

#[test]
fn a_busy_pane_is_named_by_its_place_and_program() {
    let busy = |place| CloseFacts {
        is_running: true,
        ..facts(vim(place, false))
    };
    let running = Some("vim".to_string());
    let asked = |place| subject(busy(place));
    assert_eq!(
        asked(FamilyPlace::Tree),
        Some(Subject::Pane {
            running: running.clone()
        })
    );
    assert_eq!(
        asked(FamilyPlace::BottomDrawer),
        Some(Subject::Drawer {
            running: running.clone()
        })
    );
    assert_eq!(
        asked(FamilyPlace::Scratch),
        Some(Subject::Float { running })
    );
}

#[test]
fn the_last_pane_answers_for_its_tab_and_the_last_tab_for_its_window() {
    let last = CloseFacts {
        is_running: true,
        window_is_running: true,
        stops: vec!["review".to_string()],
        ..facts(vim(FamilyPlace::Tree, true))
    };
    let tab = close_consequences(last.clone()).unwrap();
    assert_eq!(tab.subject, Subject::Tab { running: true });
    assert_eq!(tab.stops, ["vim", "review"]);
    let window = CloseFacts {
        closes_window: true,
        ..last
    };
    let window = close_consequences(window).unwrap();
    assert_eq!(window.subject, Subject::LastPane { running: true });
    assert_eq!(window.stops, ["vim", "review"]);
}

#[test]
fn a_pane_is_named_by_its_own_name_then_its_drawer_then_its_title() {
    let named = |name: Option<&str>, place, title: &str| {
        stopped_pane_name(name.map(str::to_string), place, title.to_string(), 7)
    };
    assert_eq!(
        named(Some("tracker"), FamilyPlace::RightDrawer, "zsh"),
        "tracker"
    );
    assert_eq!(
        named(None, FamilyPlace::BottomDrawer, "zsh"),
        "the bottom drawer"
    );
    assert_eq!(named(Some(""), FamilyPlace::Tree, "zsh"), "zsh");
    assert_eq!(named(None, FamilyPlace::Float, ""), "pane 7");
}
