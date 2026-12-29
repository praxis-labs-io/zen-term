use crate::frame::{Frame, HEADER, Kind};
use crate::stream::{Item, Stream};
use crate::{Grid, ServerError, ViewerDisplay};
use serde_json::Value;
use std::collections::{HashMap, VecDeque};
use std::process::Child;
use std::sync::{Arc, mpsc};

pub(crate) const QUEUED_BYTES: usize = 1 << 20;
pub(crate) const QUEUED_FRAMES: usize = 1024;
const EARLY_FRAMES: usize = 1024;

pub(crate) type OnResult = Box<dyn FnOnce(&mut State, &Value) + Send>;

pub(crate) struct Pending {
    pub reply: mpsc::Sender<Result<Value, ServerError>>,
    pub on_result: Option<OnResult>,
}

pub(crate) struct Outgoing {
    pub bytes: Vec<u8>,
    pub owner: Option<u64>,
}

#[derive(Default)]
pub(crate) struct Port {
    pub channel: Option<u32>,
    pub epoch: u64,
    pub over: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct Viewer {
    pub grid: Grid,
    pub display: Option<ViewerDisplay>,
    pub shown: bool,
    pub focus: Option<bool>,
}

// An attachment's outbound side: the viewer state it wants the server to hold, and its share of the write queue.
pub(crate) struct Sender {
    pub wanted: Viewer,
    pub sent: Viewer,
    pub held: VecDeque<Vec<u8>>,
    pub queued_bytes: usize,
    pub queued_frames: usize,
    pub program: Option<i64>,
}

impl Sender {
    pub fn new(wanted: Viewer) -> Self {
        Self {
            sent: wanted.clone(),
            wanted,
            held: VecDeque::new(),
            queued_bytes: 0,
            queued_frames: 0,
            program: None,
        }
    }

    fn fits(&self, payload: usize) -> bool {
        self.queued_frames < QUEUED_FRAMES
            && payload <= QUEUED_BYTES - HEADER
            && HEADER + payload <= QUEUED_BYTES - self.queued_bytes
    }

    fn count(&mut self, payload: usize) {
        self.queued_bytes += HEADER + payload;
        self.queued_frames += 1;
    }

    fn count_held(&mut self) {
        self.queued_frames = self.held.len();
        self.queued_bytes = self.held.iter().map(|held| HEADER + held.len()).sum();
    }
}

pub(crate) enum End {
    Over,
    Closed,
    Failed(ServerError),
}

#[derive(Default)]
pub(crate) struct State {
    pub closed: bool,
    pub stopping: bool,
    pub finished: bool,
    pub failure: Option<ServerError>,
    pub link: Option<Child>,
    pub epoch: u64,
    pub hello: Value,
    pub next_id: u64,
    pub pending: HashMap<u64, Pending>,
    pub channels: HashMap<u32, Arc<Stream>>,
    pub streams: HashMap<u64, Arc<Stream>>,
    pub ports: HashMap<u64, Port>,
    pub senders: HashMap<u64, Sender>,
    pub early: Vec<Frame>,
    pub outbox: VecDeque<Outgoing>,
}

pub(crate) fn channel_of(result: &Value) -> Option<u32> {
    let channel = result["channel"].as_u64()?;
    u32::try_from(channel).ok().filter(|&channel| channel > 0)
}

impl State {
    pub fn push(&mut self, frame: Frame, owner: Option<u64>) {
        if let Ok(bytes) = frame.encode() {
            self.outbox.push_back(Outgoing { bytes, owner });
        }
    }

    pub fn open_stream(&mut self) -> Arc<Stream> {
        self.next_id += 1;
        let stream = Arc::new(Stream::new(self.next_id));
        self.streams.insert(stream.id, stream.clone());
        self.ports.insert(stream.id, Port::default());
        stream
    }

    pub fn close_stream(&mut self, id: u64) {
        self.streams.remove(&id);
        self.senders.remove(&id);
        if let Some(channel) = self.ports.remove(&id).and_then(|port| port.channel) {
            self.channels.remove(&channel);
        }
    }

    pub fn ended(&self, id: u64) -> Option<End> {
        if self.ports.get(&id).is_none_or(|port| port.over) {
            return Some(End::Over);
        }
        if self.closed {
            return Some(End::Closed);
        }
        self.failure.clone().map(End::Failed)
    }

