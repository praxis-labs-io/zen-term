// A page's served folders: which folder serves a file, the address it is served at, the file an address shows, when a
// change reloads the page, and how often a folder is asked for again.

use std::time::Duration;

/// How long one `folder.watch` call waits for a change before it asks again.
pub const FOLDER_WATCH_TIMEOUT: Duration = Duration::from_secs(30);

// A restarted server takes a moment to answer, and a folder held for good is worth asking for again and again.
const SERVE_AGAIN_DELAYS_MS: [u64; 5] = [250, 500, 1000, 2000, 5000];

/// Seconds one `folder.watch` call waits for a change.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn folder_watch_timeout_seconds() -> f64 {
    FOLDER_WATCH_TIMEOUT.as_secs_f64()
}

/// How long to wait before serving a folder again after `attempt` failed tries, counted from 0.
pub fn serve_again_delay(attempt: u32) -> Duration {
    let last = SERVE_AGAIN_DELAYS_MS.len() - 1;
    Duration::from_millis(SERVE_AGAIN_DELAYS_MS[(attempt as usize).min(last)])
}

/// [`serve_again_delay`] in milliseconds.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn serve_again_delay_ms(attempt: u32) -> u64 {
    serve_again_delay(attempt).as_millis() as u64
}

/// The folder that serves the file at `path`: the folder itself for a folder, else the one that holds it.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn served_folder_of(path: String, is_folder: bool) -> String {
    if is_folder {
        return path;
    }
    let trimmed = path.trim_end_matches('/');
    match trimmed.rfind('/') {
        Some(0) | None => "/".to_string(),
        Some(end) => trimmed[..end].to_string(),
    }
}

fn components(path: &str) -> Vec<&str> {
    path.split('/').filter(|part| !part.is_empty()).collect()
}

/// The deepest of `folders` that holds the file at `path`, as a restored page finds the folder it was served from.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn serving_folder(path: String, folders: Vec<String>) -> Option<String> {
    let file = components(&path);
    folders
        .into_iter()
        .filter(|folder| file.starts_with(&components(folder)))
        .max_by_key(|folder| components(folder).len())
}

// RFC 3986's pchar, as Foundation's `appending(component:)` leaves it unescaped.
fn is_path_character(byte: u8) -> bool {
    byte.is_ascii_alphanumeric() || b"-._~!$&'()*+,;=:@".contains(&byte)
}

fn escaped(component: &str) -> String {
    component
        .bytes()
        .map(|byte| {
            if is_path_character(byte) {
                (byte as char).to_string()
            } else {
                format!("%{byte:02X}")
            }
        })
        .collect()
}

/// The address that serves the file at `path` from `folder` served at `base`, which ends in `/`, keeping the query
/// and section the file's address named.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn served_address(
    path: String,
    folder: String,
    base: String,
    query: Option<String>,
    fragment: Option<String>,
) -> String {
    let inside = components(&path)
        .into_iter()
        .skip(components(&folder).len())
        .map(escaped)
        .collect::<Vec<_>>()
        .join("/");
    let mut address = format!("{base}{inside}");
    if let Some(query) = query {
        address.push('?');
        address.push_str(&query);
    }
    if let Some(fragment) = fragment {
        address.push('#');
        address.push_str(&fragment);
    }
    address
}

fn decoded(text: &str) -> Option<String> {
    let bytes = text.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut at = 0;
    while at < bytes.len() {
        if bytes[at] == b'%' {
            let hex = std::str::from_utf8(bytes.get(at + 1..at + 3)?).ok()?;
            out.push(u8::from_str_radix(hex, 16).ok()?);
            at += 3;
        } else {
            out.push(bytes[at]);
            at += 1;
        }
    }
    String::from_utf8(out).ok()
}

/// The file in `folder` that `address`, served at `base`, shows, ending in `/` when the address names a folder. None
/// for an address outside `base`, or one whose path climbs above the folder.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn served_file(address: String, base: String, folder: String) -> Option<String> {
    let rest = address.strip_prefix(&base)?;
    let rest = rest.split(['?', '#']).next().unwrap_or_default();
    let path = decoded(rest)?;
    if path.starts_with('/') || path.contains('\0') {
        return None;
    }
    let parts: Vec<&str> = path.split('/').filter(|part| !part.is_empty()).collect();
    if parts.iter().any(|part| *part == "." || *part == "..") {
        return None;
    }
    let mut file = folder.trim_end_matches('/').to_string();
    for part in &parts {
        file.push('/');
        file.push_str(part);
    }
    if parts.is_empty() || path.ends_with('/') {
        file.push('/');
    }
    Some(file)
}

/// The served folders no page holds any longer, which stop being served.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn unheld_folders(served: Vec<String>, held: Vec<String>) -> Vec<String> {
    served
        .into_iter()
        .filter(|folder| !held.contains(folder))
        .collect()
}

/// What a page is doing when a folder it served changes.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct FolderChangeFacts {
    pub ended: bool,
    /// Whether the page is still asking for its folders.
    pub serving: bool,
    /// Whether a load through a forward is opening.
    pub opening: bool,
    /// Whether a failure covers the page beneath it.
    pub covers_committed: bool,
    /// The address the changed folder is served at for this page.
    pub base: Option<String>,
    /// The address the page shows.
    pub shown: Option<String>,
}

/// Whether a change in a served folder reloads the page: only one that shows a file from it, with nothing else loading.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn reloads_on_folder_change(facts: FolderChangeFacts) -> bool {
    if facts.ended || facts.serving || facts.opening || facts.covers_committed {
        return false;
    }
    match (facts.base, facts.shown) {
        (Some(base), Some(shown)) => shown.starts_with(&base),
        _ => false,
    }
}
