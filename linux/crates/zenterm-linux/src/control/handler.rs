use super::floats::{self, ParentFailure};
use super::ops::{self, Done, Terminals};
use super::scene::{Facts, Scene, error};
use serde_json::Value;
use std::collections::{BTreeMap, HashMap};
use std::sync::{Arc, Mutex};
use zenterm_core::control::{
    ControlCommand as Cmd, ControlEndpoint, ControlError, ControlErrorCode as Code, ControlRequest,
    ControlResponse, ControlWire, PaneAddress, PaneResult, PaneRunResult, ViewServer,
};
use zenterm_server_client::RunRequest;

/// The zen-server calls a control command makes off the GTK thread.
pub trait Server: Send + Sync {
    /// Every live terminal, as `terminal.list` reports it.
    fn terminals(&self) -> Result<Vec<Value>, String>;
    fn terminal(&self, address: &str) -> Result<Value, String>;
    /// Starts a terminal and answers its address.
    fn run(&self, request: &RunRequest) -> Result<String, String>;
    fn kill(&self, address: &str) -> Result<(), String>;
    /// Asks the terminal's server that the terminal at `address` end when its parent's program ends, or outlive it,
    /// and labels it to match. A lost answer counts only when the terminal's record shows the change.
    fn end_with_parent(&self, address: &str, ends: bool) -> Result<(), ParentFailure>;
}

type Work<R> = Box<dyn FnOnce(&mut Scene) -> R + Send>;

/// Runs a command's work on the thread that owns the shell, and waits for its answer.
pub trait Main: Send + Sync {
    fn call<R: Send + 'static>(&self, work: Work<R>) -> Result<R, ControlError>;
}

/// Pane tokens: unique across the app, never reused, and above every token zen-server's terminals carry.
#[derive(Debug, Default)]
pub struct Tokens(Mutex<i64>);

impl Tokens {
    pub fn mint(&self) -> i64 {
        let mut last = self.0.lock().unwrap();
        *last += 1;
        *last
    }
    pub fn observe(&self, token: i64) {
        let mut last = self.0.lock().unwrap();
        *last = (*last).max(token);
    }
    /// The token a pane that mounts takes: `wanted` unless a pane in `held` already has it, on any machine, as
    /// commands look a token up across the whole app. Otherwise a new one.
    pub fn claim(&self, wanted: Option<i64>, held: impl IntoIterator<Item = i64>) -> i64 {
        let held: Vec<i64> = held.into_iter().collect();
        for &token in &held {
            self.observe(token)
        }
        let token = wanted
            .filter(|token| !held.contains(token))
            .unwrap_or_else(|| self.mint());
        self.observe(token);
        token
    }
}

/// The request that starts a pane's terminal: its shell, or `argv`. It is kept, as the Mac keeps a pane it opens, so
/// the server restarts the machine's shell there when the terminal is lost. On this server it carries the variables
/// `zen` finds the app by and the pane's token. On the machine `on` it carries neither.
pub fn pane_run(
    socket: &str,
    token: i64,
    cwd: Option<String>,
    tab_key: &str,
    workspace_key: &str,
    argv: Vec<String>,
    on: Option<String>,
) -> RunRequest {
    let mut env = BTreeMap::new();
    let mut labels = BTreeMap::from([
        ("zen.tab".to_string(), tab_key.to_string()),
        ("zen.workspace".to_string(), workspace_key.to_string()),
    ]);
    if on.is_none() {
        env.insert(
            ControlEndpoint::ENVIRONMENT_KEY.to_string(),
            socket.to_string(),
        );
        env.insert("ZEN_PANE".to_string(), token.to_string());
        labels.insert("zen.pane".to_string(), token.to_string());
    }
    RunRequest {
        argv,
        cwd,
        env,
        labels,
        on,
        keep: true,
        ..RunRequest::default()
    }
}

