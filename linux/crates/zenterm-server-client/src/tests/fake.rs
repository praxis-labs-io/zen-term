use crate::frame::{Frame, Kind};
use crate::link::Launch;
use crate::{AttachRequest, AttachmentEvent, Grid, ServerClient, TerminalAttachment};
use serde_json::{Value, json};
use std::io::{ErrorKind, Read, Write};
use std::os::fd::AsRawFd;
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::PathBuf;
use std::process::Command;
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::mpsc::{self, Receiver};
use std::thread;
use std::time::Duration;

pub const SOCKET: &str = "ZT_SYNTHETIC_SOCKET";
pub const PATIENCE: Duration = Duration::from_secs(20);
const RELAY: &str = r#"exec "$0" --exact tests::synthetic_child --nocapture 3<&0 4>&1 >/dev/null"#;

static NEXT: AtomicU32 = AtomicU32::new(0);

// The test's end of the synthetic child: it plays zen-server one frame at a time.
pub struct Fake {
    listener: UnixListener,
    path: PathBuf,
    link: Option<UnixStream>,
    buffer: Vec<u8>,
}

impl Drop for Fake {
    fn drop(&mut self) {
        let _ = std::fs::remove_file(&self.path);
    }
}

impl Fake {
    pub fn new() -> Self {
        let name = format!(
            "zt-fake-{}-{}.sock",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        );
        let path = std::env::temp_dir().join(name);
        let listener = UnixListener::bind(&path).unwrap();
        Self {
            listener,
            path,
            link: None,
            buffer: Vec::new(),
        }
    }

    pub fn launch(&self) -> Box<Launch> {
        let exe = std::env::current_exe().unwrap();
        let path = self.path.clone();
        Box::new(move || {
            let mut command = Command::new("/bin/sh");
            command.args(["-c", RELAY]).arg(&exe).env(SOCKET, &path);
            command
        })
    }

    pub fn accept(&mut self) {
        let mut poll = libc::pollfd {
            fd: self.listener.as_raw_fd(),
            events: libc::POLLIN,
            revents: 0,
        };
        let ready = loop {
            let ready = unsafe { libc::poll(&mut poll, 1, PATIENCE.as_millis() as i32) };
            if ready >= 0 || std::io::Error::last_os_error().kind() != ErrorKind::Interrupted {
                break ready;
            }
        };
        assert_eq!(ready, 1, "no synthetic child connected");
        let (link, _) = self.listener.accept().unwrap();
        link.set_read_timeout(Some(PATIENCE)).unwrap();
        self.link = Some(link);
        self.buffer.clear();
    }

    fn fill(&mut self) -> usize {
        let mut chunk = [0u8; 65536];
        let count = loop {
            match self.link.as_mut().unwrap().read(&mut chunk) {
                Err(error) if error.kind() == ErrorKind::Interrupted => {}
                read => break read.unwrap(),
            }
        };
        self.buffer.extend(&chunk[..count]);
        count
    }

    pub fn hello_request(&mut self) -> Value {
        self.accept();
        loop {
            if let Some(end) = self.buffer.iter().position(|&byte| byte == b'\n') {
                let line: Vec<u8> = self.buffer.drain(..=end).collect();
                return serde_json::from_slice(&line).unwrap();
            }
            assert_ne!(self.fill(), 0, "the client closed before hello");
        }
    }

    pub fn raw(&mut self, bytes: &[u8]) {
        self.link.as_mut().unwrap().write_all(bytes).unwrap();
    }

    pub fn greet(&mut self) {
        let hello = self.hello_request();
        assert_eq!(hello["method"], "hello");
        assert_eq!(
            hello["params"],
            json!({"framed": true, "generation": 1, "quiet_loss": true})
        );
        let reply = json!({"jsonrpc": "2.0", "id": 0, "result": {
            "framed": true, "generation": 1, "version": "fake", "core": {"id": "core", "name": "fake"},
        }});
        self.raw(format!("{reply}\n").as_bytes());
    }

