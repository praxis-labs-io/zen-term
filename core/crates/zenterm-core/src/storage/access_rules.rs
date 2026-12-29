//! Who may use a file, read from one file and put on the file that replaces it.

use std::fs::{File, Permissions};
use std::io;
use std::os::unix::fs::{MetadataExt, PermissionsExt, fchown};

#[cfg_attr(target_os = "macos", path = "access_list_macos.rs")]
#[cfg_attr(target_os = "linux", path = "access_list_linux.rs")]
mod access_list;

use access_list::AccessList;

const MODE_BITS: u32 = 0o7777;

#[derive(Debug, PartialEq, Eq)]
pub(super) struct AccessRules {
    owner: u32,
    group: u32,
    mode: u32,
    list: AccessList,
}

impl AccessRules {
    pub(super) fn of(file: &File) -> io::Result<Self> {
        let found = file.metadata()?;
        Ok(Self {
            owner: found.uid(),
            group: found.gid(),
            mode: found.mode() & MODE_BITS,
            list: AccessList::of(file)?,
        })
    }

    // Changing the owner clears mode bits and a list on Linux rewrites the group bits, so the mode goes last.
    pub(super) fn apply(&self, file: &File) -> io::Result<()> {
        let found = file.metadata()?;
        let owner = (found.uid() != self.owner).then_some(self.owner);
        let group = (found.gid() != self.group).then_some(self.group);
        if owner.is_some() || group.is_some() {
            fchown(file, owner, group)?;
        }
        self.list.apply(file)?;
        file.set_permissions(Permissions::from_mode(self.mode))
    }

    pub(super) fn clear_list(file: &File) -> io::Result<()> {
        AccessList::default().apply(file)
    }
}
