use super::*;
use serde_json::json;

fn event(seq: u64, kind: &str, data: Value) -> ServerEvent {
    ServerEvent::Event(json!({"jsonrpc": "2.0", "method": "event",
        "params": {"seq": seq, "terminal": "peer/t1", "type": kind, "data": data}}))
}

fn blocked() -> Report {
    Report {
        state: crate::features::agents::attention::AgentState::Blocked,
        kind: None,
        app: "claude".into(),
        message: String::new(),
        title: "Fix login".into(),
    }
}

fn status(address: &str, report: Option<Report>, kept: bool) -> Status {
    Status {
        address: address.into(),
        update: report.map_or(Update::Clear, Update::Report),
        kept,
    }
}

fn launch_snapshot() -> ServerEvent {
    ServerEvent::Snapshot(json!({"seq": 5,
    "machines": [{"id": "core-peer", "name": "peer", "state": "connected"}],
    "terminals": [
        {"address": "t1", "state": "live", "title": "drew@desk:~",
         "foreground": {"name": "bash", "argv": ["/bin/bash"], "cwd": "/home/drew", "shell": true}},
        {"address": "peer/t1", "state": "live", "title": "✳ Fix login - claude",
         "status": {"state": "blocked", "app": "claude", "title": "Fix login"},
         "foreground": {"name": "claude", "argv": ["claude"], "cwd": "/home/drew/web", "shell": false}},
        {"address": "t3", "state": "finished", "status": {"state": "done"}},
    ]}))
}

#[test]
fn a_snapshot_keeps_every_terminals_status_title_and_folder_whether_or_not_a_pane_shows_it() {
    let mut seen = 0;
    let mut reports = TerminalReports::default();
    let applied = reports.apply(read(&launch_snapshot(), &mut seen));
    assert_eq!(seen, 5);
    assert_eq!(applied.statuses, [status("peer/t1", Some(blocked()), true)]);
    assert!(applied.renamed);
    assert_eq!(reports.status("peer/t1"), Some(&blocked()));
    let peer = reports.get("peer/t1").unwrap();
    assert_eq!(peer.title, "✳ Fix login - claude");
    assert_eq!(peer.foreground.as_ref().unwrap().cwd, "/home/drew/web");
    assert_eq!(
        reports.status("t3"),
        None,
        "a finished terminal has no status left"
    );
    assert_eq!(reports.get("t1").unwrap().title, "drew@desk:~");
}

#[test]
fn live_events_change_one_terminal_and_a_stale_one_changes_nothing() {
    let mut seen = 0;
    let mut reports = TerminalReports::default();
    reports.apply(read(&launch_snapshot(), &mut seen));
    assert!(read(&event(5, "status", json!({"status": null})), &mut seen).is_empty());
    let cleared = reports.apply(read(
        &event(6, "status", json!({"status": null})),
        &mut seen,
    ));
    assert_eq!(cleared.statuses, [status("peer/t1", None, false)]);
    let titled = reports.apply(read(
        &event(7, "title", json!({"title": "⠸ - Thinking - claude"})),
        &mut seen,
    ));
    assert!(titled.renamed && titled.statuses.is_empty());
    let peer = reports.get("peer/t1").unwrap();
    assert_eq!(
        peer.resting.as_deref(),
        Some("✳ Fix login - claude"),
        "a working title keeps the resting one"
    );
    let moved = json!({"name": "bash", "argv": ["bash"], "cwd": "/srv/api", "shell": true});
    assert!(
        reports
            .apply(read(&event(8, "foreground", moved), &mut seen))
            .renamed
    );
    assert_eq!(
        reports
            .get("peer/t1")
            .unwrap()
            .foreground
            .as_ref()
            .unwrap()
            .cwd,
        "/srv/api"
    );
    let again = json!({"name": "bash", "argv": ["bash"], "cwd": "/srv/api", "shell": true});
    assert!(
        !reports
            .apply(read(&event(9, "foreground", again), &mut seen))
            .renamed
    );
    assert!(read(&event(10, "labels", json!({})), &mut seen).is_empty());
    assert!(read(&ServerEvent::Disconnected, &mut seen).is_empty());
}

