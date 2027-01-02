use crate::attachment::{self, AttachRequest, AttachmentEvent, Ending, TerminalAttachment};
use crate::events::{self, EventSubscription, ServerEvent};
use crate::frame::{Frame, Kind};
use crate::link::{self, Launch, Link};
use crate::state::{OnResult, Outgoing, Pending, State};
use crate::{Grid, ServerError};
use serde::Deserialize;
use serde::de::DeserializeOwned;
use serde_json::{Map, Value, json};
use std::collections::BTreeMap;
use std::io::{Read, Write};
use std::path::PathBuf;
use std::process::{ChildStdin, ChildStdout, Command};
use std::sync::{Arc, Condvar, Mutex, MutexGuard, PoisonError, mpsc};
use std::thread;
use std::time::Duration;

const HELLO_TIMEOUT: Duration = Duration::from_secs(30);
const DRAIN: Duration = Duration::from_secs(2);
const RECONNECT_DELAYS_MS: [u64; 6] = [100, 250, 500, 1000, 2000, 5000];
// Each sits past zen-server's own deadline for the same call, so a server still answering reports its own error first.
const ON_THIS_SERVER: u64 = 15;
const FORWARDED: u64 = 75;
const FIRST_TASK_READY: u64 = 60;

/// How to run `zenterm-server connect`.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ServerLaunch {
    pub executable: PathBuf,
    /// The server session to reach. `None` reaches the default session.
    pub session: Option<String>,
}

impl ServerLaunch {
    fn command(&self) -> Command {
        let mut command = Command::new(&self.executable);
        command.arg("connect");
        if let Some(session) = &self.session {
            command.args(["--session", session]);
        }
        command
    }
}

/// The label naming the core whose app started a terminal. Another app leaves that terminal for its starter's layout
/// to place.
pub const STARTED_BY: &str = "zen.started-by";

/// A program for zen-server to start in a new terminal.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct RunRequest {
    /// The program and its arguments. Empty runs the server machine's own shell.
    pub argv: Vec<String>,
    pub cwd: Option<String>,
    pub env: BTreeMap<String, String>,
    pub labels: BTreeMap<String, String>,
    pub name: Option<String>,
    /// The grid the program starts with, before any viewer attaches.
    pub size: Option<Grid>,
    pub keep: bool,
    /// The argv a kept terminal comes back with once its program is lost, with this request's `env`. `None` brings back
    /// the server machine's own shell.
    pub restart_shell: Option<Vec<String>>,
    /// The added machine whose server runs it. `None` runs it on this server.
    pub on: Option<String>,
}

/// A served folder's stamp, as `folder.watch` answers it.
#[derive(Clone, Debug, Deserialize, PartialEq, Eq)]
pub struct FolderStamp {
    pub stamp: String,
    pub changed: bool,
}

/// The program in front of a terminal, as `terminal.get` reports it.
#[derive(Clone, Debug, Deserialize, PartialEq, Eq)]
pub struct Foreground {
    /// The foreground process group's leader, which is also the group's id.
    pub pid: i64,
    #[serde(default)]
    pub name: String,
    /// The terminal's own shell is in front: not a job it runs.
    #[serde(default)]
    pub shell: bool,
}

/// A terminal zen-server runs, as `terminal.get` reports it.
#[derive(Clone, Debug, Deserialize, PartialEq, Eq)]
pub struct Terminal {
    pub address: String,
    #[serde(default)]
    pub name: Option<String>,
    /// `live` or `finished`.
    pub state: String,
    #[serde(default)]
    pub pid: Option<i64>,
    #[serde(default)]
    pub argv: Vec<String>,
    #[serde(default)]
    pub cwd: String,
    #[serde(default)]
    pub labels: BTreeMap<String, String>,
    #[serde(default, rename = "cols")]
    pub columns: u16,
    #[serde(default)]
    pub rows: u16,
    #[serde(default)]
    pub title: Option<String>,
    #[serde(default)]
    pub reason: Option<String>,
    #[serde(default)]
    pub exit_code: Option<i32>,
    #[serde(default)]
    pub signal: Option<i32>,
    #[serde(default)]
    pub foreground: Option<Foreground>,
}

