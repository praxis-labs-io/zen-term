// Turns what a pane's terminal or the server reports into an update for the attention tracker.

use super::attention::AgentState;
use zenterm_core::notices::{NoticeAgentMessage, NoticeCommandEnd, notice_command_end};
use zenterm_ghostty::{Event, Kind, State};

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Report {
    pub state: AgentState,
    /// What a blocked agent waits for.
    pub kind: Option<Kind>,
    pub app: String,
    pub message: String,
    pub title: String,
}

impl Report {
    pub fn server(state: &str, kind: &str, app: &str, message: &str, title: &str) -> Option<Self> {
        let state = match state {
            "idle" => AgentState::Idle,
            "working" => AgentState::Working,
            "done" => AgentState::Done,
            "blocked" => AgentState::Blocked,
            "error" => AgentState::Error,
            _ => return None,
        };
        let kind = match kind {
            "permission" => Some(Kind::Permission),
            "question" => Some(Kind::Question),
            "auth" => Some(Kind::Auth),
            _ => None,
        };
        Some(Self {
            state,
            kind,
            app: app.into(),
            message: message.into(),
            title: title.into(),
        })
    }

    /// What the core's words for this report say the agent wants.
    pub fn wants(&self) -> NoticeAgentMessage {
        match (self.state, self.kind) {
            (AgentState::Done, _) => NoticeAgentMessage::TurnEnd,
            (AgentState::Error, _) => NoticeAgentMessage::Failed,
            (_, Some(Kind::Question)) => NoticeAgentMessage::Answer,
            (_, Some(Kind::Auth)) => NoticeAgentMessage::SignIn,
            _ => NoticeAgentMessage::Approval,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Update {
    Report(Report),
    Clear,
    /// The pane's program sent a desktop notification with these words.
    Notified(String),
    CommandEnded(NoticeCommandEnd),
}

impl Update {
    pub fn surface(event: &Event) -> Option<Self> {
        let (state, kind, app, message, title) = match event {
            Event::ProgramStatus {
                state,
                kind,
                app,
                message,
                title,
            } => (state, kind, app, message, title),
            Event::Notification { title, body } => {
                let words = if body.is_empty() { title } else { body };
                return Some(Self::Notified(words.clone()));
            }
            Event::CommandFinished { exit_code, ran } => {
                let end = notice_command_end(*exit_code, ran.as_secs_f64());
                return Some(Self::CommandEnded(end));
            }
            _ => return None,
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
            kind: *kind,
            app: app.clone(),
            message: message.clone(),
            title: title.clone(),
        }))
    }
}
