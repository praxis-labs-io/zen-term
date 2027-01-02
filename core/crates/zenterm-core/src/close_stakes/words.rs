// The words of the warnings a person confirms before a close or a quit.

use super::warning::{CloseConsequences, CloseSubject};
use crate::control::SpokenList;
use std::collections::HashSet;

/// A warning as an app draws it. `confirm` is the button that goes on with the close.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct WarningText {
    pub title: String,
    pub message: String,
    pub confirm: String,
}

impl WarningText {
    fn new(title: &str, message: impl Into<String>, confirm: &str) -> Self {
        Self {
            title: title.to_string(),
            message: message.into(),
            confirm: confirm.to_string(),
        }
    }
}

/// The warning for a close with these consequences.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn close_warning_text(consequences: CloseConsequences) -> WarningText {
    let title = title(&consequences.subject);
    WarningText::new(title, message(consequences), "Close")
}

fn title(subject: &CloseSubject) -> &'static str {
    use CloseSubject::*;
    match subject {
        Pane { .. } | IdlePane => "Close Pane",
        Drawer { .. } | IdleDrawer => "Close Drawer",
        Float { .. } | IdleFloat => "Close Float",
        Tab { .. } => "Close Tab",
        OtherTabs { .. } => "Close Other Tabs",
        Workspace { .. } => "Close Workspace",
        Window { .. }
        | LastPane { .. }
        | LastTab { .. }
        | OtherTabsAndWindow { .. }
        | LastWorkspace { .. } => "Close Window",
    }
}

// How a warning starts.
enum Head {
    // Nothing runs in the subject, so the sentence names only what closes or stops with it.
    Idle(String),
    // What the close does to its subject, and whether the names it stops follow as examples of it.
    Stops(String, bool),
}

fn head(subject: CloseSubject) -> Head {
    use CloseSubject::*;
    let idle = |label: &str| Head::Idle(label.to_string());
    let program = |running: Option<String>, container: &str| {
        let is_unnamed = running.is_none();
        let what = running.unwrap_or("the process running in it".to_string());
        Head::Stops(
            format!("Closing this {container} will stop {what}"),
            is_unnamed,
        )
    };
    let part = |label: &str, pronoun: &str, running: bool| match running {
        false => idle(label),
        true => Head::Stops(
            format!("Closing {label} will stop everything running in {pronoun}"),
            true,
        ),
    };
    let window = |closing: &str, running: bool| {
        let stops = match running {
            true => " and stop everything running in it",
            false => "",
        };
        Head::Stops(
            format!("Closing {closing} will close the window{stops}"),
            running,
        )
    };
    match subject {
        Pane { running } => program(running, "pane"),
        Drawer { running } => program(running, "drawer"),
        Float { running } => program(running, "float"),
        IdlePane => idle("this pane"),
        IdleDrawer => idle("this drawer"),
        IdleFloat => idle("this float"),
        Tab { running } => part("this tab", "it", running),
        OtherTabs { running } => part("the other tabs", "them", running),
        Window { running } => part("this window", "it", running),
        Workspace { name, running } => part(&name, "it", running),
        LastPane { running } => window("this pane", running),
        LastTab { running } => window("this tab", running),
        OtherTabsAndWindow { running } => window("the other tabs", running),
        LastWorkspace { running } => window("this workspace", running),
    }
}

fn message(consequences: CloseConsequences) -> String {
    let stops = unique(consequences.stops);
    let mut closes = unique(consequences.also_closes);
    match consequences.other_windows {
        0 => {}
        1 => closes.push("another window".to_string()),
        others => closes.push(format!("{others} other windows")),
    }
    let (stopped, closed) = (SpokenList::joined(&stops), SpokenList::joined(&closes));
    let (head, stops) = match head(consequences.subject) {
        Head::Idle(label) => {
            return match (stops.is_empty(), closes.is_empty()) {
                (true, true) => format!("Closing {label} will close its child panes."),
                (true, false) => format!("Closing {label} will also close {closed}."),
                (false, true) => format!("Closing {label} will stop {stopped}."),
                (false, false) => {
                    format!("Closing {label} will stop {stopped}. It also closes {closed}.")
                }
            };
        }
        Head::Stops(consequence, true) => (including(consequence, stops), vec![]),
        Head::Stops(consequence, false) => (format!("{consequence}."), stops),
    };
    match (stops.is_empty(), closes.is_empty()) {
        (true, true) => head,
        (false, true) => format!("{head} It also stops {stopped}."),
        (true, false) => format!("{head} It also closes {closed}."),
        (false, false) => format!("{head} It also stops {stopped} and closes {closed}."),
    }
}

fn including(consequence: String, names: Vec<String>) -> String {
    match names.is_empty() {
        true => format!("{consequence}."),
        false => format!("{consequence}, including {}.", SpokenList::joined(&names)),
    }
}

fn unique(names: Vec<String>) -> Vec<String> {
    let mut seen = HashSet::new();
    names
        .into_iter()
        .filter(|name| seen.insert(name.clone()))
        .collect()
}

/// The warning for a quit that ends every program in `tabs` tabs of `windows` windows, naming some of what runs.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn quit_warning_text(tabs: u32, windows: u32, names: Vec<String>) -> WarningText {
    let counted = SpokenList::counted(tabs as usize, "tab");
    let (closes, pronoun) = match (windows > 1, tabs) {
        (true, 0) => (format!("{windows} windows"), "them"),
        (true, _) => (format!("{counted} in {windows} windows"), "them"),
        (false, 0) => ("the window".to_string(), "it"),
        (false, 1) => ("your tab".to_string(), "it"),
        (false, _) => (format!("all {counted}"), "them"),
    };
    let consequence =
        format!("Quitting will close {closes} and stop everything running in {pronoun}");
    WarningText::new(
        "Quit ZenTerm",
        including(consequence, unique(names)),
        "Quit",
    )
}

/// A quit or a window close while ZenTerm Server keeps programs running.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum KeptPrograms {
    /// A quit that stops only what runs outside the server, which is the tool floats.
    Quit,
    /// A quit that ends the server's programs too.
    QuitEndingThem,
    /// A window close that stops what runs in tool floats.
    CloseWindow { points_to_menu_bar: bool },
    /// The first window close that stops nothing, which says where the programs went.
    FirstCloseWindow,
}

/// The warning for a quit or a window close while ZenTerm Server keeps programs running.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn kept_programs_text(leaving: KeptPrograms) -> WarningText {
    const FIND_THEM: &str = "Open ZenTerm from the menu bar to get back to them.";
    let tool_floats = |action: &str| {
        format!(
            "{action} will stop everything running in tool floats. \
             Your other programs keep running in ZenTerm Server."
        )
    };
    match leaving {
        KeptPrograms::Quit => WarningText::new("Quit ZenTerm", tool_floats("Quitting"), "Quit"),
        KeptPrograms::QuitEndingThem => WarningText::new(
            "Quit and End Programs",
            "Quitting will end every program ZenTerm runs, in open windows and in the background. \
             The next launch opens a new window. Workspace tabs reopen and run their commands again.",
            "Quit and End Programs",
        ),
        KeptPrograms::CloseWindow { points_to_menu_bar } => {
            let stops = tool_floats("Closing this window");
            let message = match points_to_menu_bar {
                true => format!("{stops} {FIND_THEM}"),
                false => stops,
            };
            WarningText::new("Close Window", message, "Close")
        }
        KeptPrograms::FirstCloseWindow => WarningText::new(
            "Close Window",
            format!(
                "Your programs keep running in ZenTerm Server after this window closes. {FIND_THEM}"
            ),
            "Close",
        ),
    }
}
