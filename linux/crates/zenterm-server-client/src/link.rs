use crate::ServerError;
use crate::frame::hello_line;
use serde_json::{Value, json};
use std::io::{Read, Write};
use std::os::fd::AsRawFd;
use std::process::{Child, ChildStdin, ChildStdout, Command, Stdio};
use std::time::{Duration, Instant};

pub(crate) const GENERATION: u32 = 1;

pub(crate) type Launch = dyn Fn() -> Command + Send + Sync;

// One `zenterm-server connect` child past its plain hello, in framed mode.
pub(crate) struct Link {
    pub child: Child,
    pub stdin: ChildStdin,
    pub stdout: ChildStdout,
    pub hello: Value,
    pub buffered: Vec<u8>,
}

pub(crate) fn open(launch: &Launch, timeout: Duration) -> Result<Link, ServerError> {
    let mut child = launch()
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::inherit())
        .spawn()
        .map_err(|error| ServerError::LaunchFailed(error.to_string()))?;
    let mut stdin = child.stdin.take().expect("piped stdin");
    let mut stdout = child.stdout.take().expect("piped stdout");
    match greet(&mut stdin, &mut stdout, timeout) {
        Ok((hello, buffered)) => Ok(Link {
            child,
            stdin,
            stdout,
            hello,
            buffered,
        }),
        Err(error) => {
            drop(stdin);
            let _ = child.kill();
            let _ = child.wait();
            Err(error)
        }
    }
}

fn greet(
    stdin: &mut ChildStdin,
    stdout: &mut ChildStdout,
    timeout: Duration,
) -> Result<(Value, Vec<u8>), ServerError> {
    let request = json!({
        "jsonrpc": "2.0", "id": 0, "method": "hello",
        "params": {"framed": true, "generation": GENERATION, "quiet_loss": true},
    });
    let exited = || ServerError::LaunchFailed("connect exited before hello".to_string());
    stdin
        .write_all(format!("{request}\n").as_bytes())
        .map_err(|_| exited())?;
    let deadline = Instant::now() + timeout;
    let mut buffer = Vec::new();
    let mut chunk = [0u8; 4096];
    loop {
        if let Some(length) = hello_line(&buffer)? {
            let hello = hello_result(&buffer[..length], GENERATION)?;
            return Ok((hello, buffer.split_off(length + 1)));
        }
        if !readable(stdout, deadline) {
            return Err(ServerError::LaunchFailed(format!(
                "no hello within {} seconds",
                timeout.as_secs()
            )));
        }
        match stdout.read(&mut chunk) {
            Ok(0) => return Err(exited()),
            Ok(count) => buffer.extend(&chunk[..count]),
            Err(error) if error.kind() == std::io::ErrorKind::Interrupted => {}
            Err(_) => return Err(exited()),
        }
    }
}

fn readable(stdout: &ChildStdout, deadline: Instant) -> bool {
    loop {
        let left = deadline.saturating_duration_since(Instant::now());
        let mut poll = libc::pollfd {
            fd: stdout.as_raw_fd(),
            events: libc::POLLIN,
            revents: 0,
        };
        let millis = left.as_millis().min(i32::MAX as u128) as i32;
        let ready = unsafe { libc::poll(&mut poll, 1, millis) };
        if ready > 0 {
            return true;
        }
        if ready == 0 || std::io::Error::last_os_error().kind() != std::io::ErrorKind::Interrupted {
            return false;
        }
    }
}

pub(crate) fn refusal(error: &Value) -> ServerError {
    let data = &error["data"];
    ServerError::Refused {
        kind: data["kind"].as_str().unwrap_or("unknown").to_string(),
        message: error["message"].as_str().unwrap_or_default().to_string(),
        removed: data["removed"].as_bool().unwrap_or(false),
    }
}

pub(crate) fn hello_result(line: &[u8], generation: u32) -> Result<Value, ServerError> {
    let malformed = || ServerError::MalformedReply(String::from_utf8_lossy(line).into_owned());
    let reply: Value = serde_json::from_slice(line).map_err(|_| malformed())?;
    if reply["jsonrpc"] != "2.0" || reply["id"] != 0 {
        return Err(malformed());
    }
    if let Some(error) = reply.get("error").filter(|error| error.is_object()) {
        let refused = refusal(error);
        let ServerError::Refused { kind, .. } = &refused else {
            return Err(refused);
        };
        if kind != "unsupported_generation" {
            return Err(refused);
        }
        let server = error["data"]["hint"]
            .as_str()
            .and_then(|hint| hint.split(' ').next_back())
            .and_then(|last| last.parse().ok());
        return Err(ServerError::UnsupportedGeneration {
            client: generation,
            server,
        });
    }
    let result = reply.get("result").filter(|result| result.is_object());
    let result = result.ok_or_else(malformed)?;
    let theirs = result["generation"]
        .as_u64()
        .and_then(|theirs| u32::try_from(theirs).ok());
    if theirs != Some(generation) {
        return Err(ServerError::UnsupportedGeneration {
            client: generation,
            server: theirs,
        });
    }
    if result["framed"] != true {
        return Err(ServerError::MalformedReply(
            "hello did not switch to framed mode".to_string(),
        ));
    }
    Ok(result.clone())
}
