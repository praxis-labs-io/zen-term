use crate::ServerError;
use crate::client::Shared;
use crate::frame::Kind;
use crate::state::OnResult;
use crate::stream::{Item, Stream};
use serde_json::{Value, json};
use std::sync::Arc;
use std::thread;

/// What an event subscription hands its handler, in the server's order.
#[derive(Clone, Debug, PartialEq)]
pub enum ServerEvent {
    /// The `events.subscribe` reply: every terminal and machine as the subscription starts or restarts. Events
    /// between a drop and its snapshot are lost, so reread anything the snapshot does not carry.
    Snapshot(Value),
    /// One event notification as the server sent it.
    Event(Value),
    /// The connection dropped. A snapshot follows the reconnect.
    Disconnected,
    /// The last event: the subscription was cancelled or the client closed.
    Stopped,
}

/// A running `events.subscribe`.
#[derive(Clone)]
pub struct EventSubscription {
    shared: Arc<Shared>,
    id: u64,
}

impl EventSubscription {
    /// Stops the events. `Stopped` follows the event being handled.
    pub fn cancel(&self) {
        self.shared.lock().detach(self.id);
        self.shared.changed.notify_all();
    }
}

pub(crate) type Handler = Box<dyn FnMut(ServerEvent) + Send>;

pub(crate) fn start(shared: Arc<Shared>, handler: Handler) -> EventSubscription {
    let stream = shared.lock().open_stream();
    let subscription = EventSubscription {
        shared: shared.clone(),
        id: stream.id,
    };
    let mut watch = Watch {
        shared,
        stream,
        handler,
        attempt: 0,
    };
    thread::Builder::new()
        .name("zen-server-events".to_string())
        .spawn(move || watch.run())
        .expect("spawn the server events thread");
    subscription
}

struct Watch {
    shared: Arc<Shared>,
    stream: Arc<Stream>,
    handler: Handler,
    attempt: usize,
}

impl Watch {
    fn run(&mut self) {
        self.follow();
        self.shared.lock().close_stream(self.stream.id);
        (self.handler)(ServerEvent::Stopped);
    }

    fn ended(&self) -> bool {
        self.shared.lock().ended(self.stream.id).is_some()
    }

    fn follow(&mut self) {
        while !self.ended() {
            let id = self.stream.id;
            let bind: OnResult = Box::new(move |state, result| {
                state.bind(id, result);
            });
            match self
                .shared
                .request("events.subscribe", json!({}), Some(bind))
            {
                Ok(snapshot) => {
                    self.attempt = 0;
                    (self.handler)(ServerEvent::Snapshot(snapshot));
                    self.events();
                }
                Err(ServerError::Disconnected) => {
                    while !matches!(self.stream.pop(None), Some(Item::LinkUp)) && !self.ended() {}
                }
                Err(ServerError::Closed) => return,
                Err(_) => {
                    let delays = &self.shared.delays;
                    let delay = delays[self.attempt.min(delays.len() - 1)];
                    self.attempt += 1;
                    self.stream.pop(Some(delay));
                }
            }
        }
    }

    fn events(&mut self) {
        loop {
            let item = self.stream.pop(None);
            if self.ended() {
                return;
            }
            match item {
                Some(Item::Frame { frame, epoch }) => match Kind::of(frame.kind) {
                    Some(Kind::Data) => {
                        let (channel, bytes) = (frame.channel, frame.payload.len());
                        if let Ok(event) = serde_json::from_slice(&frame.payload) {
                            (self.handler)(ServerEvent::Event(event));
                        }
                        let id = self.stream.id;
                        self.shared.lock().credit(id, channel, epoch, bytes);
                        self.shared.changed.notify_all();
                    }
                    Some(Kind::Close) => return,
                    _ => {}
                },
                Some(Item::LinkDown) => {
                    (self.handler)(ServerEvent::Disconnected);
                    return;
                }
                _ => {}
            }
        }
    }
}
