// What typed text names as a page, read as the Mac's Swift reads it.

use super::{is_file, is_loopback_host, is_web};
use crate::characters::{
    clusters, contains, ends_with, find, is_letter_or_number, lowercased, pieces, starts_with,
};
use crate::config_text::is_inline_space;
use crate::naming::expanding_home;
use crate::tool_float::system_account_home;

const SEARCH_ADDRESS: &str = "https://duckduckgo.com/?q=";
const SEARCH_KEEPS: &[u8] = b"!$'()*,-./:;?@_~";
/// Unicode's format characters, as flat lo, hi pairs. They are invisible, so an address that holds one is not what it
/// looks like.
const FORMAT_CHARACTERS: &[(u32, u32)] = &[
    (0xad, 0xad),
    (0x600, 0x605),
    (0x61c, 0x61c),
    (0x6dd, 0x6dd),
    (0x70f, 0x70f),
    (0x890, 0x891),
    (0x8e2, 0x8e2),
    (0x180e, 0x180e),
    (0x200b, 0x200f),
    (0x202a, 0x202e),
    (0x2060, 0x2064),
    (0x2066, 0x206f),
    (0xfeff, 0xfeff),
    (0xfff9, 0xfffb),
    (0x110bd, 0x110bd),
    (0x110cd, 0x110cd),
    (0x13430, 0x1343f),
    (0x1bca0, 0x1bca3),
    (0x1d173, 0x1d17a),
    (0xe0001, 0xe0001),
    (0xe0020, 0xe007f),
];

/// Where the files a typed path names are.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum PageFiles {
    /// On this machine, where `~` is `home`.
    Here { home: String },
    /// On a machine whose disk the app cannot read. A relative path names a file only from a folder there.
    Elsewhere { has_folder: bool },
}

/// What typed text names. An app tries `file`, then `address`, then `otherwise`.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TypedPage {
    /// A path, from the app's folder unless it starts with `/`. On this machine it is the page only when a file is there,
    /// not a folder. On another machine it is the page.
    pub file: Option<String>,
    /// The page, when the app's own URL parser reads it.
    pub address: Option<String>,
    /// Whether an `address` the parser finds no host in is refused with `NoHost`.
    pub needs_host: bool,
    pub otherwise: PageFallback,
}

/// What typed text that names no page comes to.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum PageFallback {
    /// The address of a web search for the text.
    Search {
        address: String,
    },
    Refused {
        refusal: PageRefusal,
    },
}

/// Why typed text names nothing to load.
#[cfg_attr(feature = "ffi", derive(uniffi::Error))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum PageRefusal {
    Empty,
    ControlCharacter,
    NoHost,
    HomeOnAnotherMachine,
    UnresolvedFile { path: String },
}

#[cfg_attr(feature = "ffi", uniffi::export)]
impl PageRefusal {
    /// The reason as a person reads it.
    pub fn message(&self) -> String {
        match self {
            Self::Empty => "The address is empty.".into(),
            Self::ControlCharacter => {
                "An address can't hold a line break, a tab or another control character.".into()
            }
            Self::NoHost => "A web address needs a host, such as localhost:3000.".into(),
            Self::HomeOnAnotherMachine => {
                "A path on another machine can't start with ~. Give its full path.".into()
            }
            Self::UnresolvedFile { path } => format!("No file at {path}."),
        }
    }
}

/// Reads what a person or agent typed as a page. With `requires_file`, text shaped like a file path that names no page is
/// refused, never searched for.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn read_typed_page(text: &str, files: &PageFiles, requires_file: bool) -> TypedPage {
    let typed = text.trim_matches(is_space_or_break);
    if typed.is_empty() {
        return TypedPage::refused(PageRefusal::Empty);
    }
    if typed.chars().any(is_control_or_format) {
        return TypedPage::refused(PageRefusal::ControlCharacter);
    }
    let file = match typed_file(typed, files) {
        Ok(file) => file,
        Err(refusal) => return TypedPage::refused(refusal),
    };
    let scheme = typed.split_once(':').map_or("", |(scheme, _)| scheme);
    let needs_host = is_web(scheme);
    let address = if needs_host || is_file(scheme) {
        Some(typed.to_string())
    } else {
        address_from_host(typed)
    };
    let otherwise = if requires_file && is_path_shaped(typed) {
        let path = typed.to_string();
        PageFallback::Refused {
            refusal: PageRefusal::UnresolvedFile { path },
        }
    } else {
        PageFallback::Search {
            address: search_address(typed),
        }
    };
    TypedPage {
        file,
        address,
        needs_host,
        otherwise,
    }
}