    pub fn fail_pending(&mut self, error: &ServerError) {
        for (_, call) in self.pending.drain() {
            let _ = call.reply.send(Err(error.clone()));
        }
    }

    pub fn wake_streams(&self) {
        for stream in self.streams.values() {
            stream.push(Item::Wake);
        }
    }

    pub fn link_up(&mut self, child: Child, hello: Value) -> u64 {
        self.epoch += 1;
        self.link = Some(child);
        self.hello = hello;
        for stream in self.streams.values() {
            stream.push(Item::LinkUp);
        }
        self.epoch
    }

    pub fn link_down(&mut self) -> Option<Child> {
        let child = self.link.take();
        self.fail_pending(&ServerError::Disconnected);
        self.channels.clear();
        self.early.clear();
        self.reclaim_input(None);
        self.outbox.clear();
        for port in self.ports.values_mut() {
            port.channel = None;
        }
        for stream in self.streams.values() {
            stream.push(Item::LinkDown);
        }
        child
    }

    pub fn receive(&mut self, frame: Frame) {
        let epoch = self.epoch;
        if let Some(stream) = self.channels.get(&frame.channel).cloned() {
            if frame.kind == Kind::Close as u8 {
                self.unbind(frame.channel);
            }
            stream.push(Item::Frame { frame, epoch });
        } else if self.opens_channel() && self.early.len() < EARLY_FRAMES {
            self.early.push(frame);
        }
    }

    pub fn reply(&mut self, message: &Value) {
        let Some(id) = message["id"].as_u64() else {
            return;
        };
        let Some(call) = self.pending.remove(&id) else {
            if let Some(channel) = channel_of(&message["result"]) {
                self.push(Frame::new(channel, Kind::Close, Vec::new()), None);
            }
            return;
        };
        let answer = match message.get("error").filter(|error| error.is_object()) {
            Some(error) => Err(crate::link::refusal(error)),
            None => {
                let result = message.get("result").cloned().unwrap_or(Value::Null);
                if let Some(on_result) = call.on_result {
                    on_result(self, &result);
                }
                Ok(result)
            }
        };
        let _ = call.reply.send(answer);
        if !self.opens_channel() {
            self.early.clear();
        }
    }

    fn opens_channel(&self) -> bool {
        self.pending.values().any(|call| call.on_result.is_some())
    }

    pub fn bind(&mut self, id: u64, result: &Value) -> Option<u32> {
        let channel = channel_of(result)?;
        let stream = self.streams.get(&id).cloned();
        let port = self.ports.get_mut(&id).filter(|port| !port.over);
        let (Some(stream), Some(port)) = (stream, port) else {
            self.push(Frame::new(channel, Kind::Close, Vec::new()), None);
            return None;
        };
        port.channel = Some(channel);
        port.epoch = self.epoch;
        let epoch = self.epoch;
        self.channels.insert(channel, stream.clone());
        for frame in std::mem::take(&mut self.early) {
            if frame.channel == channel {
                stream.push(Item::Frame { frame, epoch });
            } else {
                self.early.push(frame);
            }
        }
        Some(channel)
    }

    pub fn bind_attachment(&mut self, id: u64, result: &Value, sent: Viewer) {
        let Some(channel) = self.bind(id, result) else {
            return;
        };
        let Some(sender) = self.senders.get_mut(&id) else {
            return;
        };
        let program = result["terminal"]["pid"].as_i64();
        if program.is_some() && sender.program.is_some() && program != sender.program {
            sender.held.clear();
            sender.count_held();
        }
        sender.program = program.or(sender.program);
        sender.sent = Viewer {
            focus: None,
            ..sent
        };
        for payload in std::mem::take(&mut sender.held) {
            self.push(Frame::new(channel, Kind::Data, payload), Some(id));
        }
        self.sync_viewer(id);
    }

    fn unbind(&mut self, channel: u32) {
        if let Some(stream) = self.channels.remove(&channel)
            && let Some(port) = self.ports.get_mut(&stream.id)
        {
            port.channel = None;
            self.reclaim_input(Some(stream.id));
        }
    }