/// Answers control requests for one app.
pub struct Handler<S, M> {
    pub server: S,
    pub main: M,
    pub tokens: Arc<Tokens>,
    pub socket: String,
    pub view: ViewServer,
}

fn not_on_linux(cmd: Cmd) -> ControlError {
    error(
        Code::Refused,
        format!("ZenTerm for Linux does not have {} yet.", cmd.wire_name()),
    )
}

// The Mac's `RelayedCallerScope` for an app with no pages, so a relayed request never acts on a pane here.
fn relayed_refusal(req: &ControlRequest) -> Option<ControlError> {
    req.caller.as_ref()?.terminal.as_ref()?;
    match req.cmd {
        Cmd::PaneClose | Cmd::PageRead | Cmd::PageWait => {
            let named = match &req.args.pane {
                Some(PaneAddress::Token(token)) => format!("Pane {token}"),
                Some(PaneAddress::Name(name)) => format!("Pane {name}"),
                None => "This pane".to_string(),
            };
            Some(error(
                Code::NotFound,
                format!("{named} is not a page this pane opened."),
            ))
        }
        Cmd::PageOpen
        | Cmd::PageNavigate
        | Cmd::PageEval
        | Cmd::PageConsole
        | Cmd::PaneSnapshot
        | Cmd::PageResize => Some(not_on_linux(req.cmd)),
        _ => Some(error(
            Code::Refused,
            "From another machine, zen reaches only the pages its pane opened: open, navigate, read, eval, console, \
             wait, snapshot, resize and close.",
        )),
    }
}

impl<S: Server, M: Main> Handler<S, M> {
    /// One response line for one request line.
    pub fn respond(&self, line: &[u8]) -> Vec<u8> {
        let encoded = match ControlRequest::decode(line) {
            Err(rejection) => rejection.error.response_line(rejection.id),
            Ok(request) => match self.handle(&request) {
                Ok(value) => ControlWire::line(&ControlResponse::ok(Some(request.id), value)),
                Err(e) => e.response_line(Some(request.id)),
            },
        };
        encoded.unwrap_or_else(|e| {
            error(Code::Failed, e.to_string())
                .response_line(None)
                .unwrap_or_default()
        })
    }

    fn facts(&self) -> Terminals {
        match self.server.terminals() {
            Ok(list) => list.iter().filter_map(Facts::read).collect(),
            Err(e) => {
                eprintln!("control: terminal.list: {e}");
                HashMap::new()
            }
        }
    }

    fn apply(
        &self,
        request: &ControlRequest,
        facts: Terminals,
        op: fn(&mut Scene, &ControlRequest, &Terminals) -> Result<Done, ControlError>,
    ) -> Result<Value, ControlError> {
        let req = request.clone();
        let done = self.main.call(Box::new(move |sc| op(sc, &req, &facts)))??;
        for address in &done.kill {
            if let Err(e) = self.server.kill(address) {
                eprintln!("control: ending {address}: {e}");
            }
        }
        Ok(done.value)
    }

