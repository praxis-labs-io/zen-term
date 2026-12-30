// The names the chrome and `zen list` show for tabs and workspaces, read live from what each terminal reports.

use super::{
    attention::AttentionTracker,
    state::{Page, Space},
    terminals::TerminalReports,
};
use std::sync::OnceLock;
use zenterm_core::naming::{self, Agent, FocusedPane, Foreground, TerminalFacts};

fn home() -> &'static str {
    static HOME: OnceLock<String> = OnceLock::new();
    HOME.get_or_init(|| gtk4::glib::home_dir().to_string_lossy().into_owned())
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

    // A focused drawer or float never names the tab, as on the Mac, whose canvas keeps its focused leaf.
    fn focused<'p>(&'p self, page: &'p Page) -> FocusedPane<'p> {
        let pane = page.tree.focused_leaf;
        let Some(terminal) = page.terminals.get(&pane) else {
            return FocusedPane::Terminal(TerminalFacts::default());
        };
        if terminal.page.is_some() {
            return FocusedPane::Page { title: "" };
        }
        let reported = terminal
            .terminal
            .as_deref()
            .and_then(|address| self.reports.get(address));
        let foreground = reported.and_then(|r| r.foreground.as_ref());
        let live_cwd = terminal
            .terminal
            .as_deref()
            .and_then(|address| self.reports.folder(address));
        let agent = self.attention.report(pane).map(|report| Agent {
            name: &report.app,
            app: &report.app,
            resting: reported.and_then(|r| r.resting.as_deref()),
        });
        FocusedPane::Terminal(TerminalFacts {
            title: reported.map(|r| r.title.as_str()),
            directory: live_cwd.or(terminal.cwd.as_deref()),
            foreground: foreground.map(|f| Foreground {
                name: &f.name,
                argv: &f.argv,
                at_shell: f.shell,
            }),
            agent,
        })
    }

    /// The name a tab reads when nobody named it.
    pub fn live_tab(&self, page: &Page) -> String {
        naming::live_tab_name(&self.focused(page), home())
    }

    pub fn tab(&self, page: &Page) -> String {
        naming::tab_name(page.tab.name.as_deref(), self.live_tab(page))
    }

    /// The name a workspace reads when nobody pinned one.
    pub fn given_workspace(&self, space: &Space) -> String {
        let page = &space.pages[&space.active()];
        let pane_folder = match self.focused(page) {
            FocusedPane::Terminal(facts) => facts.directory,
            FocusedPane::Page { .. } => None,
        };
        let ws = &space.workspace;
        naming::workspace_name(None, ws.name.as_deref(), pane_folder, &ws.folder, home())
    }

    pub fn workspace(&self, space: &Space) -> String {
        naming::tab_name(
            space.workspace.pinned_name.as_deref(),
            self.given_workspace(space),
        )
    }
}

#[cfg(test)]
#[path = "names_tests.rs"]
mod tests;
