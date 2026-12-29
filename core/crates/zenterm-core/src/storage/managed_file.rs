//! Whole-file writes under `~/.zenterm` that keep the previous file until the new one is on disk.

use std::fs::File;
use std::io::{self, Write};
use std::path::Path;

use uuid::Uuid;

use super::access_rules::AccessRules;
use super::folder::Folder;
use super::{ZENTERM_HOME_NAME, zenterm_home};

const ACCESS_NOT_KEPT: &str =
    "its owner, permissions or access control list cannot be kept on the new contents";

/// Why a managed write failed. Only `NotConfirmed` leaves the new contents in place.
#[derive(Debug, Clone, PartialEq, Eq)]
#[cfg_attr(feature = "ffi", derive(uniffi::Error))]
pub enum ManagedFileError {
    HomeUnavailable { home: String },
    InvalidComponent { component: String },
    Blocked { path: String },
    NotWritten { path: String, reason: String },
    NotConfirmed { path: String, reason: String },
}

impl std::fmt::Display for ManagedFileError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::HomeUnavailable { home } => write!(f, "home folder {home:?} is unavailable"),
            Self::InvalidComponent { component } => {
                write!(f, "{component:?} is not a single file or folder name")
            }
            Self::Blocked { path } => {
                write!(f, "{path} is a link or not the expected kind of file")
            }
            Self::NotWritten { path, reason } => write!(f, "could not write {path}: {reason}"),
            Self::NotConfirmed { path, reason } => {
                write!(
                    f,
                    "wrote {path} but could not confirm it is on disk: {reason}"
                )
            }
        }
    }
}

impl std::error::Error for ManagedFileError {}

/// Writes `contents` to `<home>/.zenterm/<namespace>/<folders>/<name>`, whole or not at all, and returns that path.
/// Creates missing folders and files private to the user. Refuses to replace a file whose owner, permissions or access control list it cannot keep.
/// Blocks on disk, so never call it on the UI thread. `home` must be this machine's own.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn write_managed_file(
    home: String,
    namespace: String,
    folders: Vec<String>,
    name: String,
    contents: Vec<u8>,
) -> Result<String, ManagedFileError> {
    let folders: Vec<String> = std::iter::once(namespace).chain(folders).collect();
    write_through(&LocalDisk, &home, &folders, &name, &contents)
}

trait Disk {
    fn write(&self, file: &mut File, contents: &[u8]) -> io::Result<()>;
    fn sync_file(&self, file: &File) -> io::Result<()>;
    fn rename(&self, folder: &Folder, from: &str, to: &str) -> io::Result<()>;
    fn sync_folder(&self, folder: &Folder) -> io::Result<()>;
}

struct LocalDisk;

impl Disk for LocalDisk {
    fn write(&self, file: &mut File, contents: &[u8]) -> io::Result<()> {
        file.write_all(contents)
    }

    fn sync_file(&self, file: &File) -> io::Result<()> {
        file.sync_all()
    }

    fn rename(&self, folder: &Folder, from: &str, to: &str) -> io::Result<()> {
        folder.rename_file(from, to)
    }

    fn sync_folder(&self, folder: &Folder) -> io::Result<()> {
        folder.sync()
    }
}

fn write_through(
    disk: &impl Disk,
    home: &str,
    folders: &[String],
    name: &str,
    contents: &[u8],
) -> Result<String, ManagedFileError> {
    for component in folders.iter().map(String::as_str).chain([name]) {
        validate_component(component)?;
    }
    let mut folder = open_zenterm_home(disk, home)?;
    for component in folders {
        ensure_folder(disk, &folder, component)?;
        folder = folder
            .open_folder(component)
            .map_err(|error| refused(&folder.path_of(component), error))?;
    }
    replace(disk, &folder, name, contents)?;
    Ok(shown(&folder.path_of(name)))
}

fn validate_component(component: &str) -> Result<(), ManagedFileError> {
    if matches!(component, "" | "." | "..") || component.contains(['/', '\0']) {
        return Err(ManagedFileError::InvalidComponent {
            component: component.to_string(),
        });
    }
    Ok(())
}

