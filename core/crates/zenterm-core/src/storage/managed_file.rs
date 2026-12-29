//! Whole-file writes under `~/.zenterm` that keep the previous file until the new one is on disk.

use std::fs::{self, DirBuilder, File, OpenOptions, Permissions};
use std::io::{self, Write};
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};

use uuid::Uuid;

use super::zenterm_home;

const PRIVATE_FOLDER_MODE: u32 = 0o700;
const PRIVATE_FILE_MODE: u32 = 0o600;
const PERMISSION_BITS: u32 = 0o777;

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
/// Creates missing folders and files private to the user, and keeps the permissions of any that exist.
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
    fn rename(&self, from: &Path, to: &Path) -> io::Result<()>;
    fn sync_folder(&self, folder: &Path) -> io::Result<()>;
}

struct LocalDisk;

impl Disk for LocalDisk {
    fn write(&self, file: &mut File, contents: &[u8]) -> io::Result<()> {
        file.write_all(contents)
    }

    fn sync_file(&self, file: &File) -> io::Result<()> {
        file.sync_all()
    }

    fn rename(&self, from: &Path, to: &Path) -> io::Result<()> {
        fs::rename(from, to)
    }

    fn sync_folder(&self, folder: &Path) -> io::Result<()> {
        File::open(folder)?.sync_all()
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
        let parent = folder.clone();
        folder.push(component);
        create_folder(disk, &parent, &folder)?;
        if !fs::symlink_metadata(&folder).is_ok_and(|found| found.is_dir()) {
            return Err(blocked(&folder));
        }
    }
    let file = folder.join(name);
    replace(disk, &folder, &file, contents)?;
    Ok(shown(&file))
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
fn open_zenterm_home(disk: &impl Disk, home: &str) -> Result<PathBuf, ManagedFileError> {
    let root = zenterm_home(home.to_string())
        .filter(|_| Path::new(home).is_dir())
        .map(PathBuf::from)
        .ok_or_else(|| ManagedFileError::HomeUnavailable {
            home: home.to_string(),
        })?;
    create_folder(disk, Path::new(home), &root)?;
    if !root.is_dir() {
        return Err(blocked(&root));
    }
    Ok(root)
}

fn create_folder(disk: &impl Disk, parent: &Path, folder: &Path) -> Result<(), ManagedFileError> {
    match DirBuilder::new().mode(PRIVATE_FOLDER_MODE).create(folder) {
        Ok(()) => disk.sync_folder(parent).map_err(|error| {
            let reason = undoing(error, folder, fs::remove_dir(folder));
            not_written(folder, reason)
        }),
        Err(error) if error.kind() == io::ErrorKind::AlreadyExists => Ok(()),
        Err(error) => Err(not_written(folder, error)),
    }
}

fn replace(
    disk: &impl Disk,
    folder: &Path,
    file: &Path,
    contents: &[u8],
) -> Result<(), ManagedFileError> {
    let mode = match fs::symlink_metadata(file) {
        Ok(found) if found.is_file() => found.permissions().mode() & PERMISSION_BITS,
        Ok(_) => return Err(blocked(file)),
        Err(error) if error.kind() == io::ErrorKind::NotFound => PRIVATE_FILE_MODE,
        Err(error) => return Err(not_written(file, error)),
    };
    let temporary = folder.join(format!(".{}.tmp", Uuid::new_v4()));
    let mut staged = OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(PRIVATE_FILE_MODE)
        .open(&temporary)
        .map_err(|error| not_written(file, error))?;
    disk.write(&mut staged, contents)
        .and_then(|()| staged.set_permissions(Permissions::from_mode(mode)))
        .and_then(|()| disk.sync_file(&staged))
        .and_then(|()| disk.rename(&temporary, file))
        .map_err(|error| {
            let reason = undoing(error, &temporary, fs::remove_file(&temporary));
            not_written(file, reason)
        })?;
    disk.sync_folder(folder)
        .map_err(|error| ManagedFileError::NotConfirmed {
            path: shown(file),
            reason: error.to_string(),
        })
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
    use std::io::Read;
    use std::os::unix::fs::symlink;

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
            found.permissions().mode() & PERMISSION_BITS
        }

        fn set_mode(&self, relative: &str, mode: u32) {
            fs::set_permissions(self.path(relative), Permissions::from_mode(mode)).unwrap();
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
    struct ScriptedDisk {
        refused: Option<Step>,
        steps: RefCell<Vec<Step>>,
    }

    impl ScriptedDisk {
        fn refusing(step: Step) -> Self {
            Self {
                refused: Some(step),
                steps: RefCell::default(),
            }
        }

        fn take(&self, step: Step) -> io::Result<()> {
            let refused = self.refused.as_ref() == Some(&step);
            self.steps.borrow_mut().push(step);
            if refused {
                return Err(io::Error::other("refused"));
            }
            Ok(())
        }
    }

    impl Disk for ScriptedDisk {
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

        fn rename(&self, from: &Path, to: &Path) -> io::Result<()> {
            self.take(Step::Rename)?;
            LocalDisk.rename(from, to)
        }

        fn sync_folder(&self, folder: &Path) -> io::Result<()> {
            self.take(Step::SyncFolder(folder.into()))?;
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
    fn a_file_where_a_folder_goes_and_a_folder_where_the_file_goes_are_refused() {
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
