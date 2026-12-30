use super::{Documents, LayoutSync, Machine, Peer, Reach, Shown, Stored, WriteError};
use serde_json::{Value, json};
use std::cell::{Cell, RefCell};
use std::collections::{HashMap, HashSet};
use std::rc::Rc;
use zenterm_core::layout::{Axis, LayoutDocument, Pane, Terminal, WRITE_RETRIES, Workspace};

const LINUX: &str = "core-linux";
const AIR: &str = "core-air";
const DESK: &str = "core-desk";

const ABSENT: Stored = Stored {
    json: None,
    version: 0,
};

#[derive(Default)]
pub(crate) struct Fake {
    held: RefCell<HashMap<Machine, Stored>>,
    writes: RefCell<Vec<Machine>>,
    reads: RefCell<Vec<Machine>>,
    down: RefCell<HashSet<Machine>>,
    racing: Cell<usize>,
}

impl Fake {
    pub(crate) fn put(&self, machine: Option<&str>, value: &Value) {
        let mut held = self.held.borrow_mut();
        let stored = held.entry(machine.map(str::to_string)).or_insert(ABSENT);
        stored.json = Some(serde_json::to_vec(value).unwrap());
        stored.version += 1;
    }
    fn bytes(&self, machine: Option<&str>) -> Vec<u8> {
        let held = self.held.borrow();
        held[&machine.map(str::to_string)].json.clone().unwrap()
    }
    fn version(&self, machine: Option<&str>) -> u64 {
        self.held.borrow()[&machine.map(str::to_string)].version
    }
    fn json(&self, machine: Option<&str>) -> Value {
        serde_json::from_slice(&self.bytes(machine)).unwrap()
    }
    fn layout(&self, machine: Option<&str>) -> LayoutDocument {
        LayoutDocument::decode(&self.bytes(machine)).unwrap()
    }
    fn written(&self) -> Vec<Machine> {
        self.writes.borrow().clone()
    }
}

impl Documents for Rc<Fake> {
    fn read(&self, machine: Option<&str>) -> Result<Stored, String> {
        let machine = machine.map(str::to_string);
        self.reads.borrow_mut().push(machine.clone());
        if self.down.borrow().contains(&machine) {
            return Err("unreachable".into());
        }
        Ok(self.held.borrow().get(&machine).cloned().unwrap_or(ABSENT))
    }
    fn write(&self, machine: Option<&str>, json: &[u8], version: u64) -> Result<u64, WriteError> {
        let machine = machine.map(str::to_string);
        if self.down.borrow().contains(&machine) {
            return Err(WriteError::Failed("unreachable".into()));
        }
        let mut held = self.held.borrow_mut();
        let stored = held.entry(machine.clone()).or_insert(ABSENT);
        if self.racing.get() > 0 {
            self.racing.set(self.racing.get() - 1);
            stored.version += 1;
        }
        if stored.version != version {
            return Err(WriteError::Conflict);
        }
        stored.json = Some(json.to_vec());
        stored.version += 1;
        self.writes.borrow_mut().push(machine);
        Ok(stored.version)
    }
}

fn key(n: u8) -> String {
    format!("00000000-0000-0000-0000-0000000000{n:02X}")
}

fn single(n: u8, folder: &str, terminal: &str) -> Value {
    json!({"key": key(n), "folder": folder, "configured": false, "tabs": [
        {"key": key(n + 0x10), "drawers": {}, "floats": [], "panes": {"leaf": {"terminal": terminal, "cwd": folder}}}]})
}

fn local_doc() -> Value {
    json!({"schema": 2, "core": LINUX, "workspaces": [
        single(0x01, "/home/d", "t5"), single(0x02, "/home/d/dev", "t6")]})
}

