extension ReservedChord {
    // Commands that need no tab or workspace. Any other would do nothing on a machine with neither.
    var worksOnEmptyMachine: Bool {
        switch self {
        case .newTab, .newWorkspace, .newWindow, .closeWindow, .selectMachine, .prevMachine, .nextMachine,
            .selectWorkspace, .prevWorkspace, .nextWorkspace, .navLeft, .navRight, .toggleCommandPalette,
            .toggleRepoPicker,
            .toggleAgentPicker, .openSettings, .reportIssue, .newTool, .clearPageHistory,
            .nextWaitingAgent, .toggleSidebar, .focusSidebar, .peekSidebar, .fillScreen, .dismissToast,
            .dismissAllToasts, .reloadConfig, .checkForUpdates,
            .increaseFontSize, .decreaseFontSize, .resetFontSize, .keepAwake, .turnOffKeepAwake,
            .keepAwakeUntilAgentsFinish, .keepAwakeForOneHour, .keepAwakeWithDisplay:
            return true
        default:
            return false
        }
    }

    // Commands on the terminal of a window float, which can show over an empty machine.
    func acts(onShownFloat id: String?) -> Bool {
        switch self {
        case .toggleToolFloat(let tool): return tool == id
        case .closePane, .toggleScrollMode, .toggleSearch, .searchSelection, .findNext, .findPrevious, .scrollToTop,
            .scrollToBottom, .scrollPageUp, .scrollPageDown, .scrollToSelection, .jumpToPreviousPrompt,
            .jumpToNextPrompt, .selectAll, .pasteSelection, .clearScreen, .writeScreenFile, .copyScreenFilePath,
            .openScreenFile:
            return true
        default: return false
        }
    }
}
