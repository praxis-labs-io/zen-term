/// Linux implementation status for a command in the shared parity registry.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum LinuxParityState {
    Shipped,
    Pending,
    Never,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LinuxParity {
    Shipped,
    Pending,
    Never { reason: &'static str },
}

#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CommandParityEntry {
    pub action_token: String,
    pub state: LinuxParityState,
    pub reason: Option<String>,
}

/// Every command exposed by ZenTerm's command catalog and keymap actions.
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
        Self::DockFloat,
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
        Self::ClearPageHistory,
        Self::EditAddress,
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
        Self::SelectAll,
        Self::ScrollToSelection,
        Self::WriteScreenFile,
        Self::WriteScreenFileCopy,
        Self::WriteScreenFileOpen,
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
            Self::FocusSidebar => LinuxParity::Pending,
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
            Self::SelectMachine => LinuxParity::Pending,
            Self::SelectWorkspace => LinuxParity::Shipped,
            Self::PrevWorkspace => LinuxParity::Shipped,
            Self::NextWorkspace => LinuxParity::Shipped,
            Self::PrevMachine => LinuxParity::Pending,
            Self::NextMachine => LinuxParity::Pending,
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

    /// Resolves any canonical action token, alias, or parameterized token (`select_tab_1`, `toggle_float:<id>`).
    pub fn from_action_token(token: &str) -> Option<Self> {
        match token {
            "split_vertical" => Some(Self::SplitVertical),
            "split_horizontal" => Some(Self::SplitHorizontal),
            "split_best_fit" => Some(Self::SplitBestFit),
            "nav_left" => Some(Self::NavLeft),
            "nav_right" => Some(Self::NavRight),
            "nav_up" => Some(Self::NavUp),
            "nav_down" => Some(Self::NavDown),
            "prev_pane" => Some(Self::PrevPane),
            "next_pane" => Some(Self::NextPane),
            "close_pane" => Some(Self::ClosePane),
            "dock_float" => Some(Self::DockFloat),
            "close_tab" => Some(Self::CloseTab),
            "close_window" => Some(Self::CloseWindow),
            "new_tab" => Some(Self::NewTab),
            "new_window" => Some(Self::NewWindow),
            "prev_tab" => Some(Self::PrevTab),
            "next_tab" => Some(Self::NextTab),
            "move_tab_left" => Some(Self::MoveTabLeft),
            "move_tab_right" => Some(Self::MoveTabRight),
            "rename_tab" => Some(Self::RenameTab),
            "resize_left" => Some(Self::ResizeLeft),
            "resize_right" => Some(Self::ResizeRight),
            "resize_up" => Some(Self::ResizeUp),
            "resize_down" => Some(Self::ResizeDown),
            "move_pane_left" => Some(Self::MovePaneLeft),
            "move_pane_right" => Some(Self::MovePaneRight),
            "move_pane_up" => Some(Self::MovePaneUp),
            "move_pane_down" => Some(Self::MovePaneDown),
            "flip_vertical" => Some(Self::FlipVertical),
            "flip_horizontal" => Some(Self::FlipHorizontal),
            "equalize_panes" => Some(Self::EqualizePanes),
            "equalize_all_panes" => Some(Self::EqualizeAllPanes),
            "move_pane_to" => Some(Self::MovePaneTo),
            "move_tab_to" => Some(Self::MoveTabTo),
            "move_pane_to_new_tab" => Some(Self::MovePaneToNewTab),
            "move_pane_to_bottom_drawer" => Some(Self::MovePaneToBottomDrawer),
            "move_pane_to_right_drawer" => Some(Self::MovePaneToRightDrawer),
            "move_pane_to_scratch" => Some(Self::MovePaneToScratch),
            "move_pane_to_layout" => Some(Self::MovePaneToLayout),
            "move_pane_to_float" => Some(Self::MovePaneToFloat),
            "toggle_bottom_drawer" => Some(Self::ToggleBottomDrawer),
            "toggle_right_drawer" => Some(Self::ToggleRightDrawer),
            "toggle_focus_mode" | "toggle_zoom" => Some(Self::ToggleFocusMode),
            "fill_screen" => Some(Self::FillScreen),
            "toggle_sidebar" => Some(Self::ToggleSidebar),
            "focus_sidebar" => Some(Self::FocusSidebar),
            "peek_sidebar" => Some(Self::PeekSidebar),
            "toggle_workspace_picker" | "toggle_repo_picker" => Some(Self::ToggleWorkspacePicker),
            "new_workspace" => Some(Self::NewWorkspace),
            "create_worktree" => Some(Self::CreateWorktree),
            "remove_worktree" => Some(Self::RemoveWorktree),
            "toggle_command_palette" => Some(Self::ToggleCommandPalette),
            "open_settings" => Some(Self::OpenSettings),
            "reload_config" => Some(Self::ReloadConfig),
            "check_for_updates" => Some(Self::CheckForUpdates),
            "report_issue" => Some(Self::ReportIssue),
            "clear_page_history" => Some(Self::ClearPageHistory),
            "edit_address" => Some(Self::EditAddress),
            "new_tool_float" => Some(Self::NewToolFloat),
            "increase_font_size" => Some(Self::IncreaseFontSize),
            "decrease_font_size" => Some(Self::DecreaseFontSize),
            "reset_font_size" => Some(Self::ResetFontSize),
            "toggle_scroll_mode" => Some(Self::ToggleScrollMode),
            "toggle_search" | "start_search" => Some(Self::ToggleSearch),
            "scroll_to_top" => Some(Self::ScrollToTop),
            "scroll_to_bottom" => Some(Self::ScrollToBottom),
            "scroll_page_up" => Some(Self::ScrollPageUp),
            "scroll_page_down" => Some(Self::ScrollPageDown),
            "search_next" | "find_next" => Some(Self::SearchNext),
            "search_previous" | "find_previous" => Some(Self::SearchPrevious),
            "search_selection" => Some(Self::SearchSelection),
            "clear_screen" => Some(Self::ClearScreen),
            "select_all" => Some(Self::SelectAll),
            "scroll_to_selection" => Some(Self::ScrollToSelection),
            "write_screen_file" => Some(Self::WriteScreenFile),
            "write_screen_file_copy" => Some(Self::WriteScreenFileCopy),
            "write_screen_file_open" => Some(Self::WriteScreenFileOpen),
            "paste_selection" => Some(Self::PasteSelection),
            "jump_to_previous_prompt" => Some(Self::JumpToPreviousPrompt),
            "jump_to_next_prompt" => Some(Self::JumpToNextPrompt),
            "dismiss_toast" => Some(Self::DismissToast),
            "dismiss_all_toasts" => Some(Self::DismissAllToasts),
            "prev_workspace" => Some(Self::PrevWorkspace),
            "next_workspace" => Some(Self::NextWorkspace),
            "prev_machine" => Some(Self::PrevMachine),
            "next_machine" => Some(Self::NextMachine),
            "close_workspace" => Some(Self::CloseWorkspace),
            "rename_workspace" => Some(Self::RenameWorkspace),
            "move_workspace_up" => Some(Self::MoveWorkspaceUp),
            "move_workspace_down" => Some(Self::MoveWorkspaceDown),
            "next_waiting_agent" => Some(Self::NextWaitingAgent),
            "toggle_agent_picker" => Some(Self::ToggleAgentPicker),
            "keep_awake" => Some(Self::KeepAwake),
            "keep_awake_off" => Some(Self::KeepAwakeOff),
            "keep_awake_until_agents_finish" => Some(Self::KeepAwakeUntilAgentsFinish),
            "keep_awake_for_1_hour" => Some(Self::KeepAwakeForOneHour),
            "keep_awake_display" => Some(Self::KeepAwakeDisplay),
            "new_page_tab" => Some(Self::NewPageTab),
            "new_page_left" => Some(Self::NewPageLeft),
            "new_page_right" => Some(Self::NewPageRight),
            "new_page_up" => Some(Self::NewPageUp),
            "new_page_down" => Some(Self::NewPageDown),
            "open_page" => Some(Self::OpenPage),
            "edit_tool_float" => Some(Self::EditToolFloat),
            "set_favorite" => Some(Self::SetFavorite),
            "add_machine" => Some(Self::AddMachine),
            "machine_reconnect" => Some(Self::MachineReconnect),
            "machine_log_in" => Some(Self::MachineLogIn),
            "machine_update" => Some(Self::MachineUpdate),
            _ => {
                if let Some(rest) = token.strip_prefix("select_tab_")
                    && let Ok(n) = rest.parse::<u8>()
                    && (1..=9).contains(&n)
                {
                    return Some(Self::SelectTab);
                }
                if let Some(rest) = token.strip_prefix("select_workspace_")
                    && let Ok(n) = rest.parse::<u8>()
                    && (1..=9).contains(&n)
                {
                    return Some(Self::SelectWorkspace);
                }
                if let Some(rest) = token.strip_prefix("select_machine_")
                    && let Ok(n) = rest.parse::<u8>()
                    && n <= 9
                {
                    return Some(Self::SelectMachine);
                }
                if let Some(id) = token.strip_prefix("toggle_float:")
                    && !id.is_empty()
                {
                    return Some(Self::ToggleToolFloat);
                }
                None
            }
        }
    }

    pub fn parity_entry(self) -> CommandParityEntry {
        let (state, reason) = match self.linux_parity() {
            LinuxParity::Shipped => (LinuxParityState::Shipped, None),
            LinuxParity::Pending => (LinuxParityState::Pending, None),
            LinuxParity::Never { reason } => (LinuxParityState::Never, Some(reason.to_string())),
        };
        CommandParityEntry {
            action_token: self.action_token().to_string(),
            state,
            reason,
        }
    }
}

