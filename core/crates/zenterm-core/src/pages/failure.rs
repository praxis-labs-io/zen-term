// The words a page shows for a load that failed, in ZenTerm's voice rather than the engine's.

use super::{
    is_loopback_page,
    media::{LinuxSystem, MediaPlugins, missing_media},
};
use crate::characters::clusters;
use crate::keymap::Platform;
use crate::layout::document::single_line;

/// What went wrong, as each app reads it from its engine's error.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PageFailureKind {
    CannotFindHost,
    CannotConnect,
    Offline,
    TimedOut,
    ConnectionLost,
    CannotVerify,
    NoFile,
    BadAddress,
    /// The engine's process that drew the page ended.
    Crashed,
    /// An engine error with no words of its own.
    Other,
}

/// What a page could not reach: a file or folder it was opened from, or the media plugins this machine doesn't have.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum PageMissing {
    File,
    Folder,
    /// The named machine that holds the file cannot be reached.
    Machine {
        name: String,
    },
    /// The media plugins a crashed page may have needed, which `system` names its own way.
    Media {
        plugins: Vec<MediaPlugins>,
        system: LinuxSystem,
    },
}

/// The address that failed, as the app's URL parser reads it. `host` and `path` have their percent encoding removed,
/// and `path` keeps a trailing slash.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FailedAddress {
    pub address: String,
    pub scheme: String,
    pub host: Option<String>,
    pub port: Option<i64>,
    pub path: String,
}

/// A load that failed. `kind` is none for a failure of ZenTerm's own, which keeps `message`.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct FailedLoad {
    pub address: Option<FailedAddress>,
    pub kind: Option<PageFailureKind>,
    pub message: String,
    pub missing: Option<PageMissing>,
}

/// What a failed page shows: a title and a message whose names never break across lines.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PageFailureCopy {
    pub title: String,
    pub message: String,
}

