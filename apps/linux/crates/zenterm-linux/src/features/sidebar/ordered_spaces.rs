// The window's workspaces in the order the core gives them. `spaces` keeps the order each machine's layout has, so
// grouping them by machine changes no layout. An id is an index into `spaces`.

use crate::chrome::state::{Machine, Shell, Space};
use zenterm_core::{
    layout::Workspace,
    workspaces::{
        ListedWorkspace, WorkspaceOrder, WorkspaceRow, workspace_adding, workspace_order,
        workspaces_moving,
    },
};

impl Shell {
    pub fn order(&self) -> WorkspaceOrder {
        let machines = self.machines.iter().map(|l| l.machine.id.clone());
        workspace_order(&self.listed(), &machines.collect::<Vec<_>>(), &[])
    }

    /// Every workspace from top to bottom, whatever the machine filter shows.
    pub fn in_order(&self) -> Vec<usize> {
        let ids = self.order().navigable(&[]).into_iter();
        ids.map(|id| id as usize).collect()
    }

    /// The workspaces the machine filter lists, from top to bottom.
    pub fn visible(&self) -> Vec<usize> {
        let ids = self.order().navigable(&self.hidden()).into_iter();
        ids.map(|id| id as usize).collect()
    }

    /// The machines the filter hides.
    fn hidden(&self) -> Vec<Option<String>> {
        let machines = self.order().sections.into_iter().map(|s| s.machine);
        machines
            .filter(|id| !self.filter.includes(id.as_deref()))
            .collect()
    }

    /// Selects the workspace `delta` below the one showing, or above it, among those the machine filter lists.
    pub(crate) fn step_workspace(&mut self, delta: i64) {
        let next = self
            .order()
            .stop(self.selected as i64, delta, &self.hidden());
        self.selected = next.map_or(self.selected, |id| id as usize)
    }

    /// Where in `spaces` to put `workspace` when it opens on `machine`.
    pub(crate) fn opening_at(&self, workspace: &Workspace, machine: Option<&Machine>) -> usize {
        workspace_adding(&listed(-1, workspace, machine), &self.listed()) as usize
    }

    /// Moves a workspace with its worktrees, or a worktree among its workspace's, `step` places down. False when it is
    /// at that end. The selection stays on its workspace.
    pub fn move_workspace(&mut self, index: usize, step: i64) -> bool {
        let row = WorkspaceRow::Open { id: index as i64 };
        let Some(ids) = workspaces_moving(&row, step, &self.listed()) else {
            return false;
        };
        let place = |index: usize| ids.iter().position(|&id| id == index as i64);
        let mut spaces: Vec<_> = self.spaces.drain(..).enumerate().collect();
        spaces.sort_by_key(|(index, _)| place(*index));
        self.spaces = spaces.into_iter().map(|(_, space)| space).collect();
        self.selected = place(self.selected).unwrap();
        true
    }

    /// Takes a workspace out. When it was showing, its neighbor shows. `selected` is 0 once none is left.
    pub(crate) fn remove_space(&mut self, index: usize) -> Space {
        if index == self.selected {
            let next = self.order().landing(index as i64, &self.hidden());
            self.selected = next.unwrap_or(0) as usize
        }
        self.selected -= usize::from(self.selected > index);
        self.spaces.remove(index)
    }

    fn listed(&self) -> Vec<ListedWorkspace> {
        let spaces = self.spaces.iter().enumerate();
        spaces
            .map(|(index, s)| listed(index as i64, &s.workspace, s.machine.as_ref()))
            .collect()
    }
}

fn listed(id: i64, workspace: &Workspace, machine: Option<&Machine>) -> ListedWorkspace {
    let origin = workspace.worktree.as_ref();
    ListedWorkspace {
        id,
        machine: machine.map(|machine| machine.id.clone()),
        folder: workspace.folder.clone(),
        configured: workspace.configured,
        worktree_of: origin.map(|origin| origin.parent_folder.clone()),
    }
}
