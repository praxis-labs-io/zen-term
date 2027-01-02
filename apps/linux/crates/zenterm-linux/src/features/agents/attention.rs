// Each pane's agent report and unseen attention, and the state a pane, a tab or a workspace shows for it.

use super::reports::{Report, Update};
use std::collections::HashMap;
use zenterm_core::notices::{NoticeCardCause, NoticeVariant};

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
pub enum Signal {
    /// News of a pane for its tab's card, and for the desktop when it is an ask.
    Card {
        pane: i64,
        cause: NoticeCardCause,
        variant: NoticeVariant,
        message: String,
    },
    /// The words of an agent whose finished turn nobody has seen, for the desktop alone.
    Words {
        pane: i64,
        message: String,
    },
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
    ended: bool,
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
    // By pane, the last report of an agent whose status cleared before its command ended: the two arrive in either order.
    left: HashMap<i64, Report>,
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
        let ended = matches!(update, Update::CommandEnded(_));
        let report = match update {
            Update::Report(report) => {
                self.left.remove(&pane);
                report
            }
            Update::Clear => {
                let crashed =
                    |agent: &Agent| agent.ended && agent.report.state == AgentState::Error;
                if was_unread && self.agents.get(&pane).is_some_and(crashed) {
                    return Change::default();
                }
                if let Some(agent) = self.agents.remove(&pane).filter(|agent| !agent.ended) {
                    self.left.insert(pane, agent.report);
                }
                return Change {
                    shown: before != AgentState::Idle,
                    signal: was_unread.then_some(Signal::Close(pane)),
                };
            }
            Update::Notified(message) => return self.notified(pane, message),
            Update::CommandEnded(end) => match self.ended(pane) {
                Some(report) if end.crashed => report.crashed(end.message),
                _ => {
                    return Change {
                        shown: false,
                        signal: end.long.then(|| completed(pane, end.variant, end.message)),
                    };
                }
            },
        };
        let entered = self.agents.get(&pane).map(|a| a.report.state) != Some(report.state);
        let alerts = report.state.alerts() && (turn_ends_alert || !report.state.ends_turn());
        let unread = !watched && alerts && (entered || was_unread);
        let signal = if unread && entered {
            Some(card(pane, &report))
        } else if was_unread && !unread {
            Some(Signal::Close(pane))
        } else {
            None
        };
        if unread || !ended {
            let agent = Agent {
                report,
                unread,
                ended,
            };
            self.agents.insert(pane, agent);
        } else {
            self.agents.remove(&pane);
        }
        Change {
            shown: before != self.shown(pane),
            signal,
        }
    }

    // The last report of the agent whose command just ended in `pane`.
    fn ended(&mut self, pane: i64) -> Option<Report> {
        let Some(agent) = self.agents.get_mut(&pane) else {
            return self.left.remove(&pane);
        };
        let running = !std::mem::replace(&mut agent.ended, true);
        running.then(|| agent.report.clone())
    }

    // An agent that reports its state already said what it wants, so its notification only adds words.
    fn notified(&self, pane: i64, message: String) -> Change {
        let signal = match self.agents.get(&pane) {
            None => Some(completed(pane, NoticeVariant::Positive, message)),
            Some(agent) if agent.unread && agent.report.state == AgentState::Done => {
                Some(Signal::Words { pane, message })
            }
            Some(_) => None,
        };
        Change {
            shown: false,
            signal,
        }
    }

    pub fn see(&mut self, pane: i64) -> Change {
        let before = self.shown(pane);
        match self.agents.get_mut(&pane) {
            Some(agent) if agent.unread && agent.ended => _ = self.agents.remove(&pane),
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
        self.left.retain(|&pane, _| keep(pane));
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
        self.report(pane).map(Report::caption)
    }
}

fn completed(pane: i64, variant: NoticeVariant, message: String) -> Signal {
    Signal::Card {
        pane,
        cause: NoticeCardCause::Completed,
        variant,
        message,
    }
}

