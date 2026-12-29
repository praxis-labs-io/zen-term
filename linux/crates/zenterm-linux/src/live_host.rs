// The full chrome over live zenterm-server shells, answering `zen` on the app's control socket.

use crate::chrome::{
    Window,
    attention::Update,
    pane_view::PaneHost,
    state::Shell,
    store::{self, LayoutStore, LocalStore},
};
use crate::control::{
    self, GtkMain, Listener, Stage,
    handler::{Handler, Server, Tokens, pane_run},
    ops,
    scene::{Binding, Change, Scene},
    socket::{self, SocketChoice},
};
use crate::terminal_host::{HostEvent, TerminalHost, surface_config};
use gtk4::{glib, prelude::*};
use serde_json::Value;
use std::cell::{Cell, RefCell};
use std::collections::{HashMap, HashSet};
use std::io;
use std::path::PathBuf;
use std::rc::{Rc, Weak};
use std::sync::Arc;
use zenterm_core::{
    control::ViewServer,
    keymap::KeyAction,
    layout::{DOCUMENT_NAME, LayoutDocument, Terminal, WRITE_RETRIES, merge_layouts},
};
use zenterm_ghostty::{Event, GhosttyWidget, SurfaceConfig};
use zenterm_server_client::{
    RunRequest, ServerClient, ServerError, ServerEvent, ServerLaunch, Stop, resolve_executable,
};

pub struct Options {
    pub session: Option<String>,
    /// The socket to listen on. `None` takes the session's flavor in the runtime folder.
    pub socket: Option<PathBuf>,
}

struct Mounted {
    host: TerminalHost,
    token: i64,
    address: Option<String>,
}

struct Inner {
    client: ServerClient,
    config: RefCell<SurfaceConfig>,
    socket: String,
    tokens: Arc<Tokens>,
    labeled: HashMap<String, i64>,
    window: RefCell<Weak<Window>>,
    panes: RefCell<HashMap<i64, Mounted>>,
    held: RefCell<HashMap<i64, String>>,
}

thread_local! {
    static LIVE: RefCell<Weak<Inner>> = RefCell::default();
}

fn on_gtk(work: impl FnOnce(&Rc<Inner>) + Send + 'static) {
    glib::MainContext::default().invoke(move || {
        if let Some(inner) = LIVE.with_borrow(Weak::upgrade) {
            work(&inner)
        }
    });
}

impl Inner {
    fn window(&self) -> Option<Rc<Window>> {
        self.window.borrow().upgrade()
    }

    fn bindings(&self) -> HashMap<i64, Binding> {
        self.panes
            .borrow()
            .iter()
            .map(|(&id, m)| {
                (
                    id,
                    Binding {
                        token: m.token,
                        address: m.address.clone(),
                    },
                )
            })
            .collect()
    }

    fn keys(shell: &Shell, id: i64) -> Option<(String, String)> {
        shell.spaces.iter().find_map(|s| {
            s.pages
                .values()
                .find(|p| p.terminals.contains_key(&id))
                .map(|p| {
                    (
                        p.tab.key.to_string().to_uppercase(),
                        s.workspace.key.to_string().to_uppercase(),
                    )
                })
        })
    }

    fn started(&self, id: i64, token: i64, address: String) {
        let mut panes = self.panes.borrow_mut();
        let Some(mounted) = panes.get_mut(&id) else {
            drop(panes);
            self.end(address, true);
            return;
        };
        mounted.address = Some(address.clone());
        mounted.host.bind(&address);
        drop(panes);
        if let Some(ui) = self.window()
            && let Ok(mut shell) = ui.shell.try_borrow_mut()
        {
            for space in &mut shell.spaces {
                for page in space.pages.values_mut() {
                    if let Some(t) = page.terminals.get_mut(&id) {
                        t.terminal = Some(address.clone());
                        t.pane = Some(token);
                    }
                }
            }
        }
    }

    fn start(&self, id: i64, token: i64, cwd: Option<String>) {
        if !self.panes.borrow().contains_key(&id) {
            return;
        }
        let keys = self
            .window()
            .and_then(|ui| Inner::keys(&ui.shell.borrow(), id))
            .unwrap_or_default();
        let request = pane_run(&self.socket, token, cwd, &keys.0, &keys.1, vec![]);
        let client = self.client.clone();
        std::thread::spawn(move || match client.run(&request) {
            Ok(started) => on_gtk(move |inner| inner.started(id, token, started.address)),
            Err(e) => eprintln!("pane {id}: its shell did not start: {e}"),
        });
    }

