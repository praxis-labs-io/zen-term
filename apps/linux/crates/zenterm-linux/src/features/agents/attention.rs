// Each pane's agent report and unseen attention, and the state a pane, a tab or a workspace shows for it.

use crate::chrome::notify::Notice;
use std::collections::HashMap;
use zenterm_ghostty::{Event, State};

// Ordered by what a tab or a workspace shows when its panes disagree.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, PartialOrd, Ord)]
pub enum AgentState {
    #[default]
    Idle,
    Done,
    Working,
    Error,
    Blocked,
}

impl AgentState {
    pub const ROLES: [&str; 3] = ["working", "done", "blocked"];

    pub fn role(self) -> Option<&'static str> {
        match self {
            Self::Idle => None,
            Self::Working => Some(Self::ROLES[0]),
            Self::Done => Some(Self::ROLES[1]),
            Self::Error | Self::Blocked => Some(Self::ROLES[2]),
        }
    }

    fn alerts(self) -> bool {
        matches!(self, Self::Done | Self::Error | Self::Blocked)
    }

    fn ends_turn(self) -> bool {
        matches!(self, Self::Done | Self::Error)
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Report {
    pub state: AgentState,
    pub app: String,
    pub message: String,
    pub title: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Update {
    Report(Report),
    Clear,
}

impl Update {
    pub fn surface(event: &Event) -> Option<Self> {
        let Event::ProgramStatus {
            state,
            app,
            message,
            title,
            ..
        } = event
        else {
            return None;
        };
        let state = match state {
            State::Idle => AgentState::Idle,
            State::Working => AgentState::Working,
            State::Done => AgentState::Done,
            State::Blocked => AgentState::Blocked,
            State::Error => AgentState::Error,
            State::Clear => return Some(Self::Clear),
        };
        Some(Self::Report(Report {
            state,
            app: app.clone(),
            message: message.clone(),
            title: title.clone(),
        }))
    }

    pub fn server(state: &str, app: &str, message: &str, title: &str) -> Option<Self> {
        let state = match state {
            "idle" => AgentState::Idle,
            "working" => AgentState::Working,
            "done" => AgentState::Done,
            "blocked" => AgentState::Blocked,
            "error" => AgentState::Error,
            _ => return None,
        };
        Some(Self::Report(Report {
            state,
            app: app.into(),
            message: message.into(),
            title: title.into(),
        }))
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Signal {
    Notify(Notice),
    Close(i64),
}

#[derive(Debug, Default, PartialEq, Eq)]
pub struct Change {
    pub shown: bool,
    pub signal: Option<Signal>,
}

struct Agent {
    report: Report,
    unread: bool,
}

impl Agent {
    fn shown(&self) -> AgentState {
        if self.report.state.ends_turn() && !self.unread {
            AgentState::Idle
        } else {
            self.report.state
        }
    }
}

#[derive(Default)]
pub struct AttentionTracker {
    agents: HashMap<i64, Agent>,
}

impl AttentionTracker {
    pub fn ingest(&mut self, pane: i64, update: Update, watched: bool) -> Change {
        self.take(pane, update, watched, true)
    }

    /// Takes a report the server kept from before the pane `pane` appeared, as the Mac seeds a new pane: a turn end
    /// raises no notice and a block does. A pane that already reports takes it as it takes a live report.
    pub fn adopt(&mut self, pane: i64, update: Update, watched: bool) -> Change {
        if self.agents.contains_key(&pane) {
            return self.ingest(pane, update, watched);
        }
        self.take(pane, update, watched, false)
    }

    fn take(&mut self, pane: i64, update: Update, watched: bool, turn_ends_alert: bool) -> Change {
        let before = self.shown(pane);
        let was_unread = self.unread(pane);
        let Update::Report(report) = update else {
            self.agents.remove(&pane);
            return Change {
                shown: before != AgentState::Idle,
                signal: was_unread.then_some(Signal::Close(pane)),
            };
        };
        let entered = self.agents.get(&pane).map(|a| a.report.state) != Some(report.state);
        let alerts = report.state.alerts() && (turn_ends_alert || !report.state.ends_turn());
        let unread = !watched && alerts && (entered || was_unread);
        let signal = if unread && entered {
            Some(Signal::Notify(notice(pane, &report)))
        } else if was_unread && !unread {
            Some(Signal::Close(pane))
        } else {
            None
        };
        self.agents.insert(pane, Agent { report, unread });
        Change {
            shown: before != self.shown(pane),
            signal,
        }
    }

    pub fn see(&mut self, pane: i64) -> Change {
        let before = self.shown(pane);
        match self.agents.get_mut(&pane) {
            Some(agent) if agent.unread => agent.unread = false,
            _ => return Change::default(),
        }
        Change {
            shown: before != self.shown(pane),
            signal: Some(Signal::Close(pane)),
        }
    }

    pub fn retain(&mut self, keep: impl Fn(i64) -> bool) -> Vec<i64> {
        let mut unseen = vec![];
        self.agents.retain(|&pane, agent| {
            let kept = keep(pane);
            if !kept && agent.unread {
                unseen.push(pane)
            }
            kept
        });
        unseen
    }

    /// The last report of the agent in `pane`, until the pane's program clears it.
    pub fn report(&self, pane: i64) -> Option<&Report> {
        self.agents.get(&pane).map(|agent| &agent.report)
    }

    pub fn unread(&self, pane: i64) -> bool {
        self.agents.get(&pane).is_some_and(|a| a.unread)
    }

    pub fn shown(&self, pane: i64) -> AgentState {
        self.agents
            .get(&pane)
            .map_or(AgentState::Idle, Agent::shown)
    }

    /// The state a machine tile's dot shows for `panes`: blocked, which an error counts as, over done, and nothing for
    /// any other state.
    pub fn corner(&self, panes: impl IntoIterator<Item = i64>) -> AgentState {
        let states: Vec<_> = panes.into_iter().map(|pane| self.shown(pane)).collect();
        let blocked = |state: &AgentState| matches!(state, AgentState::Blocked | AgentState::Error);
        if states.iter().any(blocked) {
            AgentState::Blocked
        } else if states.contains(&AgentState::Done) {
            AgentState::Done
        } else {
            AgentState::Idle
        }
    }

    /// The state a tab shows for `panes`, as the Mac's `TabChip.Indicator`: blocked over done over working.
    pub fn tab(&self, panes: impl IntoIterator<Item = i64>) -> AgentState {
        let panes: Vec<i64> = panes.into_iter().collect();
        match self.corner(panes.iter().copied()) {
            AgentState::Idle if panes.iter().any(|&p| self.shown(p) == AgentState::Working) => {
                AgentState::Working
            }
            waiting => waiting,
        }
    }

    pub fn caption(&self, pane: i64) -> Option<String> {
        let report = &self.agents.get(&pane)?.report;
        let detail = [&report.message, &report.title]
            .into_iter()
            .find(|text| !text.is_empty());
        Some(match detail {
            Some(detail) => format!("{}: {detail}", name(report)),
            None => name(report).into(),
        })
    }
}

fn name(report: &Report) -> &str {
    if report.app.is_empty() {
        "Agent"
    } else {
        &report.app
    }
}

fn notice(pane: i64, report: &Report) -> Notice {
    let word = match report.state {
        AgentState::Blocked => "Waiting",
        AgentState::Error => "Failed",
        _ => "Done",
    };
    let body = [&report.message, &report.title]
        .into_iter()
        .find(|text| !text.is_empty())
        .cloned()
        .unwrap_or_default();
    Notice {
        pane: Some(pane),
        summary: format!("{}: {word}", name(report)),
        body,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn report(state: AgentState) -> Update {
        Update::Report(Report {
            state,
            app: "claude".into(),
            message: "Run the tests?".into(),
            title: String::new(),
        })
    }
    fn notified(change: &Change) -> bool {
        matches!(change.signal, Some(Signal::Notify(_)))
    }
    fn closed(change: &Change) -> bool {
        matches!(change.signal, Some(Signal::Close(_)))
    }

    #[test]
    fn an_unwatched_pane_notifies_when_its_agent_finishes_or_blocks() {
        for state in [AgentState::Done, AgentState::Blocked, AgentState::Error] {
            let mut tracker = AttentionTracker::default();
            let working = tracker.ingest(7, report(AgentState::Working), false);
            assert_eq!(
                working,
                Change {
                    shown: true,
                    signal: None
                }
            );
            assert!(!tracker.unread(7));
            let change = tracker.ingest(7, report(state), false);
            let Some(Signal::Notify(notice)) = &change.signal else {
                panic!("{state:?} did not notify")
            };
            assert_eq!(notice.pane, Some(7));
            assert_eq!(notice.body, "Run the tests?");
            assert!(change.shown && tracker.unread(7));
            assert_eq!(tracker.shown(7), state);
            assert!(!notified(&tracker.ingest(7, report(state), false)));
        }
    }

    #[test]
    fn notice_names_the_app_and_the_state() {
        let mut tracker = AttentionTracker::default();
        let Some(Signal::Notify(blocked)) =
            tracker.ingest(1, report(AgentState::Blocked), false).signal
        else {
            panic!()
        };
        assert_eq!(blocked.summary, "claude: Waiting");
        let bare = Update::server("done", "", "", "Build").unwrap();
        let Some(Signal::Notify(done)) = tracker.ingest(2, bare, false).signal else {
            panic!()
        };
        assert_eq!(
            (done.summary.as_str(), done.body.as_str()),
            ("Agent: Done", "Build")
        );
        assert_eq!(tracker.caption(1).unwrap(), "claude: Run the tests?");
        assert_eq!(tracker.caption(2).unwrap(), "Agent: Build");
        assert_eq!(tracker.caption(3), None);
    }

    #[test]
    fn a_watched_pane_stays_silent_and_read() {
        let mut tracker = AttentionTracker::default();
        tracker.ingest(1, report(AgentState::Working), true);
        let done = tracker.ingest(1, report(AgentState::Done), true);
        assert_eq!(done.signal, None);
        assert!(!tracker.unread(1));
        assert_eq!(tracker.shown(1), AgentState::Idle);
        let blocked = tracker.ingest(1, report(AgentState::Blocked), true);
        assert_eq!(blocked.signal, None);
        assert_eq!(tracker.shown(1), AgentState::Blocked);
    }

    #[test]
    fn seeing_a_pane_reads_it_and_closes_its_notice() {
        let mut tracker = AttentionTracker::default();
        tracker.ingest(1, report(AgentState::Done), false);
        tracker.ingest(2, report(AgentState::Blocked), false);
        assert_eq!(
            tracker.see(1),
            Change {
                shown: true,
                signal: Some(Signal::Close(1))
            }
        );
        assert_eq!(tracker.shown(1), AgentState::Idle);
        assert_eq!(
            tracker.see(2),
            Change {
                shown: false,
                signal: Some(Signal::Close(2))
            }
        );
        assert_eq!(tracker.shown(2), AgentState::Blocked);
        assert_eq!(tracker.see(2), Change::default());
        assert_eq!(tracker.see(9), Change::default());
        assert!(!notified(&tracker.ingest(
            1,
            report(AgentState::Done),
            false
        )));
    }

    #[test]
    fn an_answered_block_closes_its_notice() {
        let mut tracker = AttentionTracker::default();
        tracker.ingest(1, report(AgentState::Blocked), false);
        let resumed = tracker.ingest(1, report(AgentState::Working), false);
        assert_eq!(resumed.signal, Some(Signal::Close(1)));
        assert!(!tracker.unread(1));
        assert!(notified(&tracker.ingest(
            1,
            report(AgentState::Blocked),
            false
        )));
    }

    #[test]
    fn clear_and_close_drop_the_pane() {
        let mut tracker = AttentionTracker::default();
        tracker.ingest(1, report(AgentState::Blocked), false);
        tracker.ingest(2, report(AgentState::Working), false);
        tracker.ingest(3, report(AgentState::Done), false);
        assert_eq!(
            tracker.ingest(1, Update::Clear, false),
            Change {
                shown: true,
                signal: Some(Signal::Close(1))
            }
        );
        assert_eq!(
            tracker.ingest(2, Update::Clear, false),
            Change {
                shown: true,
                signal: None
            }
        );
        assert_eq!(tracker.ingest(2, Update::Clear, false), Change::default());
        assert_eq!(tracker.retain(|pane| pane != 3), [3]);
        assert_eq!(tracker.tab([1, 2, 3]), AgentState::Idle);
    }

    #[test]
    fn a_tab_shows_blocked_over_done_over_working_as_the_macs_tab_chip() {
        let mut tracker = AttentionTracker::default();
        assert_eq!(tracker.tab([]), AgentState::Idle);
        tracker.ingest(1, report(AgentState::Idle), false);
        assert_eq!(tracker.tab([1, 2]), AgentState::Idle);
        tracker.ingest(3, report(AgentState::Working), false);
        assert_eq!(tracker.tab([1, 3]), AgentState::Working);
        tracker.ingest(2, report(AgentState::Done), false);
        assert_eq!(tracker.tab([1, 2, 3]), AgentState::Done);
        tracker.ingest(4, report(AgentState::Blocked), false);
        assert_eq!(tracker.tab([1, 2, 3, 4]), AgentState::Blocked);
        tracker.ingest(5, report(AgentState::Error), false);
        assert_eq!(tracker.tab([3, 5]), AgentState::Blocked);
        assert_eq!(tracker.corner([3, 5]), AgentState::Blocked);
        assert_eq!(tracker.corner([3]), AgentState::Idle);
        assert_eq!(tracker.corner([1, 2, 3]), AgentState::Done);
        assert_eq!(tracker.corner([1, 2, 3, 4]), AgentState::Blocked);
        assert_eq!(AgentState::Error.role(), AgentState::Blocked.role());
        assert_eq!(AgentState::Idle.role(), None);
    }

    #[test]
    fn surface_and_server_reports_share_one_vocabulary() {
        let event = |state| Event::ProgramStatus {
            state,
            kind: None,
            app: "codex".into(),
            message: "m".into(),
            title: "t".into(),
        };
        for (state, word) in [
            (State::Idle, "idle"),
            (State::Working, "working"),
            (State::Done, "done"),
            (State::Blocked, "blocked"),
            (State::Error, "error"),
        ] {
            assert_eq!(
                Update::surface(&event(state)),
                Update::server(word, "codex", "m", "t")
            );
        }
        assert_eq!(Update::surface(&event(State::Clear)), Some(Update::Clear));
        assert_eq!(Update::surface(&Event::Focus(true)), None);
        assert_eq!(Update::server("paused", "", "", ""), None);
    }

    #[test]
    fn a_kept_status_seeds_a_new_pane_quietly_unless_blocked_and_reaches_a_reporting_pane_as_a_live_one()
     {
        let mut tracker = AttentionTracker::default();
        assert!(!notified(&tracker.adopt(
            1,
            report(AgentState::Done),
            false
        )));
        assert_eq!(tracker.shown(1), AgentState::Idle);
        assert!(notified(&tracker.adopt(
            2,
            report(AgentState::Blocked),
            false
        )));
        tracker.ingest(3, report(AgentState::Working), false);
        assert!(notified(&tracker.adopt(3, report(AgentState::Done), false)));
        let again = Update::Report(Report {
            state: AgentState::Done,
            app: "claude".into(),
            message: "Finished again".into(),
            title: String::new(),
        });
        assert!(!closed(&tracker.adopt(3, again, false)));
        assert!(tracker.unread(3));
        assert_eq!(tracker.shown(3), AgentState::Done);
    }
}