impl TypedPage {
    fn refused(refusal: PageRefusal) -> Self {
        Self {
            file: None,
            address: None,
            needs_host: false,
            otherwise: PageFallback::Refused { refusal },
        }
    }
}

/// Whether `text` is shaped like a file path: it starts with `/`, `./`, `../` or `~`, or names an HTML file and no host.
/// Such text names a file, so a missing one is refused rather than searched for.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn is_path_shaped(text: &str) -> bool {
    if contains(text, "://") {
        return false;
    }
    if ["/", "./", "../", "~"]
        .iter()
        .any(|lead| starts_with(text, lead))
    {
        return true;
    }
    let first = first_piece(text, "/");
    let names_host = find(text, "/").is_some()
        && (find(first, ":").is_some()
            || find(first, ".").is_some()
            || lowercased(first) == "localhost");
    let lowered = lowercased(text);
    !names_host
        && [".html", ".htm"]
            .iter()
            .any(|kind| ends_with(&lowered, kind))
}

fn is_space_or_break(character: char) -> bool {
    is_inline_space(character)
        || matches!(
            character,
            '\u{a}'..='\u{d}' | '\u{85}' | '\u{2028}' | '\u{2029}'
        )
}

fn is_control_or_format(character: char) -> bool {
    let code = character as u32;
    character.is_control()
        || FORMAT_CHARACTERS
            .iter()
            .any(|&(low, high)| (low..=high).contains(&code))
}

fn typed_file(typed: &str, files: &PageFiles) -> Result<Option<String>, PageRefusal> {
    match files {
        PageFiles::Here { home } => Ok((!contains(typed, "://")).then(|| {
            let path = expanding_home(typed, home, system_account_home);
            match path.trim_end_matches('/') {
                "" if !path.is_empty() => "/".to_string(),
                kept => kept.to_string(),
            }
        })),
        PageFiles::Elsewhere { .. } if !is_path_shaped(typed) => Ok(None),
        PageFiles::Elsewhere { .. } if starts_with(typed, "~") => {
            Err(PageRefusal::HomeOnAnotherMachine)
        }
        PageFiles::Elsewhere { has_folder } => {
            Ok((*has_folder || starts_with(typed, "/")).then(|| typed.to_string()))
        }
    }
}

fn first_piece<'a>(text: &'a str, separator: &str) -> &'a str {
    pieces(text, separator).next().unwrap_or(text)
}

// A server on loopback rarely has a certificate, so it takes http, and any other host https.
fn address_from_host(typed: &str) -> Option<String> {
    if find(typed, " ").is_some() {
        return None;
    }
    let host = leading_host(typed)?;
    let scheme = if is_loopback_host(host) {
        "http"
    } else {
        "https"
    };
    Some(format!("{scheme}://{typed}"))
}

fn leading_host(typed: &str) -> Option<&str> {
    let host_and_port = first_piece(typed, "/");
    let host = if starts_with(host_and_port, "[") {
        find(host_and_port, "]").map_or(host_and_port, |end| &host_and_port[..=end])
    } else {
        first_piece(host_and_port, ":")
    };
    let is_name = || {
        pieces(host, ".").nth(1).is_some()
            && clusters(host)
                .all(|(_, cluster)| is_letter_or_number(cluster) || matches!(cluster, "-" | "."))
    };
    (is_loopback_host(host) || is_name()).then_some(host)
}

fn search_address(query: &str) -> String {
    let mut address = SEARCH_ADDRESS.to_string();
    for byte in query.bytes() {
        if byte.is_ascii_alphanumeric() || SEARCH_KEEPS.contains(&byte) {
            address.push(byte as char);
        } else {
            address.push_str(&format!("%{byte:02X}"));
        }
    }
    address
}
