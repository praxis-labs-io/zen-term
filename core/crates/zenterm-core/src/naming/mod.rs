//! How a tab, a workspace, a pane and an agent's task are named for display, from what each terminal reports.

mod agent_task;
mod path_display;
mod process_arguments;
#[cfg(test)]
mod tests;

pub use agent_task::{is_working_title, reported_task};
pub use path_display::abbreviating_home;
pub use process_arguments::{
    command_name, is_interactive_shell, program_name, script_name, without_version,
};

use crate::characters::{clusters, find, is_letter_or_number, is_whitespace};
use crate::layout::document::single_line;
use path_display::{folder_name, last_component};

/// The program a terminal runs in front, as zen-server reports it.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ForegroundFacts {
    pub name: String,
    pub argv: Vec<String>,
    pub at_shell: bool,
}

/// The agent that reports OSC 7501 from a pane: every name it goes by, and the pane's last title with no spinner.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct AgentFacts {
    pub names: Vec<String>,
    pub resting_title: Option<String>,
}

/// What a terminal pane reports that it can be named for.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct TerminalFacts {
    pub title: Option<String>,
    pub directory: Option<String>,
    pub foreground: Option<ForegroundFacts>,
    pub agent: Option<AgentFacts>,
}

/// A tab's focused canvas pane, which names the tab.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum FocusedPane {
    Page { title: String },
    Terminal { facts: TerminalFacts },
}

/// What names a workspace: the name the user pinned, the one its entry gives, the folder of its active tab's focused
/// terminal, which is none for a page, and its own folder.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct WorkspaceFacts {
    pub pinned: Option<String>,
    pub given: Option<String>,
    pub pane_folder: Option<String>,
    pub folder: String,
}

/// What a pane's header reads: its name, then its folder.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PaneHeaderText {
    pub name: String,
    pub path: Option<String>,
}

/// The name a tab nobody named reads: its agent's task, its program's title without status symbols, the folder a
/// path title names, its folder, else `shell`.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn live_tab_name(focused: &FocusedPane, home: &str) -> String {
    let facts = match focused {
        FocusedPane::Page { title } => return page_title(title),
        FocusedPane::Terminal { facts } => facts,
    };
    reported_task(facts, home).unwrap_or_else(|| tab_title(facts, home))
}

/// A tab's name: the one the user gave, unless it is blank, else `live`.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn tab_name(given: Option<String>, live: String) -> String {
    given
        .filter(|name| !clusters(name).all(|(_, cluster)| is_whitespace(cluster)))
        .unwrap_or(live)
}

/// A workspace's name: the pinned one unless it is blank, the given one, else its folder's.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn workspace_name(facts: &WorkspaceFacts, home: &str) -> String {
    let folder = facts.pane_folder.as_ref().unwrap_or(&facts.folder);
    let live = facts.given.clone().unwrap_or_else(|| {
        let root = if folder.is_empty() { "" } else { "/" };
        folder_name(folder, home).unwrap_or_else(|| root.to_string())
    });
    tab_name(facts.pinned.clone(), live)
}

/// A page's name, `Page` while it has no title.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn page_title(title: &str) -> String {
    if title.is_empty() {
        "Page".into()
    } else {
        title.into()
    }
}

/// What runs in a pane: the agent that reports from it by its own name, since some run under a runtime, else its
/// program, else the shell.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_program(agent: Option<String>, foreground: Option<ForegroundFacts>) -> String {
    if let Some(agent) = agent.filter(|name| !name.is_empty()) {
        return agent;
    }
    let Some(foreground) = foreground else {
        return "shell".into();
    };
    running_program(&foreground)
        .or_else(|| {
            foreground
                .argv
                .first()
                .and_then(|first| program_name(first))
        })
        .unwrap_or_else(|| {
            if foreground.at_shell {
                "shell"
            } else {
                "program"
            }
            .into()
        })
}

/// What a pane's header reads: the name it was given, else `running`, then its folder with `home` as `~`, or behind
/// `ssh` the folder its `user@host:folder` title names, as written, else none. `home` is `None` when its machine's home
/// is unknown, which keeps the folder whole.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn pane_header(
    given: Option<String>,
    running: String,
    facts: &TerminalFacts,
    home: Option<String>,
) -> PaneHeaderText {
    PaneHeaderText {
        name: given.filter(|name| !name.is_empty()).unwrap_or(running),
        path: header_folder(facts, home),
    }
}

/// The program a foreground runs, by the name its machine would not show the arguments of. `None` at a prompt.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn running_program(foreground: &ForegroundFacts) -> Option<String> {
    if foreground.at_shell {
        return None;
    }
    if !foreground.argv.is_empty() {
        if is_interactive_shell(&foreground.argv) {
            return None;
        }
        if let Some(name) = command_name(&foreground.argv) {
            return Some(name);
        }
    }
    let name = &foreground.name;
    (!name.is_empty() && !is_interactive_shell(std::slice::from_ref(name))).then(|| name.clone())
}