fn air_doc() -> Value {
    json!({"schema": 4, "core": AIR, "workspaces": [
        {"key": key(0xA1), "folder": "/Users/d/web", "configured": true, "pinnedName": "Home Page",
         "worktree": {"parentTitle": "web", "parentFolder": "/Users/d/web", "name": "film"},
         "tabs": [{"key": key(0xB1), "name": "showcase", "recipe": {"tab": 2},
            "drawers": {"bottom": {"terminal": "t9", "cwd": "/Users/d"}},
            "panes": {"split": {"axis": "vertical", "ratio": 0.5,
                "a": {"leaf": {"terminal": "t13yn", "cwd": "/Users/d/web"}},
                "b": {"leaf": {"page": {"url": "http://127.0.0.1:3010/", "token": 7, "agentID": "claude",
                    "parent": "core-desk/t1r", "sessionState": "AAEC"}}}}},
            "floats": [
                {"pane": {"terminal": "t146z", "record": {"name": "film-dev", "outlivesParent": false}}},
                {"pane": {"terminal": "core-desk/t1r"}},
                {"pane": {"terminal": "core-linux/t5"}},
                {"pane": {"page": {"url": "file:///tmp/notes.md", "token": 8}}}]}]},
        single(0xA2, "/Users/d/docs", "t147k")]})
}

fn desk_doc() -> Value {
    json!({"schema": 2, "core": DESK, "workspaces": [
        single(0xD1, "/home/d/dev", "t1r"), single(0xA2, "/copy/of/air", "t2"), single(0x02, "/copy/of/local", "t3")]})
}

fn peers() -> Vec<Peer> {
    let peer = |id: &str, name: &str| Peer {
        id: id.into(),
        name: name.into(),
        reach: Reach::Connected,
        home: None,
    };
    vec![peer(AIR, "air"), peer(DESK, "desk")]
}

fn air() -> Machine {
    Some(AIR.into())
}

fn desk() -> Machine {
    Some(DESK.into())
}

fn three_machines() -> Rc<Fake> {
    let fake = Rc::new(Fake::default());
    fake.put(None, &local_doc());
    fake.put(Some(AIR), &air_doc());
    fake.put(Some(DESK), &desk_doc());
    fake
}

fn launched(fake: &Rc<Fake>) -> (LayoutSync<Rc<Fake>>, Vec<Shown>) {
    let mut sync = LayoutSync::new(fake.clone(), Some(LINUX.into()));
    sync.refresh(&None);
    let mut shows = sync.settle();
    for machine in sync.machines_changed(peers()) {
        sync.refresh(&machine)
    }
    shows.extend(sync.settle());
    for shown in &shows {
        if let Some(workspaces) = &shown.workspaces {
            sync.showing(&shown.machine, workspaces.clone())
        }
    }
    (sync, shows)
}

fn of(shows: &[Shown], machine: &Machine) -> Vec<Workspace> {
    shown(shows, machine).workspaces.clone().unwrap()
}

fn shown<'a>(shows: &'a [Shown], machine: &Machine) -> &'a Shown {
    shows
        .iter()
        .find(|shown| shown.machine == *machine)
        .unwrap()
}

fn addresses(workspace: &Workspace) -> Vec<String> {
    let tabs = workspace.tabs.iter();
    tabs.flat_map(|tab| tab.terminals())
        .filter_map(|terminal| terminal.terminal.clone())
        .collect()
}

fn keys(workspaces: &[Workspace]) -> Vec<String> {
    let keys = workspaces.iter();
    keys.map(|workspace| workspace.key.to_string().to_uppercase())
        .collect()
}

fn leaf(address: &str) -> Pane {
    Pane::Leaf(Box::new(Terminal {
        cwd: None,
        terminal: Some(address.into()),
        pane: Some(41),
        record: None,
        page: None,
    }))
}

fn split_second_workspace(workspaces: &mut [Workspace], address: &str) {
    let tab = &mut workspaces[1].tabs[0];
    tab.panes = Pane::Split {
        axis: Axis::Vertical,
        ratio: 0.5,
        a: Box::new(tab.panes.clone()),
        b: Box::new(leaf(address)),
    };
}

