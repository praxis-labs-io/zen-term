use super::ops::{self, Done, Terminals};
use super::scene::{Change, Facts, Scene, error};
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
}

/// The request that starts a pane's terminal: its shell, or `argv`, with the variables `zen` finds the app by.
pub fn pane_run(
    socket: &str,
    token: i64,
    cwd: Option<String>,
    tab_key: &str,
    workspace_key: &str,
    argv: Vec<String>,
) -> RunRequest {
    RunRequest {
        argv,
        cwd,
        env: BTreeMap::from([
            (
                ControlEndpoint::ENVIRONMENT_KEY.to_string(),
                socket.to_string(),
            ),
            ("ZEN_PANE".to_string(), token.to_string()),
        ]),
        labels: BTreeMap::from([
            ("zen.pane".to_string(), token.to_string()),
            ("zen.tab".to_string(), tab_key.to_string()),
            ("zen.workspace".to_string(), workspace_key.to_string()),
        ]),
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
            Cmd::PaneMove => self.apply(req, facts, ops::pane_move),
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
                    let page = sc.page_mut(at.space, at.tab);
                    page.shown[target.slot as usize] = true;
                    page.focus(at.pane);
                    sc.shell.selected = at.space;
                    sc.shell.spaces[at.space].tabs.select(at.tab);
                    sc.changes.push(Change::Render);
                    sc.changes.push(Change::Present);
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
