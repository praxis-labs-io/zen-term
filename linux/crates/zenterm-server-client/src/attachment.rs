use crate::client::Shared;
use crate::frame::Kind;
use crate::state::{End, OnResult, Sender, Viewer, channel_of};
use crate::stream::{Item, Stream};
use crate::{Grid, ServerError, Terminal, ViewerDisplay};
use serde_json::{Value, json};
use std::sync::Arc;
use std::thread;

/// The terminal to view and the viewer's state when it attaches.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AttachRequest {
    /// The terminal's address, such as `t7` or `machine/t7`.
    pub address: String,
    /// The grid the viewer's own area fits.
    pub grid: Grid,
    pub display: Option<ViewerDisplay>,
    /// Whether the terminal is on this viewer's screen. A hidden viewer never sets the terminal's size.
    pub shown: bool,
}

/// Whose viewer sets a terminal's size, as the server names it to this viewer.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub enum SizeOwner {
    #[default]
    ThisViewer,
    /// A viewer on the machine with this server core id.
    Machine(String),
    /// A viewer relayed by a server too old to name its machine.
    UnknownMachine,
    /// No viewer: the terminal keeps the last size set.
    Nobody,
}

impl SizeOwner {
    fn parse(payload: &[u8]) -> Option<Self> {
        let owner: Value = serde_json::from_slice(payload).ok()?;
        let owner = owner.as_object()?;
        Some(match owner.get("machine") {
            Some(Value::String(machine)) => Self::Machine(machine.clone()),
            Some(Value::Null) => Self::UnknownMachine,
            _ if owner.get("nobody") == Some(&Value::Bool(true)) => Self::Nobody,
            _ => Self::ThisViewer,
        })
    }
}

/// How an attached terminal's program ended.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Ending {
    /// `exited`, `killed` and the server's other reasons, or `closed` for a stream it ended without one.
    pub reason: String,
    pub exit_code: Option<i32>,
    pub signal: Option<i32>,
}

impl Ending {
    fn parse(payload: &[u8]) -> Self {
        let end: Value = serde_json::from_slice(payload).unwrap_or(Value::Null);
        let number = |key: &str| {
            end[key]
                .as_i64()
                .and_then(|value| i32::try_from(value).ok())
        };
        Self {
            reason: end["reason"].as_str().unwrap_or("closed").to_string(),
            exit_code: number("exit_code"),
            signal: number("signal"),
        }
    }
}

/// Why an attachment stopped for good.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Stop {
    /// `TerminalAttachment::detach` was called. The program keeps running.
    Detached,
    /// The program ended, or the server closed the stream of a terminal that no longer runs.
    Ended(Ending),
    /// The server refused the first attach.
    Refused {
        kind: String,
        message: String,
        removed: bool,
    },
    /// The client was closed.
    Closed,
    /// The attach could not complete, such as against a server of another generation.
    Failed(ServerError),
}

/// What an attachment hands its handler, in stream order.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum AttachmentEvent {
    /// The first attach succeeded. The terminal's grid and its screen follow.
    Bound,
    /// Program output: the replayed screen first, then live bytes, as one ordered stream.
    Output(Vec<u8>),
    /// The terminal's grid, announced before the output painted for it.
    Size(Grid),
    SizeOwner(SizeOwner),
    /// The stream went down. Typed input is held until `Reconnected`.
    Disconnected,
    /// The stream is back, and the server repaints the screen in the output that follows.
    Reconnected,
    /// The last event, after the last output was handled.
    Stopped(Stop),
}

/// One viewer of a server terminal. Every method queues without blocking and is safe from any thread.
#[derive(Clone)]
pub struct TerminalAttachment {
    shared: Arc<Shared>,
    id: u64,
    address: Arc<str>,
}

impl TerminalAttachment {
    pub fn address(&self) -> &str {
        &self.address
    }

    /// Queues typed or pasted bytes in order, and holds them while the stream is down. False means the bytes were
    /// dropped: the attachment stopped, or its queue is at 1 MiB or 1,024 frames.
    pub fn write(&self, bytes: &[u8]) -> bool {
        self.input(Kind::Data, bytes)
    }