impl Terminal {
    pub fn is_live(&self) -> bool {
        self.state == "live"
    }

    /// Whether a program other than the terminal's shell is in front of it.
    pub fn is_busy(&self) -> bool {
        self.is_live() && self.foreground.as_ref().is_some_and(|front| !front.shell)
    }

    pub(crate) fn ending(&self, reason: &str) -> Ending {
        Ending {
            reason: self.reason.clone().unwrap_or_else(|| reason.to_string()),
            exit_code: self.exit_code,
            signal: self.signal,
        }
    }
}

/// A server document and the version a write must name to replace it.
#[derive(Clone, Debug, PartialEq)]
pub struct Document {
    /// `None` when the document does not exist.
    pub value: Option<Value>,
    pub version: u64,
}

/// A machine this server added, as `machine.list` and `machine` events give it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct MachineInfo {
    /// Its server's permanent id, which a rename keeps. The server takes it wherever it takes the name.
    pub id: String,
    /// What this server calls it: `air` in `air/t7`.
    pub name: String,
    /// `connecting`, `connected`, `needs_login`, `needs_update`, `unreachable`, or `removed` in its last event.
    pub state: String,
    /// Its home folder, when its server reports one.
    pub home: Option<String>,
}

impl MachineInfo {
    pub fn read(value: &Value) -> Option<Self> {
        let text = |key: &str| value[key].as_str().map(str::to_string);
        Some(Self {
            id: text("id")?,
            name: text("name")?,
            state: text("state")?,
            home: text("home").filter(|home| !home.is_empty()),
        })
    }

    pub fn list(value: &Value) -> Vec<Self> {
        let entries = value.as_array().into_iter().flatten();
        entries.filter_map(Self::read).collect()
    }

    pub fn is_connected(&self) -> bool {
        self.state == "connected"
    }
}

pub(crate) struct Shared {
    launch: Box<Launch>,
    pub delays: Vec<Duration>,
    state: Mutex<State>,
    pub changed: Condvar,
}

impl Shared {
    pub fn lock(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }

    pub fn request(
        &self,
        method: &str,
        params: Value,
        on_result: Option<OnResult>,
    ) -> Result<Value, ServerError> {
        let seconds = deadline(method, &params);
        let (reply, answer) = mpsc::channel();
        let id = {
            let mut state = self.lock();
            if state.closed {
                return Err(ServerError::Closed);
            }
            if let Some(failure) = &state.failure {
                return Err(failure.clone());
            }
            if state.link.is_none() {
                return Err(ServerError::Disconnected);
            }
            state.next_id += 1;
            let id = state.next_id;
            let body = json!({"jsonrpc": "2.0", "id": id, "method": method, "params": params});
            let bytes = Frame::new(0, Kind::Data, body.to_string().into_bytes()).encode()?;
            state.pending.insert(id, Pending { reply, on_result });
            state.outbox.push_back(Outgoing { bytes, owner: None });
            id
        };
        self.changed.notify_all();
        match answer.recv_timeout(Duration::from_secs(seconds)) {
            Ok(answer) => answer,
            Err(mpsc::RecvTimeoutError::Disconnected) => Err(ServerError::Disconnected),
            Err(mpsc::RecvTimeoutError::Timeout) => {
                self.lock().pending.remove(&id);
                answer.try_recv().unwrap_or_else(|_| {
                    Err(ServerError::TimedOut {
                        method: method.to_string(),
                        seconds,
                    })
                })
            }
        }
    }

    pub fn terminal(&self, address: &str) -> Result<Terminal, ServerError> {
        let reply = self.request("terminal.get", json!({"terminal": address}), None)?;
        decode("terminal.get", reply)
    }