#[test]
fn a_finished_terminal_loses_its_status_and_a_removed_one_its_record() {
    let mut seen = 0;
    let mut reports = TerminalReports::default();
    reports.apply(read(&launch_snapshot(), &mut seen));
    let finished = reports.apply(read(&event(6, "finished", json!({})), &mut seen));
    assert_eq!(finished.statuses, [status("peer/t1", None, false)]);
    assert!(reports.get("peer/t1").unwrap().foreground.is_none());
    reports.apply(read(&event(7, "removed", json!({})), &mut seen));
    assert!(reports.get("peer/t1").is_none());
}

#[test]
fn a_later_snapshot_drops_what_it_no_longer_lists() {
    let mut seen = 0;
    let mut reports = TerminalReports::default();
    reports.apply(read(&launch_snapshot(), &mut seen));
    let missed = ServerEvent::Event(
        json!({"method": "missed", "params": {"seq": 20, "terminals": [
        {"address": "t1", "state": "live", "status": {"state": "done"}}]}}),
    );
    let applied = reports.apply(read(&missed, &mut seen));
    assert_eq!(seen, 20);
    let done = Report {
        state: crate::features::agents::attention::AgentState::Done,
        kind: None,
        app: String::new(),
        message: String::new(),
        title: String::new(),
    };
    assert_eq!(
        applied.statuses,
        [
            status("peer/t1", None, true),
            status("t1", Some(done), true)
        ]
    );
    assert!(reports.get("peer/t1").is_none());
    assert!(read(&event(20, "finished", json!({})), &mut seen).is_empty());
}

#[test]
fn a_removed_machine_drops_its_terminals_and_a_renamed_one_moves_them() {
    let machine = |name: &str, state: &str| {
        ServerEvent::Event(
            json!({"method": "event", "params": {"seq": 30, "type": "machine",
            "data": {"id": "core-peer", "name": name, "state": state}}}),
        )
    };
    let mut seen = 0;
    let mut reports = TerminalReports::default();
    reports.apply(read(&launch_snapshot(), &mut seen));
    let renamed = reports.apply(read(&machine("build", "connected"), &mut seen));
    assert_eq!(
        renamed.statuses,
        [status("build/t1", Some(blocked()), true)]
    );
    assert!(reports.get("peer/t1").is_none());
    assert_eq!(reports.status("build/t1"), Some(&blocked()));
    let removed = reports.apply(read(&machine("build", "removed"), &mut seen));
    assert_eq!(removed.statuses, [status("build/t1", None, true)]);
    assert!(reports.get("build/t1").is_none());
    assert!(reports.get("t1").is_some());
}

#[test]
fn a_status_kept_before_its_pane_appears_lists_its_agent_once_the_pane_does() {
    use crate::chrome::state::Machine;
    use crate::features::{agents::attention::AgentState, sidebar::sidebar};
    use zenterm_core::layout::{LayoutDocument, Workspace};
    let mut seen = 0;
    let mut reports = TerminalReports::default();
    let mut shell = Shell::load(
        LayoutDocument {
            workspaces: vec![],
            core: None,
        },
        "/home/drew".into(),
    );
    let applied = reports.apply(read(&launch_snapshot(), &mut seen));
    assert!(
        applied
            .statuses
            .iter()
            .all(|s| shell.pane_at(&s.address).is_none())
    );
    let peer: Workspace = serde_json::from_value(json!({"key": "00000000-0000-0000-0000-0000000000A1",
        "folder": "/home/drew/web", "configured": false, "tabs": [{"key": "00000000-0000-0000-0000-0000000000B1",
        "drawers": {}, "floats": [], "panes": {"leaf": {"terminal": "peer/t1"}}}]}))
    .unwrap();
    let machine = Machine {
        id: "core-peer".into(),
        name: "peer".into(),
    };
    shell.reconcile(Some(machine), vec![peer]);
    let mut attention = AttentionTracker::default();
    for (pane, update) in unshown(&shell, &reports, &attention) {
        attention.adopt(pane, update, false);
    }
    let rows = sidebar::agents(
        &shell,
        &crate::features::tabs::names::Names::new(&reports, &attention),
    );
    assert_eq!(rows.len(), 1);
    assert_eq!(
        (rows[0].state, rows[0].app.as_str()),
        (AgentState::Blocked, "claude")
    );
    assert!(unshown(&shell, &reports, &attention).is_empty());
}