    /// Queues the viewer's reply to one of the program's queries, as its own frame kind, apart from typed input.
    /// False means it was dropped, as it is while the stream is down.
    pub fn answer(&self, bytes: &[u8]) -> bool {
        self.input(Kind::AutomaticInput, bytes)
    }

    /// Reports the grid the viewer's own area fits. Never pass the terminal's announced grid back.
    pub fn resize(&self, grid: Grid) {
        self.want(|viewer| viewer.grid = grid);
    }

    pub fn focus(&self, focused: bool) {
        self.want(|viewer| viewer.focus = Some(focused));
    }

    pub fn show(&self, shown: bool) {
        self.want(|viewer| viewer.shown = shown);
    }

    /// Reports the viewer's colors and cell size, which the server answers the program's queries with.
    pub fn report(&self, display: ViewerDisplay) {
        self.want(|viewer| viewer.display = Some(display));
    }

    /// Stops viewing after the input already queued. The program keeps running, and `Stopped(Detached)` follows
    /// the output being handled.
    pub fn detach(&self) {
        self.shared.lock().detach(self.id);
        self.shared.changed.notify_all();
    }

    fn input(&self, kind: Kind, bytes: &[u8]) -> bool {
        let queued = self.shared.lock().enqueue_input(self.id, kind, bytes);
        self.shared.changed.notify_all();
        queued
    }

    fn want(&self, change: impl FnOnce(&mut Viewer)) {
        let mut state = self.shared.lock();
        if let Some(sender) = state.senders.get_mut(&self.id) {
            change(&mut sender.wanted);
            state.sync_viewer(self.id);
        }
        drop(state);
        self.shared.changed.notify_all();
    }
}

pub(crate) type Handler = Box<dyn FnMut(AttachmentEvent) + Send>;

pub(crate) fn start(
    shared: Arc<Shared>,
    request: AttachRequest,
    handler: Handler,
) -> TerminalAttachment {
    let address: Arc<str> = request.address.into();
    let stream = {
        let mut state = shared.lock();
        let stream = state.open_stream();
        let viewer = Viewer {
            grid: request.grid,
            display: request.display,
            shown: request.shown,
            focus: None,
        };
        state.senders.insert(stream.id, Sender::new(viewer));
        stream
    };
    let attachment = TerminalAttachment {
        shared: shared.clone(),
        id: stream.id,
        address: address.clone(),
    };
    let mut delivery = Delivery {
        shared,
        stream,
        address,
        handler,
        bound: false,
        up: false,
        attempt: 0,
    };
    thread::Builder::new()
        .name("zen-attachment".to_string())
        .spawn(move || delivery.run())
        .expect("spawn the attachment delivery thread");
    attachment
}

enum Course {
    Reattach,
    Leave,
    End(Ending),
}

struct Delivery {
    shared: Arc<Shared>,
    stream: Arc<Stream>,
    address: Arc<str>,
    handler: Handler,
    bound: bool,
    up: bool,
    attempt: usize,
}

impl Delivery {
    fn run(&mut self) {
        let stop = self.deliver();
        self.shared.lock().close_stream(self.stream.id);
        (self.handler)(AttachmentEvent::Stopped(stop));
    }

    fn deliver(&mut self) -> Stop {
        loop {
            if let Some(stop) = self.ended() {
                return stop;
            }
            match self.open() {
                Ok(()) => {
                    if let Some(stop) = self.ended() {
                        return stop;
                    }
                    self.attempt = 0;
                    self.up = true;
                    let again = std::mem::replace(&mut self.bound, true);
                    (self.handler)(if again {
                        AttachmentEvent::Reconnected
                    } else {
                        AttachmentEvent::Bound
                    });
                    if let Some(stop) = self.stream_events() {
                        return stop;
                    }
                }
                Err(ServerError::Disconnected) => {
                    self.down();
                    self.await_link();
                }
                Err(ServerError::TimedOut { .. }) => self.back_off(),
                Err(ServerError::Refused { kind, .. }) if kind == "unavailable" => self.back_off(),
                Err(ServerError::Refused { kind, .. }) if self.bound => {
                    let record = self.shared.terminal(&self.address).ok();
                    if record.as_ref().is_some_and(Terminal::is_live) {
                        self.back_off();
                        continue;
                    }
                    let ending = record.map(|record| record.ending(&kind));
                    return Stop::Ended(ending.unwrap_or(Ending {
                        reason: kind,
                        exit_code: None,
                        signal: None,
                    }));
                }
                Err(ServerError::Refused {
                    kind,
                    message,
                    removed,
                }) => {
                    return Stop::Refused {
                        kind,
                        message,
                        removed,
                    };
                }
                Err(ServerError::Closed) => return Stop::Closed,
                Err(error) => return Stop::Failed(error),
            }
        }
    }

