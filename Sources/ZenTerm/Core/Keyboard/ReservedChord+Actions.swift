import Foundation

extension ReservedChord {
    nonisolated var actionToken: String {
        switch self {
        case .splitVertical: return "split_vertical"
        case .splitHorizontal: return "split_horizontal"
        case .splitBestFit: return "split_best_fit"
        case .navLeft: return "nav_left"
        case .navRight: return "nav_right"
        case .navUp: return "nav_up"
        case .navDown: return "nav_down"
        case .prevPane: return "prev_pane"
        case .nextPane: return "next_pane"
        case .closePane: return "close_pane"
        case .closeTab: return "close_tab"
        case .closeWindow: return "close_window"
        case .newTab: return "new_tab"
        case .newWindow: return "new_window"
        case .selectTab(let n): return "select_tab_\(n)"
        case .prevTab: return "prev_tab"
        case .nextTab: return "next_tab"
        case .dockFloat: return "dock_float"
        case .moveTabLeft: return "move_tab_left"
        case .moveTabRight: return "move_tab_right"
        case .renameTab: return "rename_tab"
        case .resizeLeft: return "resize_left"
        case .resizeRight: return "resize_right"
        case .resizeUp: return "resize_up"
        case .resizeDown: return "resize_down"
        case .rearrangePanes(let change): return change.actionToken
        case .movePaneTo: return "move_pane_to"
        case .moveTabTo: return "move_tab_to"
        case .movePaneToNewTab: return "move_pane_to_new_tab"
        case .movePaneToDrawer(.bottom): return "move_pane_to_bottom_drawer"
        case .movePaneToDrawer(.right): return "move_pane_to_right_drawer"
        case .movePaneToScratch: return "move_pane_to_scratch"
        case .movePaneToLayout: return "move_pane_to_layout"
        case .movePaneToFloat: return "move_pane_to_float"
        case .toggleBottomDrawer: return "toggle_bottom_drawer"
        case .toggleRightDrawer: return "toggle_right_drawer"
        case .toggleZoom: return "toggle_focus_mode"
        case .fillScreen: return "fill_screen"
        case .toggleSidebar: return "toggle_sidebar"
        case .focusSidebar: return "focus_sidebar"
        case .peekSidebar: return "peek_sidebar"
        case .toggleToolFloat(let id): return "toggle_float:\(id)"
        case .toggleRepoPicker: return "toggle_workspace_picker"
        case .newWorkspace: return "new_workspace"
        case .createWorktree: return "create_worktree"
        case .removeWorktree: return "remove_worktree"
        case .toggleCommandPalette: return "toggle_command_palette"
        case .openSettings: return "open_settings"
        case .reloadConfig: return "reload_config"
        case .keepAwake: return "keep_awake"
        case .turnOffKeepAwake: return "keep_awake_off"
        case .keepAwakeUntilAgentsFinish: return "keep_awake_until_agents_finish"
        case .keepAwakeForOneHour: return "keep_awake_for_1_hour"
        case .keepAwakeWithDisplay: return "keep_awake_display"
        case .checkForUpdates: return "check_for_updates"
        case .reportIssue: return "report_issue"
        case .clearPageHistory: return "clear_page_history"
        case .editAddress: return "edit_address"
        case .newTool: return "new_tool_float"
        case .increaseFontSize: return "increase_font_size"
        case .decreaseFontSize: return "decrease_font_size"
        case .resetFontSize: return "reset_font_size"
        case .toggleScrollMode: return "toggle_scroll_mode"
        case .toggleSearch: return "toggle_search"
        case .scrollToTop: return "scroll_to_top"
        case .scrollToBottom: return "scroll_to_bottom"
        case .scrollPageUp: return "scroll_page_up"
        case .scrollPageDown: return "scroll_page_down"
        case .findNext: return "search_next"
        case .findPrevious: return "search_previous"
        case .searchSelection: return "search_selection"
        case .clearScreen: return "clear_screen"
        case .selectAll: return "select_all"
        case .scrollToSelection: return "scroll_to_selection"
        case .writeScreenFile: return "write_screen_file"
        case .copyScreenFilePath: return "write_screen_file_copy"
        case .openScreenFile: return "write_screen_file_open"
        case .jumpToPreviousPrompt: return "jump_to_previous_prompt"
        case .jumpToNextPrompt: return "jump_to_next_prompt"
        case .pasteSelection: return "paste_selection"
        case .dismissToast: return "dismiss_toast"
        case .dismissAllToasts: return "dismiss_all_toasts"
        case .selectMachine(let n): return "select_machine_\(n)"
        case .selectWorkspace(let n): return "select_workspace_\(n)"
        case .prevWorkspace: return "prev_workspace"
        case .nextWorkspace: return "next_workspace"
        case .prevMachine: return "prev_machine"
        case .nextMachine: return "next_machine"
        case .closeWorkspace: return "close_workspace"
        case .renameWorkspace: return "rename_workspace"
        case .moveWorkspaceUp: return "move_workspace_up"
        case .moveWorkspaceDown: return "move_workspace_down"
        case .nextWaitingAgent: return "next_waiting_agent"
        case .toggleAgentPicker: return "toggle_agent_picker"
        case .newPage(let placement): return placement.actionToken
        }
    }