    pub fn handle(&self, req: &ControlRequest) -> Result<Value, ControlError> {
        if let Some(refusal) = relayed_refusal(req) {
            return Err(refusal);
        }
        let facts = self.facts();
        match req.cmd {
            Cmd::View => {
                let (req, view) = (req.clone(), self.view.clone());
                let result = self.main.call(Box::new(move |sc| {
                    let only = match &req.args.pane {
                        Some(address) => Some(sc.find_pane(address, &facts)?),
                        None => None,
                    };
                    Ok::<_, ControlError>(sc.view(view, &facts, only))
                }))??;
                serde_json::to_value(result).map_err(|e| error(Code::Failed, e.to_string()))
            }
            Cmd::WorkspaceOpen => self.apply(req, facts, ops::workspace_open),
            Cmd::WorkspaceSwitch => self.apply(req, facts, ops::workspace_switch),
            Cmd::WorkspaceRename => self.apply(req, facts, ops::workspace_rename),
            Cmd::WorkspaceMove => self.apply(req, facts, ops::workspace_move),
            Cmd::WorkspaceClose => self.apply(req, facts, ops::workspace_close),
            Cmd::TabSelect => self.apply(req, facts, ops::tab_select),
            Cmd::TabRename => self.apply(req, facts, ops::tab_rename),
            Cmd::TabMove => self.apply(req, facts, ops::tab_move),
            Cmd::TabClose => self.apply(req, facts, ops::tab_close),
            Cmd::PaneCanSplit => self.apply(req, facts, ops::pane_can_split),
            Cmd::PaneFocus => self.apply(req, facts, ops::pane_focus),
            Cmd::PaneClose => self.apply(req, facts, ops::pane_close),
            Cmd::PaneResize => self.apply(req, facts, ops::pane_resize),
            Cmd::PaneMove if req.args.float == Some(true) => self.float_back(req, facts),
            Cmd::PaneMove => self.apply(req, facts, ops::pane_move),
            Cmd::PaneDock => self.dock(req, facts),
            Cmd::PaneArrange => self.apply(req, facts, ops::pane_arrange),
            Cmd::Action => self.apply(req, facts, ops::action),
            Cmd::PanePlace => self.place(req, facts),
            Cmd::PaneDrawer | Cmd::PaneScratch => self.slot(req, facts),
            cmd => Err(not_on_linux(cmd)),
        }
    }

    fn place(&self, req: &ControlRequest, facts: Terminals) -> Result<Value, ControlError> {
        let address = match &req.args.pane {
            Some(PaneAddress::Name(address)) => address.clone(),
            Some(PaneAddress::Token(_)) => {
                return Err(error(
                    Code::BadRequest,
                    "pane.place takes a terminal address, not a token.",
                ));
            }
            None => return Err(error(Code::BadRequest, "pane.place needs pane.")),
        };
        let record = self
            .server
            .terminal(&address)
            .map_err(|e| error(Code::NotFound, format!("No terminal is {address}: {e}")))?;
        if record["state"].as_str() != Some("live") {
            return Err(error(Code::Refused, format!("{address} has ended.")));
        }
        let labels: HashMap<String, String> = Facts::read(&record)
            .map(|(_, f)| f.labels)
            .unwrap_or_default();
        let token = match labels.get("zen.pane").and_then(|t| t.parse().ok()) {
            Some(token) => {
                self.tokens.observe(token);
                token
            }
            None => self.tokens.mint(),
        };
        let cwd = record["cwd"]
            .as_str()
            .filter(|c| !c.is_empty())
            .map(str::to_string);
        let focus = req.args.focus == Some(true);
        let pane = self.main.call(Box::new(move |sc| {
            ops::place(sc, &address, &labels, cwd, token, focus, &facts)
        }))??;
        serde_json::to_value(PaneResult { pane }).map_err(|e| error(Code::Failed, e.to_string()))
    }

    // The server call runs before the float changes, so a refusal leaves it as it was. A float refused after it is set
    // back to end with its parent, and one whose set-back failed is recorded as outliving it.
    fn dock(&self, req: &ControlRequest, facts: Terminals) -> Result<Value, ControlError> {
        let (asked, known) = (req.clone(), facts.clone());
        let target = self
            .main
            .call(Box::new(move |sc| floats::dock_target(sc, &asked, &known)))??;
        self.server
            .end_with_parent(&target.address, false)
            .map_err(floats::dock_failure)?;
        let focus = req.args.focus == Some(true);
        let docking = target.clone();
        let late = match self
            .main
            .call(Box::new(move |sc| floats::dock(sc, &docking, focus)))?
        {
            Ok(done) => return Ok(done.value),
            Err(late) => late,
        };
        if target.outlived {
            return Err(late);
        }
        match self.server.end_with_parent(&target.address, true) {
            Ok(()) => Err(late),
            Err(failure) => {
                let token = target.token;
                self.main
                    .call(Box::new(move |sc| floats::record_outlives(sc, token, true)))?;
                if failure == ParentFailure::Unconfirmed {
                    return Err(floats::dock_failure(failure));
                }
                let message = format!("{} The float now outlives its parent.", late.message);
                Err(error(late.code, message))
            }
        }
    }

