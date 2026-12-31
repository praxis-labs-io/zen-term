use std::ops::RangeInclusive;

/// Whether the Linux app has a command.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LinuxParity {
    Shipped,
    Pending,
    Never { reason: &'static str },
}

/// Where a person or an agent reaches a command: a row in Settings, a row in the command palette, `zen action`.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct CommandSurfaces {
    pub settings: bool,
    pub palette: bool,
    pub zen: bool,
}

/// Every command exposed by ZenTerm's command catalog and keymap actions.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum CommandId {
    SplitVertical,
    SplitHorizontal,
    SplitBestFit,
    NavLeft,
    NavRight,
    NavUp,
    NavDown,
    PrevPane,
    NextPane,
    ClosePane,
    DockFloat,
    CloseTab,
    CloseWindow,
    NewTab,
    NewWindow,
    SelectTab,
    PrevTab,
    NextTab,
    MoveTabLeft,
    MoveTabRight,
    RenameTab,
    ResizeLeft,
    ResizeRight,
    ResizeUp,
    ResizeDown,
    MovePaneLeft,
    MovePaneRight,
    MovePaneUp,
    MovePaneDown,
    FlipVertical,
    FlipHorizontal,
    EqualizePanes,
    EqualizeAllPanes,
    MovePaneTo,
    MoveTabTo,
    MovePaneToNewTab,
    MovePaneToBottomDrawer,
    MovePaneToRightDrawer,
    MovePaneToScratch,
    MovePaneToLayout,
    MovePaneToFloat,
    ToggleBottomDrawer,
    ToggleRightDrawer,
    ToggleFocusMode,
    FillScreen,
    ToggleSidebar,
    FocusSidebar,
    PeekSidebar,
    ToggleToolFloat,
    ToggleWorkspacePicker,
    NewWorkspace,
    CreateWorktree,
    RemoveWorktree,
    ToggleCommandPalette,
    OpenSettings,
    ReloadConfig,
    CheckForUpdates,
    ReportIssue,
    ClearPageHistory,
    EditAddress,
    NewToolFloat,
    IncreaseFontSize,
    DecreaseFontSize,
    ResetFontSize,
    ToggleScrollMode,
    ToggleSearch,
    ScrollToTop,
    ScrollToBottom,
    ScrollPageUp,
    ScrollPageDown,
    SearchNext,
    SearchPrevious,
    SearchSelection,
    ClearScreen,
    SelectAll,
    ScrollToSelection,
    WriteScreenFile,
    WriteScreenFileCopy,
    WriteScreenFileOpen,
    PasteSelection,
    JumpToPreviousPrompt,
    JumpToNextPrompt,
    DismissToast,
    DismissAllToasts,
    SelectMachine,
    SelectWorkspace,
    PrevWorkspace,
    NextWorkspace,
    PrevMachine,
    NextMachine,
    CloseWorkspace,
    RenameWorkspace,
    MoveWorkspaceUp,
    MoveWorkspaceDown,
    NextWaitingAgent,
    ToggleAgentPicker,
    KeepAwake,
    KeepAwakeOff,
    KeepAwakeUntilAgentsFinish,
    KeepAwakeForOneHour,
    KeepAwakeDisplay,
    NewPageTab,
    NewPageLeft,
    NewPageRight,
    NewPageUp,
    NewPageDown,
    OpenPage,
    EditToolFloat,
    SetFavorite,
    AddMachine,
    MachineReconnect,
    MachineLogIn,
    MachineUpdate,
}

// People's configs hold these names, so none may stop being read.
const ALIASES: &[(&str, CommandId)] = &[
    ("toggle_zoom", CommandId::ToggleFocusMode),
    ("toggle_repo_picker", CommandId::ToggleWorkspacePicker),
    ("start_search", CommandId::ToggleSearch),
    ("find_next", CommandId::SearchNext),
    ("find_previous", CommandId::SearchPrevious),
];