    pub fn frame(&mut self) -> Frame {
        loop {
            if let Some((frame, length)) = Frame::decode(&self.buffer).unwrap() {
                self.buffer.drain(..length);
                return frame;
            }
            assert_ne!(self.fill(), 0, "the client closed in place of a frame");
        }
    }

    pub fn send(&mut self, channel: u32, kind: Kind, payload: &[u8]) {
        let bytes = Frame::new(channel, kind, payload.to_vec())
            .encode()
            .unwrap();
        self.raw(&bytes);
    }

    pub fn request(&mut self, method: &str) -> (u64, Value) {
        let frame = self.frame();
        assert_eq!((frame.channel, frame.kind), (0, Kind::Data as u8));
        let request: Value = serde_json::from_slice(&frame.payload).unwrap();
        assert_eq!(request["jsonrpc"], "2.0");
        assert_eq!(request["method"], method);
        (request["id"].as_u64().unwrap(), request["params"].clone())
    }

    pub fn reply(&mut self, id: u64, result: Value) {
        let reply = json!({"jsonrpc": "2.0", "id": id, "result": result});
        self.send(0, Kind::Data, reply.to_string().as_bytes());
    }

    pub fn refuse(&mut self, id: u64, kind: &str, message: &str, removed: bool) {
        let error =
            json!({"code": -32000, "message": message, "data": {"kind": kind, "removed": removed}});
        let reply = json!({"jsonrpc": "2.0", "id": id, "error": error});
        self.send(0, Kind::Data, reply.to_string().as_bytes());
    }

    pub fn expect_close(&mut self) {
        assert_eq!(self.fill(), 0, "the client sent more in place of closing");
        assert!(self.buffer.is_empty());
    }

    pub fn drop_link(&mut self) {
        self.link = None;
    }
}

pub fn connected() -> (ServerClient, Fake) {
    let mut fake = Fake::new();
    let launch = fake.launch();
    let client = thread::scope(|scope| {
        let client = scope.spawn(|| ServerClient::start(launch, vec![Duration::ZERO]));
        fake.greet();
        client.join().unwrap()
    });
    (client.unwrap(), fake)
}

pub fn child_pid(client: &ServerClient) -> u32 {
    client.shared.lock().link.as_ref().unwrap().id()
}

pub fn finish(client: ServerClient, mut fake: Fake) {
    let pid = child_pid(&client);
    client.close();
    fake.expect_close();
    fake.drop_link();
    assert!(client.wait_closed(PATIENCE));
    assert!(!PathBuf::from(format!("/proc/{pid}")).exists());
}

pub fn grid(columns: u16, rows: u16) -> Grid {
    Grid { columns, rows }
}

pub fn view(address: &str) -> AttachRequest {
    AttachRequest {
        address: address.to_string(),
        grid: grid(80, 24),
        display: None,
        shown: true,
    }
}

pub struct Events(pub Receiver<AttachmentEvent>);

impl Events {
    pub fn next(&self) -> AttachmentEvent {
        self.0.recv_timeout(PATIENCE).unwrap()
    }
}

pub fn watch(client: &ServerClient, request: AttachRequest) -> (TerminalAttachment, Events) {
    let (events, received) = mpsc::channel();
    let attachment = client.attach(request, move |event| {
        let _ = events.send(event);
    });
    (attachment, Events(received))
}

pub fn attached(
    client: &ServerClient,
    fake: &mut Fake,
    channel: u32,
) -> (TerminalAttachment, Events) {
    let (attachment, events) = watch(client, view("t7"));
    let (id, _) = fake.request("terminal.attach");
    fake.reply(id, json!({"channel": channel, "terminal": {"pid": 100}}));
    assert_eq!(events.next(), AttachmentEvent::Bound);
    (attachment, events)
}
