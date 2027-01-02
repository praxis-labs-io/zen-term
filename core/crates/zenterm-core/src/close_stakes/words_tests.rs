use super::*;
use CloseSubject::*;

fn listed(names: &[&str]) -> Vec<String> {
    names.iter().map(|name| name.to_string()).collect()
}

fn message(subject: CloseSubject, stops: &[&str], closes: &[&str], other_windows: u32) -> String {
    close_warning_text(CloseConsequences {
        subject,
        stops: listed(stops),
        also_closes: listed(closes),
        other_windows,
    })
    .message
}

fn named(program: &str) -> Option<String> {
    Some(program.to_string())
}

#[test]
fn a_running_subject_names_its_program_or_the_process() {
    let vim = || Pane {
        running: named("vim"),
    };
    for (subject, expected) in [
        (vim(), "Closing this pane will stop vim."),
        (
            Drawer {
                running: named("npm"),
            },
            "Closing this drawer will stop npm.",
        ),
        (
            Float {
                running: named("htop"),
            },
            "Closing this float will stop htop.",
        ),
        (
            Pane { running: None },
            "Closing this pane will stop the process running in it.",
        ),
        (
            Drawer { running: None },
            "Closing this drawer will stop the process running in it.",
        ),
        (
            Float { running: None },
            "Closing this float will stop the process running in it.",
        ),
    ] {
        assert_eq!(message(subject, &[], &[], 0), expected);
    }
    assert_eq!(
        message(vim(), &["review"], &[], 0),
        "Closing this pane will stop vim. It also stops review."
    );
    assert_eq!(
        message(Pane { running: None }, &["review"], &[], 0),
        "Closing this pane will stop the process running in it, including review."
    );
    assert_eq!(
        message(vim(), &[], &["preview"], 0),
        "Closing this pane will stop vim. It also closes preview."
    );
    assert_eq!(
        message(vim(), &["review"], &["preview"], 0),
        "Closing this pane will stop vim. It also stops review and closes preview."
    );
    assert_eq!(
        message(Tab { running: true }, &["claude"], &["preview"], 0),
        "Closing this tab will stop everything running in it, including claude. It also closes preview."
    );
}

#[test]
fn an_idle_subject_names_only_what_goes_with_it() {
    for (subject, label) in [
        (IdlePane, "this pane"),
        (IdleDrawer, "this drawer"),
        (IdleFloat, "this float"),
        (Tab { running: false }, "this tab"),
        (OtherTabs { running: false }, "the other tabs"),
        (Window { running: false }, "this window"),
        (
            Workspace {
                name: "zen-term".to_string(),
                running: false,
            },
            "zen-term",
        ),
    ] {
        assert_eq!(
            message(subject, &[], &["spec", "preview"], 0),
            format!("Closing {label} will also close spec and preview.")
        );
    }
    assert_eq!(
        message(IdlePane, &["review"], &[], 0),
        "Closing this pane will stop review."
    );
    assert_eq!(
        message(IdlePane, &["preview"], &["preview", "preview"], 0),
        "Closing this pane will stop preview. It also closes preview."
    );
    assert_eq!(
        message(IdlePane, &[], &[], 0),
        "Closing this pane will close its child panes."
    );
}

#[test]
fn a_close_that_takes_the_window_says_so_and_names_each_running_thing_once() {
    assert_eq!(
        message(LastPane { running: true }, &["vim", "vim", "npm"], &[], 0),
        "Closing this pane will close the window and stop everything running in it, including vim and npm."
    );
    assert_eq!(
        message(LastTab { running: false }, &[], &[], 0),
        "Closing this tab will close the window."
    );
    assert_eq!(
        message(LastWorkspace { running: true }, &[], &[], 0),
        "Closing this workspace will close the window and stop everything running in it."
    );
    assert_eq!(
        message(OtherTabsAndWindow { running: true }, &["api"], &[], 0),
        "Closing the other tabs will close the window and stop everything running in it, including api."
    );
    assert_eq!(
        message(LastPane { running: false }, &[], &["preview"], 2),
        "Closing this pane will close the window. It also closes preview and 2 other windows."
    );
    assert_eq!(
        message(Window { running: false }, &[], &["preview"], 1),
        "Closing this window will also close preview and another window."
    );
}

#[test]
fn a_quit_counts_its_tabs_and_windows() {
    for (tabs, windows, closes) in [
        (1, 1, "your tab and stop everything running in it"),
        (3, 1, "all 3 tabs and stop everything running in them"),
        (0, 1, "the window and stop everything running in it"),
        (
            1,
            2,
            "1 tab in 2 windows and stop everything running in them",
        ),
        (
            4,
            2,
            "4 tabs in 2 windows and stop everything running in them",
        ),
        (0, 2, "2 windows and stop everything running in them"),
    ] {
        assert_eq!(
            quit_warning_text(tabs, windows, vec![]).message,
            format!("Quitting will close {closes}.")
        );
    }
}
