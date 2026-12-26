nonisolated enum ReservedChord: Hashable, Sendable {
    case splitVertical, splitHorizontal, splitBestFit
    case navLeft, navRight, navUp, navDown
    case prevPane, nextPane
    case closePane
    case dockFloat
    case closeTab, closeWindow
    case newTab, newWindow
    case selectTab(Int)
    case prevTab, nextTab
    case moveTabLeft, moveTabRight
    case renameTab
    case resizeLeft, resizeRight, resizeUp, resizeDown
    case rearrangePanes(PaneRearrangement)
    case movePaneTo, moveTabTo
    case movePaneToNewTab
    case movePaneToDrawer(DrawerEdge)
    case movePaneToScratch
    case movePaneToLayout
    case movePaneToFloat
    case toggleBottomDrawer
    case toggleRightDrawer
    case toggleZoom
    case fillScreen
    case toggleSidebar
    case focusSidebar
    case peekSidebar
    case toggleToolFloat(String)
    case toggleRepoPicker
    case newWorkspace
    case createWorktree
    case removeWorktree
    case toggleCommandPalette
    case openSettings
    case reloadConfig
    case checkForUpdates
    case reportIssue
    case clearPageHistory
    case editAddress
    case newTool
    // App-wide: libghostty binds the same chords but applies each to the focused surface only.
    case increaseFontSize, decreaseFontSize, resetFontSize
    case toggleScrollMode
    case toggleSearch
    case scrollToTop, scrollToBottom, scrollPageUp, scrollPageDown
    case findNext, findPrevious, searchSelection
    case clearScreen, scrollToSelection
    // Three acts because the backend writes the file and disposes of the path in one call.
    case writeScreenFile, copyScreenFilePath, openScreenFile
    case selectAll, pasteSelection
    case jumpToPreviousPrompt, jumpToNextPrompt
    case dismissToast, dismissAllToasts
    case selectMachine(Int)
    case selectWorkspace(Int)
    case prevWorkspace, nextWorkspace
    case prevMachine, nextMachine
    case closeWorkspace, renameWorkspace
    case moveWorkspaceUp, moveWorkspaceDown
    case nextWaitingAgent
    case toggleAgentPicker
    case keepAwake, turnOffKeepAwake, keepAwakeUntilAgentsFinish, keepAwakeForOneHour, keepAwakeWithDisplay
    case newPage(PagePlacement)
}