fn card(pane: i64, report: &Report) -> Signal {
    let (cause, message) = report.card();
    Signal::Card {
        pane,
        cause,
        variant: NoticeVariant::Info,
        message,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use zenterm_ghostty::{Event, Kind, State};

    fn report(state: AgentState) -> Update {
        Update::Report(Report {
            state,
            kind: None,
            app: "claude".into(),
            message: "Run the tests?".into(),
            title: String::new(),
        })
    }
    fn notified(change: &Change) -> bool {
        matches!(change.signal, Some(Signal::Card { .. }))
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
            assert!(notified(&change));
            assert!(change.shown && tracker.unread(7));
            assert_eq!(tracker.shown(7), state);
            assert!(!notified(&tracker.ingest(7, report(state), false)));
        }
    }

    fn said(update: Update) -> (NoticeCardCause, String) {
        let change = AttentionTracker::default().ingest(1, update, false);
        let Some(Signal::Card { cause, message, .. }) = change.signal else {
            panic!("no card")
        };
        (cause, message)
    }

    #[test]
    fn a_card_says_the_agents_own_ask_else_what_it_waits_for_and_never_a_finished_turns_words() {
        use NoticeCardCause::{Ask, TurnEnd};
        let server = |state, kind, message| {
            Update::Report(Report::server(state, kind, "", message, "").unwrap())
        };
        for (update, words) in [
            (report(AgentState::Blocked), (Ask, "Run the tests?")),
            (report(AgentState::Error), (Ask, "Run the tests?")),
            (report(AgentState::Done), (TurnEnd, "Finished its turn.")),
            (
                server("blocked", "", ""),
                (Ask, "Waiting for your approval."),
            ),
            (
                server("blocked", "question", ""),
                (Ask, "Waiting for your answer."),
            ),
            (
                server("blocked", "auth", ""),
                (Ask, "Waiting for you to sign in."),
            ),
            (server("error", "", ""), (Ask, "Stopped with an error.")),
        ] {
            assert_eq!(said(update), (words.0, words.1.to_string()));
        }
    }

    #[test]
    fn a_notification_is_news_from_a_program_and_only_words_from_an_agent() {
        let sent = || Update::Notified("Tests passed".into());
        assert_eq!(
            said(sent()),
            (NoticeCardCause::Completed, "Tests passed".to_string())
        );
        let mut tracker = AttentionTracker::default();
        tracker.ingest(1, report(AgentState::Working), false);
        assert_eq!(tracker.ingest(1, sent(), false), Change::default());
        tracker.ingest(1, report(AgentState::Done), false);
        let words = Signal::Words {
            pane: 1,
            message: "Tests passed".into(),
        };
        assert_eq!(tracker.ingest(1, sent(), false).signal, Some(words));
        tracker.see(1);
        assert_eq!(tracker.ingest(1, sent(), false), Change::default());
    }

    #[test]
    fn only_a_long_commands_end_is_news_and_an_agents_crash_asks() {
        let ended = |code, seconds| {
            Update::surface(&Event::CommandFinished {
                exit_code: Some(code),
                ran: std::time::Duration::from_secs(seconds),
            })
            .unwrap()
        };
        let mut tracker = AttentionTracker::default();
        assert_eq!(tracker.ingest(1, ended(1, 9), false), Change::default());
        assert_eq!(
            said(ended(0, 12)),
            (NoticeCardCause::Completed, "Finished in 12s.".to_string())
        );
        tracker.ingest(1, report(AgentState::Working), false);
        let crash = tracker.ingest(1, ended(1, 2), false);
        assert_eq!(
            crash.signal,
            Some(Signal::Card {
                pane: 1,
                cause: NoticeCardCause::Ask,
                variant: NoticeVariant::Info,
                message: "Exited 1 after 2s.".into(),
            })
        );
        assert_eq!(tracker.shown(1), AgentState::Error);
        assert_eq!(tracker.report(1).unwrap().app, "claude");
    }

    #[test]
    fn a_crash_stays_until_it_is_seen_whether_its_end_or_its_clear_comes_first_and_is_told_once() {
        let ended = |code| {
            Update::surface(&Event::CommandFinished {
                exit_code: Some(code),
                ran: std::time::Duration::from_secs(2),
            })
            .unwrap()
        };
        for updates in [[ended(1), Update::Clear], [Update::Clear, ended(1)]] {
            let mut tracker = AttentionTracker::default();
            tracker.ingest(1, report(AgentState::Working), false);
            for update in updates {
                tracker.ingest(1, update, false);
            }
            assert_eq!(tracker.shown(1), AgentState::Error);
            assert_eq!(tracker.see(1).signal, Some(Signal::Close(1)));
            assert_eq!(tracker.report(1), None);
        }
        let uncleared = vec![ended(0), ended(1)];
        for updates in [vec![ended(0), Update::Clear, ended(1)], uncleared] {
            let mut tracker = AttentionTracker::default();
            tracker.ingest(1, report(AgentState::Working), false);
            for update in updates {
                assert_eq!(tracker.ingest(1, update, false).signal, None);
            }
            assert_ne!(tracker.shown(1), AgentState::Error);
        }
    }

    #[test]
    fn a_caption_names_the_agent_and_its_words() {
        let mut tracker = AttentionTracker::default();
        tracker.ingest(1, report(AgentState::Blocked), false);
        let bare = Report::server("done", "", "", "", "Build").unwrap();
        tracker.ingest(2, Update::Report(bare), false);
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
            kind: Some(Kind::Question),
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
                Report::server(word, "question", "codex", "m", "t").map(Update::Report)
            );
        }
        assert_eq!(Update::surface(&event(State::Clear)), Some(Update::Clear));
        assert_eq!(Update::surface(&Event::Focus(true)), None);
        assert_eq!(Report::server("paused", "", "", "", ""), None);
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
            kind: None,
            app: "claude".into(),
            message: "Finished again".into(),
            title: String::new(),
        });
        assert!(!closed(&tracker.adopt(3, again, false)));
        assert!(tracker.unread(3));
        assert_eq!(tracker.shown(3), AgentState::Done);
    }
}
