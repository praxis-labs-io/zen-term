// Which panes of another writer's layout a running app shows: one that names no terminal yet is that writer's to start.

use super::{LayoutDocument, Terminal, Workspace};
use std::collections::HashMap;
use uuid::Uuid;

impl Terminal {
    /// A pane whose app has not yet named its terminal: no terminal address, and no page.
    pub fn is_unnamed(&self) -> bool {
        self.terminal.is_none() && self.page.is_none()
    }
}

impl LayoutDocument {
    /// What a running app shows of this document another app wrote. A pane-tree leaf that `is_unnamed` is the
    /// writer's to start, so it is left out until the writer names its terminal, unless `shown` holds an unnamed pane
    /// of the same folder in that tab, matched in order. A tab left with no pane, and a workspace with no tab, wait too.
    pub fn withholding_unnamed(&self, shown: &[Workspace]) -> Self {
        let mut own: HashMap<Uuid, HashMap<Option<String>, usize>> = HashMap::new();
        for tab in shown.iter().flat_map(|workspace| &workspace.tabs) {
            let counts = own.entry(tab.key).or_default();
            for terminal in tab.panes.terminals() {
                if terminal.is_unnamed() {
                    *counts.entry(terminal.cwd.clone()).or_default() += 1;
                }
            }
        }
        let workspaces = self.workspaces.iter().filter_map(|workspace| {
            let tabs: Vec<_> = workspace
                .tabs
                .iter()
                .filter_map(|tab| {
                    let mut left = own.get(&tab.key).cloned().unwrap_or_default();
                    let panes = tab.panes.retaining(&mut |terminal| {
                        if !terminal.is_unnamed() {
                            return true;
                        }
                        let Some(count) = left.get_mut(&terminal.cwd).filter(|count| **count > 0)
                        else {
                            return false;
                        };
                        *count -= 1;
                        true
                    })?;
                    let mut kept = tab.clone();
                    kept.panes = panes;
                    Some(kept)
                })
                .collect();
            (!tabs.is_empty()).then(|| Workspace {
                tabs,
                ..workspace.clone()
            })
        });
        Self {
            workspaces: workspaces.collect(),
            core: self.core.clone(),
        }
    }
}
