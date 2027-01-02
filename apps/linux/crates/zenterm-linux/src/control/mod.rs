// The control socket `zen` drives the app through, answered by commands that run on the GTK thread.

pub mod closing;
pub mod floats;
pub mod handler;
pub mod ops;
mod page_reads;
mod pages;
pub mod scene;
pub mod socket;
#[cfg(test)]
mod tests;

use handler::{Handler, Main, Server};
use scene::Scene;
use std::cell::RefCell;
use std::io::{BufRead, BufReader, ErrorKind, Read, Write};
use std::os::fd::AsRawFd;
use std::os::unix::net::{UnixListener, UnixStream};
use std::rc::Rc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, mpsc};
use std::thread;
use std::time::Duration;
use zenterm_core::control::{ControlError, ControlErrorCode, ControlWire};

const IDLE: Duration = Duration::from_secs(30);
const ACCEPT_RETRY: Duration = Duration::from_millis(100);

/// What the GTK thread lends a control command: the shell as a scene, with its changes applied afterward.
pub trait Stage {
    fn enter(&self, work: &mut dyn FnMut(&mut Scene));
}

thread_local! {
    static STAGE: RefCell<Option<Rc<dyn Stage>>> = RefCell::default();
}

/// Makes `stage` the one control commands run on. Call on the GTK thread.
pub fn set_stage(stage: Option<Rc<dyn Stage>>) {
    STAGE.with_borrow_mut(|slot| *slot = stage);
}

/// Runs work on the GTK main loop.
#[derive(Clone, Copy, Default)]
pub struct GtkMain;

impl Main for GtkMain {
    fn call<R: Send + 'static>(
        &self,
        work: Box<dyn FnOnce(&mut Scene) -> R + Send>,
    ) -> Result<R, ControlError> {
        let (tx, rx) = mpsc::channel();
        let abandoned = Arc::new(AtomicBool::new(false));
        let gave_up = abandoned.clone();
        gtk4::glib::MainContext::default().invoke(move || {
            let stage = STAGE.with_borrow(Clone::clone);
            let Some(stage) = stage.filter(|_| !gave_up.load(Ordering::SeqCst)) else {
                return;
            };
            let mut work = Some(work);
            stage.enter(&mut |scene| {
                if let Some(work) = work.take() {
                    let _ = tx.send(work(scene));
                }
            });
        });
        rx.recv_timeout(Duration::from_secs(ControlWire::LONGEST_REPLY_WAIT as u64))
            .map_err(|_| {
                abandoned.store(true, Ordering::SeqCst);
                ControlError::new(ControlErrorCode::Failed, "The window did not answer.")
            })
    }
}

/// Answers connections on `listener` until `close`, each on a thread of its own.
pub struct Listener {
    listener: Arc<UnixListener>,
    closing: Arc<AtomicBool>,
    thread: Option<thread::JoinHandle<()>>,
}

impl Listener {
    pub fn start<S: Server + 'static, M: Main + 'static>(
        listener: UnixListener,
        handler: Arc<Handler<S, M>>,
        uid: u32,
    ) -> Self {
        let listener = Arc::new(listener);
        let closing = Arc::new(AtomicBool::new(false));
        let accepting = listener.clone();
        let closed = closing.clone();
        let thread = thread::Builder::new()
            .name("zen-control".to_string())
            .spawn(move || {
                for stream in accepting.incoming() {
                    if closed.load(Ordering::SeqCst) {
                        break;
                    }
                    let stream = match stream {
                        Ok(stream) => stream,
                        Err(e) => {
                            eprintln!("control socket: {e}");
                            thread::sleep(ACCEPT_RETRY);
                            continue;
                        }
                    };
                    if socket::peer_uid(&stream) != Some(uid) {
                        continue;
                    }
                    let handler = handler.clone();
                    let _ = thread::Builder::new()
                        .name("zen-control-conn".to_string())
                        .spawn(move || serve(stream, &handler));
                }
            })
            .expect("spawn the control socket thread");
        Self {
            listener,
            closing,
            thread: Some(thread),
        }
    }

    /// Stops accepting and waits for the accept thread to end.
    pub fn close(&mut self) {
        self.closing.store(true, Ordering::SeqCst);
        unsafe { libc::shutdown(self.listener.as_raw_fd(), libc::SHUT_RDWR) };
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}

/// Reads one request line, `Ok(None)` at the end of the stream, and `Err` for a line past the limit.
pub fn read_line(reader: &mut impl BufRead) -> std::io::Result<Option<Vec<u8>>> {
    let mut line = vec![];
    let limit = ControlWire::MAX_LINE_LENGTH as u64 + 1;
    let read = reader.take(limit).read_until(b'\n', &mut line)?;
    if read == 0 {
        return Ok(None);
    }
    if line.last() != Some(&b'\n') && read as u64 == limit {
        return Err(std::io::Error::new(ErrorKind::InvalidData, "line too long"));
    }
    Ok(Some(line))
}

thread_local! {
    static CALLER: std::cell::Cell<Option<std::os::fd::RawFd>> = const { std::cell::Cell::new(None) };
}

/// Whether the caller this connection thread answers has closed its end, not only its writing half, as a long wait
/// asks between checks.
pub fn hung_up() -> bool {
    let Some(fd) = CALLER.get() else {
        return false;
    };
    let mut asked = libc::pollfd {
        fd,
        events: 0,
        revents: 0,
    };
    let ready = unsafe { libc::poll(&mut asked, 1, 0) };
    ready > 0 && asked.revents & (libc::POLLHUP | libc::POLLERR) != 0
}

fn serve<S: Server, M: Main>(stream: UnixStream, handler: &Handler<S, M>) {
    CALLER.set(Some(stream.as_raw_fd()));
    let _ = stream.set_read_timeout(Some(IDLE));
    let Ok(mut out) = stream.try_clone() else {
        return;
    };
    let mut reader = BufReader::new(stream);
    loop {
        match read_line(&mut reader) {
            Ok(Some(line)) if line.iter().all(u8::is_ascii_whitespace) => continue,
            Ok(Some(line)) => {
                if out.write_all(&handler.respond(&line)).is_err() {
                    return;
                }
            }
            Ok(None) => return,
            Err(e) if e.kind() == ErrorKind::InvalidData => {
                let error = ControlError::new(
                    ControlErrorCode::BadRequest,
                    "The request is longer than 64 KiB.",
                );
                let _ = out.write_all(&error.response_line(None).unwrap_or_default());
                return;
            }
            Err(_) => return,
        }
    }
}