#[test]
fn a_status_in_a_state_this_app_does_not_know_leaves_the_kept_one_and_a_missing_state_clears_it() {
    let mut seen = 0;
    let mut reports = TerminalReports::default();
    reports.apply(read(&launch_snapshot(), &mut seen));
    let paused = json!({"status": {"state": "paused", "app": "claude"}});
    assert_eq!(read(&event(6, "status", paused), &mut seen), []);
    let again = ServerEvent::Snapshot(json!({"seq": 7, "terminals": [
        {"address": "peer/t1", "state": "live", "status": {"state": "paused"}}]}));
    let applied = reports.apply(read(&again, &mut seen));
    assert!(applied.statuses.is_empty());
    assert_eq!(reports.status("peer/t1"), Some(&blocked()));
    let applied = reports.apply(read(
        &event(8, "status", json!({"status": null})),
        &mut seen,
    ));
    assert_eq!(applied.statuses, [status("peer/t1", None, false)]);
}

#[test]
fn a_program_is_gone_when_the_server_reads_its_terminal_back_at_the_shell_or_finished() {
    let mut reports = TerminalReports::default();
    let mut seen = 0;
    let mut exits = |event: ServerEvent| reports.apply(read(&event, &mut seen)).exits;
    assert_eq!(exits(launch_snapshot()), ["t3", "t1"]);
    assert!(exits(event(6, "status", json!({"status": null}))).is_empty());
    let in_front = json!({"name": "sleep", "argv": ["sleep"], "cwd": "/", "shell": false});
    assert!(exits(event(7, "foreground", in_front)).is_empty());
    assert!(exits(event(8, "foreground", Value::Null)).is_empty());
    assert!(exits(event(9, "lost", json!({"reason": "killed"}))).is_empty());
    let at_shell = json!({"name": "bash", "argv": ["bash"], "cwd": "/", "shell": true});
    assert_eq!(exits(event(10, "foreground", at_shell)), ["peer/t1"]);
    assert!(
        exits(event(
            11,
            "restarted",
            json!({"foreground": in_front_again()})
        ))
        .is_empty()
    );
    assert!(exits(event(12, "removed", json!({}))).is_empty());
    let shell_back =
        json!({"foreground": {"name": "bash", "argv": ["bash"], "cwd": "/", "shell": true}});
    assert_eq!(exits(event(13, "restarted", shell_back)), ["peer/t1"]);
    assert_eq!(exits(event(14, "finished", json!({}))), ["peer/t1"]);
    let missed = ServerEvent::Event(
        json!({"method": "missed", "params": {"seq": 20, "terminals": [
        {"address": "t1", "state": "live", "foreground": {"shell": false}},
        {"address": "t4", "state": "lost"}, {"address": "t5", "state": "finished"}]}}),
    );
    assert_eq!(exits(missed), ["t5"]);
}

#[test]
fn a_snapshot_that_leaves_out_a_machine_not_yet_listed_ends_none_of_its_programs() {
    let mut reports = TerminalReports::default();
    let mut seen = 0;
    reports.apply(read(&launch_snapshot(), &mut seen));
    let reconnecting = ServerEvent::Snapshot(json!({"seq": 1,
        "machines": [{"id": "core-peer", "name": "peer", "state": "connected"}],
        "terminals": [{"address": "t1", "state": "live", "foreground": {"shell": false}}]}));
    assert!(
        reports
            .apply(read(&reconnecting, &mut seen))
            .exits
            .is_empty()
    );
}

