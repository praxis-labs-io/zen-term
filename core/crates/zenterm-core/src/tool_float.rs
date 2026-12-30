//! How a `float = ...` config line becomes a tool float, for both apps.

use std::collections::HashMap;

use crate::config_text::{self, clusters, finite_number, is_whitespace, lowercased};
use crate::keymap::KeyChord;

/// How long a float's process lives: `none`, `dir` or `window` in a config.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum FloatPersistence {
    Ephemeral,
    Directory,
    Window,
}

impl FloatPersistence {
    fn parse(token: &str) -> Option<Self> {
        match token {
            "none" => Some(Self::Ephemeral),
            "dir" => Some(Self::Directory),
            "window" => Some(Self::Window),
            _ => None,
        }
    }
}

/// A float as its line reads, its shortcut as written: each app judges `key` with its own chord rules.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq)]
pub struct ConfigFloat {
    pub id: String,
    pub order: i64,
    pub title: String,
    pub icon: String,
    pub command: String,
    /// Home expanded and `.` and `..` resolved; a relative path stays relative.
    pub dir: Option<String>,
    pub width_fraction: f64,
    pub height_fraction: f64,
    pub requires_git_repo: bool,
    pub persist: FloatPersistence,
    pub key: String,
    pub shows_in_toolbar: bool,
}

/// Why a line makes no float.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum FloatDrop {
    /// No `title:`, or one with no letter or number.
    MissingTitle,
    MissingCommand {
        id: String,
        title: String,
    },
    MissingKey {
        id: String,
        title: String,
    },
    /// A `key:` the app's chord rules refuse.
    UnusableKey {
        id: String,
        title: String,
        key: String,
    },
}

#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum FractionField {
    Width,
    Height,
}

/// A field the float keeps despite, with the value written. Each holds the field's default unless it says otherwise.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, PartialEq)]
pub enum FloatFieldProblem {
    /// The float takes its line's place among the float lines.
    OrderNotInteger {
        got: String,
    },
    FractionUnreadable {
        field: FractionField,
        got: String,
    },
    FractionClamped {
        field: FractionField,
        got: String,
        to: f64,
    },
    PersistUnknown {
        got: String,
    },
    /// The float keeps its toolbar button.
    ToolbarUnknown {
        got: String,
    },
}

/// What a `float` line's value reads as, its key not yet judged.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, PartialEq)]
pub enum FloatLine {
    Dropped {
        problem: FloatDrop,
    },
    Read {
        float: ConfigFloat,
        problems: Vec<FloatFieldProblem>,
    },
}

/// The values a float takes for a field its line leaves out.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq)]
pub struct ConfigFloatDefaults {
    pub icon: String,
    pub fraction: f64,
    pub persist: FloatPersistence,
    pub fraction_min: f64,
    pub fraction_max: f64,
}

pub const DEFAULT_ICON: &str = "square.on.square";
pub const DEFAULT_FRACTION: f64 = 0.85;
pub const FRACTION_RANGE: (f64, f64) = (0.2, 1.0);

/// A float Linux can bind: its line and its `key:` as a Linux chord.
#[derive(Debug, Clone, PartialEq)]
pub struct KeyedFloat {
    pub float: ConfigFloat,
    pub chord: KeyChord,
}

impl FloatLine {
    /// Reads `value`, a `float` line after its `=`. `fallback_order` is the line's place among the float lines.
    pub fn read(value: &str, fallback_order: i64, home: &str) -> Self {
        let fields = fields(value);
        let field = |name: &str| fields.get(name).map(String::as_str);
        let title = field("title").unwrap_or_default().to_string();
        let Some(id) = identity(&fields) else {
            return Self::Dropped {
                problem: FloatDrop::MissingTitle,
            };
        };
        let Some(command) = field("command").filter(|c| !c.is_empty()) else {
            return Self::Dropped {
                problem: FloatDrop::MissingCommand { id, title },
            };
        };
        let Some(key) = field("key").filter(|k| !k.is_empty()) else {
            return Self::Dropped {
                problem: FloatDrop::MissingKey { id, title },
            };
        };
        let mut problems = Vec::new();
        let order = match field("order") {
            None => fallback_order,
            Some(raw) => raw.parse().unwrap_or_else(|_| {
                problems.push(FloatFieldProblem::OrderNotInteger {
                    got: raw.to_string(),
                });
                fallback_order
            }),
        };
        let mut fraction = |which, raw: Option<&str>| {
            let Some(raw) = raw else {
                return DEFAULT_FRACTION;
            };
            let Some(value) = finite_number(raw) else {
                problems.push(FloatFieldProblem::FractionUnreadable {
                    field: which,
                    got: raw.to_string(),
                });
                return DEFAULT_FRACTION;
            };
            let clamped = clamped_fraction(value);
            if clamped != value {
                problems.push(FloatFieldProblem::FractionClamped {
                    field: which,
                    got: raw.to_string(),
                    to: clamped,
                });
            }
            clamped
        };
        let width_fraction = fraction(FractionField::Width, field("width"));
        let height_fraction = fraction(FractionField::Height, field("height"));
        let persist = match field("persist") {
            None => FloatPersistence::Ephemeral,
            Some(raw) => FloatPersistence::parse(&lowercased(raw)).unwrap_or_else(|| {
                problems.push(FloatFieldProblem::PersistUnknown {
                    got: raw.to_string(),
                });
                FloatPersistence::Ephemeral
            }),
        };
        let shows_in_toolbar = match field("toolbar").map(|raw| (raw, lowercased(raw))) {
            None => true,
            Some((_, lowered)) if lowered == "false" => false,
            Some((_, lowered)) if lowered == "true" => true,
            Some((raw, _)) => {
                problems.push(FloatFieldProblem::ToolbarUnknown {
                    got: raw.to_string(),
                });
                true
            }
        };
        Self::Read {
            float: ConfigFloat {
                id,
                order,
                icon: field("icon").unwrap_or(DEFAULT_ICON).to_string(),
                command: command.to_string(),
                dir: field("dir").and_then(|dir| resolved_dir(dir, home, system_account_home)),
                width_fraction,
                height_fraction,
                requires_git_repo: field("git").is_some_and(|git| lowercased(git) == "true"),
                persist,
                key: key.to_string(),
                shows_in_toolbar,
                title,
            },
            problems,
        }
    }

