import ZenTermCore

extension KeyAction {
    // Commands that need no tab or workspace. Any other would do nothing on a machine with neither.
    var worksOnEmptyMachine: Bool {
        switch self {
        case .selectMachine, .selectWorkspace: return true
        case .command(let command):
            switch command {
            case .newTab, .newWorkspace, .newWindow, .closeWindow, .prevMachine, .nextMachine,
                .prevWorkspace, .nextWorkspace, .navLeft, .navRight, .toggleCommandPalette,
                .toggleWorkspacePicker,
                .toggleAgentPicker, .openSettings, .reportIssue, .newToolFloat, .clearPageHistory,
                .nextWaitingAgent, .toggleSidebar, .focusSidebar, .peekSidebar, .fillScreen, .dismissToast,
                .dismissAllToasts, .reloadConfig, .checkForUpdates,
                .increaseFontSize, .decreaseFontSize, .resetFontSize, .keepAwake, .keepAwakeOff,
                .keepAwakeUntilAgentsFinish, .keepAwakeForOneHour, .keepAwakeDisplay:
                return true
            default:
                return false
            }
        default:
            return false
        }
    }

    // Commands on the terminal of a window float, which can show over an empty machine.
    func acts(onShownFloat id: String?) -> Bool {
        switch self {
        case .toggleFloat(let tool): return tool == id
        case .command(let command):
            switch command {
            case .closePane, .toggleScrollMode, .toggleSearch, .searchSelection, .searchNext, .searchPrevious,
                .scrollToTop, .scrollToBottom, .scrollPageUp, .scrollPageDown, .scrollToSelection,
                .jumpToPreviousPrompt, .jumpToNextPrompt, .selectAll, .pasteSelection, .clearScreen, .writeScreenFile,
                .writeScreenFileCopy, .writeScreenFileOpen:
                return true
            default: return false
            }
        default: return false
        }
    }
}
