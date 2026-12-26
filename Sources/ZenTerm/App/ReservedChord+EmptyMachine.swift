extension ReservedChord {
    // Commands that need no tab or workspace. Any other would do nothing on a machine with neither.
    var worksOnEmptyMachine: Bool {
        switch self {
        case .newTab, .newWorkspace, .newWindow, .closeWindow, .selectMachine, .prevMachine, .nextMachine,
            .selectWorkspace, .prevWorkspace, .nextWorkspace, .toggleCommandPalette, .toggleRepoPicker,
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
}