    var shouldRepeat: Bool {
        switch self {
        case .navLeft, .navRight, .navUp, .navDown: return true
        case .resizeLeft, .resizeRight, .resizeUp, .resizeDown: return true
        case .increaseFontSize, .decreaseFontSize: return true
        case .scrollPageUp, .scrollPageDown: return true
        case .jumpToPreviousPrompt, .jumpToNextPrompt: return true
        case .splitVertical, .splitHorizontal, .splitBestFit, .closePane, .closeTab, .closeWindow,
            .newTab, .newWindow, .selectTab,
            .prevTab, .nextTab, .moveTabLeft, .moveTabRight, .renameTab,
            .rearrangePanes, .movePaneTo, .moveTabTo, .movePaneToNewTab, .movePaneToDrawer, .movePaneToScratch,
            .movePaneToLayout, .movePaneToFloat,
            .toggleBottomDrawer, .toggleRightDrawer, .toggleZoom, .fillScreen,
            .toggleSidebar,
            .focusSidebar, .peekSidebar, .prevPane, .nextPane,
            .toggleToolFloat, .toggleRepoPicker, .newWorkspace, .createWorktree, .removeWorktree,
            .toggleCommandPalette,
            .openSettings,
            .reloadConfig, .checkForUpdates, .reportIssue, .newTool, .resetFontSize,
            .toggleScrollMode, .toggleSearch, .scrollToTop, .scrollToBottom,
            .findNext, .findPrevious, .searchSelection,
            .clearScreen, .selectAll, .scrollToSelection, .pasteSelection, .writeScreenFile,
            .copyScreenFilePath, .openScreenFile,
            .dismissToast, .dismissAllToasts,
            .selectMachine, .selectWorkspace, .prevWorkspace, .nextWorkspace, .prevMachine, .nextMachine,
            .closeWorkspace, .renameWorkspace,
            .moveWorkspaceUp, .moveWorkspaceDown, .nextWaitingAgent, .toggleAgentPicker, .keepAwake, .turnOffKeepAwake,
            .keepAwakeUntilAgentsFinish,
            .keepAwakeForOneHour, .keepAwakeWithDisplay, .newPage, .clearPageHistory, .editAddress,
            .dockFloat:
            return false
        }
    }

    // Runs over Scratch, on the pane in it.
    var movesShownScratch: Bool {
        switch self {
        case .movePaneToScratch, .movePaneToLayout, .movePaneToFloat: true
        default: false
        }
    }

    var opensPalette: Bool {
        switch self {
        case .toggleRepoPicker, .toggleCommandPalette, .toggleAgentPicker, .movePaneTo, .moveTabTo: return true
        default: return false
        }
    }

    var isEditableInSettings: Bool { surfaces.contains(.settings) }