    /// Judges the key as a Linux chord. A line dropped for its key reports only that.
    pub fn keyed(self) -> Result<(KeyedFloat, Vec<FloatFieldProblem>), FloatDrop> {
        match self {
            Self::Dropped { problem } => Err(problem),
            Self::Read { float, problems } => match KeyChord::parse(&float.key) {
                Some(chord) => Ok((KeyedFloat { float, chord }, problems)),
                None => Err(FloatDrop::UnusableKey {
                    id: float.id,
                    title: float.title,
                    key: float.key,
                }),
            },
        }
    }
}

/// `value` cut into its whitespace-separated tokens, a quoted run holding its spaces, as byte ranges.
fn tokens(value: &str) -> Vec<(usize, usize)> {
    let mut in_quotes = false;
    let mut spans: Vec<(usize, usize)> = Vec::new();
    let mut start: Option<usize> = None;
    for (index, cluster) in clusters(value) {
        if cluster == "\"" {
            in_quotes = !in_quotes;
        }
        let separates = is_whitespace(cluster) && !in_quotes;
        match (separates, start) {
            (true, Some(from)) => {
                spans.push((from, index));
                start = None;
            }
            (false, None) => start = Some(index),
            _ => {}
        }
    }
    if let Some(from) = start {
        spans.push((from, value.len()));
    }
    spans
}

/// Each `field:value` token of a line, its value unquoted; a later token wins and one with no `:` is skipped.
pub fn fields(value: &str) -> HashMap<String, String> {
    let mut fields = HashMap::new();
    for (start, end) in tokens(value) {
        let token = &value[start..end];
        if let Some(colon) = config_text::find(token, ":") {
            fields.insert(
                token[..colon].to_string(),
                config_text::unquote(&token[colon + 1..]).to_string(),
            );
        }
    }
    fields
}

fn identity(fields: &HashMap<String, String>) -> Option<String> {
    let id = slug(fields.get("title").map_or("", String::as_str));
    (!id.is_empty()).then_some(id)
}

/// A title lowercased, each run of anything but a letter or number one dash, none at either end.
pub fn slug(title: &str) -> String {
    let lowered = lowercased(title);
    let mut slug = String::new();
    let mut pending_separator = false;
    for (_, cluster) in clusters(&lowered) {
        let first = cluster.chars().next().unwrap_or(' ');
        if !(first.is_alphabetic() || first.is_numeric()) {
            pending_separator = true;
            continue;
        }
        if pending_separator && !slug.is_empty() {
            slug.push('-');
        }
        pending_separator = false;
        slug.push_str(cluster);
    }
    slug
}

pub fn clamped_fraction(value: f64) -> f64 {
    value.max(FRACTION_RANGE.0).min(FRACTION_RANGE.1)
}

/// A `dir:` value with `~` as `home` and `~name` as `account_home(name)`, standardized; nil when it is blank.
/// A `~name` with no account stays as written.
pub fn resolved_dir(
    text: &str,
    home: &str,
    account_home: impl Fn(&str) -> Option<String>,
) -> Option<String> {
    let trimmed = config_text::trim_inline_space(text);
    if trimmed.is_empty() {
        return None;
    }
    let expanded = trimmed.strip_prefix('~').and_then(|rest| {
        let (name, path) = rest.split_at(rest.find('/').unwrap_or(rest.len()));
        let folder = if name.is_empty() {
            Some(home.to_string())
        } else {
            account_home(name)
        };
        folder.map(|folder| format!("{folder}{path}"))
    });
    Some(standardized(expanded.as_deref().unwrap_or(trimmed)))
}