    fn close(&self) {
        {
            let mut state = self.lock();
            if state.closed {
                return;
            }
            state.closed = true;
            state.fail_pending(&ServerError::Closed);
            state.wake_streams();
        }
        self.changed.notify_all();
    }
}

fn deadline(method: &str, params: &Value) -> u64 {
    let present = |key: &str| params.get(key).is_some_and(|value| !value.is_null());
    let remote = params["terminal"].as_str().is_some_and(|t| t.contains('/'));
    let route = if present("on") || present("children") || remote {
        FORWARDED + ON_THIS_SERVER
    } else {
        ON_THIS_SERVER
    };
    let waited = params["timeout"].as_f64().unwrap_or(0.0).max(0.0).ceil() as u64;
    match method {
        "terminal.wait" | "folder.watch" | "app.call" => waited + route,
        "terminal.run" if present("task") => FIRST_TASK_READY + route,
        _ => route,
    }
}

fn decode<T: DeserializeOwned>(method: &str, value: Value) -> Result<T, ServerError> {
    serde_json::from_value(value)
        .map_err(|error| ServerError::MalformedReply(format!("{method}: {error}")))
}

struct Reader {
    stdout: ChildStdout,
    buffered: Vec<u8>,
}

fn install(shared: &Arc<Shared>, link: Link) -> Option<Reader> {
    let Link {
        mut child,
        stdin,
        stdout,
        hello,
        buffered,
    } = link;
    let mut state = shared.lock();
    if state.closed {
        drop(state);
        drop(stdin);
        let _ = child.kill();
        let _ = child.wait();
        return None;
    }
    let epoch = state.link_up(child, hello);
    drop(state);
    let writer = shared.clone();
    thread::Builder::new()
        .name("zen-server-write".to_string())
        .spawn(move || write_frames(&writer, stdin, epoch))
        .expect("spawn the server writer thread");
    shared.changed.notify_all();
    Some(Reader { stdout, buffered })
}

fn supervise(shared: Arc<Shared>, mut reader: Reader) {
    loop {
        read_frames(&shared, &mut reader);
        let (child, reconnects) = {
            let mut state = shared.lock();
            (state.link_down(), !state.closed && !state.stopping)
        };
        shared.changed.notify_all();
        if let Some(mut child) = child {
            let _ = child.kill();
            let _ = child.wait();
        }
        match reconnects.then(|| reconnect(&shared)).flatten() {
            Some(next) => reader = next,
            None => break,
        }
    }
    shared.lock().finished = true;
    shared.changed.notify_all();
}

fn reconnect(shared: &Arc<Shared>) -> Option<Reader> {
    let mut attempt = 0;
    loop {
        if shared.lock().closed {
            return None;
        }
        match link::open(&*shared.launch, HELLO_TIMEOUT) {
            Ok(link) => return install(shared, link),
            Err(error @ ServerError::UnsupportedGeneration { .. }) => {
                let mut state = shared.lock();
                state.failure = Some(error);
                state.wake_streams();
                return None;
            }
            Err(_) => {}
        }
        let delay = shared.delays[attempt.min(shared.delays.len() - 1)];
        attempt += 1;
        let state = shared.lock();
        let closed = shared
            .changed
            .wait_timeout_while(state, delay, |state| !state.closed)
            .unwrap_or_else(PoisonError::into_inner)
            .0
            .closed;
        if closed {
            return None;
        }
    }
}

fn read_frames(shared: &Shared, reader: &mut Reader) {
    let mut buffer = std::mem::take(&mut reader.buffered);
    let mut chunk = vec![0u8; 64 << 10];
    loop {
        let mut consumed = 0;
        loop {
            match Frame::decode(&buffer[consumed..]) {
                Ok(Some((frame, length))) => {
                    consumed += length;
                    receive(shared, frame);
                }
                Ok(None) => break,
                Err(_) => return,
            }
        }
        buffer.drain(..consumed);
        match reader.stdout.read(&mut chunk) {
            Ok(0) => return,
            Ok(count) => buffer.extend(&chunk[..count]),
            Err(error) if error.kind() == std::io::ErrorKind::Interrupted => {}
            Err(_) => return,
        }
    }
}