    nonisolated init?(token: String) {
        switch token {
        case "split_vertical": self = .splitVertical
        case "split_horizontal": self = .splitHorizontal
        case "split_best_fit": self = .splitBestFit
        case "nav_left": self = .navLeft
        case "nav_right": self = .navRight
        case "nav_up": self = .navUp
        case "nav_down": self = .navDown
        case "prev_pane": self = .prevPane
        case "next_pane": self = .nextPane
        case "close_pane": self = .closePane
        case "close_tab": self = .closeTab
        case "close_window": self = .closeWindow
        case "new_tab": self = .newTab
        case "new_window": self = .newWindow
        case "prev_tab": self = .prevTab
        case "next_tab": self = .nextTab
        case "dock_float": self = .dockFloat
        case "move_tab_left": self = .moveTabLeft
        case "move_tab_right": self = .moveTabRight
        case "rename_tab": self = .renameTab
        case "resize_left": self = .resizeLeft
        case "resize_right": self = .resizeRight
        case "resize_up": self = .resizeUp
        case "resize_down": self = .resizeDown
        case "toggle_bottom_drawer": self = .toggleBottomDrawer
        case "toggle_right_drawer": self = .toggleRightDrawer
        case "toggle_focus_mode": self = .toggleZoom
        case "toggle_zoom": self = .toggleZoom
        case "fill_screen": self = .fillScreen
        case "toggle_sidebar": self = .toggleSidebar
        case "focus_sidebar": self = .focusSidebar
        case "peek_sidebar": self = .peekSidebar
        case "toggle_workspace_picker": self = .toggleRepoPicker
        case "toggle_repo_picker": self = .toggleRepoPicker
        case "new_workspace": self = .newWorkspace
        case "create_worktree": self = .createWorktree
        case "remove_worktree": self = .removeWorktree
        case "toggle_command_palette": self = .toggleCommandPalette
        case "open_settings": self = .openSettings
        case "reload_config": self = .reloadConfig
        case "check_for_updates": self = .checkForUpdates
        case "report_issue": self = .reportIssue
        case "clear_page_history": self = .clearPageHistory
        case "edit_address": self = .editAddress
        case "new_tool_float": self = .newTool
        case "increase_font_size": self = .increaseFontSize
        case "decrease_font_size": self = .decreaseFontSize
        case "reset_font_size": self = .resetFontSize
        case "toggle_scroll_mode": self = .toggleScrollMode
        case "toggle_search": self = .toggleSearch
        case "scroll_to_top": self = .scrollToTop
        case "scroll_to_bottom": self = .scrollToBottom
        case "scroll_page_up": self = .scrollPageUp
        case "scroll_page_down": self = .scrollPageDown
        case "search_next": self = .findNext
        case "search_previous": self = .findPrevious
        case "find_next": self = .findNext
        case "find_previous": self = .findPrevious
        case "search_selection": self = .searchSelection
        case "clear_screen": self = .clearScreen
        case "select_all": self = .selectAll
        case "scroll_to_selection": self = .scrollToSelection
        case "write_screen_file": self = .writeScreenFile
        case "write_screen_file_copy": self = .copyScreenFilePath
        case "write_screen_file_open": self = .openScreenFile
        case "jump_to_previous_prompt": self = .jumpToPreviousPrompt
        case "jump_to_next_prompt": self = .jumpToNextPrompt
        case "paste_selection": self = .pasteSelection
        case "dismiss_toast": self = .dismissToast
        case "dismiss_all_toasts": self = .dismissAllToasts
        case "start_search": self = .toggleSearch
        case "prev_workspace": self = .prevWorkspace
        case "next_workspace": self = .nextWorkspace
        case "prev_machine": self = .prevMachine
        case "next_machine": self = .nextMachine
        case "close_workspace": self = .closeWorkspace
        case "rename_workspace": self = .renameWorkspace
        case "move_workspace_up": self = .moveWorkspaceUp
        case "move_workspace_down": self = .moveWorkspaceDown
        case "next_waiting_agent": self = .nextWaitingAgent
        case "toggle_agent_picker": self = .toggleAgentPicker
        case "move_pane_to": self = .movePaneTo
        case "move_tab_to": self = .moveTabTo
        case "move_pane_to_new_tab": self = .movePaneToNewTab
        case "move_pane_to_bottom_drawer": self = .movePaneToDrawer(.bottom)
        case "move_pane_to_right_drawer": self = .movePaneToDrawer(.right)
        case "move_pane_to_scratch": self = .movePaneToScratch
        case "move_pane_to_layout": self = .movePaneToLayout
        case "move_pane_to_float": self = .movePaneToFloat
        case "keep_awake": self = .keepAwake
        case "keep_awake_off": self = .turnOffKeepAwake
        case "keep_awake_until_agents_finish": self = .keepAwakeUntilAgentsFinish
        case "keep_awake_for_1_hour": self = .keepAwakeForOneHour
        case "keep_awake_display": self = .keepAwakeWithDisplay
        default:
            if let placement = PagePlacement.allCases.first(where: { $0.actionToken == token }) {
                self = .newPage(placement)
            } else if let change = PaneRearrangement.allCases.first(where: { $0.actionToken == token }) {
                self = .rearrangePanes(change)
            } else if let rest = token.dropPrefixIfPresent("select_tab_"), let n = Int(rest), (1...9).contains(n) {
                self = .selectTab(n)
            } else if let rest = token.dropPrefixIfPresent("select_workspace_"), let n = Int(rest), (1...9).contains(n)
            {
                self = .selectWorkspace(n)
            } else if let rest = token.dropPrefixIfPresent("select_machine_"), let n = Int(rest), (0...9).contains(n) {
                self = .selectMachine(n)
            } else if let id = token.dropPrefixIfPresent("toggle_float:"), !id.isEmpty {
                self = .toggleToolFloat(id)
            } else {
                return nil
            }
        }
    }
}

extension String {
    nonisolated fileprivate func dropPrefixIfPresent(_ prefix: String) -> String? {
        hasPrefix(prefix) ? String(dropFirst(prefix.count)) : nil
    }
}
