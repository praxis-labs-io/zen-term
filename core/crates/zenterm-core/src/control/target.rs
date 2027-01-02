// How a `zen` command finds the pane, tab or workspace it names.

use super::{
    ControlAddress, ControlCommand, ControlError, ControlErrorCode as Code, DisplayName,
    PAGE_COMMANDS, PageOwner, PageReach, PaneAddress, page_reach_refusal,
};
use crate::layout::merge::normalize_posix_path;

/// An open pane, as an app or `zen` lists it to find the one a command names.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct TargetPane {
    pub token: Option<i64>,
    /// The address of the terminal it shows.
    pub address: Option<String>,
    pub name: Option<String>,
    pub started_by_caller: bool,
    /// Who opened the page it shows. None for a terminal.
    pub page: Option<PageOwner>,
}

impl TargetPane {
    fn is_named(&self, name: &str) -> bool {
        self.name.as_deref() == Some(name)
    }

    fn is_at(&self, address: &str) -> bool {
        self.page.is_none() && self.address.as_deref() == Some(address)
    }

    fn spelled_address(&self) -> String {
        self.address.clone().unwrap_or_else(|| self.argument())
    }

    fn argument(&self) -> String {
        self.token
            .map(|token| token.to_string())
            .or_else(|| self.address.clone())
            .unwrap_or_default()
    }

    fn ambiguity(&self, name: &str, addressed: &Self) -> ControlError {
        let (named, addressed) = (self.argument(), addressed.argument());
        ControlError::new(
            Code::Ambiguous,
            format!("{name} is the name of pane {named} and the address of pane {addressed}."),
        )
    }
}

/// An open tab, by the numbers in its `w1.t3` address.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct TargetTab {
    pub window: i64,
    pub tab: i64,
}

/// An open workspace.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TargetWorkspace {
    pub title: String,
    pub folder: String,
    /// Whether it runs on another machine, whose folders no address here names.
    pub is_elsewhere: bool,
}

/// The index of the terminal `address` names. A name reaches the caller's own pane first, and no other pane when
/// `only_callers` is set, as it is for a close, a send, keys and an interrupt.
pub fn pane_target(
    address: &PaneAddress,
    panes: &[TargetPane],
    only_callers: bool,
) -> Result<usize, ControlError> {
    let terminals = || panes.iter().enumerate().filter(|(_, p)| p.page.is_none());
    let refused = |code: Code, message: String| Err(ControlError::new(code, message));
    let name = match address {
        PaneAddress::Name(name) => name,
        PaneAddress::Token(token) => {
            let found: Vec<_> = terminals()
                .filter(|(_, pane)| pane.token == Some(*token))
                .collect();
            return match found[..] {
                [] => refused(Code::NotFound, format!("There is no pane {token}.")),
                [(at, _)] => Ok(at),
                _ => {
                    let addresses: Vec<_> = found
                        .iter()
                        .filter_map(|(_, pane)| pane.address.as_deref())
                        .collect();
                    let (count, addresses) = (found.len(), addresses.join(", "));
                    refused(
                        Code::Ambiguous,
                        format!(
                            "{count} panes are pane {token}: {addresses}. Name one by its address."
                        ),
                    )
                }
            };
        }
    };
    let named: Vec<_> = terminals().filter(|(_, p)| p.is_named(name)).collect();
    let own = named.iter().find(|(_, pane)| pane.started_by_caller);
    if let Some(refusal) = name_refusal(name, panes, only_callers && own.is_none()) {
        return Err(refusal);
    }
    if own.is_none() && named.len() > 1 {
        return refused(
            Code::Ambiguous,
            format!("{} panes are named {name}.", named.len()),
        );
    }
    let addressed = terminals().find(|(_, pane)| pane.is_at(name));
    let Some((at, pane)) = own.or(named.first()).copied().or(addressed) else {
        return refused(Code::NotFound, format!("There is no pane named {name}."));
    };
    match addressed {
        Some((other, addressed)) if other != at => Err(pane.ambiguity(name, addressed)),
        _ => Ok(at),
    }
}

/// The index of the page `address` names for `command`, or none when it names no page or `command` takes none. A name
/// reaches the caller's own page first, and another pane's only when no terminal has the name.
pub fn page_target(
    command: ControlCommand,
    address: &PaneAddress,
    panes: &[TargetPane],
    reach: Option<&PageReach>,
) -> Option<usize> {
    if !takes_a_page(command) && command != ControlCommand::PageOpen {
        return None;
    }
    let pages = || panes.iter().enumerate().filter(|(_, p)| p.page.is_some());
    let name = match address {
        PaneAddress::Name(name) => name,
        PaneAddress::Token(token) => {
            return pages()
                .find(|(_, pane)| pane.token == Some(*token))
                .map(|(at, _)| at);
        }
    };
    let named = || pages().filter(|(_, pane)| pane.is_named(name));
    let reached = || named().filter(|(_, pane)| unreached(command, pane, reach).is_none());
    let own = reached().find(|(_, pane)| pane.started_by_caller);
    let is_a_terminals = || panes.iter().any(|p| p.page.is_none() && p.is_named(name));
    own.or_else(|| {
        reached()
            .next()
            .or_else(|| named().next())
            .filter(|_| !is_a_terminals())
    })
    .map(|(at, _)| at)
}

