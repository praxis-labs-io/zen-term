// What a page sends its agent through `window.zen.send`: which messages it may send, when the agent gets one, who may
// wait for one, and what a script an agent runs in a page says when it fails.

use crate::control::{ControlWire, PageConsoleEntry, PageConsoleKind, ZenEnvelope};

/// Why a message a page sent is refused before it reaches anyone.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PageMessageRefusal {
    InvalidType,
    InvalidJson,
    TooLarge,
    CarriesTag,
}

impl PageMessageRefusal {
    pub const fn message(self) -> &'static str {
        match self {
            Self::InvalidType => "Message must be a JSON string.",
            Self::InvalidJson => "Value cannot be serialized as JSON.",
            Self::TooLarge => "Message exceeds 16 KiB.",
            Self::CarriesTag => "Message cannot contain a <zen or </zen tag.",
        }
    }
}

/// The words for `refusal`, as the page's `window.zen.send` rejects with them.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn page_message_refusal_message(refusal: PageMessageRefusal) -> String {
    refusal.message().to_string()
}

/// Why `json`, as a page's `window.zen.send` posted it, is no message, or none: it must be JSON of at most 16 KiB with
/// no zen-envelope tag in its text, a string in it or a key.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn page_message_refusal(json: &str) -> Option<PageMessageRefusal> {
    if json.len() > ControlWire::MAX_PAGE_MESSAGE_BYTES {
        return Some(PageMessageRefusal::TooLarge);
    }
    if ZenEnvelope::carries_tag(json) {
        return Some(PageMessageRefusal::CarriesTag);
    }
    let Ok(value) = serde_json::from_str::<serde_json::Value>(json) else {
        return Some(PageMessageRefusal::InvalidJson);
    };
    carries_tag(&value).then_some(PageMessageRefusal::CarriesTag)
}

fn carries_tag(value: &serde_json::Value) -> bool {
    use serde_json::Value;
    match value {
        Value::Null | Value::Bool(_) | Value::Number(_) => false,
        Value::String(text) => ZenEnvelope::carries_tag(text),
        Value::Array(items) => items.iter().any(carries_tag),
        Value::Object(fields) => fields
            .iter()
            .any(|(key, value)| ZenEnvelope::carries_tag(key) || carries_tag(value)),
    }
}

/// Why a page's message, which no `page.wait` took, does not reach the pane that opened the page.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PageDeliveryRefusal {
    PageClosed,
    NoParent,
    ParentClosed,
    AtShell,
    Blocked,
    NoServerTerminal,
}

impl PageDeliveryRefusal {
    pub const fn message(self) -> &'static str {
        match self {
            Self::PageClosed => "The page is closed.",
            Self::NoParent => "This page has no parent pane.",
            Self::ParentClosed => "The parent pane is closed.",
            Self::AtShell => "The parent pane is at a shell, not running an agent.",
            Self::Blocked => "The parent agent is waiting on the user.",
            Self::NoServerTerminal => "The parent pane has no server terminal.",
        }
    }
}

/// The words for `refusal`, as the page's `window.zen.send` rejects with them.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn page_delivery_refusal_message(refusal: PageDeliveryRefusal) -> String {
    refusal.message().to_string()
}

/// What the app knows of a page and the pane that opened it when the page sends a message no wait takes.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PageDeliveryFacts {
    /// Whether the page still shows in a pane.
    pub page_shown: bool,
    /// The pane that opened the page.
    pub parent: Option<i64>,
    /// Whether that pane is still open.
    pub parent_open: bool,
    /// Whether an agent reported from that pane and still runs there.
    pub runs_agent: bool,
    /// Whether that pane's program is its shell.
    pub at_shell: bool,
    /// Whether the agent waits on its person.
    pub blocked: bool,
}

/// Why a page's message does not go to the pane that opened it, or none when it goes there. An agent that never reported
/// is refused: a message never goes to a program that is not an agent.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn page_delivery_refusal(facts: PageDeliveryFacts) -> Option<PageDeliveryRefusal> {
    if !facts.page_shown {
        return Some(PageDeliveryRefusal::PageClosed);
    }
    if facts.parent.is_none() {
        return Some(PageDeliveryRefusal::NoParent);
    }
    if !facts.parent_open {
        return Some(PageDeliveryRefusal::ParentClosed);
    }
    if !facts.runs_agent || facts.at_shell {
        return Some(PageDeliveryRefusal::AtShell);
    }
    facts.blocked.then_some(PageDeliveryRefusal::Blocked)
}

