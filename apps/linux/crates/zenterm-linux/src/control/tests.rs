use super::closing::{Target, last_heard};
use super::floats::ParentFailure;
use super::handler::{Handler, Main, Server, Tokens, pane_run};
use super::read_line;
use super::scene::{At, Binding, Change, Scene};
use super::socket::{self, SocketChoice};
use crate::chrome::{
    state::{Floated, Machine, Shell},
    terminals::{self, Fact, Foreground, TerminalReports},
};
use crate::features::{
    agents::attention::AttentionTracker, agents::lineage::LiveAgents, tabs::names::Names,
};
use serde_json::{Value, json};
use std::collections::HashMap;
use std::fs;
use std::io::{BufReader, ErrorKind};
use std::os::unix::fs::{MetadataExt, PermissionsExt};
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::PathBuf;
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::{Arc, Mutex};
use zenterm_core::control::{ControlError, ViewServer};
use zenterm_core::layout::{LayoutDocument, Record};
use zenterm_core::xdg::XdgPaths;
use zenterm_server_client::RunRequest;

static NEXT: AtomicU32 = AtomicU32::new(0);

fn scratch() -> PathBuf {
    let dir = std::env::temp_dir().join(format!(
        "zt-control-{}-{}",
        std::process::id(),
        NEXT.fetch_add(1, Ordering::Relaxed)
    ));
    let _ = fs::remove_dir_all(&dir);
    dir
}

