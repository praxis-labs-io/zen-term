macro_rules! counted {
    ($(#[$attr:meta])* pub enum $name:ident { $($(#[$doc:meta])* $variant:ident $(($inner:ty))?,)+ }) => {
        $(#[$attr])*
        pub enum $name { $($(#[$doc])* $variant $(($inner))?,)+ }

        impl $name {
            const COUNT: usize = [$(stringify!($variant)),+].len();
        }
    };
}

/// Whether the Linux app has a command.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LinuxParity {
    Shipped,
    Pending(LinuxPlan),
    Never { reason: &'static str },
}

/// The plan for a pending command: a row in `apps/linux/docs/pending-commands.md`, or `Undecided` for one with no plan.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LinuxPlan {
    PaneMoves,
    FloatDocking,
    ToolFloatRules,
    WorkspaceOrder,
    MachineStates,
    PaletteCommandList,
    Release,
    KeepAwake,
    Undecided,
}

/// Where a person or an agent reaches a command: a row in Settings, a row in the command palette, `zen action`.
#[cfg_attr(feature = "ffi", derive(uniffi::Record))]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct CommandSurfaces {
    pub settings: bool,
    pub palette: bool,
    pub zen: bool,
}

counted! {
/// A command with no parameter, which a chord, `zen action` and most lists can name.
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
}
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
    /// The name a `keybind` line and `zen action` spell it with.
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
        }
    }

    /// Where the command appears.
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
            Self::DockFloat => LinuxParity::Pending(LinuxPlan::FloatDocking),
            Self::CloseTab => LinuxParity::Shipped,
            Self::CloseWindow => LinuxParity::Shipped,
            Self::NewTab => LinuxParity::Shipped,
            Self::NewWindow => LinuxParity::Pending(LinuxPlan::Undecided),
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
            Self::MovePaneTo => LinuxParity::Pending(LinuxPlan::PaneMoves),
            Self::MoveTabTo => LinuxParity::Pending(LinuxPlan::PaneMoves),
            Self::MovePaneToNewTab => LinuxParity::Pending(LinuxPlan::PaneMoves),
            Self::MovePaneToBottomDrawer => LinuxParity::Pending(LinuxPlan::PaneMoves),
            Self::MovePaneToRightDrawer => LinuxParity::Pending(LinuxPlan::PaneMoves),
            Self::MovePaneToScratch => LinuxParity::Pending(LinuxPlan::PaneMoves),
            Self::MovePaneToLayout => LinuxParity::Pending(LinuxPlan::PaneMoves),
            Self::MovePaneToFloat => LinuxParity::Pending(LinuxPlan::FloatDocking),
            Self::ToggleBottomDrawer => LinuxParity::Shipped,
            Self::ToggleRightDrawer => LinuxParity::Shipped,
            Self::ToggleFocusMode => LinuxParity::Shipped,
            Self::FillScreen => LinuxParity::Shipped,
            Self::ToggleSidebar => LinuxParity::Shipped,
            Self::FocusSidebar => LinuxParity::Shipped,
            Self::PeekSidebar => LinuxParity::Pending(LinuxPlan::Undecided),
            Self::ToggleWorkspacePicker => LinuxParity::Shipped,
            Self::NewWorkspace => LinuxParity::Shipped,
            Self::CreateWorktree => LinuxParity::Pending(LinuxPlan::Undecided),
            Self::RemoveWorktree => LinuxParity::Pending(LinuxPlan::Undecided),
            Self::ToggleCommandPalette => LinuxParity::Shipped,
            Self::OpenSettings => LinuxParity::Pending(LinuxPlan::Undecided),
            Self::ReloadConfig => LinuxParity::Shipped,
            Self::CheckForUpdates => LinuxParity::Pending(LinuxPlan::Release),
            Self::ReportIssue => LinuxParity::Pending(LinuxPlan::Undecided),
            Self::ClearPageHistory => LinuxParity::Pending(LinuxPlan::Undecided),
            Self::EditAddress => LinuxParity::Shipped,
            Self::NewToolFloat => LinuxParity::Pending(LinuxPlan::ToolFloatRules),
            Self::IncreaseFontSize => LinuxParity::Pending(LinuxPlan::Undecided),
            Self::DecreaseFontSize => LinuxParity::Pending(LinuxPlan::Undecided),
            Self::ResetFontSize => LinuxParity::Pending(LinuxPlan::Undecided),
            Self::ToggleScrollMode => LinuxParity::Pending(LinuxPlan::Undecided),
            Self::ToggleSearch => LinuxParity::Pending(LinuxPlan::Undecided),
            Self::ScrollToTop => LinuxParity::Pending(LinuxPlan::Undecided),
            Self::ScrollToBottom => LinuxParity::Pending(LinuxPlan::Undecided),
            Self::ScrollPageUp => LinuxParity::Pending(LinuxPlan::Undecided),
            Self::ScrollPageDown => LinuxParity::Pending(LinuxPlan::Undecided),
            Self::SearchNext => LinuxParity::Pending(LinuxPlan::Undecided),
            Self::SearchPrevious => LinuxParity::Pending(LinuxPlan::Undecided),
            Self::SearchSelection => LinuxParity::Pending(LinuxPlan::Undecided),
            Self::ClearScreen => LinuxParity::Pending(LinuxPlan::Undecided),
            Self::SelectAll => LinuxParity::Pending(LinuxPlan::Undecided),
            Self::ScrollToSelection => LinuxParity::Pending(LinuxPlan::Undecided),
            Self::WriteScreenFile => LinuxParity::Pending(LinuxPlan::Undecided),
            Self::WriteScreenFileCopy => LinuxParity::Pending(LinuxPlan::Undecided),
            Self::WriteScreenFileOpen => LinuxParity::Pending(LinuxPlan::Undecided),
            Self::PasteSelection => LinuxParity::Pending(LinuxPlan::Undecided),
            Self::JumpToPreviousPrompt => LinuxParity::Pending(LinuxPlan::Undecided),
            Self::JumpToNextPrompt => LinuxParity::Pending(LinuxPlan::Undecided),
            Self::DismissToast => LinuxParity::Pending(LinuxPlan::Undecided),
            Self::DismissAllToasts => LinuxParity::Pending(LinuxPlan::Undecided),
            Self::PrevWorkspace => LinuxParity::Shipped,
            Self::NextWorkspace => LinuxParity::Shipped,
            Self::PrevMachine => LinuxParity::Shipped,
            Self::NextMachine => LinuxParity::Shipped,
            Self::CloseWorkspace => LinuxParity::Shipped,
            Self::RenameWorkspace => LinuxParity::Shipped,
            Self::MoveWorkspaceUp => LinuxParity::Pending(LinuxPlan::WorkspaceOrder),
            Self::MoveWorkspaceDown => LinuxParity::Pending(LinuxPlan::WorkspaceOrder),
            Self::NextWaitingAgent => LinuxParity::Shipped,
            Self::ToggleAgentPicker => LinuxParity::Shipped,
            Self::KeepAwake => LinuxParity::Pending(LinuxPlan::KeepAwake),
            Self::KeepAwakeOff => LinuxParity::Pending(LinuxPlan::KeepAwake),
            Self::KeepAwakeUntilAgentsFinish => LinuxParity::Pending(LinuxPlan::KeepAwake),
            Self::KeepAwakeForOneHour => LinuxParity::Pending(LinuxPlan::KeepAwake),
            Self::KeepAwakeDisplay => LinuxParity::Pending(LinuxPlan::KeepAwake),
            Self::NewPageTab => LinuxParity::Shipped,
            Self::NewPageLeft => LinuxParity::Shipped,
            Self::NewPageRight => LinuxParity::Shipped,
            Self::NewPageUp => LinuxParity::Shipped,
            Self::NewPageDown => LinuxParity::Shipped,
        }
    }

    /// Reads a token or an alias.
    pub(crate) fn from_token(token: &str) -> Option<Self> {
        if let Some((_, command)) = ALIASES.iter().find(|(alias, _)| *alias == token) {
            return Some(*command);
        }
        RegistryCommand::ALL.iter().find_map(|entry| match entry {
            RegistryCommand::Plain(command) if command.action_token() == token => Some(*command),
            _ => None,
        })
    }
}

