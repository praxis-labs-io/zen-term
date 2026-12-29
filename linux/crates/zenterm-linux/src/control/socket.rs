use std::fs::{self, DirBuilder, Permissions};
use std::io::{self, ErrorKind};
use std::os::unix::fs::{DirBuilderExt, FileTypeExt, MetadataExt, PermissionsExt};
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::{Path, PathBuf};
use zenterm_core::xdg::XdgPaths;

/// Where the app listens: `path`, or the flavor's socket in the runtime folder.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum SocketChoice {
    Path(PathBuf),
    Flavor(String),
}

/// A bound control socket, unlinked when dropped.
pub struct BoundSocket {
    pub listener: UnixListener,
    pub path: PathBuf,
}

impl Drop for BoundSocket {
    fn drop(&mut self) {
        if fs::symlink_metadata(&self.path).is_ok_and(|m| m.file_type().is_socket()) {
            let _ = fs::remove_file(&self.path);
        }
    }
}

/// The flavor a run without `--socket` listens on: `app`, or `session-<name>` for a named server session.
pub fn flavor(session: Option<&str>) -> String {
    match session {
        None => "app".to_string(),
        Some(name) => {
            let safe: String = name
                .chars()
                .map(|c| {
                    if c.is_ascii_alphanumeric() || c == '-' || c == '_' {
                        c
                    } else {
                        '_'
                    }
                })
                .collect();
            format!("session-{safe}")
        }
    }
}

/// Makes `folder` with mode 0700 when missing, and refuses one another user owns or others can enter.
pub fn private_folder(folder: &Path, uid: u32) -> io::Result<()> {
    match DirBuilder::new().recursive(true).mode(0o700).create(folder) {
        Ok(()) => (),
        Err(e) if e.kind() == ErrorKind::AlreadyExists => (),
        Err(e) => return Err(e),
    }
    let meta = fs::symlink_metadata(folder)?;
    if !meta.is_dir() {
        return Err(io::Error::other(format!(
            "{} is not a folder",
            folder.display()
        )));
    }
    if meta.uid() != uid {
        return Err(io::Error::other(format!(
            "{} belongs to another user",
            folder.display()
        )));
    }
    if meta.mode() & 0o077 != 0 {
        fs::set_permissions(folder, Permissions::from_mode(0o700))?;
    }
    Ok(())
}

/// Binds `path`, replacing a socket file nothing answers on. A live socket there is `AddrInUse`.
pub fn bind(path: &Path) -> io::Result<BoundSocket> {
    match fs::symlink_metadata(path) {
        Ok(meta) if meta.file_type().is_socket() => {
            if UnixStream::connect(path).is_ok() {
                return Err(io::Error::new(
                    ErrorKind::AddrInUse,
                    format!("{} already answers", path.display()),
                ));
            }
            fs::remove_file(path)?;
        }
        Ok(_) => {
            return Err(io::Error::new(
                ErrorKind::AlreadyExists,
                format!("{} is not a socket", path.display()),
            ));
        }
        Err(e) if e.kind() == ErrorKind::NotFound => (),
        Err(e) => return Err(e),
    }
    let listener = UnixListener::bind(path)?;
    fs::set_permissions(path, Permissions::from_mode(0o600))?;
    Ok(BoundSocket {
        listener,
        path: path.to_path_buf(),
    })
}

/// Binds the chosen socket. A flavor another instance already answers on falls back to `control.<pid>.sock`.
pub fn listen(
    choice: &SocketChoice,
    paths: &XdgPaths,
    uid: u32,
    pid: u32,
) -> io::Result<BoundSocket> {
    match choice {
        SocketChoice::Path(path) => {
            if let Some(folder) = path.parent().filter(|f| !f.as_os_str().is_empty()) {
                DirBuilder::new()
                    .recursive(true)
                    .mode(0o700)
                    .create(folder)?;
            }
            bind(path)
        }
        SocketChoice::Flavor(flavor) => {
            private_folder(&paths.runtime, uid)?;
            match bind(&paths.control_socket(flavor)) {
                Err(e) if e.kind() == ErrorKind::AddrInUse => {
                    bind(&paths.control_socket(&pid.to_string()))
                }
                result => result,
            }
        }
    }
}

/// The uid of the process at the other end of `stream`.
pub fn peer_uid(stream: &UnixStream) -> Option<u32> {
    use std::os::fd::AsRawFd;
    let mut cred = libc::ucred {
        pid: 0,
        uid: 0,
        gid: 0,
    };
    let mut len = std::mem::size_of::<libc::ucred>() as libc::socklen_t;
    let status = unsafe {
        libc::getsockopt(
            stream.as_raw_fd(),
            libc::SOL_SOCKET,
            libc::SO_PEERCRED,
            (&mut cred as *mut libc::ucred).cast(),
            &mut len,
        )
    };
    (status == 0).then_some(cred.uid)
}

/// The uid this process runs as.
pub fn own_uid() -> u32 {
    unsafe { libc::getuid() }
}
