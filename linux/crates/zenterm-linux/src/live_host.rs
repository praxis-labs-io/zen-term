// The full chrome over live zenterm-server shells, answering `zen` on the app's control socket.

use crate::chrome::{
    Window,
    attention::Update,
    names::Names,
    pane_view::{PaneHost, ProbeDone},
    state::{Machine, Shell},
    store::{self, LayoutStore, LocalStore},
    terminals,
    tool_floats::{Launch, Ran},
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
use crate::sync::{self, Documents, LayoutSync, Peer, Reach, Shown, Stored, WriteError};
use crate::terminal_host::{HostEvent, TerminalHost, surface_config};
use gtk4::{glib, prelude::*};
use serde_json::Value;
use std::cell::{Cell, RefCell};
use std::collections::{BTreeMap, HashMap, HashSet};
use std::path::PathBuf;
use std::rc::{Rc, Weak};
use std::sync::{Arc, mpsc};
use std::time::{Duration, Instant};
use zenterm_core::{
    control::{ControlArgs, ControlCommand, ControlRequest, PaneAddress, ViewServer},
    keymap::{KeyAction, SCRATCH_FLOAT_ID},
    layout::{DOCUMENT_NAME, LayoutDocument, Terminal, Workspace},
};
use zenterm_ghostty::{Event, GhosttyWidget, SurfaceConfig};
use zenterm_server_client::{
    Notice, RunRequest, ServerClient, ServerError, ServerLaunch, Stop, resolve_executable,
};

// How long the layout rests after a change before it is written.
const SETTLE: Duration = Duration::from_millis(500);
// How many settles a write waits for a shell that is still starting, so its terminal is in the first write.
const STARTING_WAITS: u8 = 10;
const RETRY: Duration = Duration::from_secs(1);
const LONGEST_RETRY: Duration = Duration::from_secs(30);
const CLOSING_WRITE: Duration = Duration::from_secs(5);
// How long the Mac's `ToolFloatLaunch` lets a tool float's lookup run.
const PROBE_TIMEOUT: u64 = 30;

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
    // newer. A machine removed, or with an unreadable document, hides what the window has of it.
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
    tools: RefCell<HashMap<i64, Mounted>>,
    held: RefCell<HashMap<i64, String>>,
    recording: RefCell<Recording>,
    starting: RefCell<HashSet<i64>>,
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
        if !ui.renaming() {
            ui.refresh();
        }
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

    // Another machine's layout is its own app's to correct, so a peer pane leaves it only once its terminal ended
    // for good. A kept terminal lost to a restart comes back at its address, and its pane reattaches.
    fn refused(self: &Rc<Self>, id: i64, kind: &str, message: &str, removed: bool) {
        let peer = self.window().and_then(|ui| {
            let shell = ui.shell.borrow();
            shell.machine_of(id).map(|machine| machine.name.clone())
        });
        let Some(name) = peer else {
            return self.ended(id);
        };
        match refusal_ended_for_good(kind, removed) {
            Some(true) => self.ended(id),
            Some(false) => eprintln!("pane {id} on {name}: not attached ({kind}): {message}"),
            None => self.ended_if_gone(id),
        }
    }

    // An attachment also reports an end when a machine that went away refuses it, and removing that pane would
    // erase it from the machine's own layout. So a pane on another machine goes only once its terminal ended for good.
    fn stopped(self: &Rc<Self>, id: i64) {
        let peer = self
            .window()
            .is_some_and(|ui| ui.shell.borrow().machine_of(id).is_some());
        if !peer {
            return self.ended(id);
        }
        self.ended_if_gone(id)
    }

    fn ended_if_gone(self: &Rc<Self>, id: i64) {
        let Some(address) = self.panes.borrow().get(&id).and_then(|m| m.address.clone()) else {
            return self.ended(id);
        };
        let client = self.client.clone();
        std::thread::spawn(move || match client.terminal(&address) {
            Ok(record) if ended_for_good(&record) => on_gtk(move |inner| inner.ended(id)),
            Ok(record) => eprintln!(
                "pane {id}: {address} stopped answering and may return ({})",
                record.reason.as_deref().unwrap_or("live")
            ),
            Err(e) => eprintln!("pane {id}: {address} stopped answering: {e}"),
        });
    }

    fn tool_started(self: &Rc<Self>, pane: i64, address: String) {
        let mut tools = self.tools.borrow_mut();
        let Some(mounted) = tools.get_mut(&pane) else {
            drop(tools);
            return self.end(address, true);
        };
        mounted.address = Some(address.clone());
        mounted.host.bind(&address);
        drop(tools);
        if let Some(ui) = self.window() {
            ui.tool_started(pane, address)
        }
    }

    fn tool_stopped(self: &Rc<Self>, pane: i64, exit: Option<i32>) {
        self.tools.borrow_mut().remove(&pane);
        if let Some(ui) = self.window() {
            ui.tool_ended(pane, exit)
        }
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

// The Mac's `TerminalServer.attachRefusalEndedForGood`. A finished terminal's record says whether it ended for good.
fn refusal_ended_for_good(kind: &str, removed: bool) -> Option<bool> {
    match kind {
        "not_found" => Some(removed),
        "finished" => None,
        _ => Some(false),
    }
}

// The Mac's `ServerTerminal.endedForGood`: only a program that exited or was killed is gone. A kept one the server
// lost to a restart, a stop or a shutdown restarts there.
fn ended_for_good(record: &zenterm_server_client::Terminal) -> bool {
    !record.is_live() && matches!(record.reason.as_deref(), Some("exited" | "killed"))
}

/// Mounts every pane of the chrome on a zenterm-server terminal, starting a shell for one that has none.
#[derive(Clone)]
pub struct LiveHost(Rc<Inner>);

impl LiveHost {
    fn events(
        &self,
        id: i64,
        retitle: Box<dyn Fn(&str)>,
        status: Box<dyn Fn(Update)>,
    ) -> impl Fn(HostEvent) + 'static {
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
            HostEvent::Title(text) => retitle(&text),
            HostEvent::DrawFailed(reason) => eprintln!("pane {id}: {reason}"),
            HostEvent::Stopped(Stop::Ended(_)) => {
                if let Some(inner) = inner.upgrade() {
                    glib::idle_add_local_once(move || inner.stopped(id));
                }
            }
            HostEvent::Stopped(Stop::Refused {
                kind,
                message,
                removed,
            }) => {
                if let Some(inner) = inner.upgrade() {
                    glib::idle_add_local_once(move || inner.refused(id, &kind, &message, removed));
                }
            }
            HostEvent::Stopped(Stop::Failed(error)) => eprintln!("pane {id}: {error}"),
            _ => (),
        }
    }
}