#[test]
fn launch_shows_each_workspace_once_under_its_machine_in_this_servers_addresses() {
    let fake = three_machines();
    let (_, shows) = launched(&fake);
    let machines: Vec<_> = shows.iter().map(|shown| shown.machine.clone()).collect();
    assert_eq!(machines, [None, air(), desk()]);
    let names: Vec<_> = shows.iter().map(|shown| shown.name.as_deref()).collect();
    assert_eq!(names, [None, Some("air"), Some("desk")]);
    assert_eq!(keys(&of(&shows, &None)), [key(0x01), key(0x02)]);
    assert_eq!(keys(&of(&shows, &air())), [key(0xA1), key(0xA2)]);
    assert_eq!(keys(&of(&shows, &desk())), [key(0xD1)]);
    assert_eq!(addresses(&of(&shows, &None)[0]), ["t5"]);
    assert_eq!(
        addresses(&of(&shows, &air())[0]),
        ["air/t13yn", "air/t9", "air/t146z", "desk/t1r", "t5"]
    );
    assert_eq!(addresses(&of(&shows, &desk())[0]), ["desk/t1r"]);
    assert!(fake.written().is_empty());
}

#[test]
fn an_edit_of_this_servers_workspace_writes_only_this_servers_document() {
    let fake = three_machines();
    let (mut sync, shows) = launched(&fake);
    let mut mine = of(&shows, &None);
    mine[0].pinned_name = Some("renamed here".into());
    sync.edited(&None, mine, 1);
    assert_eq!(fake.written(), [None]);
    assert_eq!((fake.version(Some(AIR)), fake.version(Some(DESK))), (1, 1));
    let stored = fake.layout(None);
    assert_eq!(
        stored.workspaces[0].pinned_name.as_deref(),
        Some("renamed here")
    );
    assert_eq!(keys(&stored.workspaces), [key(0x01), key(0x02)]);
    assert_eq!(stored.core.as_deref(), Some(LINUX));
    assert!(sync.settle().is_empty());
}

#[test]
fn an_edit_of_a_peer_workspace_writes_only_that_peers_document_in_its_own_addresses() {
    let fake = three_machines();
    let (mut sync, shows) = launched(&fake);
    let mut theirs = of(&shows, &air());
    theirs[0].tabs[0].name = Some("film".into());
    split_second_workspace(&mut theirs, "air/t200");
    sync.edited(&air(), theirs, 1);
    assert_eq!(fake.written(), [air()]);
    assert_eq!((fake.version(None), fake.version(Some(DESK))), (1, 1));
    let stored = fake.layout(Some(AIR));
    assert_eq!(
        addresses(&stored.workspaces[0]),
        ["t13yn", "t9", "t146z", "core-desk/t1r", "core-linux/t5"]
    );
    assert_eq!(addresses(&stored.workspaces[1]), ["t147k", "t200"]);
    assert_eq!(stored.workspaces[0].tabs[0].name.as_deref(), Some("film"));
    assert!(!fake.json(Some(AIR)).to_string().contains("air/"));
    assert_eq!(
        fake.layout(None),
        LayoutDocument::decode(&serde_json::to_vec(&local_doc()).unwrap()).unwrap()
    );
}

#[test]
fn pages_floats_and_fields_the_app_does_not_draw_survive_its_write() {
    let fake = three_machines();
    let (mut sync, shows) = launched(&fake);
    let mut theirs = of(&shows, &air());
    theirs[0].tabs[0].name = Some("film".into());
    split_second_workspace(&mut theirs, "air/t200");
    sync.edited(&air(), theirs, 1);
    let mut expected = air_doc();
    expected["workspaces"][0]["tabs"][0]["name"] = json!("film");
    expected["workspaces"][1]["tabs"][0]["panes"] = json!({"split": {"axis": "vertical", "ratio": 0.5,
        "a": {"leaf": {"terminal": "t147k", "cwd": "/Users/d/docs"}}, "b": {"leaf": {"terminal": "t200"}}}});
    assert_eq!(fake.json(Some(AIR)), expected);
    let tab = &fake.layout(Some(AIR)).workspaces[0].tabs[0];
    assert_eq!(tab.floats.len(), 4);
    assert_eq!(tab.pages_by_token().len(), 2);
}

#[test]
fn a_workspace_hidden_as_a_duplicate_stays_in_its_document() {
    let fake = three_machines();
    let (mut sync, shows) = launched(&fake);
    let mut theirs = of(&shows, &desk());
    theirs[0].name = Some("dev".into());
    sync.edited(&desk(), theirs, 1);
    assert_eq!(fake.written(), [desk()]);
    let stored = fake.layout(Some(DESK));
    assert_eq!(keys(&stored.workspaces), [key(0xD1), key(0xA2), key(0x02)]);
    assert_eq!(stored.workspaces[0].name.as_deref(), Some("dev"));
    assert_eq!(addresses(&stored.workspaces[1]), ["t2"]);
}

