// How a folder reads in a name.

use crate::layout::merge::normalize_posix_path;

/// The last part of `path`, empty for the root. A home folder reads by it, never as `~`.
pub fn last_component(path: &str) -> &str {
    path.rsplit('/').find(|part| !part.is_empty()).unwrap_or("")
}

/// The folder `path` names, the home folder by its own name. `None` for the root, which never names a tab.
pub fn folder_name(path: &str, home: &str) -> Option<String> {
    if normalize_posix_path(path) == normalize_posix_path(home) {
        return Some(last_component(home).to_string());
    }
    let name = last_component(path);
    (!name.is_empty()).then(|| name.to_string())
}

/// `path` with the home folder as `~`.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn abbreviating_home(path: &str, home: &str) -> String {
    if path == home {
        return "~".into();
    }
    match path.strip_prefix(home) {
        Some(rest) if rest.starts_with('/') => format!("~{rest}"),
        _ => path.to_string(),
    }
}

/// `path` with a leading `~` as `home` and `~name` as `account_home(name)`. A `~name` with no account stays as written.
pub(crate) fn expanding_home(
    path: &str,
    home: &str,
    account_home: impl Fn(&str) -> Option<String>,
) -> String {
    let expanded = path.strip_prefix('~').and_then(|rest| {
        let (name, inside) = rest.split_at(rest.find('/').unwrap_or(rest.len()));
        let folder = if name.is_empty() {
            Some(home.to_string())
        } else {
            account_home(name)
        };
        folder.map(|folder| format!("{folder}{inside}"))
    });
    expanded.unwrap_or_else(|| path.to_string())
}