    fn ended(&self) -> Option<Stop> {
        Some(match self.shared.lock().ended(self.stream.id)? {
            End::Over => Stop::Detached,
            End::Closed => Stop::Closed,
            End::Failed(error) => Stop::Failed(error),
        })
    }

    fn open(&self) -> Result<(), ServerError> {
        let id = self.stream.id;
        let wanted = self
            .shared
            .lock()
            .senders
            .get(&id)
            .map(|s| s.wanted.clone());
        let sent = wanted.ok_or(ServerError::Closed)?;
        let mut params = json!({
            "terminal": &*self.address, "cols": sent.grid.columns, "rows": sent.grid.rows, "history": 0,
            "shown": sent.shown, "resize_notifications": true, "size_owner": true,
        });
        if let Some(display) = &sent.display {
            params["display"] = display.json();
        }
        let bind: OnResult = Box::new(move |state, result| state.bind_attachment(id, result, sent));
        let result = self.shared.request("terminal.attach", params, Some(bind))?;
        self.shared.changed.notify_all();
        match channel_of(&result) {
            Some(_) => Ok(()),
            None => Err(ServerError::MalformedReply(format!(
                "terminal.attach: {result}"
            ))),
        }
    }

    fn stream_events(&mut self) -> Option<Stop> {
        loop {
            let item = self.stream.pop(None);
            if let Some(stop) = self.ended() {
                return Some(stop);
            }
            match item {
                Some(Item::Frame { frame, epoch }) => match Kind::of(frame.kind) {
                    Some(Kind::Data) if !frame.payload.is_empty() => {
                        let (channel, bytes) = (frame.channel, frame.payload.len());
                        (self.handler)(AttachmentEvent::Output(frame.payload));
                        let id = self.stream.id;
                        self.shared.lock().credit(id, channel, epoch, bytes);
                        self.shared.changed.notify_all();
                    }
                    Some(Kind::Resize) => {
                        if let Some(grid) = frame.grid() {
                            (self.handler)(AttachmentEvent::Size(grid));
                        }
                    }
                    Some(Kind::SizedBy) => {
                        if let Some(owner) = SizeOwner::parse(&frame.payload) {
                            (self.handler)(AttachmentEvent::SizeOwner(owner));
                        }
                    }
                    Some(Kind::Close) => match self.after_close(&frame.payload) {
                        Course::Reattach => {
                            self.down();
                            return None;
                        }
                        Course::Leave => {}
                        Course::End(ending) => return Some(Stop::Ended(ending)),
                    },
                    _ => {}
                },
                Some(Item::LinkDown) => {
                    self.down();
                    return None;
                }
                _ => {}
            }
        }
    }

    // An offline machine answers `unavailable` for its terminals, which still run there and come back with its line.
    fn after_close(&self, payload: &[u8]) -> Course {
        match self.shared.terminal(&self.address) {
            Ok(record) if record.is_live() => Course::Reattach,
            Err(ServerError::Disconnected | ServerError::Closed) => Course::Leave,
            Err(ServerError::Refused { kind, .. }) if kind == "unavailable" => Course::Reattach,
            _ => Course::End(Ending::parse(payload)),
        }
    }

    fn down(&mut self) {
        if std::mem::replace(&mut self.up, false) {
            (self.handler)(AttachmentEvent::Disconnected);
        }
    }

    fn await_link(&self) {
        while !matches!(self.stream.pop(None), Some(Item::LinkUp)) {
            if self.ended().is_some() {
                return;
            }
        }
    }

    fn back_off(&mut self) {
        self.down();
        let delays = &self.shared.delays;
        let delay = delays[self.attempt.min(delays.len() - 1)];
        self.attempt += 1;
        self.stream.pop(Some(delay));
    }
}