/// The home folder of the account `name`, from the system's user database.
pub fn system_account_home(name: &str) -> Option<String> {
    let name = std::ffi::CString::new(name).ok()?;
    let mut buffer = vec![0 as libc::c_char; 16 * 1024];
    let mut entry: libc::passwd = unsafe { std::mem::zeroed() };
    let mut found: *mut libc::passwd = std::ptr::null_mut();
    let status = unsafe {
        libc::getpwnam_r(
            name.as_ptr(),
            &mut entry,
            buffer.as_mut_ptr(),
            buffer.len(),
            &mut found,
        )
    };
    if status != 0 || found.is_null() || entry.pw_dir.is_null() {
        return None;
    }
    unsafe { std::ffi::CStr::from_ptr(entry.pw_dir) }
        .to_str()
        .ok()
        .map(str::to_string)
}

fn standardized(path: &str) -> String {
    let absolute = path.starts_with('/');
    let mut parts: Vec<&str> = Vec::new();
    for part in path.split('/') {
        match part {
            "" | "." => {}
            ".." if parts.last().is_some_and(|last| *last != "..") => {
                parts.pop();
            }
            ".." if absolute => {}
            part => parts.push(part),
        }
    }
    let joined = parts.join("/");
    match (absolute, joined.is_empty()) {
        (true, _) => format!("/{joined}"),
        (false, true) => ".".to_string(),
        (false, false) => joined,
    }
}

/// `segment`, the text between a float line's `=` and its comment, with `field:` set to `value`.
/// Replaces the last token naming the field, or puts the new one first; nil when the segment holds no token.
pub fn setting_field(segment: &str, field: &str, value: &str) -> Option<String> {
    let spans = tokens(segment);
    let &(first, _) = spans.first()?;
    let prefix = format!("{field}:");
    let names_field = |&&(start, end): &&(usize, usize)| {
        let token = &segment[start..end];
        token.starts_with(&prefix)
            && clusters(token).any(|(index, cluster)| index + cluster.len() == prefix.len())
    };
    let written = format!("{field}:{value}");
    Some(match spans.iter().rev().find(names_field) {
        Some(&(start, end)) => format!("{}{written}{}", &segment[..start], &segment[end..]),
        None => format!("{}{written} {}", &segment[..first], &segment[first..]),
    })
}

/// Where a float of each line shows, as indices into `places`: a repeated id keeps only its last line, at that
/// line's place, and ties in `order` keep line order.
pub fn display_order(places: &[FloatPlace]) -> Vec<u32> {
    let mut kept: Vec<usize> = Vec::new();
    for (index, place) in places.iter().enumerate() {
        kept.retain(|&earlier| places[earlier].id != place.id);
        kept.push(index);
    }
    kept.sort_by_key(|&index| places[index].order);
    kept.into_iter().map(|index| index as u32).collect()
}

/// A float line's id and order, for `display_order`.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FloatPlace {
    pub id: String,
    pub order: i64,
}

/// Reads a `float` line's value; `fallback_order` is its place among the float lines, `home` expands `dir:`.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn config_float_line(value: String, fallback_order: i64, home: String) -> FloatLine {
    FloatLine::read(&value, fallback_order, &home)
}

/// The id a `float` line's title makes, whether or not the line makes a float.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn config_float_id(value: String) -> Option<String> {
    identity(&fields(&value))
}

/// Each `field:value` of a `float` line's value, unquoted.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn config_float_fields(value: String) -> HashMap<String, String> {
    fields(&value)
}

/// The id a float with `title` takes, empty when the title holds no letter or number.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn config_float_slug(title: String) -> String {
    slug(&title)
}

/// A `dir:` value as the float reads it.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn config_float_dir(text: String, home: String) -> Option<String> {
    resolved_dir(&text, &home, system_account_home)
}

/// `value` clamped to the range a float's width and height take.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn config_float_clamped_fraction(value: f64) -> f64 {
    clamped_fraction(value)
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn config_float_defaults() -> ConfigFloatDefaults {
    ConfigFloatDefaults {
        icon: DEFAULT_ICON.to_string(),
        fraction: DEFAULT_FRACTION,
        persist: FloatPersistence::Ephemeral,
        fraction_min: FRACTION_RANGE.0,
        fraction_max: FRACTION_RANGE.1,
    }
}

/// `setting_field` for the text between a float line's `=` and its comment.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn config_float_setting_field(segment: String, field: String, value: String) -> Option<String> {
    setting_field(&segment, &field, &value)
}

/// `display_order` of the floats the lines kept, in line order.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn config_float_display_order(places: Vec<FloatPlace>) -> Vec<u32> {
    display_order(&places)
}

#[cfg(test)]
mod tests;
