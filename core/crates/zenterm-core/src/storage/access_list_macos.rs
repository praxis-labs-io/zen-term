//! A file's macOS access control list, in the system's own external form.

use std::ffi::{c_int, c_uint, c_void};
use std::fs::File;
use std::io;
use std::os::fd::AsRawFd;
use std::ptr::{self, NonNull};

const ACL_TYPE_EXTENDED: c_uint = 0x100;
const ACL_FIRST_ENTRY: c_int = 0;

// The libc crate does not declare these. They come from <sys/acl.h>.
unsafe extern "C" {
    fn acl_init(count: c_int) -> *mut c_void;
    fn acl_free(object: *mut c_void) -> c_int;
    fn acl_get_fd_np(fd: c_int, kind: c_uint) -> *mut c_void;
    fn acl_set_fd_np(fd: c_int, list: *mut c_void, kind: c_uint) -> c_int;
    fn acl_get_entry(list: *mut c_void, which: c_int, entry: *mut *mut c_void) -> c_int;
    fn acl_size(list: *mut c_void) -> isize;
    fn acl_copy_ext_native(buffer: *mut c_void, list: *mut c_void, size: isize) -> isize;
    fn acl_copy_int_native(buffer: *const c_void) -> *mut c_void;
}

#[derive(Debug, Default, PartialEq, Eq)]
pub(super) struct AccessList(Vec<u8>);

impl AccessList {
    pub(super) fn of(file: &File) -> io::Result<Self> {
        match OpenList::adopt(unsafe { acl_get_fd_np(file.as_raw_fd(), ACL_TYPE_EXTENDED) }) {
            Ok(list) if list.is_empty() => Ok(Self::default()),
            Ok(list) => list.external_form().map(Self),
            Err(error) if means_no_list(&error) => Ok(Self::default()),
            Err(error) => Err(error),
        }
    }

    pub(super) fn apply(&self, file: &File) -> io::Result<()> {
        if Self::of(file)? == *self {
            return Ok(());
        }
        let list = OpenList::adopt(if self.0.is_empty() {
            unsafe { acl_init(0) }
        } else {
            unsafe { acl_copy_int_native(self.0.as_ptr().cast()) }
        })?;
        match unsafe { acl_set_fd_np(file.as_raw_fd(), list.0.as_ptr(), ACL_TYPE_EXTENDED) } {
            0 => Ok(()),
            _ => Err(io::Error::last_os_error()),
        }
    }
}

fn means_no_list(error: &io::Error) -> bool {
    matches!(
        error.raw_os_error(),
        Some(libc::ENOENT | libc::ENOTSUP | libc::EOPNOTSUPP)
    )
}

struct OpenList(NonNull<c_void>);

impl OpenList {
    fn adopt(list: *mut c_void) -> io::Result<Self> {
        NonNull::new(list)
            .map(Self)
            .ok_or_else(io::Error::last_os_error)
    }

    fn is_empty(&self) -> bool {
        let mut entry = ptr::null_mut();
        unsafe { acl_get_entry(self.0.as_ptr(), ACL_FIRST_ENTRY, &mut entry) != 0 }
    }

    fn external_form(&self) -> io::Result<Vec<u8>> {
        let size = unsafe { acl_size(self.0.as_ptr()) };
        let mut form = vec![0; usize::try_from(size).map_err(|_| io::Error::last_os_error())?];
        let copied =
            unsafe { acl_copy_ext_native(form.as_mut_ptr().cast(), self.0.as_ptr(), size) };
        form.truncate(usize::try_from(copied).map_err(|_| io::Error::last_os_error())?);
        Ok(form)
    }
}

impl Drop for OpenList {
    fn drop(&mut self) {
        unsafe { acl_free(self.0.as_ptr()) };
    }
}
