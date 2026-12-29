// The full chrome over live zenterm-server shells, answering `zen` on the app's control socket.

use crate::chrome::{
    Window,
    attention::Update,
    floats::{Ending, TokenOn},
    pane_view::PaneHost,
    state::{Machine, Shell},
    store::{self, LayoutStore, LocalStore},
    workspace_order::Listed,
};
use crate::control::{
    self, GtkMain, Listener, Stage,
    floats::ParentFailure,
    handler::{Handler, Server, Tokens, pane_run},
    ops,
    scene::{Binding, Change, Scene},
    socket::{self, SocketChoice},
};
use crate::sync::{self, Documents, LayoutSync, Peer, Shown, Stored, WriteError};
use crate::terminal_host::{HostEvent, TerminalHost, surface_config};
use gtk4::{glib, prelude::*};
use serde_json::Value;
use std::cell::{Cell, RefCell};
use std::collections::{HashMap, HashSet};
use std::path::PathBuf;
use std::rc::{Rc, Weak};
use std::sync::{Arc, mpsc};
use std::time::{Duration, Instant};
use zenterm_core::{
    control::{ControlArgs, ControlCommand, ControlRequest, PaneAddress, ViewServer},
    keymap::KeyAction,
    layout::{DOCUMENT_NAME, LayoutDocument, Terminal, Workspace},
};
use zenterm_ghostty::{Event, GhosttyWidget, SurfaceConfig};
use zenterm_server_client::{
    Notice, RunRequest, ServerClient, ServerError, ServerEvent, ServerLaunch, Stop,
    resolve_executable,
};

// How long the layout rests after a change before it is written.
const SETTLE: Duration = Duration::from_millis(500);
// How many settles a write waits for a shell that is still starting, so its terminal is in the first write.
const STARTING_WAITS: u8 = 10;
const RETRY: Duration = Duration::from_secs(1);
const LONGEST_RETRY: Duration = Duration::from_secs(30);
const CLOSING_WRITE: Duration = Duration::from_secs(5);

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

enum Job {
    Edited {
        machine: sync::Machine,
        workspaces: Vec<Workspace>,
        edit: u64,
    },
    Showing {
        machine: sync::Machine,
        workspaces: Vec<Workspace>,
    },
    Notice(Notice),
    Read {
        machine: sync::Machine,
        read: Result<Stored, String>,
    },
    Finish(mpsc::Sender<bool>),
}

// What the window last sent of each machine it shows, so a render that changes one becomes one edit.
struct Recording {
    jobs: mpsc::Sender<Job>,
    sent: HashMap<sync::Machine, Vec<Workspace>>,
    edits: HashMap<sync::Machine, u64>,
    settling: bool,
    waits: u8,
}

impl Recording {
    fn unsent(&self, shell: &Shell) -> bool {
        let mut sent = self.sent.iter();
        sent.any(|(machine, sent)| shell.workspaces_of(machine.as_deref()) != *sent)
    }

    fn send(&mut self, shell: &Shell) {
        for (machine, sent) in &mut self.sent {
            let workspaces = shell.workspaces_of(machine.as_deref());
            if workspaces == *sent {
                continue;
            }
            let edit = self.edits.entry(machine.clone()).or_default();
            *edit += 1;
            *sent = workspaces.clone();
            let _ = self.jobs.send(Job::Edited {
                machine: machine.clone(),
                workspaces,
                edit: *edit,
            });
        }
    }
}

impl Recording {
    // Shows `shown` in the shell and answers the panes that left it, or `None` when an edit of the window's is
    // newer. A machine that went away hides whatever the window has of it.
    fn take(&mut self, shell: &mut Shell, shown: Shown) -> Option<Vec<i64>> {
        let own_edit = self.edits.get(&shown.machine).copied().unwrap_or(0);
        let sent = self.sent.get(&shown.machine);
        let unsent =
            sent.is_some_and(|sent| shell.workspaces_of(shown.machine.as_deref()) != *sent);
        self.send(shell);
        let Some(workspaces) = shown.workspaces else {
            self.sent.remove(&shown.machine);
            self.edits.remove(&shown.machine);
            return Some(shell.forget(shown.machine.as_deref()?).released);
        };
        if unsent || shown.after_edit < own_edit {
            return None;
        }
        let owner = shown.machine.clone().map(|id| Machine {
            id,
            name: shown.name.unwrap_or_default(),
        });
        self.sent.entry(shown.machine.clone()).or_default();
        let change = shell.reconcile(owner, workspaces);
        let mut showing = change.displaced;
        showing.push(shown.machine);
        for machine in showing {
            let Some(sent) = self.sent.get_mut(&machine) else {
                continue;
            };
            *sent = shell.workspaces_of(machine.as_deref());
            let workspaces = sent.clone();
            let _ = self.jobs.send(Job::Showing {
                machine,
                workspaces,
            });
        }
        Some(change.released)
    }
}

