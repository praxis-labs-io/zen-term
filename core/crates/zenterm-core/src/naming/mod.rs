//! How a tab and a workspace are named for display, by the Mac's `PaneIdentity` and `WorkspaceController` rules.

mod agent_task;
mod path_display;
mod process_arguments;
#[cfg(test)]
mod tests;

pub use agent_task::{is_working, task as agent_task};
pub use path_display::{abbreviating_home, folder_name, folder_name_from_title};
pub use process_arguments::{command_name, is_interactive_shell, program_name, without_version};

use crate::layout::document::single_line;

/// The program a terminal runs in front, as zen-server reports it.
#[derive(Clone, Copy, Debug, Default)]
pub struct Foreground<'a> {
    pub name: &'a str,
    pub argv: &'a [String],
    pub at_shell: bool,
}

/// The agent that reports OSC 7501 from a pane: its name, the app its report names, and the pane's last title with
/// no spinner.
#[derive(Clone, Copy, Debug, Default)]
pub struct Agent<'a> {
    pub name: &'a str,
    pub app: &'a str,
    pub resting: Option<&'a str>,
}

/// What a terminal pane reports that its tab can be named for.
#[derive(Clone, Copy, Debug, Default)]
pub struct TerminalFacts<'a> {
    pub title: Option<&'a str>,
    pub directory: Option<&'a str>,
    pub foreground: Option<Foreground<'a>>,
    pub agent: Option<Agent<'a>>,
}

/// A tab's focused canvas pane, which names the tab.
#[derive(Clone, Copy, Debug)]
pub enum FocusedPane<'a> {
    Page { title: &'a str },
    Terminal(TerminalFacts<'a>),
}

/// The name a tab nobody named reads: its agent's task, its program's title without status symbols, the folder a
/// path title names, its folder, else `shell`.
pub fn live_tab_name(focused: &FocusedPane, home: &str) -> String {
    let facts = match focused {
        FocusedPane::Page { title } => return page_title(title),
        FocusedPane::Terminal(facts) => facts,
    };
    if let Some(task) = reported_task(facts, home) {
        return task;
    }
    tab_title(facts.title, facts.directory, home)
}

/// A tab's name: the one the user gave, unless it is blank, else `live`.
pub fn tab_name(given: Option<&str>, live: String) -> String {
    given
        .filter(|name| !name.chars().all(char::is_whitespace))
        .map_or(live, str::to_string)
}

/// A workspace's name: the one the user pinned, the one its entry gives, else the folder of its active tab's focused
/// terminal, or of the workspace when that pane is a page or has none.
pub fn workspace_name(
    pinned: Option<&str>,
    given: Option<&str>,
    pane_folder: Option<&str>,
    folder: &str,
    home: &str,
) -> String {
    let current = pane_folder.unwrap_or(folder);
    let live = given.map_or_else(
        || folder_name(current, home).unwrap_or_else(|| current.to_string()),
        str::to_string,
    );
    tab_name(pinned, live)
}

/// A page's name, `Page` while it has no title.
pub fn page_title(title: &str) -> String {
    if title.is_empty() {
        "Page".into()
    } else {
        title.into()
    }
}

/// A terminal's title as its tab reads it: the folder a path names, the title without status symbols, else the
/// folder, else `shell`.
pub fn tab_title(title: Option<&str>, directory: Option<&str>, home: &str) -> String {
    let raw = title.unwrap_or_default();
    if is_path(raw, directory, home) {
        return folder_name_of_path(raw, directory, home);
    }
    let shown = without_status(raw);
    if !shown.is_empty() {
        return shown;
    }
    directory
        .and_then(|directory| folder_name(directory, home))
        .unwrap_or_else(|| "shell".into())
}

/// The program a foreground runs, by the name its machine would not show the arguments of. `None` at a prompt.
pub fn running_program(foreground: &Foreground) -> Option<String> {
    if foreground.at_shell {
        return None;
    }
    if !foreground.argv.is_empty() {
        if is_interactive_shell(foreground.argv) {
            return None;
        }
        if let Some(name) = command_name(foreground.argv) {
            return Some(name);
        }
    }
    let name = foreground.name;
    (!name.is_empty() && !is_interactive_shell(&[name.to_string()])).then(|| name.to_string())
}

fn reported_task(facts: &TerminalFacts, home: &str) -> Option<String> {
    let agent = facts.agent?;
    let running = facts.foreground.as_ref().and_then(running_program);
    let mut names = vec![agent.name, agent.app];
    names.extend(running.as_deref());
    let command = facts
        .foreground
        .map_or(&[][..], |foreground| foreground.argv);
    agent_task(
        facts.title.unwrap_or_default(),
        &names,
        facts.directory,
        command,
        agent.resting,
        home,
    )
}

/// `title` without the words of bare symbols an agent leads it with (`✳`, `[ ! ]`, a spinner frame and its `-`).
pub fn without_status(title: &str) -> String {
    let mut shown = title.trim();
    while let Some((first, rest)) = shown.split_once(' ')
        && !first.chars().any(|c| c.is_alphabetic() || c.is_numeric())
    {
        shown = rest;
    }
    shown.trim().to_string()
}

fn path_start(title: &str) -> &str {
    title.trim_start_matches(|c: char| {
        !(c.is_alphabetic() || c.is_numeric() || c == '~' || c == '/' || c == '.')
    })
}

/// Whether `title` is a path: a shell titles its prompt with the folder, bare or as `user@host:folder`, and a job
/// with its command line, which can start with a path too.
pub fn is_path(title: &str, directory: Option<&str>, home: &str) -> bool {
    let start = path_start(prompt_folder(title.trim()).1).trim();
    if !(start.starts_with('~') || start.starts_with('/')) {
        return false;
    }
    if !start.contains(char::is_whitespace) {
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

// `~` in a `user@host` prompt on another machine is that user's home there, which is named for the user.
fn folder_name_of_path(title: &str, directory: Option<&str>, home: &str) -> String {
    let (user, folder) = prompt_folder(title.trim());
    let path = path_start(folder).trim();
    let last = path
        .rsplit('/')
        .find(|part| !part.is_empty())
        .unwrap_or(path);
    let at_home = directory.is_some_and(|directory| abbreviating_home(directory, home) == "~");
    match user {
        Some(user) if last == "~" && !at_home => user.to_string(),
        _ if last.is_empty() || last == "~" => folder_name_from_title("~", home),
        _ => last.to_string(),
    }
}