counted! {
/// A command only a palette row runs, so no `KeyAction` holds it.
#[cfg_attr(feature = "ffi", derive(uniffi::Enum))]
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum PaletteOnlyCommand {
    OpenPage,
    EditToolFloat,
    SetFavorite,
    AddMachine,
    MachineReconnect,
    MachineLogIn,
    MachineUpdate,
}
}

#[cfg_attr(feature = "ffi", uniffi::export)]
impl PaletteOnlyCommand {
    /// The registry's name for it, which no `keybind` line or `zen action` reads.
    pub fn token(self) -> String {
        self.action_token().to_string()
    }
}

impl PaletteOnlyCommand {
    pub const fn action_token(self) -> &'static str {
        match self {
            Self::OpenPage => "open_page",
            Self::EditToolFloat => "edit_tool_float",
            Self::SetFavorite => "set_favorite",
            Self::AddMachine => "add_machine",
            Self::MachineReconnect => "machine_reconnect",
            Self::MachineLogIn => "machine_log_in",
            Self::MachineUpdate => "machine_update",
        }
    }

    pub const fn linux_parity(self) -> LinuxParity {
        match self {
            Self::OpenPage => LinuxParity::Pending(LinuxPlan::Undecided),
            Self::EditToolFloat => LinuxParity::Pending(LinuxPlan::ToolFloatRules),
            Self::SetFavorite => LinuxParity::Pending(LinuxPlan::PaletteCommandList),
            Self::AddMachine => LinuxParity::Pending(LinuxPlan::MachineStates),
            Self::MachineReconnect => LinuxParity::Pending(LinuxPlan::MachineStates),
            Self::MachineLogIn => LinuxParity::Pending(LinuxPlan::MachineStates),
            Self::MachineUpdate => LinuxParity::Pending(LinuxPlan::MachineStates),
        }
    }
}