impl LiveHost {
    fn tool_events(&self, pane: i64) -> impl Fn(HostEvent) + 'static {
        let inner = Rc::downgrade(&self.0);
        move |event| match event {
            HostEvent::Stopped(stop) => {
                if let Stop::Failed(error) = &stop {
                    eprintln!("tool float {pane}: {error}");
                }
                let exit = match &stop {
                    Stop::Ended(ending) => ending.exit_code,
                    _ => None,
                };
                if let Some(inner) = inner.upgrade() {
                    glib::idle_add_local_once(move || inner.tool_stopped(pane, exit));
                }
            }
            HostEvent::DrawFailed(reason) => eprintln!("tool float {pane}: {reason}"),
            _ => (),
        }
    }
}

// What `machine.exec` answered: its exit code and its standard output, which the server sends in base64.
fn executed(reply: Result<Value, ServerError>) -> Option<Ran> {
    let reply = reply.map_err(|e| eprintln!("tool float check: {e}")).ok()?;
    let text = |key: &str| {
        let bytes = glib::base64_decode(reply[key].as_str().unwrap_or_default());
        String::from_utf8_lossy(&bytes).into_owned()
    };
    Some(Ran {
        code: reply["code"].as_i64()? as i32,
        stdout: text("stdout"),
        stderr: text("stderr"),
    })
}