/// Why `caller` may not wait for page `token`'s messages, or none. Only the live pane that opened the page may.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn page_message_wait_refusal(
    token: i64,
    parent: Option<i64>,
    caller: Option<i64>,
    parent_open: bool,
) -> Option<String> {
    let Some(parent) = parent else {
        return Some(format!("Page {token} has no parent pane."));
    };
    (caller != Some(parent) || !parent_open)
        .then(|| format!("Only page {token}'s parent pane can wait for messages from it."))
}

/// How a script an agent runs in a page, or a read of its text, did not answer.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, PartialEq)]
pub enum PageScriptFailure {
    Threw {
        message: String,
    },
    Unencodable {
        reason: String,
    },
    TimedOut {
        seconds: f64,
    },
    /// The page loaded another document before the script answered.
    Replaced,
}

/// What `page.eval` answers when its script fails.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn page_eval_failure_message(failure: PageScriptFailure) -> String {
    match failure {
        PageScriptFailure::Threw { message } => format!("The script threw: {message}"),
        PageScriptFailure::Unencodable { reason } => {
            format!("The script's value cannot be returned as JSON: {reason}")
        }
        PageScriptFailure::TimedOut { seconds } => {
            format!(
                "The script did not finish within {} seconds.",
                seconds as i64
            )
        }
        PageScriptFailure::Replaced => {
            "The page loaded another document before the script finished.".to_string()
        }
    }
}

/// What `page.read` answers when the page's text cannot be read.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn page_read_failure_message(failure: PageScriptFailure) -> String {
    match failure {
        PageScriptFailure::TimedOut { seconds } => {
            format!("The page did not answer within {} seconds.", seconds as i64)
        }
        PageScriptFailure::Replaced => {
            "The page loaded another document before its text was read.".to_string()
        }
        PageScriptFailure::Threw { message: reason }
        | PageScriptFailure::Unencodable { reason } => {
            format!("The page's text could not be read: {reason}")
        }
    }
}

impl PageConsoleKind {
    /// The kind the console script posts as `name`, none for any other.
    pub fn named(name: &str) -> Option<Self> {
        match name {
            "warning" => Some(Self::Warning),
            "error" => Some(Self::Error),
            "exception" => Some(Self::Exception),
            "load" => Some(Self::Load),
            _ => None,
        }
    }
}

/// A page's last warnings, errors, uncaught exceptions and failed element loads, oldest first. Sequence numbers keep
/// counting past the entries the cap drops.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct PageConsoleLog {
    pub entries: Vec<PageConsoleEntry>,
    pub last_seq: i64,
}

impl PageConsoleLog {
    pub const CAPACITY: usize = 200;
    pub const LONGEST_TEXT: usize = 2000;

    pub fn append(&mut self, kind: PageConsoleKind, text: &str, source: Option<&str>) {
        let cut = |text: &str| text.chars().take(Self::LONGEST_TEXT).collect::<String>();
        self.last_seq += 1;
        self.entries.push(PageConsoleEntry {
            seq: self.last_seq,
            kind,
            text: cut(text),
            source: source.filter(|source| !source.is_empty()).map(cut),
        });
        let over = self.entries.len().saturating_sub(Self::CAPACITY);
        self.entries.drain(..over);
    }

    /// The entries whose sequence number is past `seq`.
    pub fn after(&self, seq: i64) -> Vec<PageConsoleEntry> {
        self.entries
            .iter()
            .filter(|entry| entry.seq > seq)
            .cloned()
            .collect()
    }
}

/// The kind the console script posts as `name`, none for any other.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn page_console_kind_named(name: &str) -> Option<PageConsoleKind> {
    PageConsoleKind::named(name)
}

/// The entries of `console` whose sequence number is past `seq`.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn page_console_after(console: &PageConsoleLog, seq: i64) -> Vec<PageConsoleEntry> {
    console.after(seq)
}

/// `console` with an entry of `kind` added, its text and source cut to their longest.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn page_console_appending(
    console: PageConsoleLog,
    kind: PageConsoleKind,
    text: String,
    source: Option<String>,
) -> PageConsoleLog {
    let mut console = console;
    console.append(kind, &text, source.as_deref());
    console
}

/// What a page that had not settled `seconds` after it was asked says: still loading, or a loaded Markdown file whose
/// diagrams were still drawing.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn page_unsettled_message(drawing: bool, seconds: u32) -> String {
    if drawing {
        format!("The page's diagrams were still drawing after {seconds} seconds.")
    } else {
        format!("The page was still loading after {seconds} seconds.")
    }
}
