//! What a close takes with it, when it asks or is refused first, and the words either one uses.

mod family;
mod lineage;
mod pages;
mod refusal;
mod warning;
mod words;

#[cfg(test)]
mod family_tests;
#[cfg(test)]
mod lineage_tests;
#[cfg(test)]
mod pages_tests;
#[cfg(test)]
mod refusal_tests;
#[cfg(test)]
mod warning_tests;
#[cfg(test)]
mod words_tests;

pub use family::{FamilyPane, FamilyPlace, FamilyStakes, FamilyTab, FamilyWindow, family_stakes};
pub use lineage::{
    Lineage, LineagePane, agent_at_or_above, agent_pane, floats_losing_agents,
    floats_losing_closed_agents, floats_outliving_agents, floats_outliving_exited_agents,
};
pub use pages::{OpenedPage, pages_closing_with, parents_closing_pages, server_says_ended};
pub use refusal::{CloseStakes, LastPaneMove, close_refusal, last_pane_move, stopped_work};
pub use warning::{
    CloseConsequences, CloseFacts, CloseSubject, Closing, close_consequences, stopped_pane_name,
};
pub use words::{
    KeptPrograms, WarningText, close_warning_text, kept_programs_text, quit_warning_text,
};
