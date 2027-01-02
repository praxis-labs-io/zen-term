// Which panes an agent runs in, which the core's close rules read.

use std::collections::HashSet;

/// The panes an agent runs in, as the Mac's `AgentRoster` keeps them: an agent joins with its first report and leaves
/// only when its program leaves the front, never when it clears its status.
#[derive(Clone, Debug, Default)]
pub struct LiveAgents(HashSet<i64>);

impl LiveAgents {
    pub fn reported(&mut self, pane: i64) {
        self.0.insert(pane);
    }
    /// Answers whether an agent ran in `pane`, whose program left the front.
    pub fn exited(&mut self, pane: i64) -> bool {
        self.0.remove(&pane)
    }
    pub fn runs(&self, pane: i64) -> bool {
        self.0.contains(&pane)
    }
}
