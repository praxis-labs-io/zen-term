//! How a web pane reads an address: what typed text names, how an address reads in a header, which pages are kept,
//! where a page keeps its site data, what a failed load says, which media plugins a Linux page needs, which folder
//! serves a file, which scripts a page runs and the theme it takes, and what a page may send its agent and which visit a wait takes.

mod bridge;
#[cfg(test)]
mod bridge_tests;
mod failure;
#[cfg(test)]
mod failure_tests;
mod label;
mod media;
#[cfg(test)]
mod media_tests;
mod recent;
mod renderers;
#[cfg(test)]
mod renderers_tests;
mod scripts;
mod served;
#[cfg(test)]
mod served_tests;
mod store;
#[cfg(test)]
mod tests;
mod theme;
#[cfg(test)]
mod theme_tests;
mod typed;
mod visits;
#[cfg(test)]
mod visits_tests;

pub use bridge::{
    PageConsoleLog, PageDeliveryFacts, PageDeliveryRefusal, PageMessageRefusal, PageScriptFailure,
    page_console_after, page_console_appending, page_console_kind_named, page_delivery_refusal,
    page_delivery_refusal_message, page_eval_failure_message, page_message_refusal,
    page_message_refusal_message, page_message_wait_refusal, page_read_failure_message,
    page_unsettled_message,
};
pub use failure::{
    FailedAddress, FailedLoad, PageFailureCopy, PageFailureKind, PageMissing, page_failure_copy,
};
pub use label::{AddressBadge, AddressGlyph, AddressLabel, file_label, site_label};
pub use media::{LinuxSystem, MediaPlugins, linux_system, missing_media_notice};
pub use recent::{keeps_recent_page, recent_page_id};
pub use renderers::{
    MAX_CELLS, MAX_COLORED, MAX_NUMBERED, PageRenderer, PageRendererFiles, page_renderer_script,
};
pub use scripts::{
    BRIDGE_SCRIPT, CONSOLE_SCRIPT, DOCUMENTS_SCRIPT, LINKS_SCRIPT, PageRenderers, PageScriptFile,
    PageScripts, PageThemeWhen, RETURNS_JSON_SCRIPT, THEME_SCRIPT, WIDTHS_SCRIPT,
    page_may_show_code, page_names_markdown, page_names_table, page_script_source, page_scripts,
    page_theme_when,
};
pub use served::{
    FOLDER_WATCH_TIMEOUT, FolderChangeFacts, folder_watch_timeout_seconds,
    reloads_on_folder_change, serve_again_delay, serve_again_delay_ms, served_address, served_file,
    served_folder_of, serving_folder, unheld_folders,
};
pub use store::page_store_key;
pub use theme::{PageThemeFacts, page_theme, page_theme_variables};
pub use typed::{PageFallback, PageFiles, PageRefusal, TypedPage, is_path_shaped, read_typed_page};
pub use visits::{
    PageVisit, PageVisitLog, page_visit_first_match, page_visit_matches, page_visits_recording,
};

use crate::characters::{ends_with, lowercased};

const LOOPBACK_ADDRESSES: [&str; 3] = ["127.0.0.1", "::1", "[::1]"];

fn is_web(scheme: &str) -> bool {
    ["http", "https"]
        .iter()
        .any(|web| scheme.eq_ignore_ascii_case(web))
}

fn is_file(scheme: &str) -> bool {
    scheme.eq_ignore_ascii_case("file")
}

fn is_loopback_host(host: &str) -> bool {
    let host = lowercased(host);
    host == "localhost"
        || ends_with(&host, ".localhost")
        || host == "0.0.0.0"
        || LOOPBACK_ADDRESSES.contains(&host.as_str())
}

/// The parts of an address that WebKit may report another way. `host` and `path` keep their percent encoding.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct WebAddress {
    pub scheme: String,
    pub host: Option<String>,
    pub port: Option<i64>,
    pub path: String,
}

/// `address` as WebKit reports it: its scheme and host in lower case, without the scheme's own port, and `/` for an empty
/// path. None for an address that is not http or https, which WebKit reports as it is.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn webkit_form(address: WebAddress) -> Option<WebAddress> {
    let scheme = lowercased(&address.scheme);
    let own_port = match scheme.as_str() {
        "http" => 80,
        "https" => 443,
        _ => return None,
    };
    Some(WebAddress {
        scheme,
        host: address.host.map(|host| lowercased(&host)),
        port: address.port.filter(|port| *port != own_port),
        path: if address.path.is_empty() {
            "/".into()
        } else {
            address.path
        },
    })
}

/// Whether an address is http or https to the machine it is opened on. Such a page may use `window.zen.send`, and one on
/// another machine loads through a forward. `scheme` and `host` are what the app's URL parser reads in the address, never
/// text cut from it.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn is_loopback_page(scheme: &str, host: &str) -> bool {
    is_web(scheme) && is_loopback_host(host)
}
