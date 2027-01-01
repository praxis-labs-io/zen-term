// Which panes of another writer's layout a running app shows: one that names no terminal yet is that writer's to start.

use super::{LayoutDocument, Record, Tab, Terminal, Workspace};
use std::collections::HashMap;
use uuid::Uuid;

impl Terminal {
    /// A pane whose app has not yet named its terminal: no terminal address, and no page.
    pub fn is_unnamed(&self) -> bool {
        self.terminal.is_none() && self.page.is_none()
    }
}

impl LayoutDocument {
    /// What a running app shows of this document another app wrote. An unnamed pane, drawer, Scratch or float is the
    /// writer's to start, so it waits until the writer names its terminal: this app keeps what `shown` holds there,
    /// and a tab or workspace `shown` lacks, left with no pane, waits too.
    pub fn withholding_unnamed(&self, shown: &[Workspace]) -> Self {
        let tabs: HashMap<Uuid, &Tab> = shown
            .iter()
            .flat_map(|workspace| &workspace.tabs)
            .map(|tab| (tab.key, tab))
            .collect();
        let workspaces = self.workspaces.iter().filter_map(|workspace| {
            let kept: Vec<_> = workspace
                .tabs
                .iter()
                .filter_map(|tab| withholding(tab, tabs.get(&tab.key).copied()))
                .collect();
            (!kept.is_empty()).then(|| Workspace {
                tabs: kept,
                ..workspace.clone()
            })
        });
        Self {
            workspaces: workspaces.collect(),
            core: self.core.clone(),
        }
    }
}

// An unnamed pane of this app's own matches by its folder and record, in order, since it has no address yet.
fn withholding(tab: &Tab, shown: Option<&Tab>) -> Option<Tab> {
    let own = |terminals: Vec<&Terminal>| -> Vec<(Option<String>, Option<Record>)> {
        let unnamed = terminals.into_iter().filter(|t| t.is_unnamed());
        unnamed.map(|t| (t.cwd.clone(), t.record.clone())).collect()
    };
    let mut left = own(shown.map_or(vec![], |shown| shown.panes.terminals()));
    let mut index = 0;
    let mut kept_at = vec![];
    let panes = tab.panes.retaining(&mut |terminal| {
        index += 1;
        let keep = !terminal.is_unnamed() || take(&mut left, terminal);
        if keep {
            kept_at.push(index - 1);
        }
        keep
    });
    let mut kept = tab.clone();
    match (panes, shown) {
        (Some(panes), _) => {
            kept.panes = panes;
            kept.recipe = tab.recipe.clone().map(|mut recipe| {
                recipe.main_pane = recipe
                    .main_pane
                    .and_then(|main| kept_at.iter().position(|&at| at == main as usize))
                    .map(|at| at as i64);
                recipe
            });
        }
        (None, Some(shown)) => {
            kept.panes = shown.panes.clone();
            kept.recipe = shown.recipe.clone();
        }
        (None, None) => return None,
    }
    let slot = |incoming: &Option<Terminal>, here: Option<&Option<Terminal>>| match incoming {
        Some(terminal) if terminal.is_unnamed() => here.cloned().flatten(),
        other => other.clone(),
    };
    kept.drawers.bottom = slot(&tab.drawers.bottom, shown.map(|s| &s.drawers.bottom));
    kept.drawers.right = slot(&tab.drawers.right, shown.map(|s| &s.drawers.right));
    kept.scratch = slot(&tab.scratch, shown.map(|s| &s.scratch));
    let mut floating = own(shown.map_or(vec![], |s| s.floats.iter().map(|f| &f.pane).collect()));
    kept.floats
        .retain(|float| !float.pane.is_unnamed() || take(&mut floating, &float.pane));
    Some(kept)
}

fn take(left: &mut Vec<(Option<String>, Option<Record>)>, terminal: &Terminal) -> bool {
    let wanted = (terminal.cwd.clone(), terminal.record.clone());
    let Some(at) = left.iter().position(|own| *own == wanted) else {
        return false;
    };
    left.remove(at);
    true
}
