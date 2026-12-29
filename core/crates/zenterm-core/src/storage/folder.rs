//! A folder held open, so replacing its path with a link cannot redirect what is done inside it.

use std::ffi::{CString, c_int, c_uint};
use std::fs::{File, OpenOptions};
use std::io;
use std::os::fd::{AsRawFd, FromRawFd};
use std::os::unix::fs::OpenOptionsExt;
use std::path::{Path, PathBuf};

const PRIVATE_FOLDER_MODE: libc::mode_t = 0o700;
const PRIVATE_FILE_MODE: c_uint = 0o600;
const OPEN_FOLDER: c_int = libc::O_RDONLY | libc::O_DIRECTORY | libc::O_CLOEXEC;

pub(super) struct Folder {
    handle: File,
    path: PathBuf,
}

impl Folder {
    pub(super) fn open(path: &Path) -> io::Result<Self> {
        let handle = OpenOptions::new()
            .read(true)
            .custom_flags(libc::O_DIRECTORY)
            .open(path)?;
        Ok(Self {
            handle,
            path: path.to_path_buf(),
        })
    }

    pub(super) fn path_of(&self, name: &str) -> PathBuf {
        self.path.join(name)
    }

    pub(super) fn open_folder(&self, name: &str) -> io::Result<Self> {
        self.open_folder_with(name, OPEN_FOLDER | libc::O_NOFOLLOW)
    }

    pub(super) fn open_folder_or_link(&self, name: &str) -> io::Result<Self> {
        self.open_folder_with(name, OPEN_FOLDER)
    }

    fn open_folder_with(&self, name: &str, flags: c_int) -> io::Result<Self> {
        Ok(Self {
            handle: self.open_at(name, flags)?,
            path: self.path_of(name),
        })
    }

    pub(super) fn create_folder(&self, name: &str) -> io::Result<()> {
        let name = CString::new(name)?;
        checked(|| unsafe {
            libc::mkdirat(self.handle.as_raw_fd(), name.as_ptr(), PRIVATE_FOLDER_MODE)
        })?;
        Ok(())
    }

    pub(super) fn remove_folder(&self, name: &str) -> io::Result<()> {
        self.unlink(name, libc::AT_REMOVEDIR)
    }

    // Without O_NONBLOCK, opening a named pipe waits for a writer.
    pub(super) fn open_file(&self, name: &str) -> io::Result<File> {
        self.open_at(
            name,
            libc::O_RDONLY | libc::O_NOFOLLOW | libc::O_NONBLOCK | libc::O_CLOEXEC,
        )
    }

    pub(super) fn create_file(&self, name: &str) -> io::Result<File> {
        self.open_at(
            name,
            libc::O_WRONLY | libc::O_CREAT | libc::O_EXCL | libc::O_NOFOLLOW | libc::O_CLOEXEC,
        )
    }

    pub(super) fn remove_file(&self, name: &str) -> io::Result<()> {
        self.unlink(name, 0)
    }

    pub(super) fn rename_file(&self, from: &str, to: &str) -> io::Result<()> {
        let folder = self.handle.as_raw_fd();
        let (from, to) = (CString::new(from)?, CString::new(to)?);
        checked(|| unsafe { libc::renameat(folder, from.as_ptr(), folder, to.as_ptr()) })?;
        Ok(())
    }

    pub(super) fn sync(&self) -> io::Result<()> {
        self.handle.sync_all()
    }

    fn open_at(&self, name: &str, flags: c_int) -> io::Result<File> {
        let name = CString::new(name)?;
        let opened = checked(|| unsafe {
            libc::openat(
                self.handle.as_raw_fd(),
                name.as_ptr(),
                flags,
                PRIVATE_FILE_MODE,
            )
        })?;
        Ok(unsafe { File::from_raw_fd(opened) })
    }

    fn unlink(&self, name: &str, flags: c_int) -> io::Result<()> {
        let name = CString::new(name)?;
        checked(|| unsafe { libc::unlinkat(self.handle.as_raw_fd(), name.as_ptr(), flags) })?;
        Ok(())
    }
}

pub(super) fn checked(call: impl Fn() -> c_int) -> io::Result<c_int> {
    loop {
        let answer = call();
        if answer != -1 {
            return Ok(answer);
        }
        let error = io::Error::last_os_error();
        if error.kind() != io::ErrorKind::Interrupted {
            return Err(error);
        }
    }
}