#[test]
fn a_document_from_a_newer_app_is_never_shown_or_written() {
    let fake = three_machines();
    let mut newer = air_doc();
    newer["schema"] = json!(6);
    fake.put(Some(AIR), &newer);
    let (mut sync, shows) = launched(&fake);
    assert!(shows.iter().all(|shown| shown.machine != air()));
    sync.edited(&air(), vec![], 1);
    assert!(fake.written().is_empty());
    assert_eq!(fake.json(Some(AIR)), newer);
}

#[test]
fn a_document_that_turns_newer_under_a_write_hides_and_keeps_its_content() {
    let fake = three_machines();
    let (mut sync, shows) = launched(&fake);
    let mut newer = air_doc();
    newer["schema"] = json!(6);
    newer["workspaces"][0]["somethingNew"] = json!(true);
    fake.put(Some(AIR), &newer);
    let mut theirs = of(&shows, &air());
    theirs[0].pinned_name = Some("renamed here".into());
    sync.edited(&air(), theirs.clone(), 1);
    assert!(fake.written().is_empty());
    assert_eq!(fake.json(Some(AIR)), newer);
    assert!(sync.holds_newer_layout(AIR));
    let hidden = sync.settle();
    assert_eq!(shown(&hidden, &air()).workspaces, None);
    assert_eq!(keys(&of(&hidden, &desk())), [key(0xD1), key(0xA2)]);
    sync.edited(&air(), theirs, 2);
    assert!(fake.written().is_empty());
    assert_eq!(fake.json(Some(AIR)), newer);
}

#[test]
fn an_unreadable_peer_document_is_never_shown_or_written() {
    let fake = three_machines();
    let damaged = json!({"schema": 2, "workspaces": [{"key": key(0xA1), "folder": "/", "configured": false, "tabs": []}]});
    fake.put(Some(AIR), &damaged);
    let (mut sync, shows) = launched(&fake);
    assert!(shows.iter().all(|shown| shown.machine != air()));
    sync.edited(&air(), vec![], 1);
    assert!(fake.written().is_empty());
    assert_eq!(fake.json(Some(AIR)), damaged);
}

#[test]
fn a_machine_holds_a_newer_layout_until_a_reread_finds_one_this_app_reads() {
    let fake = three_machines();
    let mut newer = air_doc();
    newer["schema"] = json!(6);
    fake.put(Some(AIR), &newer);
    let (mut sync, _) = launched(&fake);
    assert!(sync.holds_newer_layout(AIR));
    assert!(!sync.holds_newer_layout(DESK));
    fake.put(Some(AIR), &air_doc());
    let machine = sync.changed("zenterm", Some("air"), 2).unwrap();
    sync.refresh(&machine);
    assert!(!sync.holds_newer_layout(AIR));
    fake.put(Some(AIR), &newer);
    sync.refresh(&machine);
    assert!(sync.holds_newer_layout(AIR));
}

#[test]
fn a_document_event_rereads_that_machine_and_shows_what_changed() {
    let fake = three_machines();
    let (mut sync, _) = launched(&fake);
    assert_eq!(sync.changed("zenterm", Some("air"), 1), None);
    assert_eq!(sync.changed("settings", Some("air"), 2), None);
    assert_eq!(sync.changed("zenterm", Some("pro"), 2), None);
    assert_eq!(sync.changed("zenterm", None, 2), Some(None));
    let mut edited = air_doc();
    edited["workspaces"][0]["tabs"][0]["name"] = json!("renamed on the Mac");
    edited["workspaces"]
        .as_array_mut()
        .unwrap()
        .push(single(0xA3, "/Users/d/new", "t300"));
    fake.put(Some(AIR), &edited);
    let machine = sync.changed("zenterm", Some("air"), 2).unwrap();
    assert_eq!(machine, air());
    sync.refresh(&machine);
    let shows = sync.settle();
    assert_eq!(shows.len(), 1);
    let theirs = of(&shows, &air());
    assert_eq!(keys(&theirs), [key(0xA1), key(0xA2), key(0xA3)]);
    assert_eq!(
        theirs[0].tabs[0].name.as_deref(),
        Some("renamed on the Mac")
    );
    assert_eq!(addresses(&theirs[2]), ["air/t300"]);
    assert!(fake.written().is_empty());
    assert!(sync.settle().is_empty());
}