fn receive(shared: &Shared, frame: Frame) {
    if frame.channel != 0 {
        shared.lock().receive(frame);
    } else if frame.kind == Kind::Data as u8
        && let Ok(message) = serde_json::from_slice::<Value>(&frame.payload)
    {
        shared.lock().reply(&message);
    }
    shared.changed.notify_all();
}

fn write_frames(shared: &Shared, mut stdin: ChildStdin, epoch: u64) {
    let current = |state: &State| state.epoch == epoch && state.link.is_some();
    loop {
        let next = {
            let mut state = shared.lock();
            loop {
                if !current(&state) {
                    return;
                }
                if let Some(outgoing) = state.outbox.pop_front() {
                    break Some(outgoing);
                }
                if state.closed {
                    break None;
                }
                state = shared
                    .changed
                    .wait(state)
                    .unwrap_or_else(PoisonError::into_inner);
            }
        };
        let Some(outgoing) = next else {
            break;
        };
        if stdin.write_all(&outgoing.bytes).is_err() {
            break;
        }
        if let Some(owner) = outgoing.owner {
            shared.lock().written(owner, outgoing.bytes.len());
        }
    }
    drop(stdin);
    let state = shared.lock();
    let mut state = shared
        .changed
        .wait_timeout_while(state, DRAIN, |state| current(state))
        .unwrap_or_else(PoisonError::into_inner)
        .0;
    if state.epoch == epoch
        && let Some(child) = state.link.as_mut()
    {
        let _ = child.kill();
    }
}

struct CloseOnDrop(Arc<Shared>);

impl Drop for CloseOnDrop {
    fn drop(&mut self) {
        self.0.close();
    }
}

/// One connection to zen-server: JSON-RPC on channel 0 and a byte stream per attached terminal.
///
/// Every call blocks its caller until the server answers, so call from a worker thread. A dropped connection
/// reconnects and reattaches what was attached. Dropping the last clone closes the connection.
#[derive(Clone)]
pub struct ServerClient {
    pub(crate) shared: Arc<Shared>,
    _closer: Arc<CloseOnDrop>,
}

impl ServerClient {
    /// Says hello over a new `zenterm-server connect`, which starts the session's server when none runs.
    pub fn connect(launch: ServerLaunch) -> Result<Self, ServerError> {
        let delays = RECONNECT_DELAYS_MS.map(Duration::from_millis).to_vec();
        Self::start(Box::new(move || launch.command()), delays)
    }

    pub(crate) fn start(launch: Box<Launch>, delays: Vec<Duration>) -> Result<Self, ServerError> {
        let link = link::open(&*launch, HELLO_TIMEOUT)?;
        let shared = Arc::new(Shared {
            launch,
            delays,
            state: Mutex::default(),
            changed: Condvar::new(),
        });
        let reader = install(&shared, link).ok_or(ServerError::Closed)?;
        let supervised = shared.clone();
        thread::Builder::new()
            .name("zen-server-read".to_string())
            .spawn(move || supervise(supervised, reader))
            .map_err(|error| ServerError::LaunchFailed(error.to_string()))?;
        Ok(Self {
            _closer: Arc::new(CloseOnDrop(shared.clone())),
            shared,
        })
    }

    /// The server's last hello result: its version, core id and name, and features.
    pub fn hello(&self) -> Value {
        self.shared.lock().hello.clone()
    }

    /// This server's permanent id, which another machine's documents name its terminals by.
    pub fn core_id(&self) -> Option<String> {
        self.shared.lock().hello["core"]["id"]
            .as_str()
            .map(str::to_string)
    }

    /// Calls `method` on channel 0 and returns its result, or the server's refusal.
    pub fn call(&self, method: &str, params: Value) -> Result<Value, ServerError> {
        self.shared.request(method, params, None)
    }