// `~/.zenterm` itself may be a link, because a user can keep the whole store on another volume.
fn open_zenterm_home(disk: &impl Disk, home: &str) -> Result<Folder, ManagedFileError> {
    let user_home = zenterm_home(home.to_string())
        .and_then(|_| Folder::open(Path::new(home)).ok())
        .ok_or_else(|| ManagedFileError::HomeUnavailable {
            home: home.to_string(),
        })?;
    ensure_folder(disk, &user_home, ZENTERM_HOME_NAME)?;
    user_home
        .open_folder_or_link(ZENTERM_HOME_NAME)
        .map_err(|error| {
            let root = user_home.path_of(ZENTERM_HOME_NAME);
            match error.kind() {
                io::ErrorKind::NotFound => blocked(&root),
                _ => refused(&root, error),
            }
        })
}

// An existing folder is confirmed too, because the writer that created it may not have synced its parent yet.
fn ensure_folder(disk: &impl Disk, parent: &Folder, name: &str) -> Result<(), ManagedFileError> {
    let folder = parent.path_of(name);
    let created = match parent.create_folder(name) {
        Ok(()) => true,
        Err(error) if error.kind() == io::ErrorKind::AlreadyExists => false,
        Err(error) => return Err(not_written(&folder, error)),
    };
    disk.sync_folder(parent).map_err(|error| {
        if created {
            not_written(&folder, undoing(error, &folder, parent.remove_folder(name)))
        } else {
            not_written(&folder, error)
        }
    })
}

fn replace(
    disk: &impl Disk,
    folder: &Folder,
    name: &str,
    contents: &[u8],
) -> Result<(), ManagedFileError> {
    let file = folder.path_of(name);
    let rules = existing_rules(folder, name)?;
    let temporary = format!(".{}.tmp", Uuid::new_v4());
    let mut staged = folder
        .create_file(&temporary)
        .map_err(|error| not_written(&file, error))?;
    stage(disk, &mut staged, rules.as_ref(), contents)
        .and_then(|()| disk.rename(folder, &temporary, name))
        .map_err(|error| {
            let leftover = folder.path_of(&temporary);
            let reason = undoing(error, &leftover, discard(folder, &temporary, &staged));
            not_written(&file, reason)
        })?;
    disk.sync_folder(folder)
        .map_err(|error| ManagedFileError::NotConfirmed {
            path: shown(&file),
            reason: error.to_string(),
        })
}

fn existing_rules(folder: &Folder, name: &str) -> Result<Option<AccessRules>, ManagedFileError> {
    let path = folder.path_of(name);
    let file = match folder.open_file(name) {
        Err(error) if error.kind() == io::ErrorKind::NotFound => return Ok(None),
        opened => opened.map_err(|error| refused(&path, error))?,
    };
    match file.metadata() {
        Ok(found) if !found.is_file() => Err(blocked(&path)),
        _ => AccessRules::of(&file)
            .map(Some)
            .map_err(|error| not_written(&path, error)),
    }
}

// The rules go on first, so no one the existing file shuts out reads the staged one, and are checked last, because a write can clear some.
fn stage(
    disk: &impl Disk,
    staged: &mut File,
    rules: Option<&AccessRules>,
    contents: &[u8],
) -> io::Result<()> {
    if let Some(rules) = rules {
        rules.apply(staged)?;
    }
    disk.write(staged, contents)?;
    if let Some(rules) = rules
        && AccessRules::of(staged)? != *rules
    {
        return Err(io::Error::other(ACCESS_NOT_KEPT));
    }
    disk.sync_file(staged)
}

// On macOS a list can deny deletion of the file it is on, and the staged file has the existing one's.
fn discard(folder: &Folder, temporary: &str, staged: &File) -> io::Result<()> {
    folder.remove_file(temporary).or_else(|_| {
        AccessRules::clear_list(staged)?;
        folder.remove_file(temporary)
    })
}

fn refused(path: &Path, error: io::Error) -> ManagedFileError {
    match error.raw_os_error() {
        Some(libc::ELOOP | libc::ENOTDIR) => blocked(path),
        _ => not_written(path, error),
    }
}

fn undoing(cause: io::Error, leftover: &Path, removed: io::Result<()>) -> String {
    match removed {
        Ok(()) => cause.to_string(),
        Err(error) => format!("{cause}, and {} was left behind: {error}", shown(leftover)),
    }
}

fn not_written(path: &Path, reason: impl ToString) -> ManagedFileError {
    ManagedFileError::NotWritten {
        path: shown(path),
        reason: reason.to_string(),
    }
}

fn blocked(path: &Path) -> ManagedFileError {
    ManagedFileError::Blocked { path: shown(path) }
}