/// Returns every entry in the shared command parity registry.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn command_parity_registry() -> Vec<CommandParityEntry> {
    CommandId::ALL
        .iter()
        .map(|command| command.parity_entry())
        .collect()
}

/// Looks up the parity entry for an action token, alias, or parameterized token.
#[cfg_attr(feature = "ffi", uniffi::export)]
pub fn command_parity_for_token(token: String) -> Option<CommandParityEntry> {
    CommandId::from_action_token(&token).map(CommandId::parity_entry)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashSet;

    #[test]
    fn registry_contains_unique_tokens_and_valid_never_reasons() {
        let mut tokens = HashSet::new();
        let mut ids = HashSet::new();
        for &command in CommandId::ALL {
            assert!(ids.insert(command), "duplicate CommandId {command:?}");
            let token = command.action_token();
            assert!(tokens.insert(token), "duplicate action token {token}");
            if let LinuxParity::Never { reason } = command.linux_parity() {
                assert!(
                    !reason.trim().is_empty(),
                    "Never parity needs a reason for {token}"
                );
            }
            if !token.contains('<') {
                assert_eq!(CommandId::from_action_token(token), Some(command));
            }
        }
        assert_eq!(command_parity_registry().len(), CommandId::ALL.len());
    }

    #[test]
    fn parameterized_and_aliased_tokens_resolve() {
        assert_eq!(
            CommandId::from_action_token("select_tab_1"),
            Some(CommandId::SelectTab)
        );
        assert_eq!(
            CommandId::from_action_token("select_tab_9"),
            Some(CommandId::SelectTab)
        );
        assert_eq!(CommandId::from_action_token("select_tab_0"), None);
        assert_eq!(
            CommandId::from_action_token("select_workspace_5"),
            Some(CommandId::SelectWorkspace)
        );
        assert_eq!(
            CommandId::from_action_token("select_machine_0"),
            Some(CommandId::SelectMachine)
        );
        assert_eq!(
            CommandId::from_action_token("select_machine_9"),
            Some(CommandId::SelectMachine)
        );
        assert_eq!(
            CommandId::from_action_token("toggle_float:lazygit"),
            Some(CommandId::ToggleToolFloat)
        );
        assert_eq!(CommandId::from_action_token("toggle_float:"), None);
        assert_eq!(
            CommandId::from_action_token("toggle_zoom"),
            Some(CommandId::ToggleFocusMode)
        );
        assert_eq!(
            CommandId::from_action_token("toggle_repo_picker"),
            Some(CommandId::ToggleWorkspacePicker)
        );
        assert_eq!(
            CommandId::from_action_token("find_next"),
            Some(CommandId::SearchNext)
        );
        assert_eq!(
            CommandId::from_action_token("find_previous"),
            Some(CommandId::SearchPrevious)
        );
        assert_eq!(
            CommandId::from_action_token("start_search"),
            Some(CommandId::ToggleSearch)
        );
        assert_eq!(
            command_parity_for_token("split_vertical".to_string())
                .unwrap()
                .action_token,
            "split_vertical"
        );
        assert_eq!(command_parity_for_token("unknown_action".to_string()), None);
    }
}