    /// Runs the request's program in a new terminal, labeled `zen.started-by` with this server's core id as the Mac
    /// labels each terminal it starts. While the id is unknown the terminal carries no starter.
    pub fn run(&self, request: &RunRequest) -> Result<Terminal, ServerError> {
        let mut labels = request.labels.clone();
        match self.core_id() {
            Some(core) => labels.insert(STARTED_BY.to_string(), core),
            None => labels.remove(STARTED_BY),
        };
        let mut params = Map::new();
        params.insert("argv".to_string(), json!(request.argv));
        params.insert("env".to_string(), json!(request.env));
        params.insert("labels".to_string(), json!(labels));
        params.insert("keep".to_string(), json!(request.keep));
        for (key, value) in [
            ("cwd", &request.cwd),
            ("name", &request.name),
            ("on", &request.on),
        ] {
            if let Some(value) = value {
                params.insert(key.to_string(), json!(value));
            }
        }
        if let Some(shell) = &request.restart_shell {
            params.insert("restart_shell".to_string(), json!(shell));
        }
        if let Some(size) = request.size {
            let size = json!({"cols": size.columns, "rows": size.rows});
            params.insert("size".to_string(), size);
        }
        decode("terminal.run", self.call("terminal.run", params.into())?)
    }

    /// Live terminals carrying every one of `labels`, and with `all` the finished ones the server still records.
    pub fn terminals(
        &self,
        labels: &BTreeMap<String, String>,
        all: bool,
    ) -> Result<Vec<Terminal>, ServerError> {
        let reply = self.call("terminal.list", json!({"labels": labels, "all": all}))?;
        decode("terminal.list", reply["terminals"].clone())
    }

    pub fn terminal(&self, address: &str) -> Result<Terminal, ServerError> {
        self.shared.terminal(address)
    }

    /// Pastes `text` into the terminal at `address` and presses Enter, as a message no person typed. While a person
    /// holds the prompt it is queued until they send or clear their draft, and `set_aside` names the key that sets the
    /// draft aside. A program blocked on its person refuses it with kind `blocked`.
    pub fn send_message(
        &self,
        address: &str,
        text: &str,
        set_aside: Option<&str>,
    ) -> Result<(), ServerError> {
        let mut params = json!({
            "terminal": address, "text": text, "enter": true, "force": false, "queue": true,
        });
        if let Some(key) = set_aside {
            params["set_aside"] = json!(key);
        }
        self.call("terminal.send", params).map(drop)
    }

    /// Ends the terminal's program and returns its final record. `by_user` records that a person closed it.
    pub fn kill(&self, address: &str, by_user: bool) -> Result<Terminal, ServerError> {
        let params = json!({"terminal": address, "by_user": by_user});
        decode("terminal.kill", self.call("terminal.kill", params)?)
    }

    /// Attaches a viewer to a terminal and returns at once. `handler` gets every event in order on a thread of the
    /// attachment's own, never the caller's, and the server gets credit for output once `handler` returns from it.
    pub fn attach(
        &self,
        request: AttachRequest,
        handler: impl FnMut(AttachmentEvent) + Send + 'static,
    ) -> TerminalAttachment {
        attachment::start(self.shared.clone(), request, Box::new(handler))
    }

    /// Follows the server's events. `handler` gets the snapshot, then each event in order on a thread of the
    /// subscription's own, and a new snapshot after each reconnect.
    pub fn subscribe_events(
        &self,
        handler: impl FnMut(ServerEvent) + Send + 'static,
    ) -> EventSubscription {
        events::start(self.shared.clone(), Box::new(handler))
    }

    /// Document `name` on machine `on`, or on this server when `None`.
    pub fn document(&self, name: &str, on: Option<&str>) -> Result<Document, ServerError> {
        let mut params = json!({"name": name});
        if let Some(on) = on {
            params["on"] = json!(on);
        }
        let reply = self.call("doc.get", params)?;
        let version = reply["version"].as_u64();
        let version =
            version.ok_or_else(|| ServerError::MalformedReply(format!("doc.get: {reply}")))?;
        let value = reply.get("value").filter(|value| !value.is_null()).cloned();
        Ok(Document { value, version })
    }