fn shown(path: &Path) -> String {
    path.to_string_lossy().into_owned()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::RefCell;
    use std::fs::{self, Permissions};
    use std::io::Read;
    use std::os::unix::fs::{PermissionsExt, symlink};
    use std::path::PathBuf;

    struct TestHome(PathBuf);

    impl TestHome {
        fn new() -> Self {
            let path = std::env::temp_dir().join(format!("zenterm-storage-{}", Uuid::new_v4()));
            fs::create_dir(&path).unwrap();
            Self(path)
        }

        fn path(&self, relative: &str) -> PathBuf {
            self.0.join(relative)
        }

        fn write(&self, name: &str, contents: &str) -> Result<String, ManagedFileError> {
            self.write_in("comparisons", &["one"], name, contents)
        }

        fn write_in(
            &self,
            namespace: &str,
            folders: &[&str],
            name: &str,
            contents: &str,
        ) -> Result<String, ManagedFileError> {
            write_managed_file(
                shown(&self.0),
                namespace.into(),
                folders.iter().map(|folder| folder.to_string()).collect(),
                name.into(),
                contents.into(),
            )
        }

        fn write_on(&self, disk: &impl Disk, contents: &str) -> Result<String, ManagedFileError> {
            let folders = ["comparisons".to_string(), "one".to_string()];
            write_through(
                disk,
                &shown(&self.0),
                &folders,
                "page.html",
                contents.as_bytes(),
            )
        }

        fn names(&self, relative: &str) -> Vec<String> {
            let mut names: Vec<String> = fs::read_dir(self.path(relative))
                .unwrap()
                .map(|entry| entry.unwrap().file_name().into_string().unwrap())
                .collect();
            names.sort();
            names
        }

        fn mode(&self, relative: &str) -> u32 {
            let found = fs::symlink_metadata(self.path(relative)).unwrap();
            found.permissions().mode() & 0o777
        }

        fn set_mode(&self, relative: &str, mode: u32) {
            fs::set_permissions(self.path(relative), Permissions::from_mode(mode)).unwrap();
        }
    }

    // The tools and attributes here are the system's own, so a list the writer misreads still shows.
    #[cfg(target_os = "macos")]
    mod access_list {
        use std::path::Path;
        use std::process::Command;

        pub fn deny_on_file(path: &Path) {
            run("/bin/chmod", &["+a", "everyone deny execute"], path);
        }

        pub fn deny_deletion(path: &Path) {
            run("/bin/chmod", &["+a", "everyone deny delete"], path);
        }

        pub fn grant_to_new_files_in(folder: &Path) {
            let entry = "everyone allow read,file_inherit";
            run("/bin/chmod", &["+a", entry], folder);
        }

        pub fn clear(path: &Path) {
            run("/bin/chmod", &["-N"], path);
        }

        pub fn shown(path: &Path) -> String {
            let listing = run("/bin/ls", &["-lde"], path);
            listing.lines().skip(1).collect()
        }

        fn run(tool: &str, arguments: &[&str], path: &Path) -> String {
            let output = Command::new(tool)
                .args(arguments)
                .arg(path)
                .output()
                .unwrap();
            assert!(output.status.success(), "{output:?}");
            String::from_utf8(output.stdout).unwrap()
        }
    }

    #[cfg(target_os = "linux")]
    mod access_list {
        use std::ffi::{CStr, CString};
        use std::io;
        use std::os::unix::ffi::OsStrExt;
        use std::path::Path;

        const ON_FILE: &CStr = c"system.posix_acl_access";
        const FOR_NEW_FILES: &CStr = c"system.posix_acl_default";
        const OWNER: u16 = 0x01;
        const USER: u16 = 0x02;
        const GROUP: u16 = 0x04;
        const MASK: u16 = 0x10;
        const OTHERS: u16 = 0x20;

        pub fn deny_on_file(path: &Path) {
            set(path, ON_FILE, 0);
        }

        pub fn grant_to_new_files_in(folder: &Path) {
            set(folder, FOR_NEW_FILES, 4);
        }

        pub fn clear(path: &Path) {
            let path = c_path(path);
            assert_eq!(
                unsafe { libc::removexattr(path.as_ptr(), FOR_NEW_FILES.as_ptr()) },
                0
            );
        }

        pub fn shown(path: &Path) -> String {
            let path = c_path(path);
            let mut found = [0u8; 256];
            let size = unsafe {
                libc::getxattr(
                    path.as_ptr(),
                    ON_FILE.as_ptr(),
                    found.as_mut_ptr().cast(),
                    found.len(),
                )
            };
            match usize::try_from(size) {
                Ok(size) => format!("{:?}", &found[..size]),
                Err(_) => String::new(),
            }
        }

        fn set(path: &Path, attribute: &CStr, user_permissions: u16) {
            let mut list = 2u32.to_le_bytes().to_vec();
            for (tag, permissions, id) in [
                (OWNER, 6, u32::MAX),
                (USER, user_permissions, 4242),
                (GROUP, 4, u32::MAX),
                (MASK, 4, u32::MAX),
                (OTHERS, 0, u32::MAX),
            ] {
                list.extend(tag.to_le_bytes());
                list.extend(permissions.to_le_bytes());
                list.extend(id.to_le_bytes());
            }
            let path = c_path(path);
            let answer = unsafe {
                libc::setxattr(
                    path.as_ptr(),
                    attribute.as_ptr(),
                    list.as_ptr().cast(),
                    list.len(),
                    0,
                )
            };
            assert_eq!(answer, 0, "{}", io::Error::last_os_error());
        }

        fn c_path(path: &Path) -> CString {
            CString::new(path.as_os_str().as_bytes()).unwrap()
        }
    }

    impl Drop for TestHome {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    const FOLDER: &str = ".zenterm/comparisons/one";
    const FILE: &str = ".zenterm/comparisons/one/page.html";

    #[derive(Debug, Clone, PartialEq)]
    enum Step {
        Write,
        SyncFile,
        Rename,
        SyncFolder(PathBuf),
    }

    #[derive(Default)]
    struct ScriptedDisk<'a> {
        refused: Option<Step>,
        interruption: Option<(Step, &'a dyn Fn())>,
        steps: RefCell<Vec<Step>>,
    }

    impl<'a> ScriptedDisk<'a> {
        fn refusing(step: Step) -> Self {
            Self {
                refused: Some(step),
                ..Self::default()
            }
        }

        fn interrupted_at(step: Step, interruption: &'a dyn Fn()) -> Self {
            Self {
                interruption: Some((step, interruption)),
                ..Self::default()
            }
        }

        fn take(&self, step: Step) -> io::Result<()> {
            if let Some((_, interrupt)) = self.interruption.as_ref().filter(|(at, _)| *at == step) {
                interrupt();
            }
            let refused = self.refused.as_ref() == Some(&step);
            self.steps.borrow_mut().push(step);
            if refused {
                return Err(io::Error::other("refused"));
            }
            Ok(())
        }
    }

    impl Disk for ScriptedDisk<'_> {
        fn write(&self, file: &mut File, contents: &[u8]) -> io::Result<()> {
            let (first, rest) = contents.split_at(contents.len() / 2);
            LocalDisk.write(file, first)?;
            self.take(Step::Write)?;
            LocalDisk.write(file, rest)
        }

        fn sync_file(&self, file: &File) -> io::Result<()> {
            self.take(Step::SyncFile)?;
            LocalDisk.sync_file(file)
        }

        fn rename(&self, folder: &Folder, from: &str, to: &str) -> io::Result<()> {
            self.take(Step::Rename)?;
            LocalDisk.rename(folder, from, to)
        }

        fn sync_folder(&self, folder: &Folder) -> io::Result<()> {
            self.take(Step::SyncFolder(folder.path_of("")))?;
            LocalDisk.sync_folder(folder)
        }
    }

    #[test]
    fn a_first_write_creates_private_folders_and_a_private_file() {
        let home = TestHome::new();

        let written = home.write("page.html", "one").unwrap();

        assert_eq!(written, shown(&home.path(FILE)));
        assert_eq!(fs::read_to_string(&written).unwrap(), "one");
        assert_eq!(home.names(FOLDER), ["page.html"]);
        for folder in [".zenterm", ".zenterm/comparisons", FOLDER] {
            assert_eq!(home.mode(folder), 0o700, "{folder}");
        }
        assert_eq!(home.mode(FILE), 0o600);
    }

    #[test]
    fn existing_permissions_and_unrelated_files_stay_as_they_were() {
        let home = TestHome::new();
        fs::create_dir_all(home.path(FOLDER)).unwrap();
        for folder in [".zenterm", ".zenterm/comparisons", FOLDER] {
            home.set_mode(folder, 0o755);
        }
        fs::write(home.path(FILE), "one").unwrap();
        home.set_mode(FILE, 0o644);
        let notes = ".zenterm/comparisons/one/notes.md";
        fs::write(home.path(notes), "mine").unwrap();
        home.set_mode(notes, 0o640);

        home.write("page.html", "two").unwrap();

        for folder in [".zenterm", ".zenterm/comparisons", FOLDER] {
            assert_eq!(home.mode(folder), 0o755, "{folder}");
        }
        assert_eq!(home.mode(FILE), 0o644);
        assert_eq!(fs::read_to_string(home.path(FILE)).unwrap(), "two");
        assert_eq!(home.mode(notes), 0o640);
        assert_eq!(fs::read_to_string(home.path(notes)).unwrap(), "mine");
        assert_eq!(home.names(FOLDER), ["notes.md", "page.html"]);
    }

    #[test]
    fn a_reader_with_the_old_file_open_never_sees_the_new_contents() {
        let home = TestHome::new();
        home.write("page.html", "a long first version").unwrap();
        let mut reader = File::open(home.path(FILE)).unwrap();

        home.write("page.html", "two").unwrap();

        let mut held = String::new();
        reader.read_to_string(&mut held).unwrap();
        assert_eq!(held, "a long first version");
        assert_eq!(fs::read_to_string(home.path(FILE)).unwrap(), "two");
    }

    #[test]
    fn a_component_that_is_not_one_name_is_refused_before_anything_is_created() {
        let home = TestHome::new();
        for component in ["", ".", "..", "a/b", "../up", "/etc", "a\0b"] {
            let refused = Err(ManagedFileError::InvalidComponent {
                component: component.into(),
            });
            assert_eq!(home.write_in(component, &[], "f", "x"), refused);
            assert_eq!(home.write_in("n", &["ok", component], "f", "x"), refused);
            assert_eq!(home.write_in("n", &[], component, "x"), refused);
        }
        assert_eq!(home.names(""), [""; 0]);
    }

    #[test]
    fn a_link_inside_the_store_is_refused_and_its_target_is_left_alone() {
        let home = TestHome::new();
        fs::create_dir(home.path("outside")).unwrap();
        fs::write(home.path("outside/secret"), "keep").unwrap();
        fs::create_dir_all(home.path(".zenterm/comparisons")).unwrap();

        symlink(home.path("outside"), home.path(FOLDER)).unwrap();
        assert_eq!(
            home.write("page.html", "x"),
            Err(blocked(&home.path(FOLDER)))
        );
        fs::remove_file(home.path(FOLDER)).unwrap();

        fs::create_dir(home.path(FOLDER)).unwrap();
        symlink(home.path("outside/secret"), home.path(FILE)).unwrap();
        assert_eq!(home.write("page.html", "x"), Err(blocked(&home.path(FILE))));

        assert_eq!(home.names("outside"), ["secret"]);
        assert_eq!(
            fs::read_to_string(home.path("outside/secret")).unwrap(),
            "keep"
        );
        assert!(fs::symlink_metadata(home.path(FILE)).unwrap().is_symlink());
    }

    #[test]
    fn a_file_where_a_folder_goes_and_a_folder_or_pipe_where_the_file_goes_are_refused() {
        let home = TestHome::new();
        fs::create_dir_all(home.path(".zenterm/comparisons")).unwrap();
        fs::write(home.path(FOLDER), "mine").unwrap();
        assert_eq!(
            home.write("page.html", "x"),
            Err(blocked(&home.path(FOLDER)))
        );
        assert_eq!(fs::read_to_string(home.path(FOLDER)).unwrap(), "mine");
        fs::remove_file(home.path(FOLDER)).unwrap();

        fs::create_dir_all(home.path(FILE)).unwrap();
        assert_eq!(home.write("page.html", "x"), Err(blocked(&home.path(FILE))));
        assert_eq!(home.names(FOLDER), ["page.html"]);
        fs::remove_dir(home.path(FILE)).unwrap();

        let pipe = std::ffi::CString::new(shown(&home.path(FILE))).unwrap();
        assert_eq!(unsafe { libc::mkfifo(pipe.as_ptr(), 0o600) }, 0);
        assert_eq!(home.write("page.html", "x"), Err(blocked(&home.path(FILE))));
    }

    #[test]
    fn a_zenterm_home_linked_to_another_place_is_written_there() {
        let home = TestHome::new();
        fs::create_dir(home.path("volume")).unwrap();
        symlink(home.path("volume"), home.path(".zenterm")).unwrap();

        home.write("page.html", "one").unwrap();

        let landed = home.path("volume/comparisons/one/page.html");
        assert_eq!(fs::read_to_string(landed).unwrap(), "one");
    }

    #[test]
    fn a_zenterm_home_linked_to_nothing_is_refused() {
        let home = TestHome::new();
        symlink(home.path("unmounted"), home.path(".zenterm")).unwrap();

        assert_eq!(
            home.write("page.html", "x"),
            Err(blocked(&home.path(".zenterm")))
        );
        assert_eq!(home.names(""), [".zenterm"]);
    }

    #[test]
    fn a_home_that_is_unknown_or_missing_is_unavailable_and_never_created() {
        let home = TestHome::new();
        fs::write(home.path("file"), "").unwrap();
        let missing = shown(&home.path("missing"));
        for unavailable in [
            "",
            "relative/home",
            "~",
            &missing,
            &shown(&home.path("file")),
        ] {
            assert_eq!(
                write_managed_file(
                    unavailable.into(),
                    "n".into(),
                    vec![],
                    "f".into(),
                    b"x".to_vec()
                ),
                Err(ManagedFileError::HomeUnavailable {
                    home: unavailable.into()
                })
            );
        }
        assert_eq!(home.names(""), ["file"]);
    }

    #[test]
    fn a_failure_before_the_rename_leaves_the_previous_file_and_no_temporary_one() {
        let home = TestHome::new();
        home.write("page.html", "one").unwrap();
        for step in [Step::Write, Step::SyncFile, Step::Rename] {
            let disk = ScriptedDisk::refusing(step.clone());
            assert_eq!(
                home.write_on(&disk, "a second version"),
                Err(not_written(&home.path(FILE), "refused"))
            );
            assert_eq!(fs::read_to_string(home.path(FILE)).unwrap(), "one");
            assert_eq!(home.names(FOLDER), ["page.html"], "{step:?}");
        }
    }

    #[test]
    fn every_new_folder_and_the_file_are_synced_before_the_rename_and_its_folder_after() {
        let home = TestHome::new();
        let disk = ScriptedDisk::default();

        home.write_on(&disk, "one").unwrap();

        assert_eq!(
            disk.steps.take(),
            [
                Step::SyncFolder(home.path("")),
                Step::SyncFolder(home.path(".zenterm")),
                Step::SyncFolder(home.path(".zenterm/comparisons")),
                Step::Write,
                Step::SyncFile,
                Step::Rename,
                Step::SyncFolder(home.path(FOLDER)),
            ]
        );
    }

    #[test]
    fn a_writer_that_finds_a_folder_another_writer_is_still_creating_confirms_it_too() {
        let home = TestHome::new();
        let second = ScriptedDisk::default();
        let overlap = || {
            assert_eq!(home.names(".zenterm"), ["comparisons"]);
            home.write_on(&second, "two").unwrap();
        };
        let first = ScriptedDisk::interrupted_at(Step::SyncFolder(home.path(".zenterm")), &overlap);

        home.write_on(&first, "one").unwrap();

        let steps = second.steps.take();
        for parent in ["", ".zenterm", ".zenterm/comparisons"] {
            let sync = Step::SyncFolder(home.path(parent));
            assert!(steps.contains(&sync), "{parent:?} in {steps:?}");
        }
    }

    #[test]
    fn an_existing_folder_that_cannot_be_confirmed_fails_the_write_and_stays() {
        let home = TestHome::new();
        home.write("page.html", "one").unwrap();
        for (parent, folder) in [
            ("", ".zenterm"),
            (".zenterm", ".zenterm/comparisons"),
            (".zenterm/comparisons", FOLDER),
        ] {
            let disk = ScriptedDisk::refusing(Step::SyncFolder(home.path(parent)));
            assert_eq!(
                home.write_on(&disk, "two"),
                Err(not_written(&home.path(folder), "refused"))
            );
            assert_eq!(fs::read_to_string(home.path(FILE)).unwrap(), "one");
            assert_eq!(home.names(FOLDER), ["page.html"]);
        }
    }

    fn swap_for_a_link(home: &TestHome) {
        fs::rename(home.path(FOLDER), home.path("moved")).unwrap();
        symlink(home.path("outside"), home.path(FOLDER)).unwrap();
    }

    fn home_beside_an_outside_folder() -> TestHome {
        let home = TestHome::new();
        home.write("page.html", "one").unwrap();
        fs::create_dir(home.path("outside")).unwrap();
        fs::write(home.path("outside/page.html"), "keep").unwrap();
        home
    }

    fn assert_outside_is_untouched(home: &TestHome) {
        assert_eq!(home.names("outside"), ["page.html"]);
        let kept = fs::read_to_string(home.path("outside/page.html")).unwrap();
        assert_eq!(kept, "keep");
    }

    #[test]
    fn a_folder_swapped_for_a_link_before_it_is_opened_is_refused() {
        let home = home_beside_an_outside_folder();
        let swap = || swap_for_a_link(&home);
        let step = Step::SyncFolder(home.path(".zenterm/comparisons"));

        let refused = home.write_on(&ScriptedDisk::interrupted_at(step, &swap), "two");

        assert_eq!(refused, Err(blocked(&home.path(FOLDER))));
        assert_outside_is_untouched(&home);
    }

    #[test]
    fn a_folder_swapped_for_a_link_during_a_write_does_not_redirect_it() {
        for step in [Step::Write, Step::SyncFile, Step::Rename] {
            let home = home_beside_an_outside_folder();
            let swap = || swap_for_a_link(&home);

            let disk = ScriptedDisk::interrupted_at(step.clone(), &swap);
            home.write_on(&disk, "two").unwrap();

            assert_outside_is_untouched(&home);
            assert_eq!(home.names("moved"), ["page.html"], "{step:?}");
            let written = fs::read_to_string(home.path("moved/page.html")).unwrap();
            assert_eq!(written, "two", "{step:?}");
        }
    }

    #[test]
    fn a_failure_after_a_folder_is_swapped_still_removes_the_temporary_file() {
        let home = home_beside_an_outside_folder();
        let swap = || swap_for_a_link(&home);
        let disk = ScriptedDisk {
            refused: Some(Step::Rename),
            ..ScriptedDisk::interrupted_at(Step::Write, &swap)
        };

        let refused = home.write_on(&disk, "two");

        assert_eq!(refused, Err(not_written(&home.path(FILE), "refused")));
        assert_outside_is_untouched(&home);
        assert_eq!(home.names("moved"), ["page.html"]);
        let kept = fs::read_to_string(home.path("moved/page.html")).unwrap();
        assert_eq!(kept, "one");
    }

    #[test]
    fn an_existing_file_keeps_its_own_access_list_and_one_it_inherited() {
        let home = TestHome::new();
        fs::create_dir_all(home.path(FOLDER)).unwrap();
        access_list::grant_to_new_files_in(&home.path(FOLDER));
        home.write("page.html", "one").unwrap();
        access_list::clear(&home.path(FOLDER));
        let inherited = access_list::shown(&home.path(FILE));
        assert_ne!(inherited, "");

        home.write("page.html", "two").unwrap();
        assert_eq!(access_list::shown(&home.path(FILE)), inherited);

        access_list::deny_on_file(&home.path(FILE));
        let own = access_list::shown(&home.path(FILE));
        assert_ne!(own, inherited);

        home.write("page.html", "three").unwrap();
        assert_eq!(access_list::shown(&home.path(FILE)), own);
        assert_eq!(fs::read_to_string(home.path(FILE)).unwrap(), "three");
    }

    #[test]
    fn an_access_list_for_new_files_never_reaches_the_replacement_of_an_existing_one() {
        let home = TestHome::new();
        home.write("page.html", "one").unwrap();
        access_list::grant_to_new_files_in(&home.path(FOLDER));
        let staged = RefCell::default();
        let look = || {
            let names = home.names(FOLDER);
            let temporary = names.iter().find(|name| name.ends_with(".tmp")).unwrap();
            staged.replace(Some(access_list::shown(&home.path(FOLDER).join(temporary))));
        };

        let disk = ScriptedDisk::interrupted_at(Step::Write, &look);
        home.write_on(&disk, "two").unwrap();

        assert_eq!(staged.take().as_deref(), Some(""));
        assert_eq!(access_list::shown(&home.path(FILE)), "");
        home.write("new.html", "one").unwrap();
        let new = access_list::shown(&home.path(FOLDER).join("new.html"));
        assert_ne!(new, "");
    }

    #[test]
    fn access_rules_that_do_not_hold_leave_the_previous_file() {
        let home = TestHome::new();
        home.write("page.html", "one").unwrap();
        home.set_mode(FILE, 0o640);
        let drop_rules = || {
            for name in home.names(FOLDER) {
                if name.ends_with(".tmp") {
                    home.set_mode(&format!("{FOLDER}/{name}"), 0o600);
                }
            }
        };

        let disk = ScriptedDisk::interrupted_at(Step::Write, &drop_rules);
        let refused = home.write_on(&disk, "two");

        assert_eq!(refused, Err(not_written(&home.path(FILE), ACCESS_NOT_KEPT)));
        assert_eq!(fs::read_to_string(home.path(FILE)).unwrap(), "one");
        assert_eq!(home.mode(FILE), 0o640);
        assert_eq!(home.names(FOLDER), ["page.html"]);
    }

    #[cfg(target_os = "macos")]
    #[test]
    fn a_file_whose_list_denies_deletion_is_kept_and_leaves_no_temporary_file() {
        let home = TestHome::new();
        home.write("page.html", "one").unwrap();
        access_list::deny_deletion(&home.path(FILE));

        let refused = home.write("page.html", "two");

        let names = home.names(FOLDER);
        access_list::clear(&home.path(FILE));
        assert_eq!(names, ["page.html"]);
        let denied = io::Error::from_raw_os_error(libc::EACCES);
        assert_eq!(refused, Err(not_written(&home.path(FILE), denied)));
        assert_eq!(fs::read_to_string(home.path(FILE)).unwrap(), "one");
    }

    // Every macOS account is in several groups, so one other than the folder's is always at hand.
    #[cfg(target_os = "macos")]
    #[test]
    fn an_existing_file_keeps_its_group() {
        use std::os::unix::fs::{MetadataExt, chown};
        let home = TestHome::new();
        home.write("page.html", "one").unwrap();
        let group = |relative: &str| fs::metadata(home.path(relative)).unwrap().gid();
        let groups = std::process::Command::new("/usr/bin/id")
            .arg("-G")
            .output()
            .unwrap();
        let other = String::from_utf8(groups.stdout)
            .unwrap()
            .split_whitespace()
            .map(|id| id.parse::<u32>().unwrap())
            .find(|id| *id != group(FILE))
            .unwrap();
        chown(home.path(FILE), None, Some(other)).unwrap();

        home.write("page.html", "two").unwrap();

        assert_eq!(group(FILE), other);
        assert_eq!(fs::read_to_string(home.path(FILE)).unwrap(), "two");
    }

    #[test]
    fn a_folder_that_refuses_new_files_leaves_the_previous_file() {
        let home = TestHome::new();
        home.write("page.html", "one").unwrap();
        home.set_mode(FOLDER, 0o500);

        let refused = home.write("page.html", "two");

        home.set_mode(FOLDER, 0o700);
        assert!(matches!(refused, Err(ManagedFileError::NotWritten { .. })));
        assert_eq!(fs::read_to_string(home.path(FILE)).unwrap(), "one");
    }

    #[test]
    fn an_unconfirmed_rename_reports_that_the_new_contents_are_in_place() {
        let home = TestHome::new();
        home.write("page.html", "one").unwrap();
        let disk = ScriptedDisk::refusing(Step::SyncFolder(home.path(FOLDER)));

        assert_eq!(
            home.write_on(&disk, "two"),
            Err(ManagedFileError::NotConfirmed {
                path: shown(&home.path(FILE)),
                reason: "refused".into()
            })
        );
        assert_eq!(fs::read_to_string(home.path(FILE)).unwrap(), "two");
        assert_eq!(home.names(FOLDER), ["page.html"]);
    }

    #[test]
    fn a_new_folder_whose_creation_cannot_be_confirmed_is_removed() {
        let home = TestHome::new();
        let disk = ScriptedDisk::refusing(Step::SyncFolder(home.path(".zenterm")));

        assert_eq!(
            home.write_on(&disk, "one"),
            Err(not_written(&home.path(".zenterm/comparisons"), "refused"))
        );
        assert_eq!(home.names(".zenterm"), [""; 0]);
    }

    #[test]
    fn writers_at_the_same_time_leave_one_whole_file() {
        let home = TestHome::new();
        let versions: Vec<String> = (0..8).map(|n| n.to_string().repeat(64 * 1024)).collect();

        std::thread::scope(|scope| {
            for version in &versions {
                scope.spawn(|| home.write("page.html", version).unwrap());
            }
        });

        assert!(versions.contains(&fs::read_to_string(home.path(FILE)).unwrap()));
        assert_eq!(home.names(FOLDER), ["page.html"]);
    }
}