#[test]
fn a_machine_renamed_or_removed_ends_no_program() {
    let mut reports = TerminalReports::default();
    let mut seen = 0;
    reports.apply(read(&launch_snapshot(), &mut seen));
    let machine = |seq: u64, name: &str, state: &str| {
        ServerEvent::Event(
            json!({"method": "event", "params": {"seq": seq, "type": "machine",
            "data": {"id": "core-peer", "name": name, "state": state}}}),
        )
    };
    let renamed = reports.apply(read(&machine(6, "air", "connected"), &mut seen));
    assert!(renamed.exits.is_empty() && reports.get("air/t1").is_some());
    let removed = reports.apply(read(&machine(7, "air", "removed"), &mut seen));
    assert!(removed.exits.is_empty() && reports.get("air/t1").is_none());
}

fn in_front_again() -> Value {
    json!({"name": "claude", "argv": ["claude"], "cwd": "/", "shell": false})
}

#[test]
fn a_machine_renamed_in_the_servers_order_ends_no_program_and_keeps_its_agent_for_a_real_exit() {
    let mut reports = TerminalReports::default();
    let mut seen = 0;
    reports.apply(read(&launch_snapshot(), &mut seen));
    let renamed = json!({"address": "book/t1", "state": "live", "labels": {"zen.pane": "1"},
        "status": {"state": "blocked", "app": "claude", "title": "Fix login"}, "foreground": in_front_again()});
    let machine = ServerEvent::Event(
        json!({"method": "event", "params": {"seq": 8, "type": "machine",
        "data": {"id": "core-peer", "name": "book", "state": "connected"}}}),
    );
    let mut on = |event: ServerEvent| reports.apply(read(&event, &mut seen));
    assert!(on(event(6, "removed", json!({}))).exits.is_empty());
    let created = ServerEvent::Event(
        json!({"method": "event", "params": {"seq": 7, "type": "created",
        "terminal": "book/t1", "data": renamed}}),
    );
    let arrived = on(created);
    assert!(arrived.exits.is_empty());
    assert_eq!(
        arrived.statuses,
        [status("book/t1", Some(blocked()), false)]
    );
    assert!(on(machine).exits.is_empty());
    let back = ServerEvent::Event(
        json!({"method": "event", "params": {"seq": 9, "type": "foreground",
        "terminal": "book/t1", "data": {"name": "bash", "argv": ["bash"], "cwd": "/", "shell": true}}}),
    );
    assert_eq!(on(back).exits, ["book/t1"]);
    assert_eq!(reports.label("book/t1"), Some(1));
}

#[test]
fn a_label_set_after_the_terminal_started_names_its_pane_token() {
    let mut reports = TerminalReports::default();
    let mut seen = 0;
    reports.apply(read(&launch_snapshot(), &mut seen));
    assert_eq!(reports.label("peer/t1"), None);
    let labeled = event(
        6,
        "labels",
        json!({"labels": {"zen.pane": "7", "probe": "x"}}),
    );
    reports.apply(read(&labeled, &mut seen));
    assert_eq!(reports.label("peer/t1"), Some(7));
}