counted! {
/// An entry in the registry of every command, whose Linux state each one gives.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum RegistryCommand {
    Plain(CommandId),
    SelectTab,
    SelectWorkspace,
    SelectMachine,
    ToggleToolFloat,
    PaletteOnly(PaletteOnlyCommand),
}
}

impl RegistryCommand {
    /// Every entry once, in the order lists show them.
    pub const ALL: &'static [RegistryCommand] = &[
        Self::Plain(CommandId::SplitVertical),
        Self::Plain(CommandId::SplitHorizontal),
        Self::Plain(CommandId::SplitBestFit),
        Self::Plain(CommandId::NavLeft),
        Self::Plain(CommandId::NavRight),
        Self::Plain(CommandId::NavUp),
        Self::Plain(CommandId::NavDown),
        Self::Plain(CommandId::PrevPane),
        Self::Plain(CommandId::NextPane),
        Self::Plain(CommandId::ClosePane),
        Self::Plain(CommandId::CloseTab),
        Self::Plain(CommandId::CloseWindow),
        Self::Plain(CommandId::NewTab),
        Self::Plain(CommandId::NewWindow),
        Self::SelectTab,
        Self::Plain(CommandId::PrevTab),
        Self::Plain(CommandId::NextTab),
        Self::Plain(CommandId::MoveTabLeft),
        Self::Plain(CommandId::MoveTabRight),
        Self::Plain(CommandId::RenameTab),
        Self::Plain(CommandId::ResizeLeft),
        Self::Plain(CommandId::ResizeRight),
        Self::Plain(CommandId::ResizeUp),
        Self::Plain(CommandId::ResizeDown),
        Self::Plain(CommandId::MovePaneLeft),
        Self::Plain(CommandId::MovePaneRight),
        Self::Plain(CommandId::MovePaneUp),
        Self::Plain(CommandId::MovePaneDown),
        Self::Plain(CommandId::FlipVertical),
        Self::Plain(CommandId::FlipHorizontal),
        Self::Plain(CommandId::EqualizePanes),
        Self::Plain(CommandId::EqualizeAllPanes),
        Self::Plain(CommandId::MovePaneTo),
        Self::Plain(CommandId::MoveTabTo),
        Self::Plain(CommandId::MovePaneToNewTab),
        Self::Plain(CommandId::MovePaneToBottomDrawer),
        Self::Plain(CommandId::MovePaneToRightDrawer),
        Self::Plain(CommandId::MovePaneToScratch),
        Self::Plain(CommandId::MovePaneToLayout),
        Self::Plain(CommandId::MovePaneToFloat),
        Self::Plain(CommandId::ToggleBottomDrawer),
        Self::Plain(CommandId::ToggleRightDrawer),
        Self::Plain(CommandId::ToggleFocusMode),
        Self::Plain(CommandId::FillScreen),
        Self::Plain(CommandId::ToggleSidebar),
        Self::Plain(CommandId::FocusSidebar),
        Self::Plain(CommandId::PeekSidebar),
        Self::ToggleToolFloat,
        Self::Plain(CommandId::ToggleWorkspacePicker),
        Self::Plain(CommandId::NewWorkspace),
        Self::Plain(CommandId::CreateWorktree),
        Self::Plain(CommandId::RemoveWorktree),
        Self::Plain(CommandId::ToggleCommandPalette),
        Self::Plain(CommandId::OpenSettings),
        Self::Plain(CommandId::ReloadConfig),
        Self::Plain(CommandId::CheckForUpdates),
        Self::Plain(CommandId::ReportIssue),
        Self::Plain(CommandId::NewToolFloat),
        Self::Plain(CommandId::IncreaseFontSize),
        Self::Plain(CommandId::DecreaseFontSize),
        Self::Plain(CommandId::ResetFontSize),
        Self::Plain(CommandId::ToggleScrollMode),
        Self::Plain(CommandId::ToggleSearch),
        Self::Plain(CommandId::ScrollToTop),
        Self::Plain(CommandId::ScrollToBottom),
        Self::Plain(CommandId::ScrollPageUp),
        Self::Plain(CommandId::ScrollPageDown),
        Self::Plain(CommandId::SearchNext),
        Self::Plain(CommandId::SearchPrevious),
        Self::Plain(CommandId::SearchSelection),
        Self::Plain(CommandId::ClearScreen),
        Self::Plain(CommandId::ScrollToSelection),
        Self::Plain(CommandId::WriteScreenFile),
        Self::Plain(CommandId::WriteScreenFileCopy),
        Self::Plain(CommandId::WriteScreenFileOpen),
        Self::Plain(CommandId::SelectAll),
        Self::Plain(CommandId::PasteSelection),
        Self::Plain(CommandId::JumpToPreviousPrompt),
        Self::Plain(CommandId::JumpToNextPrompt),
        Self::Plain(CommandId::DismissToast),
        Self::Plain(CommandId::DismissAllToasts),
        Self::SelectMachine,
        Self::SelectWorkspace,
        Self::Plain(CommandId::PrevWorkspace),
        Self::Plain(CommandId::NextWorkspace),
        Self::Plain(CommandId::PrevMachine),
        Self::Plain(CommandId::NextMachine),
        Self::Plain(CommandId::CloseWorkspace),
        Self::Plain(CommandId::RenameWorkspace),
        Self::Plain(CommandId::MoveWorkspaceUp),
        Self::Plain(CommandId::MoveWorkspaceDown),
        Self::Plain(CommandId::NextWaitingAgent),
        Self::Plain(CommandId::ToggleAgentPicker),
        Self::Plain(CommandId::KeepAwake),
        Self::Plain(CommandId::KeepAwakeOff),
        Self::Plain(CommandId::KeepAwakeUntilAgentsFinish),
        Self::Plain(CommandId::KeepAwakeForOneHour),
        Self::Plain(CommandId::KeepAwakeDisplay),
        Self::Plain(CommandId::NewPageTab),
        Self::Plain(CommandId::NewPageLeft),
        Self::Plain(CommandId::NewPageRight),
        Self::Plain(CommandId::NewPageUp),
        Self::Plain(CommandId::NewPageDown),
        Self::Plain(CommandId::ClearPageHistory),
        Self::Plain(CommandId::EditAddress),
        Self::Plain(CommandId::DockFloat),
        Self::PaletteOnly(PaletteOnlyCommand::OpenPage),
        Self::PaletteOnly(PaletteOnlyCommand::EditToolFloat),
        Self::PaletteOnly(PaletteOnlyCommand::SetFavorite),
        Self::PaletteOnly(PaletteOnlyCommand::AddMachine),
        Self::PaletteOnly(PaletteOnlyCommand::MachineReconnect),
        Self::PaletteOnly(PaletteOnlyCommand::MachineLogIn),
        Self::PaletteOnly(PaletteOnlyCommand::MachineUpdate),
    ];

    /// The token, with `<n>` or `<id>` where the command takes a parameter.
    pub const fn action_token(self) -> &'static str {
        match self {
            Self::Plain(command) => command.action_token(),
            Self::SelectTab => "select_tab_<n>",
            Self::SelectWorkspace => "select_workspace_<n>",
            Self::SelectMachine => "select_machine_<n>",
            Self::ToggleToolFloat => "toggle_float:<id>",
            Self::PaletteOnly(command) => command.action_token(),
        }
    }

    pub const fn linux_parity(self) -> LinuxParity {
        match self {
            Self::Plain(command) => command.linux_parity(),
            Self::SelectTab => LinuxParity::Shipped,
            Self::SelectWorkspace => LinuxParity::Shipped,
            Self::SelectMachine => LinuxParity::Shipped,
            Self::ToggleToolFloat => LinuxParity::Pending(LinuxPlan::ToolFloatRules),
            Self::PaletteOnly(command) => command.linux_parity(),
        }
    }

    /// The token up to its `<n>` or `<id>`; nil for a command with no parameter.
    pub(crate) fn token_prefix(self) -> Option<&'static str> {
        let (prefix, _) = self.action_token().split_once('<')?;
        Some(prefix)
    }
}