struct Inner {
    client: ServerClient,
    control: Arc<Handler<ClientServer, GtkMain>>,
    config: RefCell<SurfaceConfig>,
    socket: String,
    tokens: Arc<Tokens>,
    labeled: HashMap<String, i64>,
    window: RefCell<Weak<Window>>,
    panes: RefCell<HashMap<i64, Mounted>>,
    held: RefCell<HashMap<i64, String>>,
    recording: RefCell<Recording>,
    starting: RefCell<HashSet<i64>>,
    // Each pane's token by its machine, as the last render held it, so a pane that left still names its token.
    tokens_on: RefCell<HashMap<i64, TokenOn>>,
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

    fn started(self: &Rc<Self>, id: i64, token: i64, address: String) {
        self.starting.borrow_mut().remove(&id);
        let mut panes = self.panes.borrow_mut();
        let Some(mounted) = panes.get_mut(&id) else {
            drop(panes);
            self.end(address, true);
            return;
        };
        mounted.address = Some(address.clone());
        mounted.host.bind(&address);
        drop(panes);
        self.record(id, token, Some(address));
    }

    // Writes the pane's token, and the address it started at, into the layout.
    fn record(self: &Rc<Self>, id: i64, token: i64, address: Option<String>) {
        if let Some(ui) = self.window()
            && let Ok(mut shell) = ui.shell.try_borrow_mut()
        {
            for space in &mut shell.spaces {
                for page in space.pages.values_mut() {
                    if let Some(t) = page.terminals.get_mut(&id) {
                        t.terminal = address.clone().or(t.terminal.take());
                        t.pane = Some(token);
                    }
                }
            }
            self.layout_changed(&shell);
        }
    }

    fn layout_changed(self: &Rc<Self>, shell: &Shell) {
        let mut recording = self.recording.borrow_mut();
        if recording.settling || !recording.unsent(shell) {
            return;
        }
        recording.settling = true;
        let inner = Rc::downgrade(self);
        glib::timeout_add_local_once(SETTLE, move || {
            if let Some(inner) = inner.upgrade() {
                inner.settled()
            }
        });
    }

    fn settled(self: &Rc<Self>) {
        let Some(ui) = self.window() else {
            return;
        };
        let mut recording = self.recording.borrow_mut();
        recording.settling = false;
        let waiting = !self.starting.borrow().is_empty() && recording.waits < STARTING_WAITS;
        let shell = ui.shell.try_borrow();
        match shell {
            Ok(shell) if !waiting => {
                recording.waits = 0;
                recording.send(&shell)
            }
            Ok(shell) => {
                recording.waits += 1;
                drop(recording);
                self.layout_changed(&shell)
            }
            Err(_) => {
                drop(recording);
                let inner = self.clone();
                glib::idle_add_local_once(move || inner.settled());
            }
        }
    }

    // Takes what the sync worker read. An edit the worker has not merged yet is newer, so it is sent in place of
    // showing this, and the merge that follows is shown.
    fn show(self: &Rc<Self>, shown: Shown) {
        let Some(ui) = self.window() else {
            return;
        };
        let Ok(mut shell) = ui.shell.try_borrow_mut() else {
            let inner = self.clone();
            glib::idle_add_local_once(move || inner.show(shown));
            return;
        };
        let released = self.recording.borrow_mut().take(&mut shell, shown);
        drop(shell);
        let Some(released) = released else {
            return;
        };
        for id in released {
            self.starting.borrow_mut().remove(&id);
            self.panes.borrow_mut().remove(&id);
            self.held.borrow_mut().remove(&id);
        }
        ui.refresh();
    }

    fn list_machines(self: &Rc<Self>, machines: Vec<Listed>) {
        let Some(ui) = self.window() else {
            return;
        };
        let Ok(mut shell) = ui.shell.try_borrow_mut() else {
            let inner = self.clone();
            glib::idle_add_local_once(move || inner.list_machines(machines));
            return;
        };
        shell.list_machines(machines);
        drop(shell);
        ui.refresh();
    }

