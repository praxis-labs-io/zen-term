use std::env;
use std::ffi::OsString;
use std::os::unix::fs::PermissionsExt;
use std::path::{Path, PathBuf};

/// The environment variable that names the `zenterm-server` executable to run.
pub const EXECUTABLE_OVERRIDE: &str = "ZENTERM_SERVER";
const NAME: &str = "zenterm-server";

/// The `zenterm-server` executable: the `ZENTERM_SERVER` override, else the first found beside this binary, in
/// `/usr/bin`, in `~/.local/bin`, then on `PATH`.
pub fn resolve_executable() -> Option<PathBuf> {
    let beside = env::current_exe()
        .ok()
        .and_then(|exe| exe.parent().map(Path::to_path_buf));
    resolve(|name| env::var_os(name), beside, is_executable)
}

fn is_executable(path: &Path) -> bool {
    path.metadata()
        .is_ok_and(|meta| meta.is_file() && meta.permissions().mode() & 0o111 != 0)
}

pub(crate) fn resolve(
    variable: impl Fn(&str) -> Option<OsString>,
    beside: Option<PathBuf>,
    is_executable: impl Fn(&Path) -> bool,
) -> Option<PathBuf> {
    if let Some(named) = variable(EXECUTABLE_OVERRIDE).filter(|value| !value.is_empty()) {
        let named = PathBuf::from(named);
        return is_executable(&named).then_some(named);
    }
    let home = variable("HOME").map(PathBuf::from);
    let home = home.filter(|home| home.is_absolute());
    let home = home.map(|home| home.join(".local/bin"));
    let path = variable("PATH").unwrap_or_default();
    beside
        .into_iter()
        .chain([PathBuf::from("/usr/bin")])
        .chain(home)
        .chain(env::split_paths(&path).filter(|folder| folder.is_absolute()))
        .map(|folder| folder.join(NAME))
        .find(|candidate| is_executable(candidate))
}