    fn end(&self, address: String, by_user: bool) {
        let client = self.client.clone();
        std::thread::spawn(move || {
            if let Err(e) = client.kill(&address, by_user) {
                eprintln!("ending {address}: {e}");
            }
        });
    }

    fn ended(self: &Rc<Self>, id: i64) {
        self.held.borrow_mut().remove(&id);
        if self.panes.borrow_mut().remove(&id).is_none() {
            return;
        }
        if let Some(ui) = self.window() {
            enter(&ui, self, &mut |sc| ops::remove_ended(sc, id));
        }
    }
}

/// Mounts every pane of the chrome on a zenterm-server terminal, starting a shell for one that has none.
#[derive(Clone)]
pub struct LiveHost(Rc<Inner>);

impl LiveHost {
    fn events(
        &self,
        id: i64,
        title: &gtk4::Label,
        status: Box<dyn Fn(Update)>,
    ) -> impl Fn(HostEvent) + 'static {
        let title = title.downgrade();
        let inner = Rc::downgrade(&self.0);
        move |event| match event {
            HostEvent::Program {
                state,
                kind,
                app,
                message,
                title,
            } => {
                let program = Event::ProgramStatus {
                    state,
                    kind,
                    app,
                    message,
                    title,
                };
                if let Some(update) = Update::surface(&program) {
                    status(update)
                }
            }
            HostEvent::Title(text) => {
                if let Some(title) = title.upgrade() {
                    title.set_text(&text)
                }
            }
            HostEvent::DrawFailed(reason) => eprintln!("pane {id}: {reason}"),
            HostEvent::Stopped(Stop::Ended(_) | Stop::Refused { .. }) => {
                if let Some(inner) = inner.upgrade() {
                    glib::idle_add_local_once(move || inner.ended(id));
                }
            }
            HostEvent::Stopped(Stop::Failed(error)) => eprintln!("pane {id}: {error}"),
            _ => (),
        }
    }
}

impl PaneHost for LiveHost {
    fn mount(
        &self,
        id: i64,
        terminal: &Terminal,
        title: &gtk4::Label,
        status: Box<dyn Fn(Update)>,
    ) -> Result<GhosttyWidget, String> {
        let inner = &self.0;
        let config = inner.config.borrow().clone();
        let address = terminal.terminal.clone();
        let token = address
            .as_ref()
            .and_then(|a| inner.labeled.get(a).copied())
            .or(terminal.pane)
            .filter(|t| !inner.panes.borrow().values().any(|m| m.token == *t))
            .unwrap_or_else(|| inner.tokens.mint());
        inner.tokens.observe(token);
        let host = TerminalHost::pending(
            &inner.client,
            address.as_deref(),
            &config,
            self.events(id, title, status),
        )?;
        let widget = host.widget().clone();
        inner.panes.borrow_mut().insert(
            id,
            Mounted {
                host,
                token,
                address: address.clone(),
            },
        );
        if address.is_none() {
            let cwd = terminal.cwd.clone();
            let inner = Rc::downgrade(inner);
            glib::idle_add_local_once(move || {
                if let Some(inner) = inner.upgrade() {
                    inner.start(id, token, cwd)
                }
            });
        }
        Ok(widget)
    }

    fn action(&self, id: i64, widget: &GhosttyWidget, action: KeyAction) {
        match action {
            KeyAction::CopyToClipboard => {
                if let Some(text) = widget.read_screen_text() {
                    widget.clipboard().set_text(&text)
                }
            }
            KeyAction::PasteFromClipboard => {
                let inner = Rc::downgrade(&self.0);
                widget.clipboard().read_text_async(
                    None::<&gtk4::gio::Cancellable>,
                    move |result| {
                        if let (Some(inner), Ok(Some(text))) = (inner.upgrade(), result)
                            && let Some(mounted) = inner.panes.borrow().get(&id)
                        {
                            mounted.host.write(text.as_bytes());
                        }
                    },
                );
            }
            _ => eprintln!("No terminal host for {}", action.token()),
        }
    }

    fn rendered(&self, shell: &Shell) {
        let live: HashMap<i64, Option<String>> = shell
            .spaces
            .iter()
            .flat_map(|s| s.pages.values())
            .flat_map(|p| p.terminals.iter().map(|(&id, t)| (id, t.terminal.clone())))
            .collect();
        let mut panes = self.0.panes.borrow_mut();
        let mut held = self.0.held.borrow_mut();
        let gone: HashSet<i64> = held
            .keys()
            .chain(panes.keys())
            .filter(|id| !live.contains_key(id))
            .copied()
            .collect();
        for id in gone {
            let mounted = panes.remove(&id).and_then(|m| m.address);
            if let Some(address) = mounted.or(held.remove(&id)) {
                self.0.end(address, true);
            }
            held.remove(&id);
        }
        for (id, address) in live {
            let address = address.or_else(|| panes.get(&id).and_then(|m| m.address.clone()));
            if let Some(address) = address {
                held.insert(id, address);
            }
        }
    }
}