/// Why `command` may not act on the page `address` names: the caller may not reach it, or not by its name, or a terminal
/// has the page's name for its address. A caller on `callers_machine` leaves that machine out of its own addresses.
pub fn page_target_refusal(
    command: ControlCommand,
    address: &PaneAddress,
    panes: &[TargetPane],
    reach: Option<&PageReach>,
    callers_machine: Option<&str>,
) -> Option<ControlError> {
    let page = &panes[page_target(command, address, panes, reach)?];
    let misnamed = || {
        let PaneAddress::Name(name) = address else {
            return None;
        };
        let refuses_others = command == ControlCommand::PaneClose && !page.started_by_caller;
        let refusal = name_refusal(name, panes, refuses_others);
        if refusal.is_some() {
            return refusal;
        }
        let addressed = match callers_machine {
            Some(machine) if !name.contains('/') => {
                let there = format!("{machine}/{name}");
                panes.iter().find(|pane| pane.is_at(&there))
            }
            _ => panes.iter().find(|pane| pane.is_at(name)),
        }?;
        takes_a_page(command).then(|| page.ambiguity(name, addressed))
    };
    unreached(command, page, reach).or_else(misnamed)
}

// An address still reaches the pane, so a name that is also one is left to the ambiguity between the two.
fn name_refusal(name: &str, panes: &[TargetPane], refuses_others: bool) -> Option<ControlError> {
    let named = panes.iter().filter(|pane| pane.is_named(name));
    let (own, others): (Vec<_>, Vec<_>) = named.partition(|pane| pane.started_by_caller);
    let addresses = |panes: &[&TargetPane]| {
        let all: Vec<_> = panes.iter().map(|pane| pane.spelled_address()).collect();
        match all.split_last() {
            Some((last, rest)) if !rest.is_empty() => format!("{} and {last}", rest.join(", ")),
            _ => all.concat(),
        }
    };
    if own.len() > 1 {
        let (count, addresses) = (own.len(), addresses(&own));
        return Some(ControlError::new(
            Code::Ambiguous,
            format!(
                "{count} of your panes are named {name}: {addresses}. Name one by its address."
            ),
        ));
    }
    if !refuses_others || others.is_empty() || panes.iter().any(|p| p.is_at(name)) {
        return None;
    }
    let started = if own.is_empty() { "pane" } else { "terminal" };
    let others = match others.len() {
        1 => format!("Pane {} has that name. Name it", addresses(&others)),
        _ => format!("Panes {} have that name. Name one", addresses(&others)),
    };
    Some(ControlError::new(
        Code::Refused,
        format!("You started no {started} named {name}. {others} by its address."),
    ))
}

fn unreached(
    command: ControlCommand,
    page: &TargetPane,
    reach: Option<&PageReach>,
) -> Option<ControlError> {
    page_reach_refusal(command, page.page.as_ref()?, reach?)
}

fn takes_a_page(command: ControlCommand) -> bool {
    PAGE_COMMANDS.contains(&command)
        || matches!(
            command,
            ControlCommand::PaneFocus
                | ControlCommand::PaneResize
                | ControlCommand::PaneMove
                | ControlCommand::PaneArrange
        )
}

/// The index of the tab at `address`, as `w1.t3`.
pub fn tab_target(address: &str, tabs: &[TargetTab]) -> Result<usize, ControlError> {
    let Some((window, tab)) = ControlAddress::parse_tab(address) else {
        return Err(ControlError::new(
            Code::BadRequest,
            format!("{address} is not a tab address like w1.t3."),
        ));
    };
    tabs.iter()
        .position(|open| *open == TargetTab { window, tab })
        .ok_or_else(|| ControlError::new(Code::NotFound, format!("There is no tab {address}.")))
}

/// The index of the open workspace `address` names: a folder on this machine when it starts with `/`, and a title
/// otherwise. `spelled` is the address as the app spells the folders it lists.
pub fn workspace_target(
    address: &str,
    spelled: &str,
    workspaces: &[TargetWorkspace],
) -> Result<usize, ControlError> {
    let names = |workspace: &TargetWorkspace| {
        if address.starts_with('/') {
            !workspace.is_elsewhere
                && normalize_posix_path(&workspace.folder) == normalize_posix_path(spelled)
        } else {
            DisplayName::single_line(&workspace.title) == DisplayName::single_line(address)
        }
    };
    let found: Vec<usize> = (0..workspaces.len())
        .filter(|&at| names(&workspaces[at]))
        .collect();
    match found[..] {
        [only] => Ok(only),
        [] => Err(ControlError::new(
            Code::NotFound,
            format!("No workspace is open at {address}."),
        )),
        _ => Err(ControlError::new(
            Code::Ambiguous,
            format!("{address} names {} open workspaces.", found.len()),
        )),
    }
}

/// Why a close that names no target closes nothing outside a pane, where its fallback is what the person has in front.
pub fn unnamed_close_refusal(
    command: ControlCommand,
    names_target: bool,
    has_caller: bool,
) -> Option<ControlError> {
    let kind = match command {
        ControlCommand::WorkspaceClose => "workspace",
        ControlCommand::TabClose => "tab",
        ControlCommand::PaneClose => "pane",
        _ => return None,
    };
    (!names_target && !has_caller).then(|| {
        ControlError::new(
            Code::BadRequest,
            format!("Name the {kind} to close: outside a pane, zen has no {kind} of its own."),
        )
    })
}