// Each entry and each `CommandId` or `PaletteOnlyCommand` has a slot, and the build fails while `ALL` leaves one empty.
const _: () = {
    const PARAMETERIZED: usize = RegistryCommand::COUNT - 2;
    let mut listed = [false; PARAMETERIZED + CommandId::COUNT + PaletteOnlyCommand::COUNT];
    let mut at = 0;
    while at < RegistryCommand::ALL.len() {
        listed[match RegistryCommand::ALL[at] {
            RegistryCommand::SelectTab => 0,
            RegistryCommand::SelectWorkspace => 1,
            RegistryCommand::SelectMachine => 2,
            RegistryCommand::ToggleToolFloat => 3,
            RegistryCommand::Plain(command) => PARAMETERIZED + command as usize,
            RegistryCommand::PaletteOnly(command) => {
                PARAMETERIZED + CommandId::COUNT + command as usize
            }
        }] = true;
        at += 1;
    }
    let mut slot = 0;
    while slot < listed.len() {
        assert!(listed[slot], "RegistryCommand::ALL is missing a command");
        slot += 1;
    }
};

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashSet;

    #[test]
    fn every_command_is_listed_once_under_its_own_token() {
        let mut tokens = HashSet::new();
        let mut entries = HashSet::new();
        for &entry in RegistryCommand::ALL {
            assert!(entries.insert(entry), "duplicate entry {entry:?}");
            let token = entry.action_token();
            assert!(tokens.insert(token), "duplicate action token {token}");
            let plain = match entry {
                RegistryCommand::Plain(command) => Some(command),
                _ => None,
            };
            assert_eq!(CommandId::from_token(token), plain, "{token}");
        }
        for (alias, command) in ALIASES {
            assert!(tokens.insert(alias), "{alias} is a token and an alias");
            assert_eq!(CommandId::from_token(alias), Some(*command));
        }
    }

    #[test]
    fn a_command_linux_never_gets_says_why() {
        for entry in RegistryCommand::ALL {
            if let LinuxParity::Never { reason } = entry.linux_parity() {
                assert!(!reason.trim().is_empty(), "{entry:?}");
            }
        }
    }

    #[test]
    fn the_commands_linux_lacks_only_go_down() {
        let holds = |state: &str, limit: usize, is_in: fn(LinuxParity) -> bool| {
            let count = RegistryCommand::ALL
                .iter()
                .filter(|entry| is_in(entry.linux_parity()))
                .count();
            assert_eq!(
                count, limit,
                "{state} commands only go down. apps/linux/docs/pending-commands.md says what a new one needs. When one ships, lower the limit here and the count there."
            );
        };
        holds("pending", 56, |parity| {
            matches!(parity, LinuxParity::Pending(_))
        });
        holds("undecided", 31, |parity| {
            parity == LinuxParity::Pending(LinuxPlan::Undecided)
        });
        holds("never", 0, |parity| {
            matches!(parity, LinuxParity::Never { .. })
        });
    }
}
