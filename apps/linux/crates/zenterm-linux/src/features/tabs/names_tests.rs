use super::*;
use crate::chrome::{
    state::Machine,
    terminals::{Fact, Foreground as Front, Reported},
};
use serde_json::json;
use zenterm_core::layout::{LayoutDocument, Workspace};

fn peer_shell() -> Shell {
    let mut shell = Shell::load(
        LayoutDocument {
            workspaces: vec![],
            core: None,
        },
        "/home/drew".into(),
    );
    let peer: Workspace = serde_json::from_value(json!({"key": "00000000-0000-0000-0000-0000000000A1",
        "folder": "/srv/web", "configured": false, "tabs": [
            {"key": "00000000-0000-0000-0000-0000000000B1", "drawers": {"bottom": {"terminal": "peer/t9"}},
             "floats": [], "panes": {"leaf": {"terminal": "peer/t1", "cwd": "/srv/web"}}},
            {"key": "00000000-0000-0000-0000-0000000000B2", "drawers": {}, "floats": [],
             "panes": {"leaf": {"page": {"url": "http://127.0.0.1:3000/"}}}}]}))
    .unwrap();
    let machine = Machine {
        id: "core-peer".into(),
        name: "peer".into(),
    };
    shell.reconcile(Some(machine), vec![peer]);
    shell
}

fn reported(title: &str, cwd: &str) -> Fact {
    Fact::Snapshot {
        terminals: vec![(
            "peer/t1".into(),
            Reported {
                title: title.into(),
                foreground: Some(Front {
                    name: "bash".into(),
                    argv: vec!["bash".into()],
                    cwd: cwd.into(),
                    shell: true,
                    ..Front::default()
                }),
                ..Reported::default()
            },
        )],
        machines: None,
        unknown_status: vec![],
        ended: vec![],
    }
}

fn names_of(
    shell: &Shell,
    reports: &TerminalReports,
    attention: &AttentionTracker,
) -> (String, String) {
    let space = &shell.spaces[1];
    let names = Names::new(reports, attention);
    let first = space.tabs.order()[0];
    (names.tab(&space.pages[&first]), names.workspace(space))
}

#[test]
fn a_tab_nobody_has_shown_reads_the_title_and_folder_its_terminal_reported() {
    let shell = peer_shell();
    let attention = AttentionTracker::default();
    let mut reports = TerminalReports::default();
    assert_eq!(
        names_of(&shell, &reports, &attention),
        ("web".into(), "web".into())
    );
    reports.apply(vec![reported("cargo build", "/srv/web/api")]);
    assert_eq!(
        names_of(&shell, &reports, &attention),
        ("cargo build".into(), "api".into())
    );
    reports.apply(vec![Fact::Title("peer/t1".into(), "⠂ cargo build".into())]);
    assert_eq!(names_of(&shell, &reports, &attention).0, "cargo build");
    reports.apply(vec![Fact::Title("peer/t1".into(), "~/src/site".into())]);
    assert_eq!(names_of(&shell, &reports, &attention).0, "site");
    reports.apply(vec![Fact::Title("peer/t1".into(), String::new())]);
    assert_eq!(names_of(&shell, &reports, &attention).0, "api");
}

#[test]
fn a_tab_reads_its_agents_task_while_the_agent_reports() {
    let shell = peer_shell();
    let pane = shell.pane_at("peer/t1").unwrap();
    let mut attention = AttentionTracker::default();
    let mut reports = TerminalReports::default();
    reports.apply(vec![reported("✳ Fix login - claude", "/srv/web")]);
    assert_eq!(
        names_of(&shell, &reports, &attention).0,
        "Fix login - claude"
    );
    let report = Report {
        state: AgentState::Working,
        kind: None,
        app: "claude".into(),
        message: String::new(),
        title: String::new(),
    };
    attention.ingest(pane, Update::Report(report), false);
    assert_eq!(names_of(&shell, &reports, &attention).0, "Fix login");
}

#[test]
fn an_agent_that_left_a_command_running_shows_done_unless_another_agent_started_it() {
    let shell = peer_shell();
    let pane = shell.pane_at("peer/t1").unwrap();
    let attention = AttentionTracker::default();
    let shown = |parent: Option<&str>| {
        let mut reports = TerminalReports::default();
        let mut fact = reported("", "/srv/web");
        if let Fact::Snapshot { terminals, .. } = &mut fact {
            terminals[0].1.parent = parent.map(str::to_string);
        }
        reports.apply(vec![fact]);
        let left = Report::server("working", "", "claude-code", "1 shell still running", "")
            .map(Update::Report);
        Names::new(&reports, &attention).shown(&shell, pane, left.unwrap())
    };
    let done =
        Report::server("done", "", "claude-code", "1 shell still running", "").map(Update::Report);
    let working = Report::server("working", "", "claude-code", "1 shell still running", "")
        .map(Update::Report);
    assert_eq!(shown(None), done.unwrap());
    assert_eq!(shown(Some("t2")), working.unwrap());
}

#[test]
fn a_given_name_stays_and_clearing_it_brings_the_live_name_back_without_writing_it() {
    let mut shell = peer_shell();
    let attention = AttentionTracker::default();
    let mut reports = TerminalReports::default();
    reports.apply(vec![reported("cargo build", "/srv/web")]);
    shell.selected = 1;
    shell.rename(false, "build").unwrap();
    shell.rename(true, "site").unwrap();
    assert_eq!(
        names_of(&shell, &reports, &attention),
        ("build".into(), "site".into())
    );
    shell.rename(false, "  ").unwrap();
    shell.rename(true, "").unwrap();
    assert_eq!(
        names_of(&shell, &reports, &attention),
        ("cargo build".into(), "web".into())
    );
    let stored = &shell.workspaces_of(Some("core-peer"))[0];
    assert_eq!(
        (stored.name.as_deref(), stored.pinned_name.as_deref()),
        (None, None)
    );
    assert!(stored.tabs.iter().all(|tab| tab.name.is_none()));
}

#[test]
fn a_focused_drawer_leaves_the_tab_named_for_its_canvas_and_a_page_reads_page() {
    let mut shell = peer_shell();
    let attention = AttentionTracker::default();
    let mut reports = TerminalReports::default();
    reports.apply(vec![reported("cargo build", "/srv/web")]);
    let space = &mut shell.spaces[1];
    let first = space.tabs.order()[0];
    let page = space.pages.get_mut(&first).unwrap();
    let drawer = page.panels[0].unwrap();
    page.shown[0] = true;
    page.focus(drawer);
    assert_eq!(page.focus, drawer);
    assert_eq!(names_of(&shell, &reports, &attention).0, "cargo build");
    let space = &shell.spaces[1];
    let second = space.tabs.order()[1];
    let names = Names::new(&reports, &attention);
    assert_eq!(names.tab(&space.pages[&second]), "Page");
}