#[test]
fn a_conflict_rereads_and_merges_onto_the_other_writers_change() {
    let fake = three_machines();
    let (mut sync, shows) = launched(&fake);
    let mut on_the_mac = air_doc();
    on_the_mac["workspaces"][0]["tabs"][0]["floats"]
        .as_array_mut()
        .unwrap()
        .push(json!({"pane": {"terminal": "t500"}}));
    on_the_mac["workspaces"]
        .as_array_mut()
        .unwrap()
        .push(single(0xA3, "/Users/d/new", "t300"));
    fake.put(Some(AIR), &on_the_mac);
    let mut theirs = of(&shows, &air());
    theirs[0].tabs[0].name = Some("film".into());
    sync.edited(&air(), theirs, 1);
    assert_eq!(fake.written(), [air()]);
    assert_eq!(fake.version(Some(AIR)), 3);
    let mut expected = on_the_mac;
    expected["workspaces"][0]["tabs"][0]["name"] = json!("film");
    assert_eq!(fake.json(Some(AIR)), expected);
    let shows = sync.settle();
    assert_eq!(keys(&of(&shows, &air())), [key(0xA1), key(0xA2), key(0xA3)]);
    assert_eq!(shows[0].after_edit, 1);
}

#[test]
fn a_write_that_keeps_conflicting_stops_and_is_written_on_the_next_reread() {
    let fake = three_machines();
    let (mut sync, shows) = launched(&fake);
    fake.racing.set(WRITE_RETRIES + 1);
    let mut theirs = of(&shows, &air());
    theirs[0].tabs[0].name = Some("film".into());
    sync.edited(&air(), theirs, 1);
    assert!(fake.written().is_empty());
    assert_eq!(fake.racing.get(), 0);
    assert!(sync.settle().is_empty());
    assert_eq!(sync.stale(), [air()]);
    sync.refresh(&air());
    assert_eq!(fake.written(), [air()]);
    assert_eq!(
        fake.layout(Some(AIR)).workspaces[0].tabs[0].name.as_deref(),
        Some("film")
    );
    assert!(sync.stale().is_empty());
}

#[test]
fn an_edit_whose_write_fails_is_not_replaced_by_a_reread_and_is_written_later() {
    let fake = three_machines();
    let (mut sync, shows) = launched(&fake);
    fake.down.borrow_mut().insert(air());
    let mut theirs = of(&shows, &air());
    theirs[0].tabs[0].name = Some("film".into());
    sync.edited(&air(), theirs, 1);
    assert!(fake.written().is_empty());
    sync.refresh(&air());
    assert!(sync.settle().is_empty());
    assert_eq!(sync.stale(), [air()]);
    fake.down.borrow_mut().clear();
    let mut on_the_mac = air_doc();
    on_the_mac["workspaces"][1]["name"] = json!("docs");
    fake.put(Some(AIR), &on_the_mac);
    sync.refresh(&air());
    assert_eq!(fake.written(), [air()]);
    let stored = fake.layout(Some(AIR));
    assert_eq!(stored.workspaces[0].tabs[0].name.as_deref(), Some("film"));
    assert_eq!(stored.workspaces[1].name.as_deref(), Some("docs"));
    let shows = sync.settle();
    assert_eq!(of(&shows, &air())[1].name.as_deref(), Some("docs"));
}