/// The words `platform`'s app shows for `failure`. Only the offline title names the platform's machine.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn page_failure_copy(failure: &FailedLoad, platform: Platform) -> PageFailureCopy {
    let address = failure.address.as_ref();
    let copy = |title: &str, message: String| PageFailureCopy {
        title: title.into(),
        message,
    };
    match &failure.missing {
        Some(PageMissing::File) => {
            let name = unbroken(&address.map_or("The file".into(), |a| file_name(&a.path)));
            return copy("File Not Found", format!("{name} was moved or deleted."));
        }
        Some(PageMissing::Folder) => {
            let message = address.map_or("The folder was moved or deleted.".into(), |a| {
                format!(
                    "The {} folder was moved or deleted.",
                    unbroken(&folder_name(&a.path))
                )
            });
            return copy("Folder Not Found", message);
        }
        Some(PageMissing::Machine { name }) => {
            return PageFailureCopy {
                title: format!("Can't Reach {name}"),
                message: format!("The page loads when {} reconnects.", unbroken(name)),
            };
        }
        Some(PageMissing::Media { .. }) | None => {}
    }
    if let Some(file) = address.filter(|a| a.scheme.eq_ignore_ascii_case("file")) {
        let name = unbroken(&file_name(&file.path));
        return copy("Page Didn't Load", format!("ZenTerm couldn't show {name}."));
    }
    let site = address
        .and_then(|a| a.host.as_deref())
        .map_or("the site".into(), unbroken);
    let place = address.map_or(site.clone(), |a| unbroken(&host_and_port(a)));
    let Some(kind) = failure.kind else {
        return copy("Page Didn't Load", failure.message.clone());
    };
    match kind {
        PageFailureKind::CannotFindHost => copy(
            "Can't Find the Server",
            format!("No server answers to {site}. Check the address."),
        ),
        PageFailureKind::CannotConnect => {
            let loopback = address.is_some_and(|a| {
                is_loopback_page(&a.scheme, a.host.as_deref().unwrap_or_default())
            });
            let message = if loopback {
                format!("Nothing is listening on {place}. Start its server, then reload.")
            } else {
                format!("The server at {site} refused the connection.")
            };
            copy("Can't Connect", message)
        }
        PageFailureKind::Offline => PageFailureCopy {
            title: format!("This {} Is Offline", machine_word(platform)),
            message: "Connect to the internet, then reload.".into(),
        },
        PageFailureKind::TimedOut => copy(
            "The Server Didn't Answer",
            format!("The server at {site} didn't answer in time."),
        ),
        PageFailureKind::ConnectionLost => copy(
            "The Connection Dropped",
            format!("The connection to {site} dropped before the page loaded."),
        ),
        PageFailureKind::CannotVerify => copy(
            "Can't Verify the Site",
            format!("ZenTerm can't make a secure connection to {site}."),
        ),
        PageFailureKind::NoFile => {
            let path = address.map_or("this address".into(), |a| unbroken(&trimmed_path(&a.path)));
            copy("File Not Found", format!("No file at {path}."))
        }
        PageFailureKind::BadAddress => {
            let shown = address.map_or("this address".into(), |a| unbroken(&a.address));
            copy(
                "Can't Open This Address",
                format!("A page can't load {shown}."),
            )
        }
        PageFailureKind::Crashed => {
            let crashed = match address.and_then(|a| a.host.as_deref()) {
                Some(host) if !host.is_empty() => {
                    format!("The page at {} crashed.", unbroken(host))
                }
                _ => "The page crashed.".to_string(),
            };
            let lacking = match &failure.missing {
                Some(PageMissing::Media { plugins, system }) => missing_media(plugins, *system),
                _ => None,
            };
            let message = match lacking {
                None => format!("{crashed} Reload to open it again."),
                Some(media) => match media.command {
                    Some(command) => format!(
                        "{crashed} {} Install them, then reload:\n{command}",
                        media.lacking
                    ),
                    None => format!("{crashed} {} Install them, then reload.", media.lacking),
                },
            };
            copy("Page Crashed", message)
        }
        PageFailureKind::Other => {
            copy("Page Didn't Load", format!("ZenTerm couldn't load {site}."))
        }
    }
}

fn machine_word(platform: Platform) -> &'static str {
    match platform {
        Platform::Mac => "Mac",
        Platform::Linux => "Machine",
    }
}

// A word joiner between each character keeps a name on one line, where it would break at a hyphen or a slash.
fn unbroken(name: &str) -> String {
    let shown = single_line(name);
    let characters: Vec<&str> = clusters(&shown).map(|(_, cluster)| cluster).collect();
    characters.join("\u{2060}")
}

fn host_and_port(address: &FailedAddress) -> String {
    let name = address.host.as_deref().unwrap_or_default();
    let host = if name.contains(':') {
        format!("[{name}]")
    } else {
        name.to_string()
    };
    address
        .port
        .map_or(host.clone(), |port| format!("{host}:{port}"))
}

fn components(path: &str) -> Vec<&str> {
    path.split('/').filter(|part| !part.is_empty()).collect()
}

// Foundation's `lastPathComponent`: the last name in the path, `/` for the root and nothing for an empty path.
fn file_name(path: &str) -> String {
    match components(path).last() {
        Some(name) => (*name).to_string(),
        None if path.starts_with('/') => "/".into(),
        None => String::new(),
    }
}

// The folder a path names itself when it ends in a slash, else the folder that holds it.
fn folder_name(path: &str) -> String {
    let parts = components(path);
    let folder = if path.ends_with('/') {
        parts.last()
    } else {
        parts.len().checked_sub(2).and_then(|at| parts.get(at))
    };
    match folder {
        Some(name) => (*name).to_string(),
        None if path.starts_with('/') => "/".into(),
        None => String::new(),
    }
}

// Foundation's `path`, which drops a trailing slash.
fn trimmed_path(path: &str) -> String {
    match path.trim_end_matches('/') {
        "" if path.starts_with('/') => "/".into(),
        kept => kept.to_string(),
    }
}