    fn start(self: &Rc<Self>, id: i64, token: i64, cwd: Option<String>) {
        if !self.panes.borrow().contains_key(&id) {
            return;
        }
        let keys = self
            .window()
            .and_then(|ui| Inner::keys(&ui.shell.borrow(), id))
            .unwrap_or_default();
        let on = self.window().and_then(|ui| {
            let shell = ui.shell.borrow();
            shell.machine_of(id).map(|machine| machine.id.clone())
        });
        let request = pane_run(&self.socket, token, cwd, &keys.0, &keys.1, vec![], on);
        let client = self.client.clone();
        self.starting.borrow_mut().insert(id);
        std::thread::spawn(move || match client.run(&request) {
            Ok(started) => on_gtk(move |inner| inner.started(id, token, started.address)),
            Err(e) => {
                eprintln!("pane {id}: its shell did not start: {e}");
                on_gtk(move |inner| {
                    inner.starting.borrow_mut().remove(&id);
                })
            }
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

    // Another machine's layout is its own app's to correct, so a terminal this server cannot attach there stays in it.
    fn refused(self: &Rc<Self>, id: i64, kind: &str, message: &str) {
        let peer = self.window().and_then(|ui| {
            let shell = ui.shell.borrow();
            shell.machine_of(id).map(|machine| machine.name.clone())
        });
        match peer {
            Some(name) => eprintln!("pane {id} on {name}: not attached ({kind}): {message}"),
            None => self.ended(id),
        }
    }

    // An attachment also reports an end when a machine that went away refuses it, and removing that pane would
    // erase it from the machine's own layout. So a pane on another machine goes only once its terminal's record ends.
    fn stopped(self: &Rc<Self>, id: i64) {
        let peer = self
            .window()
            .is_some_and(|ui| ui.shell.borrow().machine_of(id).is_some());
        let address = self.panes.borrow().get(&id).and_then(|m| m.address.clone());
        let (true, Some(address)) = (peer, address) else {
            return self.ended(id);
        };
        let client = self.client.clone();
        std::thread::spawn(move || match client.terminal(&address) {
            Ok(record) if !record.is_live() => on_gtk(move |inner| inner.ended(id)),
            Ok(_) => eprintln!("pane {id}: {address} stopped answering and is still running"),
            Err(e) => eprintln!("pane {id}: {address} stopped answering: {e}"),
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
            HostEvent::Stopped(Stop::Ended(_)) => {
                if let Some(inner) = inner.upgrade() {
                    glib::idle_add_local_once(move || inner.stopped(id));
                }
            }
            HostEvent::Stopped(Stop::Refused { kind, message, .. }) => {
                if let Some(inner) = inner.upgrade() {
                    glib::idle_add_local_once(move || inner.refused(id, &kind, &message));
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
            .filter(|t| {
                let panes = inner.panes.borrow();
                !panes.iter().any(|(&other, m)| other != id && m.token == *t)
            })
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
        if terminal.pane != Some(token) {
            let inner = inner.clone();
            glib::idle_add_local_once(move || inner.record(id, token, None));
        }
        if let Some(page) = &terminal.page {
            let text = format!(
                "{}\r\n\r\nThis pane shows a web page. ZenTerm for Linux does not draw pages yet.\r\n",
                page.url
            );
            widget.add_tick_callback(move |w, _| {
                if w.width() < 1 {
                    return glib::ControlFlow::Continue;
                }
                w.feed_output(text.as_bytes());
                glib::ControlFlow::Break
            });
        } else if address.is_none() {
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

    fn attach_unshown(&self, id: i64, width: i32, height: i32) {
        if let Some(mounted) = self.0.panes.borrow().get(&id) {
            mounted.host.attach_unshown(width, height)
        }
    }

    fn dock(&self, id: i64) -> bool {
        let Some(token) = self.0.panes.borrow().get(&id).map(|m| m.token) else {
            return true;
        };
        let args = ControlArgs {
            pane: Some(PaneAddress::Token(token)),
            focus: Some(true),
            ..ControlArgs::default()
        };
        let request = ControlRequest::new(0, ControlCommand::PaneDock, args, None);
        let control = self.0.control.clone();
        std::thread::spawn(move || {
            if let Err(e) = control.handle(&request) {
                on_gtk(move |inner| {
                    if let Some(ui) = inner.window() {
                        ui.dock_refused(e.message)
                    }
                })
            }
        });
        true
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
        drop((panes, held));
        self.0.layout_changed(shell);
        let mut tokens_on = HashMap::new();
        for space in &shell.spaces {
            let machine = space.machine.as_ref().map(|m| m.id.clone());
            for page in space.pages.values() {
                for (&id, terminal) in &page.terminals {
                    if let Some(token) = terminal.pane {
                        tokens_on.insert(id, (machine.clone(), token));
                    }
                }
            }
        }
        let before = self.0.tokens_on.replace(tokens_on);
        let tokens_on = self.0.tokens_on.borrow();
        let open: HashSet<&TokenOn> = tokens_on.values().collect();
        let closed = before
            .into_iter()
            .filter(|(id, _)| !tokens_on.contains_key(id));
        let closing: HashSet<TokenOn> = closed
            .map(|(_, token)| token)
            .filter(|token| !open.contains(token))
            .collect();
        if let Some(ui) = self.0.window().filter(|_| !closing.is_empty()) {
            glib::idle_add_local_once(move || {
                ui.close_floats_without_agents(Ending::Closed(&closing))
            });
        }
    }

    fn closing(&self, shell: &Shell, hold: gtk4::gio::ApplicationHoldGuard) {
        let (done, finished) = mpsc::channel();
        let mut recording = self.0.recording.borrow_mut();
        recording.send(shell);
        let _ = recording.jobs.send(Job::Finish(done));
        let mine = LayoutDocument {
            workspaces: shell.workspaces_of(None),
            core: None,
        };
        glib::spawn_future_local(async move {
            let _hold = hold;
            let write = move || {
                if finished.recv_timeout(CLOSING_WRITE) == Ok(true) {
                    return;
                }
                eprintln!(
                    "The layout was not written before the window closed, so it goes to the state folder"
                );
                if let Err(e) = LocalStore(store::paths().state).save(&store::empty(), &mine) {
                    eprintln!("Layout to the state folder: {e}");
                }
            };
            let _ = gtk4::gio::spawn_blocking(write).await;
        });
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
    fn end_with_parent(&self, address: &str, ends: bool) -> Result<(), ParentFailure> {
        let method = if ends {
            "terminal.end_with_parent"
        } else {
            "terminal.outlive_parent"
        };
        match self
            .0
            .call(method, serde_json::json!({"terminal": address}))
        {
            Ok(_) => (),
            Err(ServerError::Refused { kind, .. })
                if kind == "unknown_method" || kind == "needs_update" =>
            {
                let machine = address.split_once('/').map(|(m, _)| m.to_string());
                return Err(ParentFailure::Unsupported(machine));
            }
            Err(error) if may_have_run(&error, address) => {
                let record = self.terminal(address).ok();
                let ends_now = record.and_then(|r| r["die_with_parent"].as_bool());
                if ends_now != Some(ends) {
                    return Err(ParentFailure::Unconfirmed);
                }
            }
            Err(error) => return Err(ParentFailure::Failed(error.to_string())),
        }
        let label = if ends { "" } else { "true" };
        let labels = serde_json::json!({"zen.outlive-parent": label});
        let relabel = serde_json::json!({"terminal": address, "labels": labels});
        if let Err(e) = self.0.call("terminal.label", relabel) {
            eprintln!("labels of {address} not set: {e}")
        }
        Ok(())
    }
}

// The Mac's `ParentCall.mayHaveRun`: a lost line, a timeout or a cancel, and an added machine's `unavailable`.
fn may_have_run(error: &ServerError, address: &str) -> bool {
    match error {
        ServerError::TimedOut { .. }
        | ServerError::Disconnected
        | ServerError::Closed
        | ServerError::MalformedReply(_) => true,
        ServerError::Refused { kind, .. } if kind == "cancelled" => true,
        ServerError::Refused { kind, .. } if kind == "unavailable" => address.contains('/'),
        _ => false,
    }
}

#[derive(Clone)]
struct ServerDocuments(ServerClient);

impl Documents for ServerDocuments {
    fn read(&self, machine: Option<&str>) -> Result<Stored, String> {
        let document = self.0.document(DOCUMENT_NAME, machine);
        let document = document.map_err(|e| e.to_string())?;
        let json = document.value.map(|value| serde_json::to_vec(&value));
        Ok(Stored {
            json: json.transpose().map_err(|e| e.to_string())?,
            version: document.version,
        })
    }

    fn write(&self, machine: Option<&str>, json: &[u8], version: u64) -> Result<u64, WriteError> {
        let value: Value =
            serde_json::from_slice(json).map_err(|e| WriteError::Failed(e.to_string()))?;
        let written = self
            .0
            .set_document(DOCUMENT_NAME, Some(&value), version, machine);
        written.map_err(|error| match error {
            ServerError::Refused { kind, .. } if kind == "conflict" => WriteError::Conflict,
            other => WriteError::Failed(other.to_string()),
        })
    }
}

// Runs the sync off the GTK thread, since every read and write blocks. Another machine's document is read on a
// thread of its own, so one that answers late holds up no write.
struct Recorder {
    sync: LayoutSync<ServerDocuments>,
    docs: ServerDocuments,
    own: mpsc::Sender<Job>,
    reading: HashSet<sync::Machine>,
    again: HashSet<sync::Machine>,
    // What the window was last told of the machines.
    listed: Vec<Listed>,
}

impl Recorder {
    fn reread(&mut self, machine: sync::Machine) {
        if machine.is_none() {
            return self.sync.refresh(&machine);
        }
        if !self.reading.insert(machine.clone()) {
            self.again.insert(machine);
            return;
        }
        let (docs, own) = (self.docs.clone(), self.own.clone());
        std::thread::spawn(move || {
            let read = docs.read(machine.as_deref());
            let _ = own.send(Job::Read { machine, read });
        });
    }

    fn listed(&self) -> Vec<Listed> {
        let peers = self.sync.peers().iter();
        peers
            .map(|peer| Listed {
                machine: Machine {
                    id: peer.id.clone(),
                    name: peer.name.clone(),
                },
                connected: peer.connected,
                home: peer.home.clone(),
                newer_layout: self.sync.holds_newer_layout(&peer.id),
            })
            .collect()
    }

    fn noticed(&mut self, notice: Notice) -> Vec<sync::Machine> {
        match notice {
            Notice::Document {
                name,
                machine,
                version,
            } => {
                let changed = self.sync.changed(&name, machine.as_deref(), version);
                changed.into_iter().collect()
            }
            Notice::Machine(machine) => {
                let home = machine.home.as_deref();
                self.sync
                    .machine_changed(&machine.id, &machine.name, &machine.state, home)
            }
            Notice::Machines(machines) => {
                let peers = machines.iter().map(|machine| Peer {
                    id: machine.id.clone(),
                    name: machine.name.clone(),
                    connected: machine.is_connected(),
                    home: machine.home.clone(),
                });
                self.sync.machines_changed(peers.collect())
            }
            Notice::Missed => self.sync.reachable_machines(),
        }
    }

    fn run(mut self, jobs: mpsc::Receiver<Job>) {
        let mut wait = RETRY;
        let mut due: Option<Instant> = None;
        loop {
            let job = if self.sync.stale().is_empty() {
                wait = RETRY;
                due = None;
                jobs.recv()
                    .map_err(|_| mpsc::RecvTimeoutError::Disconnected)
            } else {
                let at = *due.get_or_insert_with(|| Instant::now() + wait);
                jobs.recv_timeout(at.saturating_duration_since(Instant::now()))
            };
            let mut reread = match job {
                Err(mpsc::RecvTimeoutError::Disconnected) => return,
                Err(mpsc::RecvTimeoutError::Timeout) => vec![],
                Ok(Job::Edited {
                    machine,
                    workspaces,
                    edit,
                }) => {
                    self.sync.edited(&machine, workspaces, edit);
                    vec![]
                }
                Ok(Job::Showing {
                    machine,
                    workspaces,
                }) => {
                    self.sync.showing(&machine, workspaces);
                    vec![]
                }
                Ok(Job::Notice(notice)) => self.noticed(notice),
                Ok(Job::Read { machine, read }) => {
                    self.reading.remove(&machine);
                    self.sync.absorb(&machine, read);
                    self.again.take(&machine).into_iter().collect()
                }
                Ok(Job::Finish(done)) => {
                    let _ = done.send(!self.sync.stale().contains(&None));
                    return;
                }
            };
            if due.is_some_and(|at| at <= Instant::now()) {
                due = None;
                wait = (wait * 2).min(LONGEST_RETRY);
                for machine in self.sync.stale() {
                    if !reread.contains(&machine) {
                        reread.push(machine)
                    }
                }
            }
            for machine in reread {
                self.reread(machine)
            }
            let machines = self.listed();
            if machines != self.listed {
                self.listed = machines.clone();
                on_gtk(move |inner| inner.list_machines(machines))
            }
            for shown in self.sync.settle() {
                on_gtk(move |inner| inner.show(shown))
            }
        }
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
    let mut accepting = Listener::start(listener, handler.clone(), uid);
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
    let docs = ServerDocuments(client.clone());
    let mut sync = LayoutSync::new(docs.clone(), client.core_id());
    sync.refresh(&None);
    let mut shown = sync.settle().into_iter();
    let stored = shown.find_map(|shown| shown.workspaces).unwrap_or_default();
    sync.showing(&None, stored.clone());
    let (jobs, queue) = mpsc::channel();
    match client.machine_list() {
        Ok(machines) => {
            let _ = jobs.send(Job::Notice(Notice::Machines(machines)));
        }
        Err(e) => eprintln!("machine.list: {e}"),
    }
    let recorder = Recorder {
        sync,
        docs,
        own: jobs.clone(),
        reading: HashSet::new(),
        again: HashSet::new(),
        listed: vec![],
    };
    let recorder = RefCell::new(Some((recorder, queue)));
    let (viewed, edited) = (client.clone(), jobs.clone());
    app.connect_activate(move |app| {
        if result.get() {
            return;
        }
        let inner = Rc::new(Inner {
            client: viewed.clone(),
            control: handler.clone(),
            config: RefCell::new(SurfaceConfig::default()),
            socket: socket_path.clone(),
            tokens: tokens.clone(),
            labeled: labeled.clone(),
            window: RefCell::default(),
            panes: RefCell::default(),
            held: RefCell::default(),
            recording: RefCell::new(Recording {
                jobs: edited.clone(),
                sent: HashMap::from([(None, stored.clone())]),
                edits: HashMap::new(),
                settling: false,
                waits: 0,
            }),
            starting: RefCell::default(),
            tokens_on: RefCell::default(),
        });
        LIVE.with_borrow_mut(|live| *live = Rc::downgrade(&inner));
        let paths = store::paths();
        if let Ok((general, theme)) = store::settings(&paths) {
            inner.config.replace(surface_config(&theme, &general));
        }
        let mut workspaces = stored.clone();
        if workspaces.is_empty() {
            match LocalStore(paths.state.clone()).load() {
                Ok(local) => workspaces = local.workspaces,
                Err(e) => eprintln!("Layout in the state folder: {e}"),
            }
        }
        let layout = LayoutDocument {
            workspaces,
            core: None,
        };
        let shell = Shell::load(layout, glib::home_dir().to_string_lossy().into_owned());
        match Window::open_with(app, Box::new(LiveHost(inner.clone())), shell, paths) {
            Ok(ui) => {
                inner.window.replace(Rc::downgrade(&ui));
                control::set_stage(Some(Rc::new(LiveStage(Rc::downgrade(&inner)))));
                ui.refresh();
                if let Some((recorder, queue)) = recorder.take() {
                    std::thread::spawn(move || recorder.run(queue));
                }
                result.set(true);
            }
            Err(e) => {
                eprintln!("{e}");
                app.quit();
            }
        }
    });
    let mut seen = 0;
    let noticed = jobs.clone();
    let watch = client.subscribe_events(move |event| {
        for notice in event.notices(seen) {
            let _ = noticed.send(Job::Notice(notice));
        }
        let exited = exits(&event, seen);
        let updates = statuses(&event, &mut seen);
        if !updates.is_empty() || !exited.is_empty() {
            on_gtk(move |inner| {
                if let Some(ui) = inner.window() {
                    for (address, update) in updates {
                        ui.server_status(&address, update)
                    }
                    for address in exited {
                        ui.program_exited(&address)
                    }
                }
            })
        }
    });
    let exit = app.run_with_args::<&str>(&[]);
    let _ = jobs.send(Job::Finish(mpsc::channel().0));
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

// The terminals whose program left the front, as the Mac's `TerminalWatch` reads a foreground back at the shell, a
// `lost` program kept for a restart, and a terminal that finished or went away.
fn exits(event: &ServerEvent, seen: u64) -> Vec<String> {
    let at_shell = |foreground: &Value| foreground["shell"].as_bool() == Some(true);
    let listed = |params: &Value| -> Vec<String> {
        let terminals = params["terminals"].as_array().into_iter().flatten();
        let left = terminals.filter(|t| t["state"] != "live" || at_shell(&t["foreground"]));
        left.filter_map(|t| Some(t["address"].as_str()?.to_string()))
            .collect()
    };
    let message = match event {
        ServerEvent::Snapshot(params) => return listed(params),
        ServerEvent::Event(message) => message,
        ServerEvent::Disconnected | ServerEvent::Stopped => return vec![],
    };
    let params = &message["params"];
    if message["method"] == "missed" {
        return listed(params);
    }
    if message["method"] != "event" || params["seq"].as_u64().unwrap_or(u64::MAX) <= seen {
        return vec![];
    }
    let left = match params["type"].as_str() {
        Some("foreground") => at_shell(&params["data"]),
        Some("lost" | "finished" | "removed") => true,
        _ => false,
    };
    let address = params["terminal"].as_str().filter(|_| left);
    address.map(str::to_string).into_iter().collect()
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
    use super::{
        Job, Listed, Machine, Recording, ServerEvent, Shell, Shown, Update, exits, statuses,
    };
    use serde_json::json;
    use std::collections::HashMap;
    use std::sync::mpsc;
    use zenterm_core::layout::{LayoutDocument, Workspace};
    use zenterm_core::{commands::CommandId, keymap::KeyAction, panes::PaneRect};

    fn event(seq: u64, kind: &str, data: serde_json::Value) -> ServerEvent {
        ServerEvent::Event(json!({"jsonrpc": "2.0", "method": "event",
            "params": {"seq": seq, "terminal": "t1", "type": kind, "data": data}}))
    }

    fn peer_workspace(name: &str) -> Workspace {
        serde_json::from_value(json!({"key": "00000000-0000-0000-0000-0000000000A1", "folder": "/Users/d/web",
            "configured": false, "name": name, "tabs": [{"key": "00000000-0000-0000-0000-0000000000B1",
            "drawers": {}, "floats": [], "panes": {"leaf": {"terminal": "air/t13yn"}}}]}))
        .unwrap()
    }

    fn air() -> Option<String> {
        Some("core-air".into())
    }

    fn shown(workspaces: Option<Vec<Workspace>>, after_edit: u64) -> Shown {
        Shown {
            machine: air(),
            name: Some("air".into()),
            workspaces,
            after_edit,
        }
    }

    fn recording(shell: &Shell) -> (Recording, mpsc::Receiver<Job>) {
        let (jobs, queue) = mpsc::channel();
        let recording = Recording {
            jobs,
            sent: HashMap::from([(None, shell.workspaces_of(None))]),
            edits: HashMap::new(),
            settling: false,
            waits: 0,
        };
        (recording, queue)
    }

    fn sent(queue: &mpsc::Receiver<Job>) -> Vec<(&'static str, Option<String>, Vec<Workspace>)> {
        let jobs = queue.try_iter().map(|job| match job {
            Job::Edited {
                machine,
                workspaces,
                ..
            } => ("edited", machine, workspaces),
            Job::Showing {
                machine,
                workspaces,
            } => ("showing", machine, workspaces),
            _ => ("other", None, vec![]),
        });
        jobs.collect()
    }

    #[test]
    fn a_shown_document_reaches_the_shell_and_is_never_sent_back_as_an_edit() {
        let layout = LayoutDocument {
            workspaces: vec![],
            core: None,
        };
        let mut shell = Shell::load(layout, "/work".into());
        let (mut recording, queue) = recording(&shell);
        let released = recording.take(&mut shell, shown(Some(vec![peer_workspace("web")]), 0));
        assert_eq!(released, Some(vec![]));
        assert_eq!(
            shell.spaces[1].machine,
            Some(Machine {
                id: "core-air".into(),
                name: "air".into()
            })
        );
        assert_eq!(
            sent(&queue),
            [("showing", air(), vec![peer_workspace("web")])]
        );
        assert!(!recording.unsent(&shell));
        recording.send(&shell);
        assert!(sent(&queue).is_empty());
    }

    #[test]
    fn an_edit_goes_only_to_the_machine_whose_workspace_changed() {
        let layout = LayoutDocument {
            workspaces: vec![],
            core: None,
        };
        let mut shell = Shell::load(layout, "/work".into());
        let (mut recording, queue) = recording(&shell);
        recording.take(&mut shell, shown(Some(vec![peer_workspace("web")]), 0));
        sent(&queue);
        shell.spaces[1].workspace.pinned_name = Some("renamed here".into());
        assert!(recording.unsent(&shell));
        recording.send(&shell);
        let edits = sent(&queue);
        assert_eq!(edits.len(), 1);
        assert_eq!((edits[0].0, edits[0].1.clone()), ("edited", air()));
        assert_eq!(edits[0].2[0].pinned_name.as_deref(), Some("renamed here"));
        shell.spaces[0].workspace.pinned_name = Some("mine".into());
        recording.send(&shell);
        let edits = sent(&queue);
        assert_eq!(edits.len(), 1);
        assert_eq!((edits[0].0, edits[0].1.clone()), ("edited", None));
        assert_eq!(recording.edits[&air()], 1);
    }

    #[test]
    fn grouping_by_machine_sends_no_edit_and_a_new_workspace_reaches_only_its_machine() {
        let layout = LayoutDocument {
            workspaces: vec![peer_workspace("notes")],
            core: None,
        };
        let mut shell = Shell::load(layout, "/work".into());
        shell.spaces[0].workspace.key = "00000000-0000-0000-0000-0000000000C1".parse().unwrap();
        let (mut recording, queue) = recording(&shell);
        recording.take(&mut shell, shown(Some(vec![peer_workspace("web")]), 0));
        sent(&queue);
        shell.spaces.swap(0, 1);
        let peer = Machine {
            id: "core-air".into(),
            name: "air".into(),
        };
        let home = Some("/Users/d".into());
        shell.list_machines(vec![Listed {
            machine: peer.clone(),
            connected: true,
            home,
            newer_layout: false,
        }]);
        assert_eq!(shell.spaces[1].machine, Some(peer));
        assert!(!recording.unsent(&shell));
        shell.selected = 1;
        shell.dispatch(
            KeyAction::Command(CommandId::NewWorkspace),
            PaneRect::new(0., 0., 800., 600.),
        );
        recording.send(&shell);
        let edits = sent(&queue);
        assert_eq!(edits.len(), 1);
        assert_eq!((edits[0].0, edits[0].1.clone()), ("edited", air()));
        assert_eq!(edits[0].2.len(), 2);
        assert_eq!(edits[0].2[1].folder, "/Users/d");
    }

    #[test]
    fn a_document_read_before_the_windows_edit_does_not_replace_it() {
        let layout = LayoutDocument {
            workspaces: vec![],
            core: None,
        };
        let mut shell = Shell::load(layout, "/work".into());
        let (mut recording, queue) = recording(&shell);
        recording.take(&mut shell, shown(Some(vec![peer_workspace("web")]), 0));
        sent(&queue);
        shell.spaces[1].workspace.pinned_name = Some("renamed here".into());
        let stale = shown(Some(vec![peer_workspace("renamed on the Mac")]), 0);
        assert_eq!(recording.take(&mut shell, stale.clone()), None);
        assert_eq!(sent(&queue).len(), 1);
        assert_eq!(
            shell.spaces[1].workspace.pinned_name.as_deref(),
            Some("renamed here")
        );
        assert_eq!(recording.take(&mut shell, stale), None);
        assert!(sent(&queue).is_empty());
        let merged = shown(Some(vec![peer_workspace("renamed on the Mac")]), 1);
        assert_eq!(recording.take(&mut shell, merged), Some(vec![]));
        assert_eq!(
            shell.spaces[1].workspace.name.as_deref(),
            Some("renamed on the Mac")
        );
        assert_eq!(shell.spaces[1].workspace.pinned_name, None);
    }

    #[test]
    fn a_machine_that_went_away_is_hidden_and_no_longer_captured() {
        let layout = LayoutDocument {
            workspaces: vec![],
            core: None,
        };
        let mut shell = Shell::load(layout, "/work".into());
        let (mut recording, queue) = recording(&shell);
        recording.take(&mut shell, shown(Some(vec![peer_workspace("web")]), 0));
        let pane = shell.pane_at("air/t13yn").unwrap();
        shell.spaces[1].workspace.pinned_name = Some("renamed here".into());
        sent(&queue);
        assert_eq!(recording.take(&mut shell, shown(None, 0)), Some(vec![pane]));
        assert_eq!(shell.spaces.len(), 1);
        let edits = sent(&queue);
        assert_eq!(edits.len(), 1);
        assert_eq!((edits[0].0, edits[0].1.clone()), ("edited", air()));
        assert!(!recording.unsent(&shell));
        recording.send(&shell);
        assert!(sent(&queue).is_empty());
        let back = shown(Some(vec![peer_workspace("web")]), 0);
        assert_eq!(recording.take(&mut shell, back), Some(vec![]));
        assert_eq!(shell.spaces.len(), 2);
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

    #[test]
    fn an_agent_leaves_when_its_program_leaves_the_front_not_when_it_clears_its_status() {
        let cleared = event(13, "status", json!({"reported": true, "status": null}));
        assert!(exits(&cleared, 0).is_empty());
        let in_front = event(16, "foreground", json!({"name": "sleep", "shell": false}));
        assert!(exits(&in_front, 0).is_empty());
        let at_shell = event(17, "foreground", json!({"name": "bash", "shell": true}));
        assert_eq!(exits(&at_shell, 0), ["t1"]);
        assert!(exits(&at_shell, 17).is_empty());
        for kind in ["lost", "finished", "removed"] {
            assert_eq!(
                exits(&event(18, kind, json!({"reason": "killed"})), 0),
                ["t1"]
            );
        }
        let snapshot = ServerEvent::Snapshot(json!({"seq": 4, "terminals": [
            {"address": "t1", "state": "live", "foreground": {"shell": false}},
            {"address": "t2", "state": "live", "foreground": {"shell": true}},
            {"address": "t3", "state": "finished"}]}));
        assert_eq!(exits(&snapshot, 0), ["t2", "t3"]);
    }
}