/// Whether a foreground runs `ssh`, behind which a pane's folder is still its last local one. False at a prompt.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn is_ssh(foreground: &ForegroundFacts) -> bool {
    running_program(foreground).as_deref() == Some("ssh")
}

// A pane keeps its last local folder behind `ssh`, so nothing but the title says where it is there.
fn header_folder(facts: &TerminalFacts, home: Option<String>) -> Option<String> {
    if facts.foreground.as_ref().is_some_and(is_ssh) {
        let title = facts.title.as_deref().unwrap_or_default();
        let (user, folder) = prompt_folder(trimmed(title));
        return (user.is_some() && is_path(title, None, "")).then(|| folder.to_string());
    }
    let folder = facts.directory.as_deref()?;
    Some(home.map_or_else(
        || folder.to_string(),
        |home| abbreviating_home(folder, &home),
    ))
}

fn tab_title(facts: &TerminalFacts, home: &str) -> String {
    let raw = facts.title.as_deref().unwrap_or_default();
    let directory = facts.directory.as_deref();
    if is_path(raw, directory, home) {
        return folder_name_of_path(raw, facts, home);
    }
    let shown = without_status(raw);
    if !shown.is_empty() {
        return shown;
    }
    directory
        .and_then(|directory| folder_name(directory, home))
        .unwrap_or_else(|| "shell".into())
}

fn pieces(text: &str, divides: impl Fn(&str) -> bool) -> impl Iterator<Item = &str> {
    let mut parts = clusters(text);
    let mut start = 0;
    std::iter::from_fn(move || {
        while start < text.len() {
            let from = start;
            let divider = parts.find(|(_, cluster)| divides(cluster));
            let end = divider.map_or(text.len(), |(at, cluster)| {
                start = at + cluster.len();
                at
            });
            if divider.is_none() {
                start = text.len();
            }
            if from < end {
                return Some(&text[from..end]);
            }
        }
        None
    })
}

// `CharacterSet.whitespacesAndNewlines` holds the zero-width space, which `char::is_whitespace` does not.
fn trimmed(text: &str) -> &str {
    text.trim_matches(|c: char| c.is_whitespace() || c == '\u{200b}')
}

/// `title` without the words of bare symbols an agent leads it with (`✳`, `[ ! ]`, a spinner frame and its `-`).
fn without_status(title: &str) -> String {
    let mut shown = trimmed(title);
    while let Some(space) = find(shown, " ")
        && !clusters(&shown[..space]).any(|(_, cluster)| is_letter_or_number(cluster))
    {
        shown = &shown[space + 1..];
    }
    trimmed(shown).to_string()
}

fn path_start(title: &str) -> &str {
    let start = clusters(title)
        .find(|(_, cluster)| is_letter_or_number(cluster) || matches!(*cluster, "~" | "/" | "."));
    start.map_or("", |(at, _)| &title[at..])
}

/// Whether `title` is a path: a shell titles its prompt with the folder, bare or as `user@host:folder`, and a job
/// with its command line, which can start with a path too.
fn is_path(title: &str, directory: Option<&str>, home: &str) -> bool {
    let start = trimmed(path_start(prompt_folder(trimmed(title)).1));
    if !matches!(clusters(start).next(), Some((_, "~" | "/"))) {
        return false;
    }
    if !clusters(start).any(|(_, cluster)| is_whitespace(cluster)) {
        return true;
    }
    let Some(directory) = directory else {
        return false;
    };
    [directory.to_string(), abbreviating_home(directory, home)]
        .iter()
        .any(|path| single_line(path).ends_with(start))
}

fn prompt_folder(title: &str) -> (Option<&str>, &str) {
    let login = |part: &str| {
        !part.is_empty()
            && part
                .chars()
                .all(|c| c.is_alphanumeric() || "._-".contains(c))
    };
    match title.split_once(':') {
        Some((account, folder)) => match account.split_once('@') {
            Some((user, host)) if login(user) && login(host) => (Some(user), folder.trim_start()),
            _ => (None, title),
        },
        None => (None, title),
    }
}

// `~` in a `user@host` prompt on another machine is that user's home there, which is named for the user. A pane keeps
// its last folder behind `ssh`, so a prompt is this machine's only while a shell is in front.
fn folder_name_of_path(title: &str, facts: &TerminalFacts, home: &str) -> String {
    let (user, folder) = prompt_folder(trimmed(title));
    let path = trimmed(path_start(folder));
    let last = pieces(path, |cluster| cluster == "/")
        .last()
        .unwrap_or(path);
    let at_prompt = facts
        .foreground
        .as_ref()
        .and_then(running_program)
        .is_none();
    let directory = facts.directory.as_deref();
    let at_home =
        at_prompt && directory.is_some_and(|directory| abbreviating_home(directory, home) == "~");
    match user {
        Some(user) if last == "~" && !at_home => user.to_string(),
        _ if last.is_empty() || last == "~" => last_component(home).to_string(),
        _ => last.to_string(),
    }
}
