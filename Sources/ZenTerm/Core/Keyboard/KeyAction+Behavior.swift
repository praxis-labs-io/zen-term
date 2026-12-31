import ZenTermCore

extension KeyAction {
    var shouldRepeat: Bool {
        switch self {
        case .selectTab, .selectWorkspace, .selectMachine, .toggleFloat, .copyToClipboard, .pasteFromClipboard:
            return false
        case .command(let command):
            switch command {
            case .navLeft, .navRight, .navUp, .navDown: return true
            case .resizeLeft, .resizeRight, .resizeUp, .resizeDown: return true
            case .increaseFontSize, .decreaseFontSize: return true
            case .scrollPageUp, .scrollPageDown: return true
            case .jumpToPreviousPrompt, .jumpToNextPrompt: return true
            case .splitVertical, .splitHorizontal, .splitBestFit, .closePane, .closeTab, .closeWindow,
                .newTab, .newWindow, .prevTab, .nextTab, .moveTabLeft, .moveTabRight, .renameTab,
                .movePaneLeft, .movePaneRight, .movePaneUp, .movePaneDown, .flipVertical, .flipHorizontal,
                .equalizePanes, .equalizeAllPanes, .movePaneTo, .moveTabTo, .movePaneToNewTab,
                .movePaneToBottomDrawer, .movePaneToRightDrawer, .movePaneToScratch, .movePaneToLayout,
                .movePaneToFloat, .toggleBottomDrawer, .toggleRightDrawer, .toggleFocusMode, .fillScreen,
                .toggleSidebar, .focusSidebar, .peekSidebar, .prevPane, .nextPane,
                .toggleWorkspacePicker, .newWorkspace, .createWorktree, .removeWorktree, .toggleCommandPalette,
                .openSettings, .reloadConfig, .checkForUpdates, .reportIssue, .newToolFloat, .resetFontSize,
                .toggleScrollMode, .toggleSearch, .scrollToTop, .scrollToBottom,
                .searchNext, .searchPrevious, .searchSelection,
                .clearScreen, .selectAll, .scrollToSelection, .pasteSelection, .writeScreenFile,
                .writeScreenFileCopy, .writeScreenFileOpen, .dismissToast, .dismissAllToasts,
                .prevWorkspace, .nextWorkspace, .prevMachine, .nextMachine, .closeWorkspace, .renameWorkspace,
                .moveWorkspaceUp, .moveWorkspaceDown, .nextWaitingAgent, .toggleAgentPicker,
                .keepAwake, .keepAwakeOff, .keepAwakeUntilAgentsFinish, .keepAwakeForOneHour, .keepAwakeDisplay,
                .newPageTab, .newPageLeft, .newPageRight, .newPageUp, .newPageDown, .clearPageHistory, .editAddress,
                .dockFloat,
                .selectTab, .selectWorkspace, .selectMachine, .toggleToolFloat, .openPage, .editToolFloat,
                .setFavorite, .addMachine, .machineReconnect, .machineLogIn, .machineUpdate:
                return false
            }
        }
    }

    // Runs over Scratch, on the pane in it.
    var movesShownScratch: Bool {
        switch self {
        case .command(.movePaneToScratch), .command(.movePaneToLayout), .command(.movePaneToFloat): true
        default: false
        }
    }

    var opensPalette: Bool {
        switch self {
        case .command(let command):
            switch command {
            case .toggleWorkspacePicker, .toggleCommandPalette, .toggleAgentPicker, .movePaneTo, .moveTabTo:
                return true
            default: return false
            }
        default: return false
        }
    }

    enum OverFloat { case closesFloat, refused, hidesFloat, runs, ignored }

    func overFloat(showingScratch: Bool) -> OverFloat {
        if showingScratch, movesShownScratch { return .runs }
        switch self {
        case .toggleFloat, .selectTab, .selectMachine, .selectWorkspace: return .runs
        case .copyToClipboard, .pasteFromClipboard: return .ignored
        case .command(let command):
            switch command {
            case .closePane: return .closesFloat
            case .navLeft, .navRight, .navUp, .navDown, .prevPane, .nextPane, .focusSidebar,
                .splitVertical, .splitHorizontal, .splitBestFit,
                .resizeLeft, .resizeRight, .resizeUp, .resizeDown,
                .movePaneLeft, .movePaneRight, .movePaneUp, .movePaneDown, .flipVertical, .flipHorizontal,
                .equalizePanes, .equalizeAllPanes,
                .toggleBottomDrawer, .toggleRightDrawer, .toggleFocusMode, .movePaneTo, .movePaneToNewTab,
                .movePaneToBottomDrawer, .movePaneToRightDrawer,
                .movePaneToScratch, .movePaneToLayout, .movePaneToFloat:
                return .refused
            case .toggleCommandPalette, .toggleWorkspacePicker, .toggleAgentPicker, .openSettings, .reportIssue,
                .newToolFloat, .renameTab, .renameWorkspace, .moveTabTo:
                return .hidesFloat
            case .newTab, .newWindow, .closeTab, .closeWindow, .prevTab, .nextTab,
                .moveTabLeft, .moveTabRight, .moveWorkspaceUp, .moveWorkspaceDown, .fillScreen, .toggleSidebar,
                .peekSidebar, .increaseFontSize, .decreaseFontSize, .resetFontSize, .selectAll,
                .toggleScrollMode, .toggleSearch, .searchSelection, .searchNext, .searchPrevious,
                .scrollToTop, .scrollToBottom, .scrollPageUp, .scrollPageDown, .scrollToSelection,
                .jumpToPreviousPrompt, .jumpToNextPrompt, .pasteSelection, .clearScreen,
                .writeScreenFile, .writeScreenFileCopy, .writeScreenFileOpen,
                .dismissToast, .dismissAllToasts,
                .prevWorkspace, .nextWorkspace, .prevMachine, .nextMachine, .closeWorkspace, .newWorkspace,
                .nextWaitingAgent, .newPageTab, .newPageLeft, .newPageRight, .newPageUp, .newPageDown, .dockFloat:
                return .runs
            case .editAddress, .clearPageHistory, .createWorktree, .removeWorktree, .reloadConfig, .checkForUpdates,
                .keepAwake, .keepAwakeOff, .keepAwakeUntilAgentsFinish, .keepAwakeForOneHour, .keepAwakeDisplay,
                .selectTab, .selectWorkspace, .selectMachine, .toggleToolFloat, .openPage, .editToolFloat,
                .setFavorite, .addMachine, .machineReconnect, .machineLogIn, .machineUpdate:
                return .ignored
            }
        }
    }
}

extension [KeyAction] {
    nonisolated static func commands(_ ids: CommandId...) -> Self { ids.map(KeyAction.command) }
}