#[test]
fn a_missing_socket_folder_is_made_private() {
    let dir = scratch();
    let folder = dir.join("zen-term");
    socket::private_folder(&folder, socket::own_uid()).unwrap();
    assert_eq!(fs::metadata(&folder).unwrap().mode() & 0o777, 0o700);
    fs::set_permissions(&folder, fs::Permissions::from_mode(0o755)).unwrap();
    socket::private_folder(&folder, socket::own_uid()).unwrap();
    assert_eq!(fs::metadata(&folder).unwrap().mode() & 0o777, 0o700);
    let refused = socket::private_folder(&folder, socket::own_uid() + 1).unwrap_err();
    assert!(refused.to_string().contains("another user"), "{refused}");
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn a_dead_socket_is_replaced_and_a_live_one_kept() {
    let dir = scratch();
    let paths = XdgPaths {
        config: dir.join("config"),
        state: dir.join("state"),
        runtime: dir.join("zen-term"),
    };
    socket::private_folder(&paths.runtime, socket::own_uid()).unwrap();
    let path = paths.control_socket("app");
    drop(UnixListener::bind(&path).unwrap());
    assert!(path.exists());
    let flavor = SocketChoice::Flavor("app".into());
    let bound = socket::listen(&flavor, &paths, socket::own_uid(), 4242).unwrap();
    assert_eq!(bound.path, path);
    assert_eq!(fs::metadata(&path).unwrap().mode() & 0o777, 0o600);
    let second = socket::listen(&flavor, &paths, socket::own_uid(), 4242).unwrap();
    assert_eq!(second.path, paths.control_socket("4242"));
    let in_use = socket::bind(&path).err().unwrap();
    assert_eq!(in_use.kind(), ErrorKind::AddrInUse);
    drop(second);
    drop(bound);
    assert!(!path.exists());
    assert!(!paths.control_socket("4242").exists());
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn a_named_socket_leaves_its_folder_mode_alone() {
    let dir = scratch();
    let shared = dir.join("shared");
    fs::create_dir_all(&shared).unwrap();
    fs::set_permissions(&shared, fs::Permissions::from_mode(0o755)).unwrap();
    let paths = XdgPaths {
        config: dir.join("config"),
        state: dir.join("state"),
        runtime: dir.join("zen-term"),
    };
    let named = SocketChoice::Path(shared.join("ctl.sock"));
    let bound = socket::listen(&named, &paths, socket::own_uid(), 1).unwrap();
    assert_eq!(fs::metadata(&shared).unwrap().mode() & 0o777, 0o755);
    assert_eq!(fs::metadata(&bound.path).unwrap().mode() & 0o777, 0o600);
    let fresh = SocketChoice::Path(dir.join("new/ctl.sock"));
    let made = socket::listen(&fresh, &paths, socket::own_uid(), 1).unwrap();
    assert_eq!(fs::metadata(dir.join("new")).unwrap().mode() & 0o777, 0o700);
    drop((bound, made));
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn a_file_in_the_socket_place_is_not_removed() {
    let dir = scratch();
    fs::create_dir_all(&dir).unwrap();
    let path = dir.join("control.app.sock");
    fs::write(&path, b"keep").unwrap();
    assert_eq!(
        socket::bind(&path).err().unwrap().kind(),
        ErrorKind::AlreadyExists
    );
    assert_eq!(fs::read(&path).unwrap(), b"keep");
    fs::remove_dir_all(dir).unwrap();
}

#[test]
fn a_connection_names_its_own_user() {
    let (a, _b) = UnixStream::pair().unwrap();
    assert_eq!(socket::peer_uid(&a), Some(socket::own_uid()));
}

#[test]
fn a_session_names_its_own_flavor() {
    assert_eq!(socket::flavor(None), "app");
    assert_eq!(socket::flavor(Some("smoke 1/x")), "session-smoke_1_x");
}

#[test]
fn lines_split_on_newlines_and_stop_past_the_limit() {
    let mut two = BufReader::new(&b"{\"a\":1}\n{\"b\":2}"[..]);
    assert_eq!(read_line(&mut two).unwrap().unwrap(), b"{\"a\":1}\n");
    assert_eq!(read_line(&mut two).unwrap().unwrap(), b"{\"b\":2}");
    assert!(read_line(&mut two).unwrap().is_none());
    let long = vec![b'x'; zenterm_core::control::ControlWire::MAX_LINE_LENGTH + 10];
    let error = read_line(&mut BufReader::new(&long[..])).unwrap_err();
    assert_eq!(error.kind(), ErrorKind::InvalidData);
}

#[derive(Default)]
struct FakeServer {
    terminals: Mutex<Vec<Value>>,
    runs: Mutex<Vec<RunRequest>>,
    kills: Mutex<Vec<String>>,
    lifetimes: Mutex<Vec<(String, bool)>>,
    refuse_lifetimes: Mutex<Option<ParentFailure>>,
    ended: Mutex<Vec<String>>,
}

impl FakeServer {
    fn add(&self, terminal: Value) {
        self.terminals.lock().unwrap().push(terminal);
    }
}

impl Server for Arc<FakeServer> {
    fn terminals(&self) -> Result<Vec<Value>, String> {
        Ok(self.terminals.lock().unwrap().clone())
    }
    fn terminal(&self, address: &str) -> Result<Value, String> {
        self.terminals
            .lock()
            .unwrap()
            .iter()
            .find(|t| t["address"] == address)
            .cloned()
            .ok_or_else(|| "not_found".to_string())
    }
    fn run(&self, request: &RunRequest) -> Result<String, String> {
        let mut runs = self.runs.lock().unwrap();
        runs.push(request.clone());
        let address = format!("t{}", 100 + runs.len());
        self.add(json!({"address": address, "state": "live", "labels": request.labels, "cwd": request.cwd}));
        Ok(address)
    }
    fn kill(&self, address: &str) -> Result<(), String> {
        self.kills.lock().unwrap().push(address.to_string());
        Ok(())
    }
    fn end_with_parent(&self, address: &str, ends: bool) -> Result<(), ParentFailure> {
        if let Some(failure) = self.refuse_lifetimes.lock().unwrap().clone() {
            return Err(failure);
        }
        self.lifetimes
            .lock()
            .unwrap()
            .push((address.to_string(), ends));
        Ok(())
    }
    fn has_ended(&self, address: &str) -> bool {
        self.ended.lock().unwrap().iter().any(|a| a == address)
    }
}

struct World {
    shell: Shell,
    bound: HashMap<i64, Binding>,
    agents: LiveAgents,
    changes: Vec<Change>,
}

#[derive(Clone)]
struct FakeMain(Arc<Mutex<World>>);

impl Main for FakeMain {
    fn call<R: Send + 'static>(
        &self,
        work: Box<dyn FnOnce(&mut Scene) -> R + Send>,
    ) -> Result<R, ControlError> {
        let mut world = self.0.lock().unwrap();
        let World {
            shell,
            bound,
            agents,
            ..
        } = &mut *world;
        let (reports, attention) = (TerminalReports::default(), AttentionTracker::default());
        let mut scene = Scene {
            shell,
            bound,
            names: Names::new(&reports, &attention),
            agents,
            size: (1200., 800.),
            changes: vec![],
        };
        let result = work(&mut scene);
        let changes = scene.changes;
        world.changes.extend(changes);
        Ok(result)
    }
}

struct Rig {
    server: Arc<FakeServer>,
    world: Arc<Mutex<World>>,
    handler: Handler<Arc<FakeServer>, FakeMain>,
    next: i64,
}

impl Rig {
    fn new() -> Self {
        let shell = Shell::load(
            LayoutDocument {
                workspaces: vec![],
                core: None,
            },
            "/work".into(),
        );
        let first = shell.page().focus;
        let world = Arc::new(Mutex::new(World {
            shell,
            bound: HashMap::from([(
                first,
                Binding {
                    token: 1,
                    address: Some("t1".into()),
                },
            )]),
            agents: LiveAgents::default(),
            changes: vec![],
        }));
        let server = Arc::new(FakeServer::default());
        server.add(
            json!({"address": "t1", "state": "live", "title": "zsh", "labels": {"zen.pane": "1"},
            "foreground": {"pid": 77, "name": "zsh", "shell": true, "cwd": "/work"}}),
        );
        let tokens = Arc::new(Tokens::default());
        tokens.observe(1);
        Self {
            handler: Handler {
                server: server.clone(),
                main: FakeMain(world.clone()),
                tokens,
                socket: "/run/zen-term/control.app.sock".into(),
                view: ViewServer {
                    executable: "/usr/bin/zenterm-server".into(),
                    session: Some("smoke".into()),
                },
            },
            server,
            world,
            next: 0,
        }
    }

    fn send(&mut self, cmd: &str, args: Value) -> Value {
        self.next += 1;
        let line = json!({"v": 1, "id": self.next, "cmd": cmd, "args": args}).to_string();
        let reply: Value = serde_json::from_slice(&self.handler.respond(line.as_bytes())).unwrap();
        assert_eq!(reply["id"], self.next);
        reply
    }

    fn send_as(&mut self, pane: i64, cmd: &str, args: Value) -> Value {
        self.next += 1;
        let line = json!({"v": 1, "id": self.next, "cmd": cmd, "args": args,
            "caller": {"pane": pane, "cwd": "/work"}});
        serde_json::from_slice(&self.handler.respond(line.to_string().as_bytes())).unwrap()
    }

    fn send_relayed(&mut self, terminal: &str, cmd: &str, args: Value) -> Value {
        self.next += 1;
        let line = json!({"v": 1, "id": self.next, "cmd": cmd, "args": args,
            "caller": {"terminal": terminal}});
        serde_json::from_slice(&self.handler.respond(line.to_string().as_bytes())).unwrap()
    }

    fn ok(&mut self, cmd: &str, args: Value) -> Value {
        let reply = self.send(cmd, args);
        assert_eq!(reply["ok"], true, "{cmd}: {reply}");
        reply["result"].clone()
    }

    fn refused(&mut self, cmd: &str, args: Value) -> Value {
        let reply = self.send(cmd, args);
        assert_eq!(reply["ok"], false, "{cmd}: {reply}");
        reply["error"].clone()
    }

    fn zen_terminal(&self, address: &str, token: i64, labels: Value) {
        let mut labels = labels;
        labels["zen.pane"] = json!(token.to_string());
        self.server.add(
            json!({"address": address, "state": "live", "labels": labels, "cwd": "/work/app",
            "foreground": {"pid": 90, "name": "sh", "shell": true}}),
        );
    }

    fn view(&mut self) -> Value {
        self.ok("view", json!({}))
    }
}

fn tabs(view: &Value) -> Vec<Value> {
    view["windows"][0]["workspaces"][0]["tabs"]
        .as_array()
        .unwrap()
        .clone()
}

#[test]
fn requests_that_are_not_commands_get_errors() {
    let mut rig = Rig::new();
    let reply: Value = serde_json::from_slice(&rig.handler.respond(b"not json\n")).unwrap();
    assert_eq!(reply["ok"], false);
    assert_eq!(reply["id"], Value::Null);
    assert_eq!(reply["error"]["code"], "bad_request");
    let unknown = rig.refused("tab.explode", json!({}));
    assert_eq!(unknown["code"], "unknown_command");
    let page = rig.refused("page.resize", json!({"viewport": "fill"}));
    assert_eq!(page["code"], "refused");
    assert!(page["message"].as_str().unwrap().contains("page.resize"));
}

#[test]
fn view_shows_the_window_with_tokens_addresses_and_the_server() {
    let mut rig = Rig::new();
    let view = rig.view();
    assert_eq!(
        view["server"],
        json!({"executable": "/usr/bin/zenterm-server", "session": "smoke"})
    );
    let window = &view["windows"][0];
    assert_eq!(window["id"], "w1");
    assert_eq!(window["key"], true);
    let workspace = &window["workspaces"][0];
    assert_eq!(workspace["folder"], "/work");
    assert_eq!(workspace["active"], true);
    let pane = &tabs(&view)[0]["panes"][0];
    assert_eq!(pane["token"], 1);
    assert_eq!(pane["address"], "t1");
    assert_eq!(pane["title"], "zsh");
    assert_eq!(pane["busy"], false);
    assert_eq!(pane["process"], json!({"pid": 77, "program": "zsh"}));
    assert_eq!(
        pane["bounds"],
        json!({"x": 0, "y": 0, "width": 1200, "height": 800})
    );
    let one = rig.ok("view", json!({"pane": "t1"}));
    assert_eq!(tabs(&one)[0]["panes"].as_array().unwrap().len(), 1);
    assert_eq!(
        rig.refused("view", json!({"pane": 99}))["code"],
        "not_found"
    );
}

#[test]
fn a_named_pane_with_no_parent_keeps_its_name() {
    let mut rig = Rig::new();
    let started = json!({"zen.place": "right:t1", "zen.name": "builder"});
    rig.zen_terminal("t8", 32, started);
    rig.ok("pane.place", json!({"pane": "t8"}));
    let world = rig.world.lock().unwrap();
    let pages = world.shell.spaces[0].pages.values();
    let mut terminals = pages.flat_map(|page| page.terminals.values());
    let placed = terminals.find(|t| t.pane == Some(32)).unwrap();
    let named = Record {
        name: Some("builder".into()),
        parent: None,
        outlives_parent: false,
    };
    assert_eq!(placed.record, Some(named));
}

#[test]
fn a_placed_tab_and_split_show_where_their_labels_ask() {
    let mut rig = Rig::new();
    let key = tabs(&rig.view())[0]["key"].clone();
    let workspace_key = rig.view()["windows"][0]["workspaces"][0]["key"].clone();
    rig.zen_terminal(
        "t7",
        31,
        json!({"zen.place": "tab", "zen.workspace": workspace_key,
        "zen.tab": "8A5B2B66-1C1F-4E0E-9D64-3D4E5F607182"}),
    );
    assert_eq!(
        rig.ok("pane.place", json!({"pane": "t7"})),
        json!({"pane": 31})
    );
    let shown = tabs(&rig.view());
    assert_eq!(shown.len(), 2);
    assert_eq!(shown[0]["key"], key);
    assert_eq!(shown[0]["active"], true);
    assert_eq!(shown[1]["key"], "8A5B2B66-1C1F-4E0E-9D64-3D4E5F607182");
    assert_eq!(shown[1]["panes"][0]["token"], 31);
    assert_eq!(shown[1]["panes"][0]["address"], "t7");
    assert_eq!(
        rig.ok("pane.place", json!({"pane": "t7"})),
        json!({"pane": 31})
    );
    assert_eq!(tabs(&rig.view()).len(), 2);

    rig.ok("pane.can_split", json!({"pane": "t1", "dir": "right"}));
    let started = json!({"zen.place": "right:t1", "zen.parent": "t7", "zen.name": "index"});
    rig.zen_terminal("t8", 32, started);
    assert_eq!(
        rig.ok("pane.place", json!({"pane": "t8", "focus": true})),
        json!({"pane": 32})
    );
    let records: Vec<_> = {
        let world = rig.world.lock().unwrap();
        let pages = world.shell.spaces[0].pages.values();
        let terminals = pages.flat_map(|page| page.terminals.values());
        terminals
            .filter_map(|t| Some((t.pane?, t.record.clone()?)))
            .collect()
    };
    let helper = Record {
        name: Some("index".into()),
        parent: Some(31),
        outlives_parent: false,
    };
    assert_eq!(records, [(32, helper)]);
    let first = &tabs(&rig.view())[0];
    let panes = first["panes"].as_array().unwrap();
    assert_eq!(panes.len(), 2);
    assert_eq!(panes[1]["address"], "t8");
    assert_eq!(panes[0]["bounds"]["width"], 596);
    assert_eq!(panes[1]["bounds"]["x"], 604);
    assert!(rig.world.lock().unwrap().changes.contains(&Change::Present));
    let token = rig.refused("pane.place", json!({"pane": 32}));
    assert_eq!(token["code"], "bad_request");
}

#[test]
fn tabs_rename_move_and_close_with_their_refusals() {
    let mut rig = Rig::new();
    let only = tabs(&rig.view())[0]["id"].clone();
    assert_eq!(
        rig.refused("tab.close", json!({"tab": only}))["code"],
        "refused"
    );
    assert_eq!(
        rig.refused("tab.close", json!({"tab": "w1.t999"}))["code"],
        "not_found"
    );
    assert_eq!(rig.refused("tab.close", json!({}))["code"], "bad_request");
    rig.zen_terminal("t7", 31, json!({"zen.place": "tab"}));
    rig.ok("pane.place", json!({"pane": "t7"}));
    let shown = tabs(&rig.view());
    let (first, second) = (shown[0]["id"].clone(), shown[1]["id"].clone());
    rig.ok(
        "tab.rename",
        json!({"tab": second, "title": "  build\nlogs "}),
    );
    let moved = rig.ok("tab.move", json!({"tab": second, "step": -1}));
    assert_eq!(
        moved["tabs"][0],
        json!({"id": second, "title": "build logs"})
    );
    assert_eq!(moved["window"], "w1");
    assert_eq!(
        rig.refused("tab.move", json!({"tab": second, "step": -1}))["code"],
        "refused"
    );
    assert_eq!(
        rig.refused("tab.move", json!({"tab": second}))["code"],
        "bad_request"
    );
    rig.server.terminals.lock().unwrap()[1]["foreground"] =
        json!({"pid": 91, "name": "vim", "shell": false});
    let busy = rig.refused("tab.close", json!({"tab": second}));
    assert_eq!(busy["code"], "refused");
    assert_eq!(busy["details"]["panes"][0]["address"], "t7");
    rig.ok("tab.close", json!({"tab": second, "force": true}));
    assert_eq!(*rig.server.kills.lock().unwrap(), vec!["t7".to_string()]);
    let left = tabs(&rig.view());
    assert_eq!(left.len(), 1);
    assert_eq!(left[0]["id"], first);
    assert!(
        rig.world
            .lock()
            .unwrap()
            .changes
            .iter()
            .any(|c| matches!(c, Change::Release(_)))
    );
}

#[test]
fn a_relayed_request_acts_on_no_pane_here_and_a_local_close_still_closes() {
    let mut rig = Rig::new();
    rig.zen_terminal("t8", 32, json!({"zen.place": "right:t1"}));
    rig.ok("pane.place", json!({"pane": "t8"}));
    let not_found = [
        ("pane.close", json!({"pane": "t8"}), "Pane t8"),
        ("pane.close", json!({"pane": 32}), "Pane 32"),
        ("page.read", json!({"pane": "t8"}), "Pane t8"),
        ("page.wait", json!({"pane": "t8", "timeout": 1}), "Pane t8"),
        ("page.read", json!({}), "This pane"),
    ];
    for (cmd, args, named) in not_found {
        let reply = rig.send_relayed("pro/t2", cmd, args);
        assert_eq!(reply["error"]["code"], "not_found", "{cmd}: {reply}");
        assert_eq!(
            reply["error"]["message"],
            format!("{named} is not a page this pane opened.")
        );
    }
    for (cmd, args) in [
        ("pane.focus", json!({"pane": "t8"})),
        ("pane.resize", json!({"pane": "t8", "width": 0.25})),
        ("tab.close", json!({})),
        ("action", json!({"name": "close_pane"})),
    ] {
        let reply = rig.send_relayed("pro/t2", cmd, args);
        assert_eq!(reply["error"]["code"], "refused", "{cmd}: {reply}");
    }
    for (cmd, args) in [
        ("page.open", json!({"address": "https://a.test"})),
        (
            "page.open",
            json!({"address": "https://a.test", "pane": "t8"}),
        ),
        ("page.resize", json!({"pane": "t8", "width": 390})),
        ("pane.snapshot", json!({"pane": "t8"})),
    ] {
        let reply = rig.send_relayed("pro/t2", cmd, args);
        let missing = format!("ZenTerm for Linux does not have {cmd} yet.");
        assert_eq!(reply["error"]["message"], missing);
    }
    assert_eq!(tabs(&rig.view()).len(), 1);
    assert_eq!(tabs(&rig.view())[0]["panes"].as_array().unwrap().len(), 2);
    assert!(rig.server.kills.lock().unwrap().is_empty());
    rig.ok("pane.close", json!({"pane": "t8"}));
    assert_eq!(tabs(&rig.view())[0]["panes"].as_array().unwrap().len(), 1);
    assert_eq!(*rig.server.kills.lock().unwrap(), vec!["t8".to_string()]);
}

#[test]
fn panes_resize_arrange_move_and_close() {
    let mut rig = Rig::new();
    rig.zen_terminal("t8", 32, json!({"zen.place": "right:t1"}));
    rig.ok("pane.place", json!({"pane": "t8"}));
    let resized = rig.ok("pane.resize", json!({"pane": "t8", "width": 0.25}));
    assert_eq!(resized["pane"], 32);
    assert_eq!(resized["address"], "t8");
    assert_eq!(resized["bounds"]["width"], 300);
    let pt = rig.ok("pane.resize", json!({"pane": 32, "width": "500pt"}));
    assert_eq!(pt["bounds"]["width"], 500);
    assert_eq!(
        rig.refused("pane.resize", json!({"pane": 32, "height": 0.5}))["code"],
        "failed"
    );
    assert_eq!(
        rig.refused("pane.resize", json!({"pane": 32}))["code"],
        "bad_request"
    );
    let equal = rig.ok(
        "pane.arrange",
        json!({"pane": 32, "arrangement": "equalize"}),
    );
    assert_eq!(equal["panes"][0]["bounds"]["width"], 596);
    assert_eq!(equal["tab"], tabs(&rig.view())[0]["id"]);
    let flipped = rig.ok(
        "pane.arrange",
        json!({"pane": 32, "arrangement": "flip_horizontal"}),
    );
    assert_eq!(flipped["panes"][0]["address"], "t8");
    let moved = rig.ok("pane.move", json!({"pane": 32, "toward": "right"}));
    assert_eq!(moved["panes"][1]["address"], "t8");
    assert_eq!(
        rig.refused("pane.move", json!({"pane": 32, "swap": 1}))["code"],
        "refused"
    );
    rig.ok("pane.focus", json!({"pane": "t8"}));
    rig.ok("pane.close", json!({"pane": 32, "dry_run": true}));
    assert_eq!(tabs(&rig.view())[0]["panes"].as_array().unwrap().len(), 2);
    rig.ok("pane.close", json!({"pane": 32}));
    assert_eq!(tabs(&rig.view())[0]["panes"].as_array().unwrap().len(), 1);
    assert_eq!(*rig.server.kills.lock().unwrap(), vec!["t8".to_string()]);
    assert_eq!(
        rig.refused("pane.close", json!({"pane": 1}))["code"],
        "refused"
    );
}

#[test]
fn workspaces_rename_switch_move_and_close() {
    let mut rig = Rig::new();
    rig.zen_terminal("t9", 40, json!({"zen.place": "workspace", "zen.title": "api",
        "zen.workspace": "11111111-2222-3333-4444-555555555555", "zen.tab": "66666666-7777-8888-9999-000000000000"}));
    rig.ok("pane.place", json!({"pane": "t9"}));
    let view = rig.view();
    let spaces = view["windows"][0]["workspaces"].as_array().unwrap();
    assert_eq!(spaces.len(), 2);
    assert_eq!(spaces[1]["title"], "api");
    assert_eq!(spaces[1]["folder"], "/work/app");
    assert_eq!(spaces[1]["key"], "11111111-2222-3333-4444-555555555555");
    assert_eq!(spaces[0]["active"], true);
    rig.ok(
        "workspace.rename",
        json!({"workspace": "api", "title": "backend"}),
    );
    let opened = rig.ok("workspace.open", json!({"workspace": "backend"}));
    assert_eq!(opened["window"], "w1");
    assert_eq!(opened["workspace"]["title"], "backend");
    rig.ok("workspace.switch", json!({"workspace": "/work/app"}));
    assert_eq!(rig.view()["windows"][0]["workspaces"][1]["active"], true);
    let moved = rig.ok(
        "workspace.move",
        json!({"workspace": "backend", "step": -1}),
    );
    assert_eq!(moved["workspaces"][0]["title"], "backend");
    assert_eq!(
        rig.refused(
            "workspace.move",
            json!({"workspace": "backend", "step": -1})
        )["code"],
        "refused"
    );
    assert_eq!(
        rig.refused("workspace.open", json!({"workspace": "nowhere"}))["code"],
        "not_found"
    );
    rig.ok("workspace.close", json!({"workspace": "backend"}));
    assert_eq!(
        rig.view()["windows"][0]["workspaces"]
            .as_array()
            .unwrap()
            .len(),
        1
    );
    assert_eq!(*rig.server.kills.lock().unwrap(), vec!["t9".to_string()]);
    assert_eq!(
        rig.refused("workspace.close", json!({"workspace": "/work"}))["code"],
        "refused"
    );
}

#[test]
fn a_drawer_zen_starts_opens_in_the_folder_the_focused_pane_moved_to() {
    let mut rig = Rig::new();
    let mut world = rig.world.lock().unwrap();
    let first = world.shell.page().focus;
    world
        .shell
        .page_mut()
        .terminals
        .get_mut(&first)
        .unwrap()
        .terminal = Some("t1".into());
    let mut reports = TerminalReports::default();
    reports.apply(vec![Fact::Foreground(
        "t1".into(),
        Some(Foreground {
            cwd: "/work/api".into(),
            shell: true,
            ..Foreground::default()
        }),
    )]);
    terminals::follow_folders(&mut world.shell, &reports);
    drop(world);
    rig.ok("pane.drawer", json!({"edge": "bottom"}));
    rig.ok("pane.scratch", json!({}));
    let runs = rig.server.runs.lock().unwrap();
    let folders: Vec<_> = runs.iter().map(|run| run.cwd.as_deref()).collect();
    assert_eq!(folders, [Some("/work/api"), Some("/work/api")]);
}

#[test]
fn a_drawer_starts_its_terminal_once() {
    let mut rig = Rig::new();
    let opened = rig.ok("pane.drawer", json!({"edge": "right", "command": "htop"}));
    assert_eq!(opened["address"], "t101");
    let run = rig.server.runs.lock().unwrap()[0].clone();
    assert!(run.keep);
    assert_eq!(run.argv[1..], ["-c".to_string(), "htop".to_string()]);
    assert_eq!(
        run.env["ZEN_CONTROL_SOCK"],
        "/run/zen-term/control.app.sock"
    );
    assert_eq!(run.env["ZEN_PANE"], opened["pane"].to_string());
    assert_eq!(run.labels["zen.pane"], opened["pane"].to_string());
    let again = rig.ok("pane.drawer", json!({"edge": "right"}));
    assert_eq!(again, opened);
    assert_eq!(
        rig.refused("pane.drawer", json!({"edge": "right", "command": "top"}))["code"],
        "refused"
    );
    assert_eq!(rig.refused("pane.drawer", json!({}))["code"], "bad_request");
    let panes = tabs(&rig.view())[0]["panes"].clone();
    assert_eq!(panes[1]["drawer"], "right");
    assert_eq!(rig.server.runs.lock().unwrap().len(), 1);
    let close = rig.refused("pane.close", json!({"pane": opened["pane"]}));
    assert_eq!(close["code"], "bad_request");
    assert_eq!(
        close["message"],
        format!(
            "Pane {} is a drawer, which pane.close leaves open.",
            opened["pane"]
        )
    );
    assert_eq!(tabs(&rig.view())[0]["panes"].as_array().unwrap().len(), 2);
}

#[test]
fn closing_scratch_ends_its_terminal() {
    let mut rig = Rig::new();
    let opened = rig.ok("pane.scratch", json!({}));
    assert_eq!(tabs(&rig.view())[0]["panes"].as_array().unwrap().len(), 2);
    rig.ok("pane.close", json!({"pane": opened["pane"]}));
    assert_eq!(tabs(&rig.view())[0]["panes"].as_array().unwrap().len(), 1);
    assert_eq!(
        *rig.server.kills.lock().unwrap(),
        vec![opened["address"].as_str().unwrap().to_string()]
    );
    let again = rig.ok("pane.scratch", json!({}));
    assert_ne!(again["address"], opened["address"]);
}

#[test]
fn an_action_runs_like_its_shortcut() {
    let mut rig = Rig::new();
    rig.ok("action", json!({"name": "toggle_sidebar"}));
    assert!(rig.world.lock().unwrap().changes.contains(&Change::Run(
        zenterm_core::keymap::KeyAction::parse("toggle_sidebar").unwrap()
    )));
    let missing = rig.refused("action", json!({"name": "explode"}));
    assert_eq!(missing["code"], "not_found");
    let listed = missing["message"].as_str().unwrap();
    assert!(listed.contains("split_vertical"), "{listed}");
    assert!(!listed.contains("open_settings"), "{listed}");
    assert!(!listed.contains("open_page"), "{listed}");
    let pending = rig.refused("action", json!({"name": "open_settings"}));
    assert_eq!(pending["code"], "refused");
    assert_eq!(rig.world.lock().unwrap().changes.len(), 1);
}

#[test]
fn a_caller_is_the_target_without_one() {
    let mut rig = Rig::new();
    rig.zen_terminal("t7", 31, json!({"zen.place": "tab"}));
    rig.ok("pane.place", json!({"pane": "t7"}));
    rig.next += 1;
    let line = json!({"v": 1, "id": rig.next, "cmd": "tab.rename", "args": {"title": "mine"},
        "caller": {"pane": 31}});
    let reply: Value =
        serde_json::from_slice(&rig.handler.respond(line.to_string().as_bytes())).unwrap();
    assert_eq!(reply["ok"], true);
    let shown = tabs(&rig.view());
    assert_eq!(shown[1]["title"], "mine");
    assert_ne!(shown[0]["title"], "mine");
}

fn peer_workspace() -> zenterm_core::layout::Workspace {
    serde_json::from_value(
        json!({"key": "00000000-0000-0000-0000-0000000000A1", "folder": "/Users/d/web",
        "configured": false, "name": "web", "tabs": [
            {"key": "00000000-0000-0000-0000-0000000000B1", "drawers": {}, "floats": [],
             "panes": {"split": {"axis": "vertical", "ratio": 0.5,
                "a": {"leaf": {"terminal": "air/t1", "cwd": "/Users/d/web"}},
                "b": {"leaf": {"page": {"url": "http://127.0.0.1:3010/", "token": 7}}}}}}]}),
    )
    .unwrap()
}

fn rig_with_a_peer() -> Rig {
    let rig = Rig::new();
    let air = Machine {
        id: "core-air".into(),
        name: "air".into(),
    };
    let mut world = rig.world.lock().unwrap();
    world.shell.reconcile(Some(air), vec![peer_workspace()]);
    drop(world);
    rig
}

#[test]
fn view_and_workspace_answers_name_the_machine_a_workspace_runs_on() {
    let mut rig = rig_with_a_peer();
    let view = rig.view();
    let workspaces = view["windows"][0]["workspaces"].as_array().unwrap();
    assert_eq!(workspaces.len(), 2);
    assert_eq!(workspaces[0].get("machine"), None);
    assert_eq!(workspaces[1]["machine"], "air");
    assert_eq!(workspaces[1]["folder"], "/Users/d/web");
    let panes = workspaces[1]["tabs"][0]["panes"].as_array().unwrap();
    assert_eq!(panes[0]["address"], "air/t1");
    assert_eq!(panes[1]["kind"], "page");
    assert_eq!(panes[1]["url"], "http://127.0.0.1:3010/");
    assert_eq!(panes[1].get("address"), None);
    let opened = rig.ok("workspace.open", json!({"workspace": "web"}));
    assert_eq!(opened["workspace"]["machine"], "air");
    let by_folder = rig.refused("workspace.open", json!({"workspace": "/Users/d/web"}));
    assert_eq!(by_folder["code"], "not_found");
}

#[test]
fn a_drawer_in_a_peer_workspace_starts_its_terminal_on_that_machine() {
    let mut rig = rig_with_a_peer();
    rig.ok("pane.drawer", json!({"workspace": "web", "edge": "right"}));
    rig.ok(
        "pane.drawer",
        json!({"workspace": "/work", "edge": "right"}),
    );
    let runs = rig.server.runs.lock().unwrap();
    assert_eq!(runs[0].on.as_deref(), Some("core-air"));
    assert!(runs[0].keep);
    assert_eq!(runs[0].cwd.as_deref(), Some("/Users/d/web"));
    assert!(runs[0].env.is_empty());
    assert_eq!(runs[0].labels.get("zen.pane"), None);
    assert_eq!(
        runs[0].labels["zen.workspace"],
        "00000000-0000-0000-0000-0000000000A1"
    );
    assert_eq!(runs[1].on, None);
    assert!(runs[1].env.contains_key("ZEN_PANE"));
    assert!(runs[1].labels.contains_key("zen.pane"));
}

#[test]
fn a_pane_run_on_a_peer_carries_no_socket_or_token() {
    let here = pane_run("/run/zen.sock", 7, None, "TAB", "WS", vec![], None);
    assert!(here.keep);
    assert_eq!(here.env["ZEN_PANE"], "7");
    assert_eq!(here.env["ZEN_CONTROL_SOCK"], "/run/zen.sock");
    assert_eq!(here.labels["zen.pane"], "7");
    let there = pane_run(
        "/run/zen.sock",
        7,
        None,
        "TAB",
        "WS",
        vec![],
        Some("core-air".into()),
    );
    assert_eq!(there.on.as_deref(), Some("core-air"));
    assert!(there.keep);
    assert!(there.env.is_empty());
    assert_eq!(there.labels.len(), 2);
    assert_eq!(
        (
            there.labels["zen.tab"].as_str(),
            there.labels["zen.workspace"].as_str()
        ),
        ("TAB", "WS")
    );
}

fn reaching_air(rig: &Rig, reach: crate::sync::Reach) {
    let air = Machine {
        id: "core-air".into(),
        name: "air".into(),
    };
    let listed = crate::features::sidebar::workspace_order::Listed {
        machine: air,
        reach,
        home: None,
        newer_layout: false,
    };
    rig.world.lock().unwrap().shell.list_machines(vec![listed]);
}

#[test]
fn the_verbs_that_change_an_offline_machines_workspace_refuse_in_the_macs_words_and_an_open_drawer_still_answers()
 {
    let mut rig = rig_with_a_peer();
    let view = rig.view();
    let theirs = view["windows"][0]["workspaces"][1]["tabs"][0]["id"].clone();
    reaching_air(&rig, crate::sync::Reach::Offline);
    let gated = [
        ("workspace.move", json!({"workspace": "web", "step": -1})),
        ("tab.move", json!({"tab": theirs, "step": 1})),
        (
            "pane.arrange",
            json!({"pane": "air/t1", "arrangement": "flip_vertical"}),
        ),
        ("pane.move", json!({"pane": "air/t1", "toward": "right"})),
        ("pane.drawer", json!({"workspace": "web", "edge": "right"})),
        ("pane.scratch", json!({"workspace": "web"})),
    ];
    for (cmd, args) in &gated {
        let refused = rig.refused(cmd, args.clone());
        assert_eq!(refused["code"], "refused", "{cmd}");
        let message = "air is not connected, so its workspaces can't change.";
        assert_eq!(refused["message"], message, "{cmd}");
    }
    assert!(rig.server.runs.lock().unwrap().is_empty());
    reaching_air(&rig, crate::sync::Reach::Connecting);
    let opened = rig.ok("pane.drawer", json!({"workspace": "web", "edge": "right"}));
    assert_eq!(rig.server.runs.lock().unwrap().len(), 1);
    reaching_air(&rig, crate::sync::Reach::Offline);
    let again = rig.ok("pane.drawer", json!({"workspace": "web", "edge": "right"}));
    assert_eq!(again["pane"], opened["pane"]);
    assert_eq!(rig.server.runs.lock().unwrap().len(), 1);
}

#[test]
fn a_tab_stays_on_its_own_machine() {
    let mut rig = rig_with_a_peer();
    let view = rig.view();
    let theirs = view["windows"][0]["workspaces"][1]["tabs"][0]["id"].clone();
    let refused = rig.refused("tab.move", json!({"tab": theirs, "workspace": "/work"}));
    assert_eq!(refused["code"], "refused");
    assert!(
        refused["message"]
            .as_str()
            .unwrap()
            .contains("another machine")
    );
    let own = view["windows"][0]["workspaces"][0]["tabs"][0]["id"].clone();
    let refused = rig.refused("tab.move", json!({"tab": own, "workspace": "web"}));
    assert_eq!(refused["code"], "refused");
    assert_eq!(
        rig.view()["windows"][0]["workspaces"]
            .as_array()
            .unwrap()
            .len(),
        2
    );
}

#[test]
fn a_split_zen_started_on_a_peer_opens_beside_that_machines_pane() {
    let mut rig = rig_with_a_peer();
    rig.server.add(
        json!({"address": "air/t8", "state": "live", "cwd": "/Users/d/web",
        "labels": {"zen.place": "right:t1", "zen.tab": "00000000-0000-0000-0000-0000000000B1"}}),
    );
    rig.ok("pane.place", json!({"pane": "air/t8"}));
    let view = rig.view();
    let workspaces = view["windows"][0]["workspaces"].as_array().unwrap();
    assert_eq!(
        workspaces[0]["tabs"][0]["panes"].as_array().unwrap().len(),
        1
    );
    let theirs: Vec<&Value> = workspaces[1]["tabs"][0]["panes"]
        .as_array()
        .unwrap()
        .iter()
        .map(|pane| &pane["address"])
        .collect();
    assert_eq!(theirs, [&json!("air/t1"), &json!("air/t8"), &Value::Null]);
    let world = rig.world.lock().unwrap();
    assert_eq!(
        world.shell.workspaces_of(None)[0].tabs[0].terminals().len(),
        1
    );
    let stored = &world.shell.workspaces_of(Some("core-air"))[0].tabs[0];
    assert!(
        stored
            .terminals()
            .iter()
            .any(|t| t.terminal.as_deref() == Some("air/t8"))
    );
}

#[test]
fn display_names_leave_addresses_zen_answers_and_the_layout_on_the_servers_names() {
    let mut rig = rig_with_a_peer();
    let mut world = rig.world.lock().unwrap();
    world.shell.appearances.set_name(Some("core-air"), "Air");
    world.shell.appearances.set_name(None, "Desk");
    let tiles: Vec<String> = world.shell.tiles().into_iter().map(|t| t.name).collect();
    assert_eq!(tiles, ["All", "Desk", "Air"]);
    drop(world);
    rig.server.add(
        json!({"address": "air/t8", "state": "live", "cwd": "/Users/d/web",
        "labels": {"zen.place": "right:t1", "zen.tab": "00000000-0000-0000-0000-0000000000B1"}}),
    );
    rig.ok("pane.place", json!({"pane": "air/t8"}));
    let view = rig.view();
    let workspaces = view["windows"][0]["workspaces"].as_array().unwrap();
    assert_eq!(workspaces[0].get("machine"), None);
    assert_eq!(workspaces[1]["machine"], "air");
    let addresses: Vec<&Value> = workspaces[1]["tabs"][0]["panes"]
        .as_array()
        .unwrap()
        .iter()
        .map(|pane| &pane["address"])
        .collect();
    assert_eq!(
        addresses,
        [&json!("air/t1"), &json!("air/t8"), &Value::Null]
    );
    let opened = rig.ok("workspace.open", json!({"workspace": "web"}));
    assert_eq!(opened["workspace"]["machine"], "air");
    let world = rig.world.lock().unwrap();
    let layout = serde_json::to_string(&world.shell.workspaces_of(Some("core-air"))).unwrap();
    let own = String::from_utf8(world.shell.snapshot().encode().unwrap()).unwrap();
    assert!(layout.contains("\"air/t8\"") && layout.contains("\"air/t1\""));
    for named in ["Air", "Desk"] {
        assert!(!layout.contains(named) && !own.contains(named));
        assert!(!view.to_string().contains(named));
    }
    assert_eq!(
        world
            .shell
            .machine_of(world.shell.pane_at("air/t1").unwrap())
            .unwrap()
            .name,
        "air"
    );
}

fn rig_with_an_agent() -> Rig {
    let rig = Rig::new();
    rig.server.terminals.lock().unwrap()[0]["status"] =
        json!({"state": "working", "app": "claude"});
    rig
}

fn place_float(rig: &mut Rig) {
    let key = tabs(&rig.view())[0]["key"].clone();
    let labels =
        json!({"zen.place": "float", "zen.tab": key, "zen.parent": "t1", "zen.name": "dev"});
    rig.zen_terminal("t7", 31, labels);
    assert_eq!(
        rig.ok("pane.place", json!({"pane": "t7"})),
        json!({"pane": 31})
    );
}

fn listed(rig: &mut Rig, token: i64) -> Value {
    let panes = tabs(&rig.view())[0]["panes"].as_array().unwrap().clone();
    panes.into_iter().find(|p| p["token"] == token).unwrap()
}

fn outlives(rig: &Rig, token: i64) -> bool {
    let world = rig.world.lock().unwrap();
    let mut terminals = world.shell.page().terminals.values();
    let held = terminals.find(|t| t.pane == Some(token)).unwrap();
    held.record.as_ref().unwrap().outlives_parent
}

#[test]
fn a_float_run_lands_hidden_in_its_agents_tab_and_lists_as_a_float() {
    let mut rig = rig_with_an_agent();
    let agent = listed(&mut rig, 1);
    assert_eq!(agent["agent"]["state"], "working");
    assert_eq!(agent["agent"]["name"], "claude");
    place_float(&mut rig);
    assert_eq!(tabs(&rig.view()).len(), 1);
    let float = listed(&mut rig, 31);
    assert_eq!(float["float"], true);
    assert_eq!(float["name"], "dev");
    assert_eq!(float["agent"], Value::Null);
    let hidden = |rig: &Rig| rig.world.lock().unwrap().shell.page().floating.is_none();
    assert!(hidden(&rig));
    rig.ok("pane.focus", json!({"pane": 31}));
    assert!(!hidden(&rig));
    rig.ok("pane.close", json!({"pane": 31}));
    assert_eq!(*rig.server.kills.lock().unwrap(), ["t7"]);
    assert_eq!(tabs(&rig.view())[0]["panes"].as_array().unwrap().len(), 1);
}

#[test]
fn a_float_docks_once_its_server_lets_it_outlive_its_parent_and_moves_back() {
    let mut rig = rig_with_an_agent();
    place_float(&mut rig);
    *rig.server.refuse_lifetimes.lock().unwrap() = Some(ParentFailure::Unsupported(None));
    let old = rig.refused("pane.dock", json!({"pane": 31}));
    assert_eq!(old["code"], "refused");
    assert!(
        old["message"]
            .as_str()
            .unwrap()
            .contains("older than this app")
    );
    assert_eq!(listed(&mut rig, 31)["float"], true);
    *rig.server.refuse_lifetimes.lock().unwrap() = None;
    let docked = rig.ok("pane.dock", json!({"pane": 31}));
    assert_eq!(
        (&docked["pane"], &docked["address"]),
        (&json!(31), &json!("t7"))
    );
    assert_eq!(docked["bounds"]["x"], 604);
    assert_eq!(
        *rig.server.lifetimes.lock().unwrap(),
        [("t7".into(), false)]
    );
    assert!(outlives(&rig, 31));
    assert_eq!(listed(&mut rig, 31)["float"], Value::Null);
    assert_eq!(
        rig.refused("pane.dock", json!({"pane": 31}))["code"],
        "bad_request"
    );
    let alone = rig.refused("pane.move", json!({"pane": 1, "float": true}));
    assert!(
        alone["message"]
            .as_str()
            .unwrap()
            .contains("No agent started this pane")
    );
    rig.ok("pane.move", json!({"pane": 31, "float": true}));
    assert_eq!(rig.server.lifetimes.lock().unwrap()[1], ("t7".into(), true));
    assert!(!outlives(&rig, 31));
    assert_eq!(listed(&mut rig, 31)["float"], true);
    rig.ok("pane.dock", json!({"pane": 31}));
    rig.server.terminals.lock().unwrap()[0]["status"] = Value::Null;
    let ended = rig.refused("pane.move", json!({"pane": 31, "float": true}));
    assert!(ended["message"].as_str().unwrap().contains("has ended"));
    assert!(outlives(&rig, 31));
}

#[test]
fn a_float_joins_its_tab_only_on_the_machine_it_runs_on() {
    let mut rig = rig_with_a_peer();
    let own = tabs(&rig.view())[0]["key"].clone();
    let labels = json!({"zen.place": "float", "zen.tab": own, "zen.parent": "t1"});
    rig.zen_terminal("air/t8", 41, labels);
    rig.ok("pane.place", json!({"pane": "air/t8"}));
    let floats = |rig: &Rig| {
        let world = rig.world.lock().unwrap();
        let pages = world.shell.spaces.iter().flat_map(|s| s.pages.values());
        pages.map(|page| page.float_panes().count()).sum::<usize>()
    };
    assert_eq!(floats(&rig), 0);
    assert_eq!(tabs(&rig.view()).len(), 2);
}

#[test]
fn a_pane_on_another_machine_whose_label_a_pane_here_holds_takes_a_new_token_so_commands_find_one_pane()
 {
    let mut rig = rig_with_a_peer();
    place_float(&mut rig);
    let tokens = Tokens::default();
    {
        let mut world = rig.world.lock().unwrap();
        let held: Vec<i64> = world
            .bound
            .values()
            .map(|b| b.token)
            .chain([1, 31])
            .collect();
        let token = tokens.claim(Some(1), held);
        assert_ne!(token, 1);
        let peer = world.shell.pane_at("air/t1").unwrap();
        let address = Some("air/t1".into());
        world.bound.insert(peer, Binding { token, address });
    }
    let renamed = rig.send_as(1, "tab.rename", json!({"title": "x"}));
    assert_eq!(renamed["ok"], true, "{renamed}");
    rig.ok("pane.focus", json!({"pane": 1}));
    assert_eq!(rig.ok("pane.dock", json!({"pane": 31}))["pane"], 31);
}

fn agent_whose_label_is_not_its_token() -> Rig {
    let mut rig = rig_with_an_agent();
    rig.server.terminals.lock().unwrap()[0]["labels"]["zen.pane"] = json!("5");
    place_float(&mut rig);
    rig
}

#[test]
fn a_docked_helper_moves_back_to_a_float_while_its_agent_runs_when_the_agents_token_was_minted_again()
 {
    let mut rig = agent_whose_label_is_not_its_token();
    rig.ok("pane.dock", json!({"pane": 31}));
    rig.ok("pane.move", json!({"pane": 31, "float": true}));
    assert_eq!(listed(&mut rig, 31)["float"], true);
}

#[test]
fn an_agent_closes_its_busy_helper_without_a_refusal_when_its_token_was_minted_again() {
    let mut rig = agent_whose_label_is_not_its_token();
    let busy = json!({"pid": 91, "name": "vite", "shell": false});
    rig.server
        .terminals
        .lock()
        .unwrap()
        .iter_mut()
        .find(|t| t["address"] == "t7")
        .unwrap()["foreground"] = busy;
    assert_eq!(
        rig.refused("pane.close", json!({"pane": 31}))["code"],
        "refused"
    );
    let closed = rig.send_as(1, "pane.close", json!({"pane": 31}));
    assert_eq!(closed["ok"], true, "{closed}");
    assert_eq!(*rig.server.kills.lock().unwrap(), ["t7"]);
}

#[test]
fn an_agent_here_closing_a_busy_pane_on_another_machine_whose_parent_has_its_number_is_refused() {
    let mut rig = rig_with_a_peer();
    rig.server.add(
        json!({"address": "air/t1", "state": "live", "labels": {"zen.pane": "40"},
        "foreground": {"pid": 92, "name": "vite", "shell": false}}),
    );
    {
        let mut world = rig.world.lock().unwrap();
        let peer = world.shell.pane_at("air/t1").unwrap();
        let record = zenterm_core::layout::Record {
            name: None,
            parent: Some(1),
            outlives_parent: false,
        };
        for page in world
            .shell
            .spaces
            .iter_mut()
            .flat_map(|space| space.pages.values_mut())
        {
            if let Some(terminal) = page.terminals.get_mut(&peer) {
                terminal.record = Some(record.clone())
            }
        }
        let address = Some("air/t1".into());
        world.bound.insert(peer, Binding { token: 40, address });
    }
    let closed = rig.send_as(1, "pane.close", json!({"pane": 40}));
    assert_eq!(closed["ok"], false, "{closed}");
    assert_eq!(closed["error"]["code"], "refused");
    assert!(rig.server.kills.lock().unwrap().is_empty());
}

fn rig_with_a_busy_child_in_its_own_tab(labels: Value) -> Rig {
    let mut rig = Rig::new();
    rig.zen_terminal("t8", 32, json!({"zen.place": "right:t1"}));
    rig.ok("pane.place", json!({"pane": "t8"}));
    let mut labels = labels;
    labels["zen.place"] = json!("tab");
    labels["zen.parent"] = json!("t8");
    labels["zen.name"] = json!("dev");
    rig.zen_terminal("t9", 33, labels);
    rig.ok("pane.place", json!({"pane": "t9"}));
    run_in(&rig, "t9", "vite");
    rig
}

fn run_in(rig: &Rig, address: &str, program: &str) {
    let mut terminals = rig.server.terminals.lock().unwrap();
    let terminal = terminals.iter_mut().find(|t| t["address"] == address);
    terminal.unwrap()["foreground"] = json!({"pid": 91, "name": program, "shell": false});
}

#[test]
fn closing_a_pane_whose_child_runs_elsewhere_is_refused_by_the_childs_name() {
    let mut rig = rig_with_a_busy_child_in_its_own_tab(json!({}));
    let refused = rig.refused("pane.close", json!({"pane": 32}));
    assert_eq!(refused["message"], "Closing pane 32 would stop dev.");
    assert_eq!(refused["details"]["panes"][0]["address"], "t9");
    assert_eq!(refused["details"]["closesWindow"], false);
    assert!(rig.server.kills.lock().unwrap().is_empty());
    rig.ok("pane.close", json!({"pane": 32, "force": true}));
    assert_eq!(*rig.server.kills.lock().unwrap(), ["t8"]);
}

#[test]
fn a_child_that_outlives_its_parent_keeps_no_close_from_running() {
    let mut rig = rig_with_a_busy_child_in_its_own_tab(json!({"zen.outlive-parent": "1"}));
    rig.ok("pane.close", json!({"pane": 32}));
}

#[test]
fn a_busy_float_refuses_a_close_only_when_no_agent_above_it_is_left() {
    for agent_left in [true, false] {
        let mut rig = rig_with_an_agent();
        rig.zen_terminal(
            "t8",
            32,
            json!({"zen.place": "right:t1", "zen.parent": "t1", "zen.outlive-parent": "1"}),
        );
        rig.ok("pane.place", json!({"pane": "t8"}));
        let key = tabs(&rig.view())[0]["key"].clone();
        let labels = json!({"zen.place": "float", "zen.tab": key, "zen.parent": "t8", "zen.name": "dev", "zen.outlive-parent": "1"});
        rig.zen_terminal("t7", 31, labels);
        rig.ok("pane.place", json!({"pane": "t7"}));
        run_in(&rig, "t7", "vite");
        if agent_left {
            let mut world = rig.world.lock().unwrap();
            let pane = world.shell.pane_at("t8").unwrap();
            world.agents.reported(pane);
        }
        if agent_left {
            rig.ok("pane.close", json!({"pane": 1}));
        } else {
            let refused = rig.refused("pane.close", json!({"pane": 1}));
            assert_eq!(refused["message"], "Closing pane 1 would stop dev.");
        }
    }
}

#[test]
fn the_last_tab_closes_the_window_only_with_force_and_leaves_one_new_workspace() {
    let only = tabs(&Rig::new().view())[0]["id"].clone();
    let only = only.as_str().unwrap();
    for (cmd, kind, name) in [
        ("tab.close", "tab", json!(only)),
        ("pane.close", "pane", json!(1)),
        ("workspace.close", "workspace", json!("work")),
    ] {
        let mut rig = Rig::new();
        let refused = rig.refused(cmd, json!({kind: name}));
        let named = name.as_str().unwrap_or("1");
        assert_eq!(
            refused["message"],
            format!("Closing {kind} {named} would close the window.")
        );
        assert_eq!(refused["details"]["closesWindow"], true);
        rig.ok(cmd, json!({kind: name, "force": true}));
        let world = rig.world.lock().unwrap();
        assert!(world.changes.contains(&Change::CloseWindow), "{cmd}");
        assert_eq!(world.shell.spaces.len(), 1);
        let left = world.shell.page().terminals.values().next().unwrap();
        assert_eq!((&left.terminal, left.pane), (&None, None));
    }
}

#[test]
fn a_person_closing_a_pane_hears_of_the_child_it_stops() {
    let rig = rig_with_a_busy_child_in_its_own_tab(json!({}));
    let mut world = rig.world.lock().unwrap();
    let mut reports = TerminalReports::default();
    reports.apply(vec![
        Fact::Parent("t9".into(), "t8".into()),
        Fact::Foreground("t8".into(), None),
        Fact::Foreground("t9".into(), Some(running("vite"))),
    ]);
    let pane = |world: &World, address| {
        let pane = world.shell.pane_at(address).unwrap();
        let (space, tab) = world.shell.place_of(pane).unwrap();
        Target::Pane(At { space, tab, pane })
    };
    let (parent, child) = (pane(&world, "t8"), pane(&world, "t9"));
    let attention = AttentionTracker::default();
    let facts = last_heard(&world.shell, &reports);
    let World {
        shell,
        bound,
        agents,
        ..
    } = &mut *world;
    let scene = Scene {
        shell,
        bound,
        names: Names::new(&reports, &attention),
        agents,
        size: (1200., 800.),
        changes: vec![],
    };
    let warned = |target| scene.close_warning(target, &facts).unwrap().message;
    assert_eq!(warned(parent), "Closing this pane will stop dev.");
    assert_eq!(
        warned(child),
        "Closing this tab will stop everything running in it, including vite."
    );
}

fn running(program: &str) -> Foreground {
    Foreground {
        name: program.into(),
        argv: vec![program.into()],
        shell: false,
        pid: 91,
        cwd: "/work".into(),
    }
}

fn rig_whose_helper_leaf_has_no_record() -> Rig {
    let rig = rig_with_an_agent();
    rig.zen_terminal("t7", 31, json!({"zen.parent": "t1", "zen.name": "dev"}));
    let mut world = rig.world.lock().unwrap();
    let mut written = serde_json::to_value(world.shell.workspaces_of(None)).unwrap();
    written[0]["tabs"][0]["panes"] = json!({"split": {"axis": "vertical", "ratio": 0.5,
        "a": {"leaf": {"terminal": "t1", "cwd": "/work"}},
        "b": {"leaf": {"terminal": "t7", "cwd": "/work/app"}}}});
    world
        .shell
        .reconcile(None, serde_json::from_value(written).unwrap());
    let mounted: HashMap<i64, Binding> = [("t1", 1), ("t7", 31)]
        .into_iter()
        .map(|(address, token)| {
            let pane = world.shell.pane_at(address).unwrap();
            let address = Some(address.into());
            (pane, Binding { token, address })
        })
        .collect();
    world.bound = mounted;
    drop(world);
    rig
}

#[test]
fn a_helper_whose_leaf_has_no_record_moves_to_its_agents_float_by_its_servers_parent_label() {
    let mut rig = rig_whose_helper_leaf_has_no_record();
    let held = |rig: &Rig| {
        let world = rig.world.lock().unwrap();
        let at = world.shell.pane_at("t7").unwrap();
        world.shell.page().terminals[&at].record.clone()
    };
    assert_eq!(held(&rig), None);
    rig.ok("pane.move", json!({"pane": 31, "float": true}));
    assert_eq!(listed(&mut rig, 31)["float"], true);
    rig.ok("pane.dock", json!({"pane": 31}));
    rig.ok("pane.move", json!({"pane": 31, "float": true}));
    assert_eq!(listed(&mut rig, 31)["float"], true);
    rig.server.terminals.lock().unwrap()[0]["status"] = Value::Null;
    rig.ok("pane.dock", json!({"pane": 31}));
    let ended = rig.refused("pane.move", json!({"pane": 31, "float": true}));
    assert!(ended["message"].as_str().unwrap().contains("has ended"));
}

fn page_open(rig: &Rig, caller: Option<i64>, args: Value, token: i64) -> Result<i64, ControlError> {
    page_open_ending(rig, caller, args, token).map(|(pane, _)| pane)
}

// The pane the page opened in, and the terminals it ended to take a drawer's or Scratch's place.
fn page_open_ending(
    rig: &Rig,
    caller: Option<i64>,
    args: Value,
    token: i64,
) -> Result<(i64, Vec<String>), ControlError> {
    let mut line = json!({"v": 1, "id": 1, "cmd": "page.open", "args": args});
    if let Some(pane) = caller {
        line["caller"] = json!({"pane": pane, "cwd": "/work"});
    }
    let req = zenterm_core::control::ControlRequest::decode(line.to_string().as_bytes()).unwrap();
    let facts: super::ops::Terminals = rig
        .server
        .terminals
        .lock()
        .unwrap()
        .iter()
        .filter_map(super::scene::Facts::read)
        .collect();
    rig.handler.main.call(Box::new(move |sc| {
        super::pages::open(sc, &req, &facts, token).map(|(pane, _, kill)| (pane, kill))
    }))?
}

// A rig whose server named its core, so a page a pane opens has a store of its own.
fn served_rig() -> Rig {
    let rig = Rig::new();
    rig.world.lock().unwrap().shell.core = Some("core-1".into());
    rig
}

fn right_drawer(rig: &Rig) -> Option<zenterm_core::layout::Terminal> {
    let world = rig.world.lock().unwrap();
    let page = world.shell.page();
    page.panels[1].map(|id| page.terminals[&id].clone())
}

#[test]
fn a_page_opens_in_an_empty_drawer_and_shows_it_without_taking_the_keyboard() {
    let rig = served_rig();
    let focus = rig.world.lock().unwrap().shell.page().focus;
    let args = json!({"address": "https://example.com/a", "drawer": "right"});
    assert_eq!(page_open(&rig, Some(1), args, 40), Ok(40));
    let held = right_drawer(&rig).unwrap();
    assert_eq!(held.page.unwrap().url, "https://example.com/a");
    let world = rig.world.lock().unwrap();
    assert!(world.shell.page().shown[1]);
    assert_eq!(world.shell.page().focus, focus);
}

#[test]
fn a_page_takes_an_idle_shells_drawer_and_ends_its_terminal() {
    let mut rig = served_rig();
    rig.ok("pane.drawer", json!({"edge": "right"}));
    let args = json!({"address": "https://example.com/a", "drawer": "right"});
    let (pane, ended) = page_open_ending(&rig, Some(1), args, 40).unwrap();
    assert_eq!(pane, 40);
    assert_eq!(ended, ["t101"]);
    assert!(right_drawer(&rig).unwrap().page.is_some());
}

#[test]
fn a_page_takes_a_drawer_whose_program_runs_only_with_force() {
    let mut rig = served_rig();
    rig.ok("pane.drawer", json!({"edge": "right"}));
    rig.server.terminals.lock().unwrap()[1]["foreground"] =
        json!({"pid": 9, "name": "htop", "shell": false});
    let args = json!({"address": "https://example.com/a", "drawer": "right"});
    let refused = page_open(&rig, Some(1), args.clone(), 40).unwrap_err();
    assert_eq!(
        refused.code,
        zenterm_core::control::ControlErrorCode::Refused
    );
    assert_eq!(
        refused.message,
        "Closing the right drawer would stop pane t101."
    );
    assert!(right_drawer(&rig).unwrap().page.is_none());
    let mut forced = args;
    forced["force"] = json!(true);
    assert_eq!(page_open(&rig, Some(1), forced, 41), Ok(41));
    assert!(right_drawer(&rig).unwrap().page.is_some());
}

#[test]
fn a_page_never_ends_the_pane_that_asked_for_it() {
    let mut rig = served_rig();
    let opened = rig.ok("pane.drawer", json!({"edge": "right"}));
    let drawer = opened["pane"].as_i64().unwrap();
    let args = json!({"address": "https://example.com/a", "drawer": "right"});
    let refused = page_open(&rig, Some(drawer), args, 40).unwrap_err();
    assert_eq!(
        refused.message,
        "This pane is the right drawer, so a page there would end it. Open the page in the other drawer."
    );
}

#[test]
fn a_page_from_outside_a_pane_names_the_tab_whose_drawer_it_takes() {
    let mut rig = served_rig();
    rig.ok("pane.drawer", json!({"edge": "bottom"}));
    let args = json!({"address": "https://example.com/a", "drawer": "bottom"});
    let refused = page_open(&rig, None, args, 40).unwrap_err();
    assert_eq!(
        refused.code,
        zenterm_core::control::ControlErrorCode::BadRequest
    );
    assert!(
        refused
            .message
            .contains("Name a pane of the tab with --pane")
    );
}

#[test]
fn a_page_from_the_same_store_loads_in_the_drawer_page_it_finds() {
    let rig = served_rig();
    let first = json!({"address": "https://example.com/a", "drawer": "right"});
    assert_eq!(page_open(&rig, Some(1), first, 40), Ok(40));
    let second = json!({"address": "https://example.com/b", "drawer": "right"});
    assert_eq!(page_open(&rig, Some(1), second, 41), Ok(40));
    assert_eq!(
        right_drawer(&rig).unwrap().page.unwrap().url,
        "https://example.com/b"
    );
}

#[test]
fn a_page_opens_in_scratch_without_showing_it() {
    let rig = served_rig();
    let args = json!({"address": "https://example.com/a", "scratch": true});
    assert_eq!(page_open(&rig, Some(1), args, 40), Ok(40));
    let world = rig.world.lock().unwrap();
    let page = world.shell.page();
    let held = page.panels[2].unwrap();
    assert!(page.terminals[&held].page.is_some());
    assert_eq!(page.floating, None);
}

fn page_with(rig: &Rig, token: i64) -> zenterm_core::layout::Terminal {
    let world = rig.world.lock().unwrap();
    let pages = world.shell.spaces[0].pages.values();
    let mut terminals = pages.flat_map(|page| page.terminals.values());
    terminals.find(|t| t.pane == Some(token)).unwrap().clone()
}

#[test]
fn a_page_a_pane_opens_keeps_its_own_store_and_names_its_opener() {
    let rig = served_rig();
    let args = json!({"address": "https://example.com/a", "dir": "right"});
    assert_eq!(page_open(&rig, Some(1), args, 40), Ok(40));
    let opened = page_with(&rig, 40);
    let page = opened.page.unwrap();
    assert_eq!(page.url, "https://example.com/a");
    assert_eq!(page.token, Some(40));
    assert_eq!(page.agent_id.as_deref(), Some("server:core-1/t1"));
    assert_eq!(page.parent.as_deref(), Some("core-1/t1"));
    assert_eq!(opened.record.and_then(|record| record.parent), Some(1));
    assert_eq!(opened.terminal, None);
    assert_eq!(
        rig.world.lock().unwrap().shell.spaces[0].tabs.order().len(),
        1
    );
}

fn open_page_tokens(rig: &Rig) -> Vec<i64> {
    let world = rig.world.lock().unwrap();
    let pages = world.shell.spaces.iter().flat_map(|s| s.pages.values());
    let held = pages.flat_map(|page| page.terminals.values());
    let mut tokens: Vec<i64> = held.filter_map(|t| t.page.as_ref().and(t.pane)).collect();
    tokens.sort();
    tokens
}

#[test]
fn a_page_closes_wherever_it_is_once_the_server_says_its_parent_ended_and_no_other_page_does() {
    let mut rig = served_rig();
    rig.zen_terminal("t8", 32, json!({"zen.place": "tab"}));
    rig.ok("pane.place", json!({"pane": "t8"}));
    let places = [
        json!({"dir": "right"}),
        json!({"new_tab": true}),
        json!({"drawer": "bottom"}),
        json!({"drawer": "right"}),
        json!({"scratch": true}),
        json!({"dir": "right", "outlive_parent": true}),
    ];
    for (token, mut args) in (40..).zip(places) {
        args["address"] = json!("https://example.com/a");
        assert_eq!(page_open(&rig, Some(32), args, token), Ok(token));
    }
    let args = json!({"address": "https://example.com/a", "dir": "right"});
    assert_eq!(page_open(&rig, Some(1), args.clone(), 50), Ok(50));
    assert_eq!(page_open(&rig, None, args, 51), Ok(51));
    let float = Floated::Page(Box::new(page_with(&rig, 40)));
    rig.world.lock().unwrap().shell.page_mut().floats = vec![float.clone()];
    let floats = || rig.world.lock().unwrap().shell.page().floats.clone();
    rig.handler.close_ended_pages();
    assert_eq!(open_page_tokens(&rig), [40, 41, 42, 43, 44, 45, 50, 51]);
    assert_eq!(floats(), [float]);
    let tabs = || rig.world.lock().unwrap();
    for page in tabs().shell.spaces[0].pages.values_mut() {
        page.zoom = true
    }
    rig.server.ended.lock().unwrap().push("t8".into());
    rig.handler.close_ended_pages();
    assert_eq!(open_page_tokens(&rig), [45, 50, 51]);
    assert_eq!(floats(), []);
    assert!(tabs().shell.spaces[0].pages.values().all(|page| page.zoom));
}

#[test]
fn a_page_whose_parent_ran_on_another_machine_closes_only_while_that_machine_is_connected() {
    let rig = served_rig();
    let args = json!({"address": "https://example.com/a", "drawer": "right"});
    assert_eq!(page_open(&rig, Some(1), args, 40), Ok(40));
    {
        let mut world = rig.world.lock().unwrap();
        let page = world.shell.page_mut();
        let held = page.panels[1].unwrap();
        let page = page.terminals.get_mut(&held).unwrap().page.as_mut();
        page.unwrap().parent = Some("core-air/t7".into());
    }
    rig.server.ended.lock().unwrap().push("air/t7".into());
    rig.handler.close_ended_pages();
    for away in [crate::sync::Reach::Offline, crate::sync::Reach::Connecting] {
        reaching_air(&rig, away);
        rig.handler.close_ended_pages();
        assert_eq!(open_page_tokens(&rig), [40]);
    }
    reaching_air(&rig, crate::sync::Reach::Connected);
    rig.handler.close_ended_pages();
    assert!(open_page_tokens(&rig).is_empty());
}

#[test]
fn closing_a_pane_counts_the_page_that_closes_with_it() {
    for (outlives, closes_window) in [(false, true), (true, false)] {
        let mut rig = served_rig();
        let args =
            json!({"address": "https://example.com/a", "dir": "right", "outlive_parent": outlives});
        assert_eq!(page_open(&rig, Some(1), args, 40), Ok(40));
        let closed = rig.send("pane.close", json!({"pane": 1}));
        assert_eq!(closed["ok"], !closes_window, "{closed}");
        if closes_window {
            let message = "Closing pane 1 would close the window.";
            assert_eq!(closed["error"]["message"], message);
        }
    }
}

#[test]
fn a_page_with_no_calling_pane_shares_the_person_store_in_a_new_tab() {
    let rig = served_rig();
    assert_eq!(
        page_open(&rig, None, json!({"address": "http://localhost:3000"}), 40),
        Ok(40)
    );
    let opened = page_with(&rig, 40);
    assert_eq!(opened.page.unwrap().agent_id, None);
    assert_eq!(opened.record, None);
    assert_eq!(
        rig.world.lock().unwrap().shell.spaces[0].tabs.order().len(),
        2
    );
}

#[test]
fn a_page_open_refuses_an_address_that_names_no_page_and_a_place_linux_lacks() {
    let mut rig = Rig::new();
    let empty = rig.refused("page.open", json!({"address": " "}));
    assert_eq!(empty["message"], "page.open needs an address.");
    let float = rig.refused(
        "page.open",
        json!({"address": "example.com", "float": true}),
    );
    assert_eq!(float["code"], "refused");
    let sized = rig.refused(
        "page.open",
        json!({"address": "example.com", "drawer": "right", "dir": "right"}),
    );
    assert_eq!(sized["code"], "bad_request");
    assert!(
        sized["message"]
            .as_str()
            .unwrap()
            .starts_with("page.open takes drawer without dir")
    );
    let unread = page_open(&rig, None, json!({"address": "http://"}), 40).unwrap_err();
    assert_eq!(
        unread.code,
        zenterm_core::control::ControlErrorCode::BadRequest
    );
}

#[test]
fn a_pane_reaches_only_the_pages_it_or_a_pane_below_it_opened() {
    let mut rig = Rig::new();
    rig.world.lock().unwrap().shell.core = Some("core-1".into());
    rig.zen_terminal(
        "t8",
        32,
        json!({"zen.place": "right:t1", "zen.parent": "t1"}),
    );
    rig.ok("pane.place", json!({"pane": "t8"}));
    rig.zen_terminal("t9", 33, json!({"zen.place": "right:t1"}));
    rig.ok("pane.place", json!({"pane": "t9"}));
    page_open(
        &rig,
        Some(32),
        json!({"address": "https://example.com", "dir": "down"}),
        40,
    )
    .unwrap();
    page_open(
        &rig,
        Some(32),
        json!({"address": "https://example.com/b"}),
        41,
    )
    .unwrap();

    let stranger = rig.send_as(33, "pane.close", json!({"pane": 40}));
    assert_eq!(stranger["error"]["code"], "not_found");
    assert_eq!(
        stranger["error"]["message"],
        "You can use only pages you or your helpers opened."
    );
    let navigated = rig.send_as(
        33,
        "page.navigate",
        json!({"pane": 40, "navigation": "reload"}),
    );
    assert_eq!(
        navigated["error"]["message"],
        "You can use only pages you or your helpers opened."
    );

    let above = rig.send_as(1, "pane.close", json!({"pane": 40}));
    assert_eq!(above["ok"], true, "{above}");
    let opener = rig.send_as(32, "pane.close", json!({"pane": 41}));
    assert_eq!(opener["ok"], true, "{opener}");
    let held = rig.world.lock().unwrap();
    let pages = held.shell.spaces[0].pages.values();
    assert!(
        !pages
            .flat_map(|page| page.terminals.values())
            .any(|t| t.page.is_some())
    );
}

#[test]
fn a_page_lists_no_folder_and_a_terminal_lists_its_saved_one_until_the_server_reports() {
    let page = crate::features::pages::pages::page_terminal(
        "https://example.com/",
        "/repo",
        4,
        None,
        (None, None),
    );
    assert_eq!(super::pages::listed_cwd(None, &page), None);
    let shell = zenterm_core::layout::Terminal {
        cwd: Some("/repo".into()),
        ..page.clone()
    };
    let shell = zenterm_core::layout::Terminal {
        page: None,
        ..shell
    };
    assert_eq!(
        super::pages::listed_cwd(None, &shell).as_deref(),
        Some("/repo")
    );
    let reported = super::scene::Facts {
        cwd: Some("/repo/src".into()),
        ..Default::default()
    };
    assert_eq!(
        super::pages::listed_cwd(Some(&reported), &shell).as_deref(),
        Some("/repo/src")
    );
}

#[test]
fn a_page_opened_with_a_name_lists_its_name_and_opener_and_answers_to_the_name() {
    let mut rig = Rig::new();
    rig.world.lock().unwrap().shell.core = Some("core-1".into());
    rig.zen_terminal("t8", 32, json!({"zen.place": "right:t1"}));
    rig.ok("pane.place", json!({"pane": "t8"}));
    page_open(
        &rig,
        Some(32),
        json!({"address": "https://example.com", "dir": "down", "name": "docs"}),
        40,
    )
    .unwrap();
    let view = rig.view();
    let panes = tabs(&view)[0]["panes"].as_array().unwrap().clone();
    let page = panes.iter().find(|pane| pane["token"] == 40).unwrap();
    assert_eq!(page["name"], "docs", "{page}");
    assert_eq!(page["parent"], 32, "{page}");
    let closed = rig.send_as(32, "pane.close", json!({"pane": "docs"}));
    assert_eq!(closed["ok"], true, "{closed}");
}

// Panes t2 and t3, each with a helper named review: t4 is t2's and t5 is t3's.
fn two_parents_with_a_helper_named_review() -> Rig {
    let mut rig = Rig::new();
    let helper =
        |parent: &str| json!({"zen.place": "tab", "zen.name": "review", "zen.parent": parent});
    for (address, token, labels) in [
        ("t2", 2, json!({"zen.place": "tab"})),
        ("t3", 3, json!({"zen.place": "tab"})),
        ("t4", 4, helper("t2")),
        ("t5", 5, helper("t3")),
    ] {
        rig.zen_terminal(address, token, labels);
        rig.ok("pane.place", json!({"pane": address}));
    }
    rig
}

#[test]
fn a_name_two_panes_have_reaches_the_callers_own() {
    let mut rig = two_parents_with_a_helper_named_review();
    for (caller, own) in [(2, 4), (3, 5)] {
        let focused = rig.send_as(caller, "pane.focus", json!({"pane": "review"}));
        assert_eq!(focused["ok"], true, "{focused}");
        let world = rig.world.lock().unwrap();
        let page = world.shell.page();
        assert_eq!(page.terminals[&page.focus].pane, Some(own));
    }
    let stranger = rig.send_as(1, "pane.focus", json!({"pane": "review"}));
    assert_eq!(stranger["error"]["code"], "ambiguous", "{stranger}");
    assert_eq!(stranger["error"]["message"], "2 panes are named review.");
}

#[test]
fn a_helper_lists_the_pane_that_started_it() {
    let mut rig = two_parents_with_a_helper_named_review();
    let parents: Vec<_> = tabs(&rig.view())
        .iter()
        .map(|tab| tab["panes"][0]["parent"].clone())
        .collect();
    assert_eq!(json!(parents), json!([null, null, null, 2, 3]));
}

#[test]
fn a_close_finds_by_name_only_a_pane_the_caller_started() {
    let mut rig = two_parents_with_a_helper_named_review();
    let closed = rig.send_as(2, "pane.close", json!({"pane": "review"}));
    assert_eq!(closed["ok"], true, "{closed}");
    assert_eq!(*rig.server.kills.lock().unwrap(), ["t4"]);
    let again = rig.send_as(2, "pane.close", json!({"pane": "review"}));
    assert_eq!(again["error"]["code"], "refused", "{again}");
    assert_eq!(
        again["error"]["message"],
        "You started no pane named review. Pane t5 has that name. Name it by its address."
    );
    assert_eq!(*rig.server.kills.lock().unwrap(), ["t4"]);
    let addressed = rig.send_as(2, "pane.close", json!({"pane": "t5"}));
    assert_eq!(addressed["ok"], true, "{addressed}");
    assert_eq!(*rig.server.kills.lock().unwrap(), ["t4", "t5"]);
}

#[test]
fn a_close_finds_by_name_the_callers_helper_on_another_machine() {
    let mut rig = rig_with_a_peer();
    rig.world.lock().unwrap().shell.core = Some("core-1".into());
    for (address, token, name, parent) in [
        ("air/t8", 41, "mine", "core-1/t1"),
        ("air/t9", 42, "theirs", "core-2/t1"),
    ] {
        let labels = json!({"zen.place": "tab", "zen.name": name, "zen.parent": parent});
        rig.zen_terminal(address, token, labels);
        rig.ok("pane.place", json!({"pane": address}));
    }
    let shown = |rig: &mut Rig, token: i64| {
        let view = rig.view();
        let spaces = view["windows"][0]["workspaces"].as_array().unwrap().clone();
        let tabs = spaces.iter().flat_map(|s| s["tabs"].as_array().unwrap());
        let mut panes = tabs.flat_map(|t| t["panes"].as_array().unwrap());
        panes.find(|p| p["token"] == token).unwrap()["parent"].clone()
    };
    assert_eq!(shown(&mut rig, 41), 1);
    assert_eq!(shown(&mut rig, 42), Value::Null);
    let closed = rig.send_as(1, "pane.close", json!({"pane": "mine"}));
    assert_eq!(closed["ok"], true, "{closed}");
    let theirs = rig.send_as(1, "pane.close", json!({"pane": "theirs"}));
    assert_eq!(theirs["error"]["code"], "refused", "{theirs}");
    assert_eq!(*rig.server.kills.lock().unwrap(), ["air/t8"]);
}

#[test]
fn a_caller_no_pane_holds_still_closes_a_terminal_and_focuses_a_page() {
    let mut rig = served_rig();
    let args = json!({"address": "https://example.com/a", "drawer": "right"});
    assert_eq!(page_open(&rig, None, args, 40), Ok(40));
    let focused = rig.send_as(77, "pane.focus", json!({"pane": 40}));
    assert_eq!(focused["ok"], true, "{focused}");
    rig.zen_terminal("t8", 32, json!({"zen.place": "right:t1"}));
    rig.ok("pane.place", json!({"pane": "t8"}));
    let closed = rig.send_as(77, "pane.close", json!({"pane": 32}));
    assert_eq!(closed["ok"], true, "{closed}");
}

#[test]
fn a_caller_that_closes_its_end_reads_as_hung_up() {
    use std::os::fd::AsRawFd;
    assert!(!super::hung_up(), "a thread that answers no caller");
    let (ours, theirs) = UnixStream::pair().unwrap();
    super::CALLER.set(Some(ours.as_raw_fd()));
    assert!(!super::hung_up());
    theirs.shutdown(std::net::Shutdown::Write).unwrap();
    assert!(
        !super::hung_up(),
        "a caller that only stopped writing still reads the answer"
    );
    drop(theirs);
    assert!(super::hung_up());
    super::CALLER.set(None);
}

#[test]
fn only_the_pane_that_opened_a_page_waits_for_its_messages() {
    let mut rig = served_rig();
    let args = json!({"address": "https://example.com/a", "drawer": "right"});
    assert_eq!(page_open(&rig, None, args, 40), Ok(40));
    let alone = rig.refused("page.wait", json!({"pane": 40}));
    assert_eq!(alone["message"], "Page 40 has no parent pane.");
    let args = json!({"address": "https://example.com/b", "drawer": "bottom"});
    assert_eq!(page_open(&rig, Some(1), args, 41), Ok(41));
    let stranger = rig.refused("page.wait", json!({"pane": 41}));
    assert_eq!(
        stranger["message"],
        "Only page 41's parent pane can wait for messages from it."
    );
    let parent = rig.send_as(1, "page.wait", json!({"pane": 41}));
    assert_eq!(
        parent["error"]["message"], "Page 41 has not loaded yet. Show its tab, then wait on it.",
        "the parent passes the refusal and reaches the page"
    );
    let empty = rig.refused("page.wait", json!({"pane": 41, "url": ""}));
    assert_eq!(empty["code"], "bad_request");
}

#[test]
fn a_relayed_caller_reaches_no_page_here() {
    let mut rig = Rig::new();
    for (cmd, args) in [
        ("page.eval", json!({"pane": 1, "script": "1"})),
        ("page.console", json!({"pane": 1})),
        ("page.navigate", json!({"pane": 1, "navigation": "reload"})),
    ] {
        rig.next += 1;
        let line = json!({"v": 1, "id": rig.next, "cmd": cmd, "args": args,
            "caller": {"pane": 7, "terminal": "air/t7"}});
        let reply: Value =
            serde_json::from_slice(&rig.handler.respond(line.to_string().as_bytes())).unwrap();
        assert_eq!(
            reply["error"]["message"], "Pane 1 is not a page this pane opened.",
            "{cmd}"
        );
    }
}

#[test]
fn a_page_opens_a_drawer_behind_the_scratch_a_person_types_in() {
    let mut rig = served_rig();
    rig.ok("pane.scratch", json!({"focus": true}));
    let scratch = rig.world.lock().unwrap().shell.page().panels[2].unwrap();
    let args = json!({"address": "https://example.com/a", "drawer": "right"});
    assert_eq!(page_open(&rig, Some(1), args, 40), Ok(40));
    let world = rig.world.lock().unwrap();
    let page = world.shell.page();
    assert!(page.shown[1]);
    assert_eq!((page.floating, page.focus), (Some(scratch), scratch));
}

#[test]
fn a_page_that_takes_a_showing_scratch_shows_in_it() {
    let mut rig = served_rig();
    rig.ok("pane.scratch", json!({"focus": true}));
    let args = json!({"address": "https://example.com/a", "scratch": true});
    let (pane, ended) = page_open_ending(&rig, Some(1), args, 40).unwrap();
    assert_eq!((pane, ended.len()), (40, 1));
    let world = rig.world.lock().unwrap();
    let page = world.shell.page();
    let held = page.panels[2].unwrap();
    assert!(page.terminals[&held].page.is_some());
    assert_eq!(page.floating, Some(held));
}

#[test]
fn focus_shows_a_scratch_page_that_loads_a_new_address_in_place() {
    let rig = served_rig();
    let first = json!({"address": "https://example.com/a", "scratch": true});
    assert_eq!(page_open(&rig, Some(1), first, 40), Ok(40));
    let again = json!({"address": "https://example.com/b", "scratch": true, "focus": true});
    assert_eq!(page_open(&rig, Some(1), again, 41), Ok(40));
    let world = rig.world.lock().unwrap();
    let page = world.shell.page();
    let held = page.panels[2].unwrap();
    assert_eq!(
        page.terminals[&held].page.as_ref().unwrap().url,
        "https://example.com/b"
    );
    assert_eq!((page.floating, page.focus), (Some(held), held));
}
