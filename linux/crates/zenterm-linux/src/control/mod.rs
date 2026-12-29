// The control socket `zen` drives the app through, answered by commands that run on the GTK thread.

pub mod handler;
pub mod ops;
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
use std::sync::{Arc, mpsc};
use std::thread;
use std::time::Duration;
use zenterm_core::control::{ControlError, ControlErrorCode, ControlWire};

const IDLE: Duration = Duration::from_secs(30);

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
        gtk4::glib::MainContext::default().invoke(move || {
            let stage = STAGE.with_borrow(Clone::clone);
            let Some(stage) = stage else {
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
            .map_err(|_| ControlError::new(ControlErrorCode::Failed, "The window did not answer."))
    }
}

/// Answers connections on `listener` until `close`, each on a thread of its own.
pub struct Listener {
    fd: i32,
    thread: Option<thread::JoinHandle<()>>,
}

impl Listener {
    pub fn start<S: Server + 'static, M: Main + 'static>(
        listener: UnixListener,
        handler: Arc<Handler<S, M>>,
        uid: u32,
    ) -> Self {
        let fd = listener.as_raw_fd();
        let thread = thread::Builder::new()
            .name("zen-control".to_string())
            .spawn(move || {
                for stream in listener.incoming() {
                    let Ok(stream) = stream else { break };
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
            fd,
            thread: Some(thread),
        }
    }

    /// Stops accepting and waits for the accept thread to end.
    pub fn close(&mut self) {
        unsafe { libc::shutdown(self.fd, libc::SHUT_RDWR) };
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

fn serve<S: Server, M: Main>(stream: UnixStream, handler: &Handler<S, M>) {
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