#[test]
fn a_started_terminal_names_its_parent_on_its_own_machine_and_an_unlabeled_event_keeps_it() {
    let mut seen = 0;
    let mut reports = TerminalReports::default();
    let parent = json!({"labels": {"zen.pane": "31"}});
    let parent_event = ServerEvent::Event(json!({"jsonrpc": "2.0", "method": "event",
        "params": {"seq": 1, "terminal": "peer/t0", "type": "created", "data": parent}}));
    reports.apply(read(&parent_event, &mut seen));
    let child = json!({"labels": {"zen.pane": "32", "zen.parent": "t0"}});
    reports.apply(read(&event(2, "created", child), &mut seen));
    assert_eq!(reports.parent_label("peer/t1"), Some(31));
    reports.apply(read(
        &event(3, "labels", json!({"labels": {"zen.name": "scout"}})),
        &mut seen,
    ));
    assert_eq!(reports.parent_label("peer/t1"), Some(31));
    assert_eq!(parent_address("t1", "t0"), "t0");
    assert_eq!(parent_address("peer/t1", "other/t0"), "other/t0");
}

fn bound_shell() -> Shell {
    let local: zenterm_core::layout::Workspace = serde_json::from_value(json!({
        "key": "00000000-0000-0000-0000-0000000000A1", "folder": "/home/drew", "configured": false,
        "tabs": [{"key": "00000000-0000-0000-0000-0000000000B1", "drawers": {}, "floats": [],
                  "panes": {"leaf": {"terminal": "t1", "cwd": "/home/drew"}}}]}))
    .unwrap();
    let peer: zenterm_core::layout::Workspace = serde_json::from_value(json!({
        "key": "00000000-0000-0000-0000-0000000000A2", "folder": "/srv", "configured": false,
        "tabs": [{"key": "00000000-0000-0000-0000-0000000000B2", "drawers": {}, "floats": [],
                  "panes": {"leaf": {"terminal": "peer/t1", "cwd": "/srv"}}}]}))
    .unwrap();
    let doc = zenterm_core::layout::LayoutDocument {
        workspaces: vec![local],
        core: None,
    };
    let mut shell = Shell::load(doc, "/home/drew".into());
    let machine = super::super::state::Machine {
        id: "core-peer".into(),
        name: "peer".into(),
    };
    shell.reconcile(Some(machine), vec![peer]);
    shell
}

fn folders(shell: &Shell) -> Vec<Option<String>> {
    let saved = shell.snapshot().workspaces;
    let tabs = saved.into_iter().flat_map(|workspace| workspace.tabs);
    tabs.map(|tab| match tab.panes {
        zenterm_core::layout::Pane::Leaf(leaf) => leaf.cwd,
        _ => None,
    })
    .collect()
}

#[test]
fn a_pane_saves_the_folder_its_terminal_reports_and_keeps_it_while_none_is_reported() {
    let mut shell = bound_shell();
    let mut reports = TerminalReports::default();
    let mut seen = 0;
    reports.apply(read(&launch_snapshot(), &mut seen));
    assert!(follow_folders(&mut shell, &reports));
    let followed = [
        Some("/home/drew".to_string()),
        Some("/home/drew/web".into()),
    ];
    assert_eq!(folders(&shell), followed[..]);
    reports.apply(read(
        &event(6, "foreground", json!({"name": "zsh", "cwd": "/srv/api"})),
        &mut seen,
    ));
    assert!(follow_folders(&mut shell, &reports));
    assert_eq!(folders(&shell)[1].as_deref(), Some("/srv/api"));
    let quiet = [
        event(7, "foreground", json!({"name": "zsh", "cwd": ""})),
        event(8, "lost", json!({})),
        ServerEvent::Event(
            json!({"jsonrpc": "2.0", "method": "event", "params": {"seq": 9,
            "type": "machine", "data": {"id": "core-peer", "name": "peer", "state": "removed"}}}),
        ),
        ServerEvent::Snapshot(json!({"seq": 10, "terminals": []})),
    ];
    for event in quiet {
        reports.apply(read(&event, &mut seen));
        assert!(!follow_folders(&mut shell, &reports), "{event:?}");
    }
    assert_eq!(folders(&shell)[1].as_deref(), Some("/srv/api"));
    let restored = Shell::load(shell.snapshot(), "/home/drew".into());
    assert_eq!(folders(&restored)[1].as_deref(), Some("/srv/api"));
}