/// A shared hold on this flavor's instance file for the app's life, as the Mac's `FlavorInstances` keeps one.
struct InstanceLock(std::fs::File);

impl InstanceLock {
    fn hold(path: &std::path::Path) -> std::io::Result<Self> {
        let file = std::fs::OpenOptions::new()
            .create(true)
            .truncate(false)
            .write(true)
            .open(path)?;
        file.lock_shared()?;
        Ok(Self(file))
    }
    // Back to shared after either answer, since flock drops the held lock before it tries a conversion.
    fn alone(&self) -> bool {
        let granted = self.0.try_lock().is_ok();
        if let Err(e) = self.0.lock_shared() {
            eprintln!("instance lock: {e}");
        }
        granted
    }
}

// A tool float ends with the app that started it, so one this server still runs from an earlier run is a stray.
fn end_stray_tool_floats(client: &ServerClient) {
    let Some(core) = client.core_id() else {
        return;
    };
    let terminals = client
        .terminals(&Default::default(), false)
        .unwrap_or_default();
    for terminal in terminals {
        let tool = terminal.labels.get("zen.tool");
        let mine = terminal.labels.get("zen.started-by") == Some(&core);
        if mine
            && tool.is_some_and(|id| id != SCRATCH_FLOAT_ID)
            && let Err(e) = client.kill(&terminal.address, false)
        {
            eprintln!("ending stray tool float {}: {e}", terminal.address);
        }
    }
}

// A tool float is not kept, as the Mac's `ToolFloatLaunch` starts one, so a lost terminal does not come back unshown.
fn tool_run(launch: &Launch, core: Option<String>) -> RunRequest {
    let mut labels = BTreeMap::from([("zen.tool".to_string(), launch.id.clone())]);
    if let Some(core) = core {
        labels.insert("zen.started-by".into(), core);
    }
    RunRequest {
        argv: launch.argv.clone(),
        cwd: launch.cwd.clone(),
        labels,
        on: launch.machine.clone(),
        ..RunRequest::default()
    }
}

impl PaneHost for LiveHost {
    fn mount_tool(&self, pane: i64, launch: &Launch) -> Result<GhosttyWidget, String> {
        let inner = &self.0;
        let config = inner.config.borrow().clone();
        let host = TerminalHost::pending(&inner.client, None, &config, self.tool_events(pane))?;
        let widget = host.widget().clone();
        let mounted = Mounted {
            host,
            token: 0,
            address: None,
        };
        inner.tools.borrow_mut().insert(pane, mounted);
        let request = tool_run(launch, inner.client.core_id());
        let client = inner.client.clone();
        std::thread::spawn(move || match client.run(&request) {
            Ok(started) => on_gtk(move |inner| inner.tool_started(pane, started.address)),
            Err(e) => {
                eprintln!("tool float {pane}: its terminal did not start: {e}");
                on_gtk(move |inner| {
                    if let Some(ui) = inner.window() {
                        ui.tool_failed(pane)
                    }
                })
            }
        });
        Ok(widget)
    }

    fn probe(
        &self,
        argv: Vec<String>,
        cwd: Option<String>,
        machine: Option<String>,
        done: ProbeDone,
    ) {
        let client = self.0.client.clone();
        let mut params = serde_json::json!({"argv": argv, "timeout": PROBE_TIMEOUT});
        if let Some(cwd) = cwd {
            params["cwd"] = cwd.into();
        }
        if let Some(machine) = machine {
            params["on"] = machine.into();
        }
        glib::spawn_future_local(async move {
            let reply =
                gtk4::gio::spawn_blocking(move || client.call("machine.exec", params)).await;
            done(reply.ok().and_then(executed))
        });
    }