#[test]
fn a_machine_that_leaves_keeps_its_workspaces_unwritten_until_it_returns_and_a_removed_one_hides_them()
 {
    let fake = three_machines();
    let (mut sync, shows) = launched(&fake);
    let mut away = peers();
    away[0].reach = Reach::Offline;
    assert!(sync.machines_changed(away).is_empty());
    assert_eq!(sync.settle(), []);
    let mut theirs = of(&shows, &air());
    theirs[0].tabs[0].name = Some("film".into());
    sync.edited(&air(), theirs.clone(), 1);
    assert_eq!(sync.settle(), []);
    assert!(fake.written().is_empty());
    assert!(sync.stale().is_empty());
    let mut meanwhile = air_doc();
    let added = single(0xA3, "/Users/d/new", "t200");
    meanwhile["workspaces"].as_array_mut().unwrap().push(added);
    fake.put(Some(AIR), &meanwhile);
    assert_eq!(sync.machine_changed(AIR, "air", "connected", None), [air()]);
    sync.refresh(&air());
    assert_eq!(fake.written(), [air()]);
    let all = [key(0xA1), key(0xA2), key(0xA3)];
    assert_eq!(keys(&fake.layout(Some(AIR)).workspaces), all);
    assert_eq!(keys(&of(&sync.settle(), &air())), all);
    assert_eq!(
        fake.layout(Some(AIR)).workspaces[0].tabs[0].name.as_deref(),
        Some("film")
    );
    assert!(sync.machine_changed(AIR, "air", "removed", None).is_empty());
    let gone = sync.settle();
    assert_eq!(shown(&gone, &air()).workspaces, None);
    assert_eq!(keys(&of(&gone, &desk())), [key(0xD1), key(0xA2)]);
    assert_eq!(fake.written(), [air()]);
}

#[test]
fn a_machine_away_before_its_first_read_shows_nothing_until_it_returns() {
    let fake = three_machines();
    let mut sync = LayoutSync::new(fake.clone(), Some(LINUX.into()));
    sync.refresh(&None);
    sync.settle();
    let mut away = peers();
    away[0].reach = Reach::Offline;
    sync.machines_changed(away);
    sync.refresh(&desk());
    let first = sync.settle();
    assert!(first.iter().all(|shown| shown.machine != air()));
    assert_eq!(keys(&of(&first, &desk())), [key(0xD1), key(0xA2)]);
    assert_eq!(sync.machine_changed(AIR, "air", "connected", None), [air()]);
    sync.refresh(&air());
    assert_eq!(keys(&of(&sync.settle(), &air())), [key(0xA1), key(0xA2)]);
}

#[test]
fn a_renamed_machine_shows_its_terminals_under_the_new_name() {
    let fake = three_machines();
    let (mut sync, _) = launched(&fake);
    assert!(
        sync.machine_changed(AIR, "book", "connected", None)
            .is_empty()
    );
    let shows = sync.settle();
    assert_eq!(shows[0].name.as_deref(), Some("book"));
    assert_eq!(addresses(&of(&shows, &air())[0])[0], "book/t13yn");
    assert!(fake.written().is_empty());
}

#[test]
fn a_first_write_onto_a_document_the_app_never_read_removes_nothing() {
    let fake = three_machines();
    fake.down.borrow_mut().insert(None);
    let mut sync = LayoutSync::new(fake.clone(), Some(LINUX.into()));
    sync.refresh(&None);
    assert!(sync.settle().is_empty());
    let fresh: Workspace = serde_json::from_value(single(0x09, "/home/d/new", "t77")).unwrap();
    sync.edited(&None, vec![fresh], 1);
    assert!(fake.written().is_empty());
    fake.down.borrow_mut().clear();
    sync.refresh(&None);
    assert_eq!(fake.written(), [None]);
    assert_eq!(
        keys(&fake.layout(None).workspaces),
        [key(0x09), key(0x01), key(0x02)]
    );
    assert_eq!(
        keys(&of(&sync.settle(), &None)),
        [key(0x09), key(0x01), key(0x02)]
    );
}

#[test]
fn without_this_servers_id_only_this_servers_document_syncs() {
    let fake = three_machines();
    let mut sync = LayoutSync::new(fake.clone(), None);
    sync.refresh(&None);
    assert!(sync.machines_changed(peers()).is_empty());
    let shows = sync.settle();
    assert_eq!(shows.len(), 1);
    assert_eq!(shows[0].machine, None);
    assert_eq!(*fake.reads.borrow(), [None]);
}
