// The names the chrome and `zen list` show for tabs and workspaces, read live from what each terminal reports.

use crate::chrome::{
    state::{Page, Shell, Space},
    terminals::{Foreground, TerminalReports},
};
use crate::features::agents::{
    attention::{AgentState, AttentionTracker},
    reports::{Report, Update},
};
use std::sync::OnceLock;
use zenterm_core::{
    agents::is_turn_over,
    layout::Terminal,
    naming::{self, AgentFacts, FocusedPane, ForegroundFacts, TerminalFacts, WorkspaceFacts},
};

fn home() -> &'static str {
    static HOME: OnceLock<String> = OnceLock::new();
    HOME.get_or_init(|| gtk4::glib::home_dir().to_string_lossy().into_owned())
}

/// The program in front, as the core's naming reads it.
pub fn foreground_facts(front: &Foreground) -> ForegroundFacts {
    ForegroundFacts {
        name: front.name.clone(),
        argv: front.argv.clone(),
        at_shell: front.shell,
    }
}

/// What names a tab or a workspace: each terminal's last report and each pane's agent.
#[derive(Clone, Copy)]
pub struct Names<'a> {
    reports: &'a TerminalReports,
    pub attention: &'a AttentionTracker,
}

impl<'a> Names<'a> {
    pub fn new(reports: &'a TerminalReports, attention: &'a AttentionTracker) -> Self {
        Self { reports, attention }
    }

    /// The `zen.pane` label zen-server reports for the terminal at `address`.
    pub fn label(&self, address: &str) -> Option<i64> {
        self.reports.label(address)
    }

    /// The `zen.pane` label of the terminal that started the one at `address`.
    pub fn parent_label(&self, address: &str) -> Option<i64> {
        self.reports.parent_label(address)
    }

    /// The program in front in the terminal at `address`, `None` at a prompt.
    pub fn running_program(&self, address: &str) -> Option<String> {
        let front = self.reports.get(address)?.foreground.as_ref()?;
        naming::running_program(&foreground_facts(front))
    }

    /// `update` as `pane` shows it: done once an agent the person started has only its commands left to run.
    pub fn shown(&self, shell: &Shell, pane: i64, update: Update) -> Update {
        match update {
            Update::Report(report)
                if report.state == AgentState::Working
                    && is_turn_over(&report.app, &report.message, self.has_parent(shell, pane)) =>
            {
                Update::Report(Report {
                    state: AgentState::Done,
                    ..report
                })
            }
            update => update,
        }
    }

    fn has_parent(&self, shell: &Shell, pane: i64) -> bool {
        let Some((space, tab)) = shell.place_of(pane) else {
            return false;
        };
        let terminal = &shell.spaces[space].pages[&tab].terminals[&pane];
        let reported = terminal
            .terminal
            .as_deref()
            .and_then(|a| self.reports.get(a));
        terminal
            .record
            .as_ref()
            .is_some_and(|record| record.parent.is_some())
            || reported.is_some_and(|reported| reported.parent.is_some())
    }

    // A focused drawer or float never names the tab, as on the Mac, whose canvas keeps its focused leaf.
    fn focused(&self, page: &Page) -> FocusedPane {
        let pane = page.tree.focused_leaf;
        let Some(terminal) = page.terminals.get(&pane) else {
            return FocusedPane::Terminal {
                facts: TerminalFacts::default(),
            };
        };
        if terminal.page.is_some() {
            let shown = crate::features::pages::pages::shown(pane);
            return FocusedPane::Page {
                title: shown.map(|page| page.title()).unwrap_or_default(),
            };
        }
        FocusedPane::Terminal {
            facts: self.facts(pane, terminal, self.folder(page).map(str::to_string)),
        }
    }

    /// What the terminal in `pane` reports, in `directory`.
    pub fn facts(
        &self,
        pane: i64,
        terminal: &Terminal,
        directory: Option<String>,
    ) -> TerminalFacts {
        let address = terminal.terminal.as_deref();
        let reported = address.and_then(|address| self.reports.get(address));
        TerminalFacts {
            title: reported.map(|r| r.title.clone()),
            directory,
            foreground: reported.and_then(|r| r.foreground.as_ref().map(foreground_facts)),
            agent: self.attention.report(pane).map(|report| AgentFacts {
                names: vec![report.app.clone()],
                resting_title: reported.and_then(|r| r.resting.clone()),
            }),
        }
    }

    fn folder<'p>(&'p self, page: &'p Page) -> Option<&'p str> {
        let terminal = page.terminals.get(&page.tree.focused_leaf)?;
        if terminal.page.is_some() {
            return None;
        }
        let address = terminal.terminal.as_deref();
        address
            .and_then(|address| self.reports.folder(address))
            .or(terminal.cwd.as_deref())
    }

    /// The name a tab reads when nobody named it.
    pub fn live_tab(&self, page: &Page) -> String {
        naming::live_tab_name(&self.focused(page), home())
    }

    pub fn tab(&self, page: &Page) -> String {
        naming::tab_name(page.tab.name.clone(), self.live_tab(page))
    }

    /// The name a workspace reads when nobody pinned one.
    pub fn unpinned_workspace(&self, space: &Space) -> String {
        self.workspace_pinned(None, space)
    }

    pub fn workspace(&self, space: &Space) -> String {
        self.workspace_pinned(space.workspace.pinned_name.clone(), space)
    }

    fn workspace_pinned(&self, pinned: Option<String>, space: &Space) -> String {
        let page = &space.pages[&space.active()];
        let facts = WorkspaceFacts {
            pinned,
            given: space.workspace.name.clone(),
            pane_folder: self.folder(page).map(str::to_string),
            folder: space.workspace.folder.clone(),
        };
        naming::workspace_name(&facts, home())
    }
}

#[cfg(test)]
#[path = "names_tests.rs"]
mod tests;