fn enter(ui: &Rc<Window>, inner: &Rc<Inner>, work: &mut dyn FnMut(&mut Scene)) {
    let bound = inner.bindings();
    let rect = ui.rect();
    let size = if rect.width > 0. && rect.height > 0. {
        (rect.width, rect.height)
    } else {
        (1100., 720.)
    };
    let changes = {
        let mut shell = ui.shell.borrow_mut();
        let mut scene = Scene {
            shell: &mut shell,
            bound: &bound,
            size,
            changes: vec![],
        };
        work(&mut scene);
        scene.changes
    };
    let mut render = false;
    for change in changes {
        match change {
            Change::Release(id) => {
                inner.panes.borrow_mut().remove(&id);
                inner.held.borrow_mut().remove(&id);
            }
            Change::Render => render = true,
            Change::Present => ui.present(),
            Change::Run(action) => ui.run(action),
        }
    }
    if render {
        ui.refresh();
    }
}

struct LiveStage(Weak<Inner>);
impl Stage for LiveStage {
    fn enter(&self, work: &mut dyn FnMut(&mut Scene)) {
        if let Some(inner) = self.0.upgrade()
            && let Some(ui) = inner.window()
        {
            enter(&ui, &inner, work)
        }
    }
}

struct ClientServer(ServerClient);
impl Server for ClientServer {
    fn terminals(&self) -> Result<Vec<Value>, String> {
        let reply = self
            .0
            .call(
                "terminal.list",
                serde_json::json!({"labels": {}, "all": false}),
            )
            .map_err(|e| e.to_string())?;
        Ok(reply["terminals"].as_array().cloned().unwrap_or_default())
    }
    fn terminal(&self, address: &str) -> Result<Value, String> {
        self.0
            .call("terminal.get", serde_json::json!({"terminal": address}))
            .map_err(|e| e.to_string())
    }
    fn run(&self, request: &RunRequest) -> Result<String, String> {
        self.0
            .run(request)
            .map(|t| t.address)
            .map_err(|e| e.to_string())
    }
    fn kill(&self, address: &str) -> Result<(), String> {
        self.0
            .kill(address, false)
            .map(drop)
            .map_err(|e| e.to_string())
    }
}

/// The layout in zen-server's `zenterm` document, and in the state folder while the server can't be reached.
pub struct ServerStore {
    client: ServerClient,
    local: LocalStore,
}

impl LayoutStore for ServerStore {
    fn load(&self) -> io::Result<LayoutDocument> {
        match self.client.document(DOCUMENT_NAME, None) {
            Ok(doc) => match doc.value {
                Some(value) => {
                    let bytes = serde_json::to_vec(&value).map_err(io::Error::other)?;
                    LayoutDocument::decode(&bytes).map_err(io::Error::other)
                }
                None => self.local.load(),
            },
            Err(e) => {
                eprintln!("Layout from the state folder: {e}");
                self.local.load()
            }
        }
    }

    fn save(&self, base: &LayoutDocument, mine: &LayoutDocument) -> io::Result<LayoutDocument> {
        for _ in 0..WRITE_RETRIES {
            let doc = match self.client.document(DOCUMENT_NAME, None) {
                Ok(doc) => doc,
                Err(e) => {
                    eprintln!("Layout to the state folder: {e}");
                    return self.local.save(base, mine);
                }
            };
            let theirs = match &doc.value {
                Some(value) => {
                    let bytes = serde_json::to_vec(value).map_err(io::Error::other)?;
                    LayoutDocument::decode(&bytes).map_err(io::Error::other)?
                }
                None => store::empty(),
            };
            let merged = merge_layouts(base, mine, &theirs);
            let value: Value = serde_json::from_slice(&merged.encode().map_err(io::Error::other)?)
                .map_err(io::Error::other)?;
            match self
                .client
                .set_document(DOCUMENT_NAME, Some(&value), doc.version, None)
            {
                Ok(_) => return Ok(merged),
                Err(ServerError::Refused { kind, .. }) if kind == "conflict" => continue,
                Err(e) => return Err(io::Error::other(e.to_string())),
            }
        }
        Err(io::Error::other("the layout kept changing under the write"))
    }
}