    // As dock, the other way: the pane ends with its parent before it moves, and a move refused after that call sets
    // it back to outlive its parent when it did before.
    fn float_back(&self, req: &ControlRequest, facts: Terminals) -> Result<Value, ControlError> {
        let (asked, known) = (req.clone(), facts.clone());
        let (target, _, _) = self
            .main
            .call(Box::new(move |sc| floats::float_target(sc, &asked, &known)))??;
        let token = target.token;
        self.server
            .end_with_parent(&target.address, true)
            .map_err(|failure| floats::float_failure(failure, token))?;
        let (asked, known) = (req.clone(), facts);
        let late = match self
            .main
            .call(Box::new(move |sc| floats::float_back(sc, &asked, &known)))?
        {
            Ok(done) => return Ok(done.value),
            Err(late) => late,
        };
        if !target.outlived {
            return Err(late);
        }
        let outlives = self.server.end_with_parent(&target.address, false);
        let set_back = outlives.is_ok() || outlives == Err(ParentFailure::Unconfirmed);
        self.main.call(Box::new(move |sc| {
            floats::record_outlives(sc, token, set_back)
        }))?;
        match outlives {
            Ok(()) | Err(ParentFailure::Unconfirmed) => Err(late),
            Err(_) => {
                let message = format!("{} The pane now ends with its parent.", late.message);
                Err(error(late.code, message))
            }
        }
    }

    fn slot(&self, req: &ControlRequest, facts: Terminals) -> Result<Value, ControlError> {
        let asked = req.clone();
        let known = facts.clone();
        let target = self
            .main
            .call(Box::new(move |sc| ops::slot_target(sc, &asked, &known)))??;
        let focus = req.args.focus == Some(true);
        if let Some(at) = target.existing {
            if req.args.command.is_some() {
                return Err(error(
                    Code::Refused,
                    "That drawer already holds a pane, so the command did not run.",
                ));
            }
            let (token, address) = self.main.call(Box::new(move |sc| {
                let shown = sc.binding(sc.page(at), at.pane);
                if focus {
                    ops::shown(sc, at, true);
                }
                shown
            }))?;
            let address =
                address.ok_or_else(|| error(Code::Failed, "Its terminal has not started yet."))?;
            return to_value(PaneRunResult {
                pane: token,
                address,
                first_task: None,
                unshown: None,
            });
        }
        let token = self.tokens.mint();
        let argv = req.args.command.as_ref().map_or_else(Vec::new, |line| {
            let shell = std::env::var("SHELL").unwrap_or_else(|_| "/bin/sh".to_string());
            vec![shell, "-c".to_string(), line.clone()]
        });
        let run = pane_run(
            &self.socket,
            token,
            Some(target.cwd.clone()),
            &target.tab_key,
            &target.workspace_key,
            argv,
            target.on.clone(),
        );
        let address = self
            .server
            .run(&run)
            .map_err(|e| error(Code::Failed, format!("The terminal did not start: {e}")))?;
        let placed = address.clone();
        let filled = self.main.call(Box::new(move |sc| {
            ops::fill_slot(sc, &target, token, &placed, focus)
        }))?;
        if !filled {
            let _ = self.server.kill(&address);
            return Err(error(
                Code::Refused,
                "That drawer filled while its terminal started.",
            ));
        }
        to_value(PaneRunResult {
            pane: Some(token),
            address,
            first_task: None,
            unshown: None,
        })
    }
}

fn to_value<T: serde::Serialize>(value: T) -> Result<Value, ControlError> {
    serde_json::to_value(value).map_err(|e| error(Code::Failed, e.to_string()))
}
