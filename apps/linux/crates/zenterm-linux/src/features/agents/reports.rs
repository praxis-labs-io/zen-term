// Turns what a pane's terminal or the server reports into an update for the attention tracker.

use super::attention::AgentState;
use zenterm_core::notices::{
    NoticeAgentMessage, NoticeCardCause, NoticeCommandEnd, notice_agent_message, notice_command_end,
};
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

    /// What this agent reports once it crashed, with `message` as its words.
    pub fn crashed(self, message: String) -> Self {
        Self {
            state: AgentState::Error,
            kind: None,
            message,
            ..self
        }
    }

    pub fn caption(&self) -> String {
        let name = Some(self.app.as_str()).filter(|app| !app.is_empty());
        let name = name.unwrap_or("Agent");
        let mut details = [&self.message, &self.title].into_iter();
        match details.find(|text| !text.is_empty()) {
            Some(detail) => format!("{name}: {detail}"),
            None => name.into(),
        }
    }

    /// Why a card shows for this report, and what it says: the agent's own words for an ask, else the core's.
    pub fn card(&self) -> (NoticeCardCause, String) {
        match self.state {
            AgentState::Done => (NoticeCardCause::TurnEnd, notice_agent_message(self.wants())),
            _ if self.message.is_empty() => {
                (NoticeCardCause::Ask, notice_agent_message(self.wants()))
            }
            _ => (NoticeCardCause::Ask, self.message.clone()),
        }
    }

    fn wants(&self) -> NoticeAgentMessage {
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