    // Typed input the writer has not taken goes back to its sender, in order, to follow the next bind.
    fn reclaim_input(&mut self, only: Option<u64>) {
        let owned = |frame: &Outgoing| frame.owner.filter(|id| only.is_none_or(|only| only == *id));
        for frame in self.outbox.iter().rev() {
            if let Some(id) = owned(frame)
                && frame.bytes[4] == Kind::Data as u8
                && let Some(sender) = self.senders.get_mut(&id)
            {
                sender.held.push_front(frame.bytes[HEADER..].to_vec());
            }
        }
        self.outbox.retain(|frame| owned(frame).is_none());
        for (id, sender) in &mut self.senders {
            if only.is_none_or(|only| only == *id) {
                sender.count_held();
            }
        }
    }

    pub fn detach(&mut self, id: u64) {
        let Some(port) = self.ports.get_mut(&id) else {
            return;
        };
        port.over = true;
        if let Some(channel) = port.channel.take() {
            self.channels.remove(&channel);
            self.push(Frame::new(channel, Kind::Close, Vec::new()), None);
        }
        if let Some(stream) = self.streams.get(&id) {
            stream.push(Item::Wake);
        }
    }

    pub fn enqueue_input(&mut self, id: u64, kind: Kind, payload: &[u8]) -> bool {
        let Some(port) = self.ports.get(&id).filter(|port| !port.over) else {
            return false;
        };
        let channel = port.channel;
        let Some(sender) = self.senders.get_mut(&id) else {
            return false;
        };
        let holds = kind == Kind::Data;
        if !sender.fits(payload.len()) || (channel.is_none() && !holds) {
            return false;
        }
        if payload.is_empty() {
            return true;
        }
        sender.count(payload.len());
        match channel {
            Some(channel) => self.push(Frame::new(channel, kind, payload.to_vec()), Some(id)),
            None => sender.held.push_back(payload.to_vec()),
        }
        true
    }

    pub fn sync_viewer(&mut self, id: u64) {
        let channel = self.ports.get(&id).filter(|port| !port.over);
        let Some(channel) = channel.and_then(|port| port.channel) else {
            return;
        };
        let Some(sender) = self.senders.get_mut(&id) else {
            return;
        };
        let wanted = sender.wanted.clone();
        let mut frames = Vec::new();
        if wanted.grid != sender.sent.grid {
            frames.push(Frame::resize(channel, wanted.grid));
        }
        if let Some(display) = wanted
            .display
            .as_ref()
            .filter(|_| wanted.display != sender.sent.display)
        {
            let facts = display.json().to_string().into_bytes();
            frames.push(Frame::new(channel, Kind::Facts, facts));
        }
        if wanted.shown != sender.sent.shown {
            frames.push(Frame::new(channel, Kind::Shown, vec![wanted.shown.into()]));
        }
        if let Some(focus) = wanted.focus.filter(|_| wanted.focus != sender.sent.focus) {
            frames.push(Frame::new(channel, Kind::Focus, vec![focus.into()]));
        }
        for frame in frames {
            if !sender.fits(frame.payload.len()) {
                break;
            }
            sender.count(frame.payload.len());
            match Kind::of(frame.kind) {
                Some(Kind::Resize) => sender.sent.grid = wanted.grid,
                Some(Kind::Facts) => sender.sent.display = wanted.display.clone(),
                Some(Kind::Shown) => sender.sent.shown = wanted.shown,
                _ => sender.sent.focus = wanted.focus,
            }
            if let Ok(bytes) = frame.encode() {
                self.outbox.push_back(Outgoing {
                    bytes,
                    owner: Some(id),
                });
            }
        }
    }

    pub fn written(&mut self, id: u64, bytes: usize) {
        if let Some(sender) = self.senders.get_mut(&id) {
            sender.queued_bytes = sender.queued_bytes.saturating_sub(bytes);
            sender.queued_frames = sender.queued_frames.saturating_sub(1);
            if sender.wanted != sender.sent {
                self.sync_viewer(id);
            }
        }
    }

    pub fn credit(&mut self, id: u64, channel: u32, epoch: u64, bytes: usize) {
        let bound = self
            .ports
            .get(&id)
            .is_some_and(|port| !port.over && port.channel == Some(channel) && port.epoch == epoch);
        if bound {
            self.push(Frame::credit(channel, bytes), None);
        }
    }
}
