// Whether a close a person asks for warns first, and what the warning is about.

use super::family::FamilyPlace;

/// What a person closes.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Closing {
    Pane {
        place: FamilyPlace,
        /// The program running in it, when it is busy and its name is known.
        program: Option<String>,
        /// Whether its tab closes with it.
        is_last: bool,
    },
    Tab,
    OtherTabs,
    Workspace {
        name: String,
    },
    Window,
}

/// What the app knows about a close a person asked for.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CloseFacts {
    pub closing: Closing,
    /// Whether what closes runs anything: a tab's last pane answers for the whole tab.
    pub is_running: bool,
    /// Whether the window closes too. Not read for a window.
    pub closes_window: bool,
    pub window_is_running: bool,
    /// The names of what else it stops: what is hidden or in other tabs, then children.
    pub stops: Vec<String>,
    /// The names of the idle panes it also closes.
    pub also_closes: Vec<String>,
    pub other_windows: u32,
}

/// What a warning says closes.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum CloseSubject {
    Pane { running: Option<String> },
    IdlePane,
    Drawer { running: Option<String> },
    IdleDrawer,
    Float { running: Option<String> },
    IdleFloat,
    Tab { running: bool },
    OtherTabs { running: bool },
    Window { running: bool },
    Workspace { name: String, running: bool },
    LastPane { running: bool },
    LastTab { running: bool },
    OtherTabsAndWindow { running: bool },
    LastWorkspace { running: bool },
}

/// What a close does that a person confirms first.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CloseConsequences {
    pub subject: CloseSubject,
    /// The names of what it stops, besides a program `subject` names.
    pub stops: Vec<String>,
    /// The names of the idle panes it also closes.
    pub also_closes: Vec<String>,
    pub other_windows: u32,
}

/// What a person confirms before this close, or `None` when it stops nothing and closes nothing else.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn close_consequences(facts: CloseFacts) -> Option<CloseConsequences> {
    let closes_window = facts.closes_window && facts.closing != Closing::Window;
    let warns = closes_window
        || facts.is_running
        || !facts.stops.is_empty()
        || !facts.also_closes.is_empty()
        || facts.other_windows > 0;
    if !warns {
        return None;
    }
    let running = facts.is_running;
    let window_running = facts.window_is_running;
    let mut stops = facts.stops;
    let subject = match (facts.closing, closes_window) {
        (Closing::Pane { program, .. }, true) => {
            stops.splice(0..0, program.filter(|_| window_running));
            CloseSubject::LastPane {
                running: window_running,
            }
        }
        (
            Closing::Pane {
                program,
                is_last: true,
                ..
            },
            false,
        ) => {
            stops.splice(0..0, program);
            CloseSubject::Tab { running }
        }
        (Closing::Pane { place, program, .. }, false) => pane_subject(place, running, program),
        (Closing::Tab, true) => CloseSubject::LastTab {
            running: window_running,
        },
        (Closing::Tab, false) => CloseSubject::Tab { running },
        (Closing::OtherTabs, true) => CloseSubject::OtherTabsAndWindow {
            running: window_running,
        },
        (Closing::OtherTabs, false) => CloseSubject::OtherTabs { running },
        (Closing::Workspace { .. }, true) => CloseSubject::LastWorkspace {
            running: window_running,
        },
        (Closing::Workspace { name }, false) => CloseSubject::Workspace { name, running },
        (Closing::Window, _) => CloseSubject::Window {
            running: window_running,
        },
    };
    Some(CloseConsequences {
        subject,
        stops,
        also_closes: facts.also_closes,
        other_windows: facts.other_windows,
    })
}

fn pane_subject(place: FamilyPlace, is_busy: bool, running: Option<String>) -> CloseSubject {
    use FamilyPlace::*;
    match (place, is_busy) {
        (Tree, true) => CloseSubject::Pane { running },
        (Tree, false) => CloseSubject::IdlePane,
        (BottomDrawer | RightDrawer, true) => CloseSubject::Drawer { running },
        (BottomDrawer | RightDrawer, false) => CloseSubject::IdleDrawer,
        (Float | Scratch, true) => CloseSubject::Float { running },
        (Float | Scratch, false) => CloseSubject::IdleFloat,
    }
}

/// What a warning calls a pane that closes with something else: its own name, its drawer, its title, then its number.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn stopped_pane_name(
    name: Option<String>,
    place: FamilyPlace,
    title: String,
    token: i64,
) -> String {
    let drawer = match place {
        FamilyPlace::BottomDrawer => Some("the bottom drawer"),
        FamilyPlace::RightDrawer => Some("the right drawer"),
        _ => None,
    };
    name.filter(|name| !name.is_empty())
        .or(drawer.map(str::to_string))
        .or(Some(title).filter(|title| !title.is_empty()))
        .unwrap_or_else(|| format!("pane {token}"))
}
