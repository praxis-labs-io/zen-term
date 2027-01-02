use super::Notice;
use super::words::info;
use crate::commands::CommandId as C;

/// What a command does while a float covers the panes.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum OverFloat {
    ClosesFloat,
    /// It needs the panes, so it does nothing and says the float is open.
    Refused,
    HidesFloat,
    Runs,
    Ignored,
}

#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn command_over_float(command: C) -> OverFloat {
    match command {
        C::ClosePane => OverFloat::ClosesFloat,
        C::NavLeft
        | C::NavRight
        | C::NavUp
        | C::NavDown
        | C::PrevPane
        | C::NextPane
        | C::FocusSidebar
        | C::SplitVertical
        | C::SplitHorizontal
        | C::SplitBestFit
        | C::ResizeLeft
        | C::ResizeRight
        | C::ResizeUp
        | C::ResizeDown
        | C::MovePaneLeft
        | C::MovePaneRight
        | C::MovePaneUp
        | C::MovePaneDown
        | C::FlipVertical
        | C::FlipHorizontal
        | C::EqualizePanes
        | C::EqualizeAllPanes
        | C::ToggleBottomDrawer
        | C::ToggleRightDrawer
        | C::ToggleFocusMode
        | C::MovePaneTo
        | C::MovePaneToNewTab
        | C::MovePaneToBottomDrawer
        | C::MovePaneToRightDrawer
        | C::MovePaneToScratch
        | C::MovePaneToLayout
        | C::MovePaneToFloat => OverFloat::Refused,
        C::ToggleCommandPalette
        | C::ToggleWorkspacePicker
        | C::ToggleAgentPicker
        | C::OpenSettings
        | C::ReportIssue
        | C::NewToolFloat
        | C::RenameTab
        | C::RenameWorkspace
        | C::MoveTabTo => OverFloat::HidesFloat,
        C::EditAddress
        | C::ClearPageHistory
        | C::CreateWorktree
        | C::RemoveWorktree
        | C::ReloadConfig
        | C::CheckForUpdates
        | C::KeepAwake
        | C::KeepAwakeOff
        | C::KeepAwakeUntilAgentsFinish
        | C::KeepAwakeForOneHour
        | C::KeepAwakeDisplay => OverFloat::Ignored,
        C::NewTab
        | C::NewWindow
        | C::CloseTab
        | C::CloseWindow
        | C::PrevTab
        | C::NextTab
        | C::MoveTabLeft
        | C::MoveTabRight
        | C::MoveWorkspaceUp
        | C::MoveWorkspaceDown
        | C::FillScreen
        | C::ToggleSidebar
        | C::PeekSidebar
        | C::IncreaseFontSize
        | C::DecreaseFontSize
        | C::ResetFontSize
        | C::SelectAll
        | C::ToggleScrollMode
        | C::ToggleSearch
        | C::SearchSelection
        | C::SearchNext
        | C::SearchPrevious
        | C::ScrollToTop
        | C::ScrollToBottom
        | C::ScrollPageUp
        | C::ScrollPageDown
        | C::ScrollToSelection
        | C::JumpToPreviousPrompt
        | C::JumpToNextPrompt
        | C::PasteSelection
        | C::ClearScreen
        | C::WriteScreenFile
        | C::WriteScreenFileCopy
        | C::WriteScreenFileOpen
        | C::DismissToast
        | C::DismissAllToasts
        | C::PrevWorkspace
        | C::NextWorkspace
        | C::PrevMachine
        | C::NextMachine
        | C::CloseWorkspace
        | C::NewWorkspace
        | C::NextWaitingAgent
        | C::NewPageTab
        | C::NewPageLeft
        | C::NewPageRight
        | C::NewPageUp
        | C::NewPageDown
        | C::DockFloat => OverFloat::Runs,
    }
}

/// What `command` needs Focus Mode to end for, as "Exit Focus Mode to split" says it. None for a command it lets run.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn focus_mode_verb(command: C) -> Option<String> {
    let verb = match command {
        C::SplitVertical | C::SplitHorizontal | C::SplitBestFit => "split",
        C::NavLeft | C::NavRight | C::NavUp | C::NavDown => "navigate",
        C::PrevPane | C::NextPane => "cycle",
        C::ResizeLeft | C::ResizeRight | C::ResizeUp | C::ResizeDown => "resize",
        C::MovePaneLeft | C::MovePaneRight | C::MovePaneUp | C::MovePaneDown => "move a pane",
        C::FlipVertical | C::FlipHorizontal => "flip panes",
        C::EqualizePanes | C::EqualizeAllPanes => "equalize panes",
        C::NewPageLeft | C::NewPageRight | C::NewPageUp | C::NewPageDown => "open a page",
        _ => return None,
    };
    Some(verb.into())
}

/// Focus Mode is on and `command` needs the other panes. None for a command Focus Mode lets run. `chord` is Focus
/// Mode's shortcut.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn notice_focus_mode_blocks(command: C, chord: Option<String>) -> Option<Notice> {
    let verb = focus_mode_verb(command)?;
    let chord = chord.unwrap_or_else(|| "Focus Mode".into());
    Some(info(
        "Focus Mode",
        format!("Exit Focus Mode ({chord}) to {verb}."),
    ))
}
