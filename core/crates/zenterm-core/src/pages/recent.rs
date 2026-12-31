// Which pages the history keeps, and what tells two of them apart.

use super::label::is_temporary;
use super::{is_file, is_web};
use crate::layout::merge::normalize_posix_path;

const SERVED_TOKEN_LENGTH: usize = 32;

/// Whether a page has an address that loads again later: a web page or a file, but no temporary file and no folder
/// ZenTerm Server serves. `scheme`, `host` and `path_parts` are what the app's URL parser reads in the address. The parts
/// are what stands between the path's slashes, each with its percent encoding removed after the split.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn keeps_recent_page(scheme: &str, host: Option<String>, path_parts: &[String]) -> bool {
    let loads_again = if is_file(scheme) {
        !is_temporary(&normalize_posix_path(&format!("/{}", path_parts.join("/"))))
    } else {
        is_web(scheme)
    };
    loads_again && !is_served_folder(host.as_deref(), path_parts)
}

/// What tells one kept page from another: its address on the machine it loads through, none for this machine.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn recent_page_id(address: &str, machine: Option<String>) -> String {
    format!("{}\n{address}", machine.unwrap_or_default())
}

// The server puts a folder under a random token of 32 hex digits, which ends with that server run.
fn is_served_folder(host: Option<&str>, path_parts: &[String]) -> bool {
    host == Some("127.0.0.1")
        && path_parts.first().is_some_and(|token| {
            token.len() == SERVED_TOKEN_LENGTH && token.bytes().all(|byte| byte.is_ascii_hexdigit())
        })
}
