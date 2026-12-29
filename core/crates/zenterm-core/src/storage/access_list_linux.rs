//! The extended attributes Linux decides access by: POSIX lists, NFS lists and security labels.

use std::collections::BTreeMap;
use std::ffi::{CStr, CString, c_void};
use std::fs::File;
use std::io;
use std::os::fd::AsRawFd;

use crate::storage::folder::checked;

const ACCESS_NAMESPACES: [&[u8]; 2] = [b"system.", b"security."];

#[derive(Debug, Default, PartialEq, Eq)]
pub(super) struct AccessList(BTreeMap<CString, Vec<u8>>);

impl AccessList {
    pub(super) fn of(file: &File) -> io::Result<Self> {
        let names = match names(file) {
            Err(error) if error.raw_os_error() == Some(libc::EOPNOTSUPP) => Vec::new(),
            found => found?,
        };
        names
            .into_iter()
            .filter(|name| {
                ACCESS_NAMESPACES
                    .iter()
                    .any(|namespace| name.to_bytes().starts_with(namespace))
            })
            .map(|name| value(file, &name).map(|value| (name, value)))
            .collect::<io::Result<_>>()
            .map(Self)
    }

    pub(super) fn apply(&self, file: &File) -> io::Result<()> {
        let found = Self::of(file)?;
        for name in found.0.keys().filter(|name| !self.0.contains_key(*name)) {
            checked(|| unsafe { libc::fremovexattr(file.as_raw_fd(), name.as_ptr()) })?;
        }
        for (name, value) in &self.0 {
            if found.0.get(name) != Some(value) {
                let bytes = value.as_ptr().cast::<c_void>();
                checked(|| unsafe {
                    libc::fsetxattr(file.as_raw_fd(), name.as_ptr(), bytes, value.len(), 0)
                })?;
            }
        }
        Ok(())
    }
}

fn names(file: &File) -> io::Result<Vec<CString>> {
    let list =
        sized(|buffer, size| unsafe { libc::flistxattr(file.as_raw_fd(), buffer.cast(), size) })?;
    Ok(list
        .split_inclusive(|byte| *byte == 0)
        .filter_map(|name| CStr::from_bytes_with_nul(name).ok())
        .map(CStr::to_owned)
        .collect())
}

fn value(file: &File, name: &CStr) -> io::Result<Vec<u8>> {
    sized(|buffer, size| unsafe { libc::fgetxattr(file.as_raw_fd(), name.as_ptr(), buffer, size) })
}

fn sized(read: impl Fn(*mut c_void, usize) -> isize) -> io::Result<Vec<u8>> {
    let length = |answer: isize| usize::try_from(answer).map_err(|_| io::Error::last_os_error());
    let mut buffer = vec![0u8; length(read(std::ptr::null_mut(), 0))?];
    if !buffer.is_empty() {
        let filled = length(read(buffer.as_mut_ptr().cast(), buffer.len()))?;
        buffer.truncate(filled);
    }
    Ok(buffer)
}
