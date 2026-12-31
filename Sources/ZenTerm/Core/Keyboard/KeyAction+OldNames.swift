import ZenTermCore

// The old names, for the files the next commit rewrites. That commit deletes this file.
typealias ReservedChord = KeyAction

extension KeyAction {
    nonisolated var actionToken: String { token() }
    nonisolated static func toggleToolFloat(_ id: String) -> KeyAction { .toggleFloat(id) }
    nonisolated static func rearrangePanes(_ change: PaneRearrangement) -> KeyAction { .command(change.command) }
    nonisolated static func newPage(_ placement: PagePlacement) -> KeyAction { .command(placement.command) }
    nonisolated static var splitHorizontal: KeyAction { .command(.splitHorizontal) }
    nonisolated static var splitVertical: KeyAction { .command(.splitVertical) }
    nonisolated static var splitBestFit: KeyAction { .command(.splitBestFit) }
    nonisolated static var closePane: KeyAction { .command(.closePane) }
    nonisolated static var dockFloat: KeyAction { .command(.dockFloat) }
    nonisolated static var navLeft: KeyAction { .command(.navLeft) }
    nonisolated static var navRight: KeyAction { .command(.navRight) }
    nonisolated static var navUp: KeyAction { .command(.navUp) }
    nonisolated static var navDown: KeyAction { .command(.navDown) }
    nonisolated static var prevPane: KeyAction { .command(.prevPane) }
    nonisolated static var nextPane: KeyAction { .command(.nextPane) }
    nonisolated static var resizeLeft: KeyAction { .command(.resizeLeft) }
    nonisolated static var resizeRight: KeyAction { .command(.resizeRight) }
    nonisolated static var resizeUp: KeyAction { .command(.resizeUp) }
    nonisolated static var resizeDown: KeyAction { .command(.resizeDown) }
    nonisolated static var movePaneTo: KeyAction { .command(.movePaneTo) }
    nonisolated static var movePaneToNewTab: KeyAction { .command(.movePaneToNewTab) }
    nonisolated static var movePaneToScratch: KeyAction { .command(.movePaneToScratch) }
    nonisolated static var movePaneToLayout: KeyAction { .command(.movePaneToLayout) }
    nonisolated static var movePaneToFloat: KeyAction { .command(.movePaneToFloat) }
    nonisolated static var moveTabTo: KeyAction { .command(.moveTabTo) }
    nonisolated static var newTab: KeyAction { .command(.newTab) }
    nonisolated static var newWindow: KeyAction { .command(.newWindow) }
    nonisolated static var closeTab: KeyAction { .command(.closeTab) }
    nonisolated static var closeWindow: KeyAction { .command(.closeWindow) }
    nonisolated static var prevTab: KeyAction { .command(.prevTab) }
    nonisolated static var nextTab: KeyAction { .command(.nextTab) }
    nonisolated static var moveTabLeft: KeyAction { .command(.moveTabLeft) }
    nonisolated static var moveTabRight: KeyAction { .command(.moveTabRight) }
    nonisolated static var renameTab: KeyAction { .command(.renameTab) }
    nonisolated static var fillScreen: KeyAction { .command(.fillScreen) }
    nonisolated static var toggleSidebar: KeyAction { .command(.toggleSidebar) }
    nonisolated static var focusSidebar: KeyAction { .command(.focusSidebar) }
    nonisolated static var peekSidebar: KeyAction { .command(.peekSidebar) }
    nonisolated static var toggleBottomDrawer: KeyAction { .command(.toggleBottomDrawer) }
    nonisolated static var toggleRightDrawer: KeyAction { .command(.toggleRightDrawer) }
    nonisolated static var newWorkspace: KeyAction { .command(.newWorkspace) }
    nonisolated static var createWorktree: KeyAction { .command(.createWorktree) }
    nonisolated static var removeWorktree: KeyAction { .command(.removeWorktree) }
    nonisolated static var prevWorkspace: KeyAction { .command(.prevWorkspace) }
    nonisolated static var nextWorkspace: KeyAction { .command(.nextWorkspace) }
    nonisolated static var prevMachine: KeyAction { .command(.prevMachine) }
    nonisolated static var nextMachine: KeyAction { .command(.nextMachine) }
    nonisolated static var closeWorkspace: KeyAction { .command(.closeWorkspace) }
    nonisolated static var renameWorkspace: KeyAction { .command(.renameWorkspace) }
    nonisolated static var moveWorkspaceUp: KeyAction { .command(.moveWorkspaceUp) }
    nonisolated static var moveWorkspaceDown: KeyAction { .command(.moveWorkspaceDown) }
    nonisolated static var nextWaitingAgent: KeyAction { .command(.nextWaitingAgent) }
    nonisolated static var toggleAgentPicker: KeyAction { .command(.toggleAgentPicker) }
    nonisolated static var toggleCommandPalette: KeyAction { .command(.toggleCommandPalette) }
    nonisolated static var openSettings: KeyAction { .command(.openSettings) }
    nonisolated static var reloadConfig: KeyAction { .command(.reloadConfig) }
    nonisolated static var checkForUpdates: KeyAction { .command(.checkForUpdates) }
    nonisolated static var reportIssue: KeyAction { .command(.reportIssue) }
    nonisolated static var increaseFontSize: KeyAction { .command(.increaseFontSize) }
    nonisolated static var decreaseFontSize: KeyAction { .command(.decreaseFontSize) }
    nonisolated static var resetFontSize: KeyAction { .command(.resetFontSize) }
    nonisolated static var toggleScrollMode: KeyAction { .command(.toggleScrollMode) }
    nonisolated static var toggleSearch: KeyAction { .command(.toggleSearch) }
    nonisolated static var searchSelection: KeyAction { .command(.searchSelection) }
    nonisolated static var scrollToTop: KeyAction { .command(.scrollToTop) }
    nonisolated static var scrollToBottom: KeyAction { .command(.scrollToBottom) }
    nonisolated static var scrollPageUp: KeyAction { .command(.scrollPageUp) }
    nonisolated static var scrollPageDown: KeyAction { .command(.scrollPageDown) }
    nonisolated static var scrollToSelection: KeyAction { .command(.scrollToSelection) }
    nonisolated static var jumpToPreviousPrompt: KeyAction { .command(.jumpToPreviousPrompt) }
    nonisolated static var jumpToNextPrompt: KeyAction { .command(.jumpToNextPrompt) }
    nonisolated static var clearScreen: KeyAction { .command(.clearScreen) }
    nonisolated static var pasteSelection: KeyAction { .command(.pasteSelection) }
    nonisolated static var selectAll: KeyAction { .command(.selectAll) }
    nonisolated static var writeScreenFile: KeyAction { .command(.writeScreenFile) }
    nonisolated static var dismissToast: KeyAction { .command(.dismissToast) }
    nonisolated static var dismissAllToasts: KeyAction { .command(.dismissAllToasts) }
    nonisolated static var keepAwake: KeyAction { .command(.keepAwake) }
    nonisolated static var keepAwakeUntilAgentsFinish: KeyAction { .command(.keepAwakeUntilAgentsFinish) }
    nonisolated static var keepAwakeForOneHour: KeyAction { .command(.keepAwakeForOneHour) }
    nonisolated static var clearPageHistory: KeyAction { .command(.clearPageHistory) }
    nonisolated static var editAddress: KeyAction { .command(.editAddress) }
    nonisolated static var toggleZoom: KeyAction { .command(.toggleFocusMode) }
    nonisolated static var toggleRepoPicker: KeyAction { .command(.toggleWorkspacePicker) }
    nonisolated static var newTool: KeyAction { .command(.newToolFloat) }
    nonisolated static var findNext: KeyAction { .command(.searchNext) }
    nonisolated static var findPrevious: KeyAction { .command(.searchPrevious) }
    nonisolated static var copyScreenFilePath: KeyAction { .command(.writeScreenFileCopy) }
    nonisolated static var openScreenFile: KeyAction { .command(.writeScreenFileOpen) }
    nonisolated static var turnOffKeepAwake: KeyAction { .command(.keepAwakeOff) }
    nonisolated static var keepAwakeWithDisplay: KeyAction { .command(.keepAwakeDisplay) }
}

extension KeyInterceptor {
    var onKeyAction: ((KeyAction) -> Void)? {
        get { onReservedChord }
        set { onReservedChord = newValue }
    }
}
