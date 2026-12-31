// How an address reads at rest in a header.

use super::{LOOPBACK_ADDRESSES, is_loopback_page, is_web};
use crate::characters::{lowercased, pieces, starts_with};
use crate::layout::document::single_line;
use crate::layout::merge::normalize_posix_path;

const TEMPORARY_FOLDERS: [&str; 4] = [
    "/tmp",
    "/private/tmp",
    "/var/folders",
    "/private/var/folders",
];

/// An address as a header shows it at rest: its folder, name and detail in that order, between a glyph and a badge.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct AddressLabel {
    /// The whole address, which the field edits.
    #[cfg_attr(feature = "ffi", uniffi(default = ""))]
    pub full: String,
    #[cfg_attr(feature = "ffi", uniffi(default = ""))]
    pub folder: String,
    #[cfg_attr(feature = "ffi", uniffi(default = ""))]
    pub name: String,
    #[cfg_attr(feature = "ffi", uniffi(default = ""))]
    pub detail: String,
    #[cfg_attr(feature = "ffi", uniffi(default = None))]
    pub glyph: Option<AddressGlyph>,
    #[cfg_attr(feature = "ffi", uniffi(default = None))]
    pub badge: Option<AddressBadge>,
}

#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AddressGlyph {
    Secure,
    Loopback,
}

#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AddressBadge {
    Temporary,
    NotSecure,
}

#[cfg_attr(feature = "ffi", uniffi::export)]
impl AddressBadge {
    /// The badge as a person reads it.
    pub fn word(&self) -> String {
        match self {
            Self::Temporary => "Temp".into(),
            Self::NotSecure => "Not Secure".into(),
        }
    }
}

#[cfg_attr(feature = "ffi", uniffi::export)]
impl AddressLabel {
    /// The text a header shows.
    pub fn shown(&self) -> String {
        format!("{}{}{}", self.folder, self.name, self.detail)
    }

    /// The forms to try when the label is too wide, widest first. They drop the folders after the first one, then the
    /// first one, then all of them. Empty when there is no folder to drop.
    pub fn shorter(&self) -> Vec<AddressLabel> {
        let lead = ["~/", "/"]
            .into_iter()
            .find(|lead| starts_with(&self.folder, lead))
            .unwrap_or_default();
        let folders: Vec<&str> = pieces(&self.folder[lead.len()..], "/").collect();
        let Some((first, rest)) = folders.split_first() else {
            return Vec::new();
        };
        let after_first = (1..=rest.len()).map(|dropped| {
            let kept: String = rest[dropped..]
                .iter()
                .map(|name| format!("{name}/"))
                .collect();
            format!("{lead}{first}/…/{kept}")
        });
        after_first
            .chain([format!("{lead}…/"), String::new()])
            .map(|folder| AddressLabel {
                folder,
                ..self.clone()
            })
            .collect()
    }

    /// The widest of the label and its `shorter` forms whose text fits `within`, or the narrowest when none does.
    /// `widths` holds each form's `shown` width in that order, the label first.
    pub fn fitted(&self, within: f64, widths: Vec<f64>) -> AddressLabel {
        let forms: Vec<AddressLabel> = std::iter::once(self.clone())
            .chain(self.shorter())
            .collect();
        let fits = forms
            .iter()
            .zip(&widths)
            .find(|(_, width)| **width <= within)
            .map(|(form, _)| form.clone());
        fits.or_else(|| forms.last().cloned())
            .unwrap_or_else(|| self.clone())
    }
}

/// How a web address reads: its host without `www.`, its port, then its path. `scheme`, `host` and `port` are what the
/// app's URL parser reads in `address`. Any other address reads whole.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn site_label(
    address: &str,
    scheme: &str,
    host: Option<String>,
    port: Option<i64>,
) -> AddressLabel {
    let full = address.to_string();
    let web = host
        .filter(|_| is_web(scheme))
        .zip(address.split_once("://"));
    let Some((host, (_, after_scheme))) = web else {
        return AddressLabel {
            name: full.clone(),
            full,
            ..Default::default()
        };
    };
    let path = after_scheme.find(['/', '?', '#']);
    let detail = path.map_or("", |at| &after_scheme[at..]);
    let shown_host = if LOOPBACK_ADDRESSES.contains(&host.as_str()) {
        "localhost"
    } else if starts_with(&lowercased(&host), "www.") {
        &host["www.".len()..]
    } else {
        &host
    };
    let port = port.map(|port| format!(":{port}")).unwrap_or_default();
    let (glyph, badge) = if is_loopback_page(scheme, &host) {
        (Some(AddressGlyph::Loopback), None)
    } else if scheme.eq_ignore_ascii_case("https") {
        (Some(AddressGlyph::Secure), None)
    } else {
        (None, Some(AddressBadge::NotSecure))
    };
    AddressLabel {
        full,
        name: single_line(shown_host) + &port,
        detail: if detail == "/" { "" } else { detail }.to_string(),
        glyph,
        badge,
        ..Default::default()
    }
}

/// How a file reads: its name after its folder from `workspace`, else from `home` as `~`, else whole. A temporary file
/// outside the workspace reads by its name alone. Paths are absolute, and one that names an accent in two scalars
/// matches only a folder that does too.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn file_label(path: &str, workspace: Option<String>, home: &str) -> AddressLabel {
    let full = normalize_posix_path(path);
    let (parent, name) = parent_and_name(&full);
    let mut label = AddressLabel {
        name: single_line(name),
        ..Default::default()
    };
    if let Some(inside) = workspace.and_then(|root| subfolder(parent, &root)) {
        label.folder = single_line(&inside);
    } else if is_temporary(&full) {
        label.badge = Some(AddressBadge::Temporary);
    } else if let Some(inside) = subfolder(parent, home) {
        label.folder = format!("~/{}", single_line(&inside));
    } else if parent == "/" {
        label.folder = parent.to_string();
    } else {
        label.folder = single_line(parent) + "/";
    }
    label.full = full;
    label
}

/// Whether the file at `path`, an absolute path with no `.` or `..`, is in a folder the system empties.
pub(super) fn is_temporary(path: &str) -> bool {
    let (parent, _) = parent_and_name(path);
    TEMPORARY_FOLDERS
        .iter()
        .any(|folder| subfolder(parent, folder).is_some())
}

fn parent_and_name(path: &str) -> (&str, &str) {
    match path.rsplit_once('/') {
        Some(("", "")) => ("/", "/"),
        Some(("", name)) => ("/", name),
        Some(split) => split,
        None => ("", path),
    }
}

fn subfolder(folder: &str, root: &str) -> Option<String> {
    let root = normalize_posix_path(root);
    let root = root.strip_suffix('/').unwrap_or(&root);
    if folder == root {
        return Some(String::new());
    }
    let under = format!("{root}/");
    starts_with(folder, &under).then(|| format!("{}/", &folder[under.len()..]))
}