impl CommandId {
    pub const ALL: &'static [CommandId] = &[
        Self::SplitVertical,
        Self::SplitHorizontal,
        Self::SplitBestFit,
        Self::NavLeft,
        Self::NavRight,
        Self::NavUp,
        Self::NavDown,
        Self::PrevPane,
        Self::NextPane,
        Self::ClosePane,
        Self::CloseTab,
        Self::CloseWindow,
        Self::NewTab,
        Self::NewWindow,
        Self::SelectTab,
        Self::PrevTab,
        Self::NextTab,
        Self::MoveTabLeft,
        Self::MoveTabRight,
        Self::RenameTab,
        Self::ResizeLeft,
        Self::ResizeRight,
        Self::ResizeUp,
        Self::ResizeDown,
        Self::MovePaneLeft,
        Self::MovePaneRight,
        Self::MovePaneUp,
        Self::MovePaneDown,
        Self::FlipVertical,
        Self::FlipHorizontal,
        Self::EqualizePanes,
        Self::EqualizeAllPanes,
        Self::MovePaneTo,
        Self::MoveTabTo,
        Self::MovePaneToNewTab,
        Self::MovePaneToBottomDrawer,
        Self::MovePaneToRightDrawer,
        Self::MovePaneToScratch,
        Self::MovePaneToLayout,
        Self::MovePaneToFloat,
        Self::ToggleBottomDrawer,
        Self::ToggleRightDrawer,
        Self::ToggleFocusMode,
        Self::FillScreen,
        Self::ToggleSidebar,
        Self::FocusSidebar,
        Self::PeekSidebar,
        Self::ToggleToolFloat,
        Self::ToggleWorkspacePicker,
        Self::NewWorkspace,
        Self::CreateWorktree,
        Self::RemoveWorktree,
        Self::ToggleCommandPalette,
        Self::OpenSettings,
        Self::ReloadConfig,
        Self::CheckForUpdates,
        Self::ReportIssue,
        Self::NewToolFloat,
        Self::IncreaseFontSize,
        Self::DecreaseFontSize,
        Self::ResetFontSize,
        Self::ToggleScrollMode,
        Self::ToggleSearch,
        Self::ScrollToTop,
        Self::ScrollToBottom,
        Self::ScrollPageUp,
        Self::ScrollPageDown,
        Self::SearchNext,
        Self::SearchPrevious,
        Self::SearchSelection,
        Self::ClearScreen,
        Self::ScrollToSelection,
        Self::WriteScreenFile,
        Self::WriteScreenFileCopy,
        Self::WriteScreenFileOpen,
        Self::SelectAll,
        Self::PasteSelection,
        Self::JumpToPreviousPrompt,
        Self::JumpToNextPrompt,
        Self::DismissToast,
        Self::DismissAllToasts,
        Self::SelectMachine,
        Self::SelectWorkspace,
        Self::PrevWorkspace,
        Self::NextWorkspace,
        Self::PrevMachine,
        Self::NextMachine,
        Self::CloseWorkspace,
        Self::RenameWorkspace,
        Self::MoveWorkspaceUp,
        Self::MoveWorkspaceDown,
        Self::NextWaitingAgent,
        Self::ToggleAgentPicker,
        Self::KeepAwake,
        Self::KeepAwakeOff,
        Self::KeepAwakeUntilAgentsFinish,
        Self::KeepAwakeForOneHour,
        Self::KeepAwakeDisplay,
        Self::NewPageTab,
        Self::NewPageLeft,
        Self::NewPageRight,
        Self::NewPageUp,
        Self::NewPageDown,
        Self::ClearPageHistory,
        Self::EditAddress,
        Self::DockFloat,
        Self::OpenPage,
        Self::EditToolFloat,
        Self::SetFavorite,
        Self::AddMachine,
        Self::MachineReconnect,
        Self::MachineLogIn,
        Self::MachineUpdate,
    ];

    /// Canonical action token (or family prefix for indexed/parameterized commands).
    pub const fn action_token(self) -> &'static str {
        match self {
            Self::SplitVertical => "split_vertical",
            Self::SplitHorizontal => "split_horizontal",
            Self::SplitBestFit => "split_best_fit",
            Self::NavLeft => "nav_left",
            Self::NavRight => "nav_right",
            Self::NavUp => "nav_up",
            Self::NavDown => "nav_down",
            Self::PrevPane => "prev_pane",
            Self::NextPane => "next_pane",
            Self::ClosePane => "close_pane",
            Self::DockFloat => "dock_float",
            Self::CloseTab => "close_tab",
            Self::CloseWindow => "close_window",
            Self::NewTab => "new_tab",
            Self::NewWindow => "new_window",
            Self::SelectTab => "select_tab_<n>",
            Self::PrevTab => "prev_tab",
            Self::NextTab => "next_tab",
            Self::MoveTabLeft => "move_tab_left",
            Self::MoveTabRight => "move_tab_right",
            Self::RenameTab => "rename_tab",
            Self::ResizeLeft => "resize_left",
            Self::ResizeRight => "resize_right",
            Self::ResizeUp => "resize_up",
            Self::ResizeDown => "resize_down",
            Self::MovePaneLeft => "move_pane_left",
            Self::MovePaneRight => "move_pane_right",
            Self::MovePaneUp => "move_pane_up",
            Self::MovePaneDown => "move_pane_down",
            Self::FlipVertical => "flip_vertical",
            Self::FlipHorizontal => "flip_horizontal",
            Self::EqualizePanes => "equalize_panes",
            Self::EqualizeAllPanes => "equalize_all_panes",
            Self::MovePaneTo => "move_pane_to",
            Self::MoveTabTo => "move_tab_to",
            Self::MovePaneToNewTab => "move_pane_to_new_tab",
            Self::MovePaneToBottomDrawer => "move_pane_to_bottom_drawer",
            Self::MovePaneToRightDrawer => "move_pane_to_right_drawer",
            Self::MovePaneToScratch => "move_pane_to_scratch",
            Self::MovePaneToLayout => "move_pane_to_layout",
            Self::MovePaneToFloat => "move_pane_to_float",
            Self::ToggleBottomDrawer => "toggle_bottom_drawer",
            Self::ToggleRightDrawer => "toggle_right_drawer",
            Self::ToggleFocusMode => "toggle_focus_mode",
            Self::FillScreen => "fill_screen",
            Self::ToggleSidebar => "toggle_sidebar",
            Self::FocusSidebar => "focus_sidebar",
            Self::PeekSidebar => "peek_sidebar",
            Self::ToggleToolFloat => "toggle_float:<id>",
            Self::ToggleWorkspacePicker => "toggle_workspace_picker",
            Self::NewWorkspace => "new_workspace",
            Self::CreateWorktree => "create_worktree",
            Self::RemoveWorktree => "remove_worktree",
            Self::ToggleCommandPalette => "toggle_command_palette",
            Self::OpenSettings => "open_settings",
            Self::ReloadConfig => "reload_config",
            Self::CheckForUpdates => "check_for_updates",
            Self::ReportIssue => "report_issue",
            Self::ClearPageHistory => "clear_page_history",
            Self::EditAddress => "edit_address",
            Self::NewToolFloat => "new_tool_float",
            Self::IncreaseFontSize => "increase_font_size",
            Self::DecreaseFontSize => "decrease_font_size",
            Self::ResetFontSize => "reset_font_size",
            Self::ToggleScrollMode => "toggle_scroll_mode",
            Self::ToggleSearch => "toggle_search",
            Self::ScrollToTop => "scroll_to_top",
            Self::ScrollToBottom => "scroll_to_bottom",
            Self::ScrollPageUp => "scroll_page_up",
            Self::ScrollPageDown => "scroll_page_down",
            Self::SearchNext => "search_next",
            Self::SearchPrevious => "search_previous",
            Self::SearchSelection => "search_selection",
            Self::ClearScreen => "clear_screen",
            Self::SelectAll => "select_all",
            Self::ScrollToSelection => "scroll_to_selection",
            Self::WriteScreenFile => "write_screen_file",
            Self::WriteScreenFileCopy => "write_screen_file_copy",
            Self::WriteScreenFileOpen => "write_screen_file_open",
            Self::PasteSelection => "paste_selection",
            Self::JumpToPreviousPrompt => "jump_to_previous_prompt",
            Self::JumpToNextPrompt => "jump_to_next_prompt",
            Self::DismissToast => "dismiss_toast",
            Self::DismissAllToasts => "dismiss_all_toasts",
            Self::SelectMachine => "select_machine_<n>",
            Self::SelectWorkspace => "select_workspace_<n>",
            Self::PrevWorkspace => "prev_workspace",
            Self::NextWorkspace => "next_workspace",
            Self::PrevMachine => "prev_machine",
            Self::NextMachine => "next_machine",
            Self::CloseWorkspace => "close_workspace",
            Self::RenameWorkspace => "rename_workspace",
            Self::MoveWorkspaceUp => "move_workspace_up",
            Self::MoveWorkspaceDown => "move_workspace_down",
            Self::NextWaitingAgent => "next_waiting_agent",
            Self::ToggleAgentPicker => "toggle_agent_picker",
            Self::KeepAwake => "keep_awake",
            Self::KeepAwakeOff => "keep_awake_off",
            Self::KeepAwakeUntilAgentsFinish => "keep_awake_until_agents_finish",
            Self::KeepAwakeForOneHour => "keep_awake_for_1_hour",
            Self::KeepAwakeDisplay => "keep_awake_display",
            Self::NewPageTab => "new_page_tab",
            Self::NewPageLeft => "new_page_left",
            Self::NewPageRight => "new_page_right",
            Self::NewPageUp => "new_page_up",
            Self::NewPageDown => "new_page_down",
            Self::OpenPage => "open_page",
            Self::EditToolFloat => "edit_tool_float",
            Self::SetFavorite => "set_favorite",
            Self::AddMachine => "add_machine",
            Self::MachineReconnect => "machine_reconnect",
            Self::MachineLogIn => "machine_log_in",
            Self::MachineUpdate => "machine_update",
        }
    }

    /// Where the command appears. A float other than Scratch is in fewer places: see `KeyAction::surfaces`.
    pub const fn surfaces(self) -> CommandSurfaces {
        const fn on(settings: bool, palette: bool, zen: bool) -> CommandSurfaces {
            CommandSurfaces {
                settings,
                palette,
                zen,
            }
        }
        match self {
            Self::SplitVertical
            | Self::SplitHorizontal
            | Self::SplitBestFit
            | Self::NavLeft
            | Self::NavRight
            | Self::NavUp
            | Self::NavDown
            | Self::PrevPane
            | Self::NextPane
            | Self::ClosePane
            | Self::CloseTab
            | Self::CloseWindow
            | Self::NewTab
            | Self::SelectTab
            | Self::PrevTab
            | Self::NextTab
            | Self::RenameTab
            | Self::ResizeLeft
            | Self::ResizeRight
            | Self::ResizeUp
            | Self::ResizeDown
            | Self::MovePaneLeft
            | Self::MovePaneRight
            | Self::MovePaneUp
            | Self::MovePaneDown
            | Self::FlipVertical
            | Self::FlipHorizontal
            | Self::EqualizePanes
            | Self::EqualizeAllPanes
            | Self::MovePaneTo
            | Self::MoveTabTo
            | Self::MovePaneToNewTab
            | Self::MovePaneToBottomDrawer
            | Self::MovePaneToRightDrawer
            | Self::MovePaneToScratch
            | Self::MovePaneToLayout
            | Self::MovePaneToFloat
            | Self::ToggleBottomDrawer
            | Self::ToggleRightDrawer
            | Self::ToggleFocusMode
            | Self::FillScreen
            | Self::ToggleSidebar
            | Self::FocusSidebar
            | Self::PeekSidebar
            | Self::ToggleToolFloat
            | Self::ToggleWorkspacePicker
            | Self::NewWorkspace
            | Self::OpenSettings
            | Self::NewToolFloat
            | Self::ToggleScrollMode
            | Self::ToggleSearch
            | Self::ScrollToTop
            | Self::ScrollToBottom
            | Self::ScrollPageUp
            | Self::ScrollPageDown
            | Self::SearchSelection
            | Self::ClearScreen
            | Self::ScrollToSelection
            | Self::WriteScreenFile
            | Self::WriteScreenFileCopy
            | Self::WriteScreenFileOpen
            | Self::PasteSelection
            | Self::JumpToPreviousPrompt
            | Self::JumpToNextPrompt
            | Self::DismissToast
            | Self::DismissAllToasts
            | Self::SelectWorkspace
            | Self::PrevWorkspace
            | Self::NextWorkspace
            | Self::PrevMachine
            | Self::NextMachine
            | Self::CloseWorkspace
            | Self::RenameWorkspace
            | Self::MoveWorkspaceUp
            | Self::MoveWorkspaceDown
            | Self::NextWaitingAgent
            | Self::ToggleAgentPicker
            | Self::KeepAwake
            | Self::KeepAwakeOff
            | Self::KeepAwakeUntilAgentsFinish
            | Self::KeepAwakeForOneHour
            | Self::KeepAwakeDisplay
            | Self::NewPageTab
            | Self::NewPageLeft
            | Self::NewPageRight
            | Self::NewPageUp
            | Self::NewPageDown => on(true, true, true),
            Self::NewWindow
            | Self::MoveTabLeft
            | Self::MoveTabRight
            | Self::CreateWorktree
            | Self::RemoveWorktree
            | Self::ToggleCommandPalette
            | Self::SearchNext
            | Self::SearchPrevious
            | Self::SelectMachine
            | Self::EditAddress
            | Self::DockFloat => on(true, false, true),
            Self::ReloadConfig
            | Self::CheckForUpdates
            | Self::ReportIssue
            | Self::IncreaseFontSize
            | Self::DecreaseFontSize
            | Self::ResetFontSize
            | Self::ClearPageHistory => on(false, true, true),
            Self::SelectAll => on(false, false, true),
            Self::OpenPage
            | Self::EditToolFloat
            | Self::SetFavorite
            | Self::AddMachine
            | Self::MachineReconnect
            | Self::MachineLogIn
            | Self::MachineUpdate => on(false, true, false),
        }
    }

    // Exhaustive match with no wildcard so adding a CommandId without a Linux parity state fails compilation.
    pub const fn linux_parity(self) -> LinuxParity {
        match self {
            Self::SplitVertical => LinuxParity::Shipped,
            Self::SplitHorizontal => LinuxParity::Shipped,
            Self::SplitBestFit => LinuxParity::Shipped,
            Self::NavLeft => LinuxParity::Shipped,
            Self::NavRight => LinuxParity::Shipped,
            Self::NavUp => LinuxParity::Shipped,
            Self::NavDown => LinuxParity::Shipped,
            Self::PrevPane => LinuxParity::Shipped,
            Self::NextPane => LinuxParity::Shipped,
            Self::ClosePane => LinuxParity::Shipped,
            Self::DockFloat => LinuxParity::Pending,
            Self::CloseTab => LinuxParity::Shipped,
            Self::CloseWindow => LinuxParity::Shipped,
            Self::NewTab => LinuxParity::Shipped,
            Self::NewWindow => LinuxParity::Pending,
            Self::SelectTab => LinuxParity::Shipped,
            Self::PrevTab => LinuxParity::Shipped,
            Self::NextTab => LinuxParity::Shipped,
            Self::MoveTabLeft => LinuxParity::Shipped,
            Self::MoveTabRight => LinuxParity::Shipped,
            Self::RenameTab => LinuxParity::Shipped,
            Self::ResizeLeft => LinuxParity::Shipped,
            Self::ResizeRight => LinuxParity::Shipped,
            Self::ResizeUp => LinuxParity::Shipped,
            Self::ResizeDown => LinuxParity::Shipped,
            Self::MovePaneLeft => LinuxParity::Shipped,
            Self::MovePaneRight => LinuxParity::Shipped,
            Self::MovePaneUp => LinuxParity::Shipped,
            Self::MovePaneDown => LinuxParity::Shipped,
            Self::FlipVertical => LinuxParity::Shipped,
            Self::FlipHorizontal => LinuxParity::Shipped,
            Self::EqualizePanes => LinuxParity::Shipped,
            Self::EqualizeAllPanes => LinuxParity::Shipped,
            Self::MovePaneTo => LinuxParity::Pending,
            Self::MoveTabTo => LinuxParity::Pending,
            Self::MovePaneToNewTab => LinuxParity::Pending,
            Self::MovePaneToBottomDrawer => LinuxParity::Pending,
            Self::MovePaneToRightDrawer => LinuxParity::Pending,
            Self::MovePaneToScratch => LinuxParity::Pending,
            Self::MovePaneToLayout => LinuxParity::Pending,
            Self::MovePaneToFloat => LinuxParity::Pending,
            Self::ToggleBottomDrawer => LinuxParity::Shipped,
            Self::ToggleRightDrawer => LinuxParity::Shipped,
            Self::ToggleFocusMode => LinuxParity::Shipped,
            Self::FillScreen => LinuxParity::Shipped,
            Self::ToggleSidebar => LinuxParity::Shipped,
            Self::FocusSidebar => LinuxParity::Shipped,
            Self::PeekSidebar => LinuxParity::Pending,
            Self::ToggleToolFloat => LinuxParity::Pending,
            Self::ToggleWorkspacePicker => LinuxParity::Shipped,
            Self::NewWorkspace => LinuxParity::Shipped,
            Self::CreateWorktree => LinuxParity::Pending,
            Self::RemoveWorktree => LinuxParity::Pending,
            Self::ToggleCommandPalette => LinuxParity::Shipped,
            Self::OpenSettings => LinuxParity::Pending,
            Self::ReloadConfig => LinuxParity::Shipped,
            Self::CheckForUpdates => LinuxParity::Pending,
            Self::ReportIssue => LinuxParity::Pending,
            Self::ClearPageHistory => LinuxParity::Pending,
            Self::EditAddress => LinuxParity::Pending,
            Self::NewToolFloat => LinuxParity::Pending,
            Self::IncreaseFontSize => LinuxParity::Pending,
            Self::DecreaseFontSize => LinuxParity::Pending,
            Self::ResetFontSize => LinuxParity::Pending,
            Self::ToggleScrollMode => LinuxParity::Pending,
            Self::ToggleSearch => LinuxParity::Pending,
            Self::ScrollToTop => LinuxParity::Pending,
            Self::ScrollToBottom => LinuxParity::Pending,
            Self::ScrollPageUp => LinuxParity::Pending,
            Self::ScrollPageDown => LinuxParity::Pending,
            Self::SearchNext => LinuxParity::Pending,
            Self::SearchPrevious => LinuxParity::Pending,
            Self::SearchSelection => LinuxParity::Pending,
            Self::ClearScreen => LinuxParity::Pending,
            Self::SelectAll => LinuxParity::Pending,
            Self::ScrollToSelection => LinuxParity::Pending,
            Self::WriteScreenFile => LinuxParity::Pending,
            Self::WriteScreenFileCopy => LinuxParity::Pending,
            Self::WriteScreenFileOpen => LinuxParity::Pending,
            Self::PasteSelection => LinuxParity::Pending,
            Self::JumpToPreviousPrompt => LinuxParity::Pending,
            Self::JumpToNextPrompt => LinuxParity::Pending,
            Self::DismissToast => LinuxParity::Pending,
            Self::DismissAllToasts => LinuxParity::Pending,
            Self::SelectMachine => LinuxParity::Shipped,
            Self::SelectWorkspace => LinuxParity::Shipped,
            Self::PrevWorkspace => LinuxParity::Shipped,
            Self::NextWorkspace => LinuxParity::Shipped,
            Self::PrevMachine => LinuxParity::Shipped,
            Self::NextMachine => LinuxParity::Shipped,
            Self::CloseWorkspace => LinuxParity::Shipped,
            Self::RenameWorkspace => LinuxParity::Shipped,
            Self::MoveWorkspaceUp => LinuxParity::Pending,
            Self::MoveWorkspaceDown => LinuxParity::Pending,
            Self::NextWaitingAgent => LinuxParity::Shipped,
            Self::ToggleAgentPicker => LinuxParity::Shipped,
            Self::KeepAwake => LinuxParity::Pending,
            Self::KeepAwakeOff => LinuxParity::Pending,
            Self::KeepAwakeUntilAgentsFinish => LinuxParity::Pending,
            Self::KeepAwakeForOneHour => LinuxParity::Pending,
            Self::KeepAwakeDisplay => LinuxParity::Pending,
            Self::NewPageTab => LinuxParity::Pending,
            Self::NewPageLeft => LinuxParity::Pending,
            Self::NewPageRight => LinuxParity::Pending,
            Self::NewPageUp => LinuxParity::Pending,
            Self::NewPageDown => LinuxParity::Pending,
            Self::OpenPage => LinuxParity::Pending,
            Self::EditToolFloat => LinuxParity::Pending,
            Self::SetFavorite => LinuxParity::Pending,
            Self::AddMachine => LinuxParity::Pending,
            Self::MachineReconnect => LinuxParity::Pending,
            Self::MachineLogIn => LinuxParity::Pending,
            Self::MachineUpdate => LinuxParity::Pending,
        }
    }

    /// The numbers an indexed command takes; nil for any other command.
    pub const fn numbers(self) -> Option<RangeInclusive<u8>> {
        match self {
            Self::SelectTab | Self::SelectWorkspace => Some(1..=9),
            Self::SelectMachine => Some(0..=9),
            _ => None,
        }
    }

    /// The token up to its `<n>` or `<id>`; nil for a command with no parameter.
    pub(crate) fn token_prefix(self) -> Option<&'static str> {
        let (prefix, _) = self.action_token().split_once('<')?;
        Some(prefix)
    }

    /// The command that takes no parameter and has this token or alias.
    pub(crate) fn from_plain_token(token: &str) -> Option<Self> {
        if let Some((_, command)) = ALIASES.iter().find(|(alias, _)| *alias == token) {
            return Some(*command);
        }
        Self::ALL
            .iter()
            .copied()
            .find(|command| command.action_token() == token && command.token_prefix().is_none())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashSet;

    #[test]
    fn every_command_is_listed_once_under_its_own_token() {
        let mut tokens = HashSet::new();
        let mut ids = HashSet::new();
        for &command in CommandId::ALL {
            assert!(ids.insert(command), "duplicate CommandId {command:?}");
            let token = command.action_token();
            assert!(tokens.insert(token), "duplicate action token {token}");
            let plain = command.token_prefix().is_none().then_some(command);
            assert_eq!(CommandId::from_plain_token(token), plain, "{token}");
        }
        for (alias, command) in ALIASES {
            assert!(tokens.insert(alias), "{alias} is a token and an alias");
            assert_eq!(CommandId::from_plain_token(alias), Some(*command));
        }
    }

    #[test]
    fn a_command_linux_never_gets_says_why() {
        for &command in CommandId::ALL {
            if let LinuxParity::Never { reason } = command.linux_parity() {
                assert!(!reason.trim().is_empty(), "{command:?}");
            }
        }
    }

    #[test]
    fn the_palette_is_the_only_place_for_a_command_zen_cannot_run() {
        for &command in CommandId::ALL {
            let surfaces = command.surfaces();
            assert!(
                surfaces.zen || (surfaces.palette && !surfaces.settings),
                "{command:?}"
            );
        }
    }
}