    fn mount(
        &self,
        id: i64,
        terminal: &Terminal,
        title: Box<dyn Fn(&str)>,
        status: Box<dyn Fn(Update)>,
    ) -> Result<GhosttyWidget, String> {
        let inner = &self.0;
        let config = inner.config.borrow().clone();
        let address = terminal.terminal.clone();
        let wanted = address.as_ref().and_then(|a| inner.labeled.get(a).copied());
        let held: Vec<i64> = inner
            .panes
            .borrow()
            .iter()
            .filter(|(other, _)| **other != id)
            .map(|(_, m)| m.token)
            .collect();
        let token = inner.tokens.claim(wanted.or(terminal.pane), held);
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
                        if let (Some(inner), Ok(Some(text))) = (inner.upgrade(), result) {
                            let (panes, tools) = (inner.panes.borrow(), inner.tools.borrow());
                            if let Some(mounted) = panes.get(&id).or_else(|| tools.get(&id)) {
                                mounted.host.write(text.as_bytes());
                            }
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
        let running: HashSet<i64> = shell.tools.all().iter().map(|live| live.pane).collect();
        let mut tools = self.0.tools.borrow_mut();
        let gone: Vec<i64> = tools
            .keys()
            .filter(|pane| !running.contains(pane))
            .copied()
            .collect();
        for pane in gone {
            if let Some(address) = tools.remove(&pane).and_then(|m| m.address) {
                self.0.end(address, true);
            }
        }
        drop(tools);
        self.0.layout_changed(shell);
    }

    fn layout_changed(&self, shell: &Shell) {
        self.0.layout_changed(shell)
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
        let tools: Vec<String> = self
            .0
            .tools
            .borrow_mut()
            .drain()
            .filter_map(|(_, mounted)| mounted.address)
            .collect();
        let client = self.0.client.clone();
        glib::spawn_future_local(async move {
            let _hold = hold;
            let write = move || {
                for address in tools {
                    if let Err(e) = client.kill(&address, false) {
                        eprintln!("ending tool float {address}: {e}");
                    }
                }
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
        let (terminals, attention) = (ui.terminals.borrow(), ui.attention.borrow());
        let mut scene = Scene {
            shell: &mut shell,
            bound: &bound,
            names: Names::new(&terminals, &attention),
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
                reach: peer.reach,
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
                    reach: Reach::of(&machine.state),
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
    let flavor = socket::flavor(options.session.as_deref());
    let instance = socket::private_folder(&paths.runtime, uid)
        .and_then(|()| InstanceLock::hold(&paths.runtime.join(format!("instances.{flavor}.lock"))));
    match &instance {
        Ok(lock) if lock.alone() => {
            let sweeper = client.clone();
            std::thread::spawn(move || end_stray_tool_floats(&sweeper));
        }
        Ok(_) => (),
        Err(e) => eprintln!("instance lock: {e}"),
    }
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
            tools: RefCell::default(),
            held: RefCell::default(),
            recording: RefCell::new(Recording {
                jobs: edited.clone(),
                sent: HashMap::from([(None, stored.clone())]),
                edits: HashMap::new(),
                settling: false,
                waits: 0,
            }),
            starting: RefCell::default(),
        });
        LIVE.with_borrow_mut(|live| *live = Rc::downgrade(&inner));
        let paths = store::paths();
        if let Ok((general, theme, _)) = store::settings(&paths) {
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
        let facts = terminals::read(&event, &mut seen);
        if !facts.is_empty() {
            on_gtk(move |inner| {
                if let Some(ui) = inner.window() {
                    ui.server_facts(facts)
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

#[cfg(test)]
mod tests {
    use super::tool_run;
    use super::{
        InstanceLock, Job, Listed, Machine, Reach, Recording, Shell, Shown, ended_for_good,
        refusal_ended_for_good,
    };
    use serde_json::json;
    use std::collections::HashMap;
    use std::sync::mpsc;
    use zenterm_core::layout::{LayoutDocument, Workspace};
    use zenterm_core::{commands::CommandId, keymap::KeyAction, panes::PaneRect};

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
            reach: Reach::Connected,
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
    fn a_removed_machine_is_hidden_and_no_longer_captured() {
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

    fn tab(key: u8, panes: serde_json::Value) -> serde_json::Value {
        json!({"key": format!("00000000-0000-0000-0000-0000000000{key:02X}"), "drawers": {}, "floats": [],
            "panes": panes})
    }

    fn workspace(key: u8, tabs: Vec<serde_json::Value>) -> serde_json::Value {
        json!({"key": format!("00000000-0000-0000-0000-0000000000{key:02X}"), "folder": "/w", "configured": false,
            "tabs": tabs})
    }

    fn leaf(terminal: &str) -> serde_json::Value {
        json!({"leaf": {"terminal": terminal, "cwd": "/w"}})
    }

    fn air_reaching(reach: Reach) -> Vec<crate::sync::Peer> {
        vec![crate::sync::Peer {
            id: "core-air".into(),
            name: "air".into(),
            reach,
            home: None,
        }]
    }

    fn settled<D: crate::sync::Documents>(
        sync: &mut crate::sync::LayoutSync<D>,
        recording: &mut Recording,
        shell: &mut Shell,
    ) -> Vec<i64> {
        let shows = sync.settle();
        let released = shows
            .into_iter()
            .map(|shown| recording.take(shell, shown).unwrap());
        released.flatten().collect()
    }

    fn selection(shell: &Shell) -> (String, i64, i64) {
        let space = shell.space();
        (
            space.workspace.key.to_string(),
            space.active(),
            shell.page().focus,
        )
    }

    fn peer_panes(shell: &Shell) -> Vec<i64> {
        let spaces = shell.spaces.iter().filter(|space| space.machine.is_some());
        let pages = spaces.flat_map(|space| space.pages.values());
        let mut panes: Vec<i64> = pages
            .flat_map(|page| page.terminals.keys().copied())
            .collect();
        panes.sort();
        panes
    }

    #[test]
    fn a_machine_that_drops_and_returns_keeps_its_panes_the_selection_and_the_notices_it_raised() {
        use crate::chrome::attention::{AgentState, AttentionTracker, Report, Signal, Update};
        use crate::chrome::terminals::{TerminalReports, read, unshown};
        let fake = std::rc::Rc::new(crate::sync::tests::Fake::default());
        fake.put(
            None,
            &json!({"schema": 2, "core": "core-linux",
            "workspaces": [workspace(0x01, vec![tab(0x11, leaf("t1"))])]}),
        );
        let split =
            json!({"split": {"axis": "vertical", "ratio": 0.5, "a": leaf("t2"), "b": leaf("t3")}});
        fake.put(
            Some("core-air"),
            &json!({"schema": 2, "core": "core-air", "workspaces": [
            workspace(0xA1, vec![tab(0xB1, leaf("t1"))]),
            workspace(0xA2, vec![tab(0xB2, leaf("t4")), tab(0xB3, split)])]}),
        );
        let mut sync = crate::sync::LayoutSync::new(fake.clone(), Some("core-linux".into()));
        let empty = LayoutDocument {
            workspaces: vec![],
            core: None,
        };
        let mut shell = Shell::load(empty, "/w".into());
        let (mut recording, _queue) = recording(&shell);
        sync.refresh(&None);
        settled(&mut sync, &mut recording, &mut shell);
        for machine in sync.machines_changed(air_reaching(Reach::Connected)) {
            sync.refresh(&machine)
        }
        settled(&mut sync, &mut recording, &mut shell);
        assert!(shell.reveal(shell.pane_at("air/t3").unwrap()));
        let chosen = selection(&shell);
        let panes = peer_panes(&shell);
        let mut reports = TerminalReports::default();
        let snapshot = zenterm_server_client::ServerEvent::Snapshot(json!({"seq": 1,
            "machines": [{"id": "core-air", "name": "air", "state": "connected"}],
            "terminals": [{"address": "air/t2", "state": "live", "status": {"state": "blocked", "app": "claude"}}]}));
        reports.apply(read(&snapshot, &mut 0));
        let mut attention = AttentionTracker::default();
        let notified = |change: crate::chrome::attention::Change| {
            matches!(change.signal, Some(Signal::Notify(_)))
        };
        let kept = unshown(&shell, &reports, &attention);
        assert_eq!(kept.len(), 1);
        for (pane, update) in kept {
            assert!(notified(attention.adopt(pane, update, false)));
        }
        sync.machines_changed(air_reaching(Reach::Offline));
        assert_eq!(
            settled(&mut sync, &mut recording, &mut shell),
            Vec::<i64>::new()
        );
        assert_eq!(
            (selection(&shell), peer_panes(&shell)),
            (chosen.clone(), panes.clone())
        );
        for machine in sync.machines_changed(air_reaching(Reach::Connected)) {
            sync.refresh(&machine)
        }
        assert_eq!(
            settled(&mut sync, &mut recording, &mut shell),
            Vec::<i64>::new()
        );
        assert_eq!(
            (selection(&shell), peer_panes(&shell)),
            (chosen, panes.clone())
        );
        assert!(unshown(&shell, &reports, &attention).is_empty());
        let blocked = shell.pane_at("air/t2").unwrap();
        let report = |state| {
            Update::Report(Report {
                state,
                app: "claude".into(),
                message: String::new(),
                title: String::new(),
            })
        };
        assert!(!notified(attention.adopt(
            blocked,
            report(AgentState::Blocked),
            false
        )));
        attention.ingest(blocked, report(AgentState::Working), false);
        assert!(notified(attention.ingest(
            blocked,
            report(AgentState::Blocked),
            false
        )));
        sync.machines_changed(vec![]);
        let mut released = settled(&mut sync, &mut recording, &mut shell);
        released.sort();
        assert_eq!(released, panes);
        assert!(peer_panes(&shell).is_empty());
    }

    #[test]
    fn a_peer_terminal_lost_to_a_stop_or_a_shutdown_keeps_its_pane_and_one_that_exited_or_was_killed_ends_it()
     {
        let record = |state: &str, reason: Option<&str>| -> zenterm_server_client::Terminal {
            serde_json::from_value(json!({"address": "air/t2", "state": state, "reason": reason}))
                .unwrap()
        };
        assert!(ended_for_good(&record("finished", Some("exited"))));
        assert!(ended_for_good(&record("finished", Some("killed"))));
        for reason in ["server_stop", "host_shutdown", "holder_lost", "signaled"] {
            assert!(
                !ended_for_good(&record("finished", Some(reason))),
                "{reason}"
            );
        }
        assert!(!ended_for_good(&record("live", Some("server_stop"))));
        assert_eq!(refusal_ended_for_good("not_found", true), Some(true));
        assert_eq!(refusal_ended_for_good("not_found", false), Some(false));
        assert_eq!(refusal_ended_for_good("finished", false), None);
        assert_eq!(refusal_ended_for_good("unavailable", false), Some(false));
    }

    #[test]
    fn a_tool_floats_terminal_is_not_kept() {
        let launch = crate::chrome::tool_floats::Launch {
            id: "lazygit".into(),
            argv: vec!["lazygit".into()],
            cwd: None,
            machine: Some("air".into()),
        };
        let run = tool_run(&launch, Some("core".into()));
        assert!(!run.keep);
        assert_eq!(run.labels["zen.started-by"], "core");
    }

    #[test]
    fn an_instance_sweeps_strays_only_while_no_other_holds_its_flavor() {
        let dir = gtk4::glib::mkdtemp(std::env::temp_dir().join("zen-instances-XXXXXX")).unwrap();
        let path = dir.join("instances.app.lock");
        let first = InstanceLock::hold(&path).unwrap();
        assert!(first.alone());
        let second = InstanceLock::hold(&path).unwrap();
        assert!(
            !first.alone(),
            "a second instance keeps the first from sweeping"
        );
        assert!(!second.alone());
        drop(second);
        assert!(first.alone());
        std::fs::remove_dir_all(dir).unwrap();
    }
}
