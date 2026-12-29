mod fake;
mod pure;
mod wire;

use std::fs::File;
use std::io::{Read, Write};
use std::net::Shutdown;
use std::os::fd::FromRawFd;
use std::os::unix::net::UnixStream;

// `std::io::copy` splices, and a splice blocked on the socket holds the pipe's lock against the client's read.
fn relay(mut from: impl Read, mut to: impl Write) {
    let mut chunk = [0u8; 65536];
    while let Ok(count @ 1..) = from.read(&mut chunk) {
        if to.write_all(&chunk[..count]).is_err() {
            return;
        }
    }
}

// The process the client runs in place of `zenterm-server connect`: it relays its inherited pipes, passed as
// descriptors 3 and 4 because the test runner prints on 1, to the test's socket.
#[test]
fn synthetic_child() {
    let Some(socket) = std::env::var_os(fake::SOCKET) else {
        return;
    };
    let from_server = UnixStream::connect(socket).unwrap();
    let to_server = from_server.try_clone().unwrap();
    let from_client = unsafe { File::from_raw_fd(3) };
    let to_client = unsafe { File::from_raw_fd(4) };
    std::thread::spawn(move || {
        relay(from_client, &to_server);
        let _ = to_server.shutdown(Shutdown::Write);
    });
    relay(from_server, to_client);
    std::process::exit(0);
}