fn labeled_tokens(client: &ServerClient) -> HashMap<String, i64> {
    let reply = client.call(
        "terminal.list",
        serde_json::json!({"labels": {}, "all": true}),
    );
    let list = reply
        .ok()
        .and_then(|r| r["terminals"].as_array().cloned())
        .unwrap_or_default();
    list.iter()
        .filter_map(|t| {
            let token = t["labels"]["zen.pane"].as_str()?.parse().ok()?;
            Some((t["address"].as_str()?.to_string(), token))
        })
        .collect()
}

/// Runs the app: the chrome over live shells and the control socket, until its window closes.
pub fn run(options: Options) -> glib::ExitCode {
    let Some(executable) = resolve_executable() else {
        eprintln!("zenterm-server is not installed");
        return glib::ExitCode::FAILURE;
    };
    let launch = ServerLaunch {
        executable: executable.clone(),
        session: options.session.clone(),
    };
    let client = match ServerClient::connect(launch) {
        Ok(client) => client,
        Err(error) => {
            eprintln!("zenterm-server: {error}");
            return glib::ExitCode::FAILURE;
        }
    };
    let paths = store::paths();
    let uid = socket::own_uid();
    let choice = match options.socket {
        Some(path) => SocketChoice::Path(path),
        None => SocketChoice::Flavor(socket::flavor(options.session.as_deref())),
    };
    let bound = match socket::listen(&choice, &paths, uid, std::process::id()) {
        Ok(bound) => bound,
        Err(e) => {
            eprintln!("control socket: {e}");
            client.close();
            return glib::ExitCode::FAILURE;
        }
    };
    let socket_path = bound.path.to_string_lossy().into_owned();
    let labeled = labeled_tokens(&client);
    let tokens = Arc::new(Tokens::default());
    for &token in labeled.values() {
        tokens.observe(token);
    }
    let listener = match bound.listener.try_clone() {
        Ok(listener) => listener,
        Err(e) => {
            eprintln!("control socket: {e}");
            client.close();
            return glib::ExitCode::FAILURE;
        }
    };
    let handler = Arc::new(Handler {
        server: ClientServer(client.clone()),
        main: GtkMain,
        tokens: tokens.clone(),
        socket: socket_path.clone(),
        view: ViewServer {
            executable: executable.to_string_lossy().into_owned(),
            session: options.session.clone(),
        },
    });
    let mut accepting = Listener::start(listener, handler, uid);
    let registered = client.clone();
    let relay = socket_path.clone();
    std::thread::spawn(move || {
        if let Err(e) = registered.register_app(&relay) {
            eprintln!("app.register: {e}");
        }
    });
    println!("control: {socket_path}");

    let app = gtk4::Application::builder()
        .application_id("dev.zenterm.Linux")
        .flags(gtk4::gio::ApplicationFlags::NON_UNIQUE)
        .build();
    let opened = Rc::new(Cell::new(false));
    let result = opened.clone();
    let (viewed, store_client) = (client.clone(), client.clone());
    app.connect_activate(move |app| {
        if result.get() {
            return;
        }
        let inner = Rc::new(Inner {
            client: viewed.clone(),
            config: RefCell::new(SurfaceConfig::default()),
            socket: socket_path.clone(),
            tokens: tokens.clone(),
            labeled: labeled.clone(),
            window: RefCell::default(),
            panes: RefCell::default(),
            held: RefCell::default(),
        });
        LIVE.with_borrow_mut(|live| *live = Rc::downgrade(&inner));
        let paths = store::paths();
        if let Ok((general, theme)) = store::settings(&paths) {
            inner.config.replace(surface_config(&theme, &general));
        }
        let store = ServerStore {
            client: store_client.clone(),
            local: LocalStore(paths.state.clone()),
        };
        match Window::open_with(
            app,
            Box::new(LiveHost(inner.clone())),
            Arc::new(store),
            paths,
        ) {
            Ok(ui) => {
                inner.window.replace(Rc::downgrade(&ui));
                control::set_stage(Some(Rc::new(LiveStage(Rc::downgrade(&inner)))));
                ui.refresh();
                result.set(true);
            }
            Err(e) => {
                eprintln!("{e}");
                app.quit();
            }
        }
    });
    let mut seen = 0;
    let watch = client.subscribe_events(move |event| {
        let updates = statuses(&event, &mut seen);
        if !updates.is_empty() {
            on_gtk(move |inner| {
                if let Some(ui) = inner.window() {
                    for (address, update) in updates {
                        ui.server_status(&address, update)
                    }
                }
            })
        }
    });
    let exit = app.run_with_args::<&str>(&[]);
    watch.cancel();
    control::set_stage(None);
    accepting.close();
    drop(bound);
    client.close();
    if !client.wait_closed(std::time::Duration::from_secs(10)) {
        eprintln!("zenterm-server connect did not exit");
    }
    if opened.get() {
        exit
    } else {
        glib::ExitCode::FAILURE
    }
}

