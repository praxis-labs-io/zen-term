// How a folder reads in a name, as the Mac's `PathDisplay` reads it.

fn last_component(path: &str) -> &str {
    path.rsplit('/').find(|part| !part.is_empty()).unwrap_or("")
}

fn standardized(path: &str) -> &str {
    match path.trim_end_matches('/') {
        "" if path.starts_with('/') => "/",
        trimmed => trimmed,
    }
}

/// The folder `path` names, the home folder by its own name. `None` for the root, which never names a tab.
pub fn folder_name(path: &str, home: &str) -> Option<String> {
    let path = standardized(path);
    if path == standardized(home) {
        return Some(last_component(home).to_string());
    }
    let name = last_component(path);
    (!name.is_empty()).then(|| name.to_string())
}

/// The folder a shell's title names: `~` is the home folder of the machine it runs on.
pub fn folder_name_from_title(title: &str, home: &str) -> String {
    if title == "~" {
        last_component(home).to_string()
    } else {
        title.to_string()
    }
}

/// `path` with the home folder as `~`.
pub fn abbreviating_home(path: &str, home: &str) -> String {
    if path == home {
        return "~".into();
    }
    match path.strip_prefix(home) {
        Some(rest) if rest.starts_with('/') => format!("~{rest}"),
        _ => path.to_string(),
    }
}