    /// Writes `value`, or deletes the document with `None`, if it is still at `version`, and returns the new
    /// version. A stale version is refused with kind `conflict`.
    pub fn set_document(
        &self,
        name: &str,
        value: Option<&Value>,
        version: u64,
        on: Option<&str>,
    ) -> Result<u64, ServerError> {
        let mut params = json!({"name": name, "value": value, "version": version});
        if let Some(on) = on {
            params["on"] = json!(on);
        }
        let reply = self.call("doc.set", params)?;
        let version = reply["version"].as_u64();
        version.ok_or_else(|| ServerError::MalformedReply(format!("doc.set: {reply}")))
    }

    /// The address that serves `folder`, an absolute folder on this server's machine, over http on 127.0.0.1, ending
    /// in `/`. Serving a folder already served answers its address again.
    pub fn serve_folder(&self, folder: &str) -> Result<String, ServerError> {
        let reply = self.call("folder.serve", json!({"folder": folder}))?;
        let url = reply["url"].as_str();
        url.map(str::to_string)
            .ok_or_else(|| ServerError::MalformedReply(format!("folder.serve: {reply}")))
    }

    /// Waits up to `timeout` for the files of a served `folder` to change from `since`, and answers the folder's stamp
    /// and whether it changed. With no `since` it answers the stamp at once. Refused with kind `not_found` once the
    /// folder is no longer served.
    pub fn watch_folder(
        &self,
        folder: &str,
        since: Option<&str>,
        timeout: Duration,
    ) -> Result<FolderStamp, ServerError> {
        let mut params = json!({"folder": folder, "timeout": timeout.as_secs_f64()});
        if let Some(since) = since {
            params["since"] = json!(since);
        }
        decode("folder.watch", self.call("folder.watch", params)?)
    }

    /// Stops serving `folder`, closing its port.
    pub fn stop_serving(&self, folder: &str) -> Result<(), ServerError> {
        self.call("folder.stop", json!({"folder": folder}))
            .map(drop)
    }

    /// Tells the server this app takes control calls on `socket`, so a terminal on another machine reaches it.
    pub fn register_app(&self, socket: &str) -> Result<(), ServerError> {
        self.call("app.register", json!({"socket": socket}))
            .map(drop)
    }

    /// The machines this server has added, each with its id, name and state.
    pub fn machine_list(&self) -> Result<Vec<MachineInfo>, ServerError> {
        let reply = self.call("machine.list", json!({}))?;
        Ok(MachineInfo::list(&reply["machines"]))
    }

    /// Stops the session's server, which ends every program it runs, then closes this connection. On an error the
    /// connection stays open, unless its link dropped while the server was stopping.
    pub fn stop_server(&self) -> Result<(), ServerError> {
        self.shared.lock().stopping = true;
        match self.call("server.stop", json!({})) {
            Ok(_) | Err(ServerError::Disconnected) => {
                self.close();
                Ok(())
            }
            Err(error) => {
                let mut state = self.shared.lock();
                state.stopping = false;
                let link_dropped = state.link.is_none();
                drop(state);
                if link_dropped {
                    self.close();
                }
                Err(error)
            }
        }
    }

    /// Ends the connection after the frames already queued. Pending calls fail with `Closed`, attachments stop,
    /// and programs keep running.
    pub fn close(&self) {
        self.shared.close();
    }

    /// Waits at most `timeout` for a closed connection to reap its `zenterm-server connect` child, and answers
    /// whether it has.
    pub fn wait_closed(&self, timeout: Duration) -> bool {
        let state = self.shared.lock();
        let (state, _) = self
            .shared
            .changed
            .wait_timeout_while(state, timeout, |state| !state.finished)
            .unwrap_or_else(PoisonError::into_inner);
        state.finished
    }
}