fn report(status: &Value) -> Option<Update> {
    let text = |key: &str| status[key].as_str().unwrap_or_default();
    match status["state"].as_str() {
        Some(state) => Update::server(state, text("app"), text("msg"), text("title")),
        None => Some(Update::Clear),
    }
}

fn snapshot(params: &Value, seen: &mut u64) -> Vec<(String, Update)> {
    *seen = params["seq"].as_u64().unwrap_or(0);
    params["terminals"]
        .as_array()
        .into_iter()
        .flatten()
        .filter(|t| t["state"] == "live")
        .filter_map(|t| Some((t["address"].as_str()?.to_string(), report(&t["status"])?)))
        .collect()
}

fn statuses(event: &ServerEvent, seen: &mut u64) -> Vec<(String, Update)> {
    let message = match event {
        ServerEvent::Snapshot(params) => return snapshot(params, seen),
        ServerEvent::Event(message) => message,
        ServerEvent::Disconnected | ServerEvent::Stopped => return vec![],
    };
    let params = &message["params"];
    match message["method"].as_str() {
        Some("missed") => return snapshot(params, seen),
        Some("event") => (),
        _ => return vec![],
    }
    if params["seq"].as_u64().unwrap_or(u64::MAX) <= *seen {
        return vec![];
    }
    let Some(address) = params["terminal"].as_str() else {
        return vec![];
    };
    let data = &params["data"];
    let update = match params["type"].as_str() {
        Some("status" | "created" | "restarted") => report(&data["status"]),
        Some("lost" | "finished" | "removed") => Some(Update::Clear),
        _ => None,
    };
    update
        .map(|u| (address.to_string(), u))
        .into_iter()
        .collect()
}

#[cfg(test)]
mod tests {
    use super::{ServerEvent, Update, statuses};
    use serde_json::json;

    fn event(seq: u64, kind: &str, data: serde_json::Value) -> ServerEvent {
        ServerEvent::Event(json!({"jsonrpc": "2.0", "method": "event",
            "params": {"seq": seq, "terminal": "t1", "type": kind, "data": data}}))
    }

    #[test]
    fn server_events_become_agent_status_updates() {
        let mut seen = 0;
        let snapshot = ServerEvent::Snapshot(json!({"seq": 5, "terminals": [
            {"address": "t1", "state": "live", "status": {"state": "working", "app": "claude", "msg": "m", "title": "t"}},
            {"address": "t2", "state": "live"},
            {"address": "t3", "state": "finished", "status": {"state": "done"}},
            {"address": "t4", "state": "live", "status": {"state": "paused"}},
        ]}));
        assert_eq!(
            statuses(&snapshot, &mut seen),
            [
                (
                    "t1".into(),
                    Update::server("working", "claude", "m", "t").unwrap()
                ),
                ("t2".into(), Update::Clear),
            ]
        );
        let stale = event(5, "status", json!({"status": {"state": "done"}}));
        assert!(statuses(&stale, &mut seen).is_empty());
        let blocked = event(
            6,
            "status",
            json!({"status": {"state": "blocked", "app": "codex", "msg": "Approve?"}}),
        );
        assert_eq!(
            statuses(&blocked, &mut seen),
            [(
                "t1".into(),
                Update::server("blocked", "codex", "Approve?", "").unwrap()
            )]
        );
        let cleared = event(7, "status", json!({"status": null}));
        assert_eq!(
            statuses(&cleared, &mut seen),
            [("t1".into(), Update::Clear)]
        );
        let gone = event(8, "finished", json!({}));
        assert_eq!(statuses(&gone, &mut seen), [("t1".into(), Update::Clear)]);
        assert!(statuses(&event(9, "labels", json!({})), &mut seen).is_empty());
        let missed = ServerEvent::Event(
            json!({"method": "missed", "params": {"seq": 20, "terminals": [
            {"address": "t1", "state": "live", "status": {"state": "done"}}]}}),
        );
        assert_eq!(
            statuses(&missed, &mut seen),
            [("t1".into(), Update::server("done", "", "", "").unwrap())]
        );
        assert!(statuses(&event(20, "finished", json!({})), &mut seen).is_empty());
        assert!(statuses(&ServerEvent::Disconnected, &mut seen).is_empty());
    }
}
