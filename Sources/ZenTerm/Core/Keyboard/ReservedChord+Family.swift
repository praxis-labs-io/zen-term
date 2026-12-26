import Foundation

extension ReservedChord {
    // ReservedChord cannot be CaseIterable (payloads), so Family lists the cases and says where each appears.
    enum Family: CaseIterable {
        case splitVertical, splitHorizontal, splitBestFit, navLeft, navRight, navUp, navDown, prevPane, nextPane,
            closePane, closeTab,
            closeWindow, newTab, newWindow, selectTab, prevTab, nextTab, moveTabLeft, moveTabRight, renameTab,
            resizeLeft, resizeRight, resizeUp, resizeDown, rearrangePanes, movePaneTo, moveTabTo, movePaneToNewTab,
            movePaneToDrawer, movePaneToScratch, movePaneToLayout, movePaneToFloat,
            toggleBottomDrawer,
            toggleRightDrawer,
            toggleZoom, fillScreen, toggleSidebar, focusSidebar, peekSidebar, toggleToolFloat, toggleRepoPicker,
            newWorkspace,
            createWorktree, removeWorktree, toggleCommandPalette, openSettings, reloadConfig, checkForUpdates,
            reportIssue, newTool, increaseFontSize, decreaseFontSize, resetFontSize, toggleScrollMode, toggleSearch,
            scrollToTop, scrollToBottom, scrollPageUp, scrollPageDown, findNext, findPrevious, searchSelection,
            clearScreen, scrollToSelection, writeScreenFile, copyScreenFilePath, openScreenFile, selectAll,
            pasteSelection, jumpToPreviousPrompt, jumpToNextPrompt, dismissToast, dismissAllToasts, selectMachine,
            selectWorkspace,
            prevWorkspace, nextWorkspace, prevMachine, nextMachine, closeWorkspace, renameWorkspace,
            moveWorkspaceUp, moveWorkspaceDown,
            nextWaitingAgent, toggleAgentPicker, keepAwake, turnOffKeepAwake, keepAwakeUntilAgentsFinish,
            keepAwakeForOneHour, keepAwakeWithDisplay,
            newPage, clearPageHistory, editAddress,
            dockFloat

        nonisolated struct Surfaces: OptionSet {
            let rawValue: Int
            static let settings = Surfaces(rawValue: 1)
            static let palette = Surfaces(rawValue: 2)
            static let zen = Surfaces(rawValue: 4)
            static let everywhere: Surfaces = [.settings, .palette, .zen]
        }

        nonisolated var surfaces: Surfaces {
            switch self {
            case .splitVertical, .splitHorizontal, .splitBestFit, .navLeft, .navRight, .navUp, .navDown, .prevPane,
                .nextPane,
                .closePane, .closeTab, .closeWindow, .newTab, .selectTab, .prevTab, .nextTab, .renameTab,
                .resizeLeft, .resizeRight, .resizeUp, .resizeDown,
                .rearrangePanes, .movePaneTo, .moveTabTo, .movePaneToNewTab, .movePaneToDrawer, .movePaneToScratch,
                .movePaneToLayout, .movePaneToFloat,
                .toggleBottomDrawer, .toggleRightDrawer, .toggleZoom, .fillScreen,
                .toggleSidebar,
                .focusSidebar, .peekSidebar, .toggleToolFloat, .toggleRepoPicker, .newWorkspace, .openSettings,
                .newTool, .toggleScrollMode, .toggleSearch, .scrollToTop, .scrollToBottom, .scrollPageUp,
                .scrollPageDown, .searchSelection, .clearScreen, .scrollToSelection, .writeScreenFile,
                .copyScreenFilePath, .openScreenFile, .pasteSelection, .jumpToPreviousPrompt,
                .jumpToNextPrompt, .dismissToast, .dismissAllToasts, .selectWorkspace, .prevWorkspace,
                .nextWorkspace, .prevMachine, .nextMachine, .closeWorkspace, .renameWorkspace,
                .moveWorkspaceUp, .moveWorkspaceDown,
                .nextWaitingAgent, .toggleAgentPicker, .keepAwake, .turnOffKeepAwake, .keepAwakeUntilAgentsFinish,
                .keepAwakeForOneHour,
                .keepAwakeWithDisplay, .newPage:
                return .everywhere
            case .moveTabLeft, .moveTabRight:
                return [.settings, .zen]
            case .selectMachine, .newWindow, .createWorktree, .removeWorktree, .toggleCommandPalette, .findNext,
                .findPrevious, .editAddress,
                .dockFloat:
                return [.settings, .zen]
            case .reloadConfig, .checkForUpdates, .reportIssue, .increaseFontSize, .decreaseFontSize,
                .resetFontSize, .clearPageHistory:
                return [.palette, .zen]
            case .selectAll:
                return .zen
            }
        }

        var chords: [ReservedChord] {
            switch self {
            case .selectTab: return (1...9).map { .selectTab($0) }
            case .selectMachine: return (0...9).map { .selectMachine($0) }
            case .selectWorkspace: return (1...9).map { .selectWorkspace($0) }
            case .toggleToolFloat: return ToolFloatCatalog.all.map { .toggleToolFloat($0.id) }
            case .splitVertical: return [.splitVertical]
            case .splitHorizontal: return [.splitHorizontal]
            case .splitBestFit: return [.splitBestFit]
            case .navLeft: return [.navLeft]
            case .navRight: return [.navRight]
            case .navUp: return [.navUp]
            case .navDown: return [.navDown]
            case .prevPane: return [.prevPane]
            case .nextPane: return [.nextPane]
            case .closePane: return [.closePane]
            case .closeTab: return [.closeTab]
            case .closeWindow: return [.closeWindow]
            case .newTab: return [.newTab]
            case .newWindow: return [.newWindow]
            case .prevTab: return [.prevTab]
            case .nextTab: return [.nextTab]
            case .dockFloat: return [.dockFloat]
            case .moveTabLeft: return [.moveTabLeft]
            case .moveTabRight: return [.moveTabRight]
            case .renameTab: return [.renameTab]
            case .resizeLeft: return [.resizeLeft]
            case .resizeRight: return [.resizeRight]
            case .resizeUp: return [.resizeUp]
            case .resizeDown: return [.resizeDown]
            case .rearrangePanes: return PaneRearrangement.allCases.map { .rearrangePanes($0) }
            case .movePaneTo: return [.movePaneTo]
            case .moveTabTo: return [.moveTabTo]
            case .movePaneToNewTab: return [.movePaneToNewTab]
            case .movePaneToDrawer: return DrawerEdge.allCases.map { .movePaneToDrawer($0) }
            case .movePaneToScratch: return [.movePaneToScratch]
            case .movePaneToLayout: return [.movePaneToLayout]
            case .movePaneToFloat: return [.movePaneToFloat]
            case .toggleBottomDrawer: return [.toggleBottomDrawer]
            case .toggleRightDrawer: return [.toggleRightDrawer]
            case .toggleZoom: return [.toggleZoom]
            case .fillScreen: return [.fillScreen]
            case .toggleSidebar: return [.toggleSidebar]
            case .focusSidebar: return [.focusSidebar]
            case .peekSidebar: return [.peekSidebar]
            case .toggleRepoPicker: return [.toggleRepoPicker]
            case .newWorkspace: return [.newWorkspace]
            case .createWorktree: return [.createWorktree]
            case .removeWorktree: return [.removeWorktree]
            case .toggleCommandPalette: return [.toggleCommandPalette]
            case .openSettings: return [.openSettings]
            case .reloadConfig: return [.reloadConfig]
            case .checkForUpdates: return [.checkForUpdates]
            case .reportIssue: return [.reportIssue]
            case .clearPageHistory: return [.clearPageHistory]
            case .editAddress: return [.editAddress]
            case .newTool: return [.newTool]
            case .increaseFontSize: return [.increaseFontSize]
            case .decreaseFontSize: return [.decreaseFontSize]
            case .resetFontSize: return [.resetFontSize]
            case .toggleScrollMode: return [.toggleScrollMode]
            case .toggleSearch: return [.toggleSearch]
            case .scrollToTop: return [.scrollToTop]
            case .scrollToBottom: return [.scrollToBottom]
            case .scrollPageUp: return [.scrollPageUp]
            case .scrollPageDown: return [.scrollPageDown]
            case .findNext: return [.findNext]
            case .findPrevious: return [.findPrevious]
            case .searchSelection: return [.searchSelection]
            case .clearScreen: return [.clearScreen]
            case .scrollToSelection: return [.scrollToSelection]
            case .writeScreenFile: return [.writeScreenFile]
            case .copyScreenFilePath: return [.copyScreenFilePath]
            case .openScreenFile: return [.openScreenFile]
            case .selectAll: return [.selectAll]
            case .pasteSelection: return [.pasteSelection]
            case .jumpToPreviousPrompt: return [.jumpToPreviousPrompt]
            case .jumpToNextPrompt: return [.jumpToNextPrompt]
            case .dismissToast: return [.dismissToast]
            case .dismissAllToasts: return [.dismissAllToasts]
            case .prevWorkspace: return [.prevWorkspace]
            case .nextWorkspace: return [.nextWorkspace]
            case .prevMachine: return [.prevMachine]
            case .nextMachine: return [.nextMachine]
            case .closeWorkspace: return [.closeWorkspace]
            case .renameWorkspace: return [.renameWorkspace]
            case .moveWorkspaceUp: return [.moveWorkspaceUp]
            case .moveWorkspaceDown: return [.moveWorkspaceDown]
            case .nextWaitingAgent: return [.nextWaitingAgent]
            case .toggleAgentPicker: return [.toggleAgentPicker]
            case .keepAwake: return [.keepAwake]
            case .turnOffKeepAwake: return [.turnOffKeepAwake]
            case .keepAwakeUntilAgentsFinish: return [.keepAwakeUntilAgentsFinish]
            case .keepAwakeForOneHour: return [.keepAwakeForOneHour]
            case .keepAwakeWithDisplay: return [.keepAwakeWithDisplay]
            case .newPage: return PagePlacement.allCases.map { .newPage($0) }
            }
        }
    }

    nonisolated var family: Family {
        switch self {
        case .splitVertical: return .splitVertical
        case .splitHorizontal: return .splitHorizontal
        case .splitBestFit: return .splitBestFit
        case .navLeft: return .navLeft
        case .navRight: return .navRight
        case .navUp: return .navUp
        case .navDown: return .navDown
        case .prevPane: return .prevPane
        case .nextPane: return .nextPane
        case .closePane: return .closePane
        case .closeTab: return .closeTab
        case .closeWindow: return .closeWindow
        case .newTab: return .newTab
        case .newWindow: return .newWindow
        case .selectTab: return .selectTab
        case .prevTab: return .prevTab
        case .nextTab: return .nextTab
        case .dockFloat: return .dockFloat
        case .moveTabLeft: return .moveTabLeft
        case .moveTabRight: return .moveTabRight
        case .renameTab: return .renameTab
        case .resizeLeft: return .resizeLeft
        case .resizeRight: return .resizeRight
        case .resizeUp: return .resizeUp
        case .resizeDown: return .resizeDown
        case .rearrangePanes: return .rearrangePanes
        case .movePaneTo: return .movePaneTo
        case .moveTabTo: return .moveTabTo
        case .movePaneToNewTab: return .movePaneToNewTab
        case .movePaneToDrawer: return .movePaneToDrawer
        case .movePaneToScratch: return .movePaneToScratch
        case .movePaneToLayout: return .movePaneToLayout
        case .movePaneToFloat: return .movePaneToFloat
        case .toggleBottomDrawer: return .toggleBottomDrawer
        case .toggleRightDrawer: return .toggleRightDrawer
        case .toggleZoom: return .toggleZoom
        case .fillScreen: return .fillScreen
        case .toggleSidebar: return .toggleSidebar
        case .focusSidebar: return .focusSidebar
        case .peekSidebar: return .peekSidebar
        case .toggleToolFloat: return .toggleToolFloat
        case .toggleRepoPicker: return .toggleRepoPicker
        case .newWorkspace: return .newWorkspace
        case .createWorktree: return .createWorktree
        case .removeWorktree: return .removeWorktree
        case .toggleCommandPalette: return .toggleCommandPalette
        case .openSettings: return .openSettings
        case .reloadConfig: return .reloadConfig
        case .checkForUpdates: return .checkForUpdates
        case .reportIssue: return .reportIssue
        case .clearPageHistory: return .clearPageHistory
        case .editAddress: return .editAddress
        case .newTool: return .newTool
        case .increaseFontSize: return .increaseFontSize
        case .decreaseFontSize: return .decreaseFontSize
        case .resetFontSize: return .resetFontSize
        case .toggleScrollMode: return .toggleScrollMode
        case .toggleSearch: return .toggleSearch
        case .scrollToTop: return .scrollToTop
        case .scrollToBottom: return .scrollToBottom
        case .scrollPageUp: return .scrollPageUp
        case .scrollPageDown: return .scrollPageDown
        case .findNext: return .findNext
        case .findPrevious: return .findPrevious
        case .searchSelection: return .searchSelection
        case .clearScreen: return .clearScreen
        case .scrollToSelection: return .scrollToSelection
        case .writeScreenFile: return .writeScreenFile
        case .copyScreenFilePath: return .copyScreenFilePath
        case .openScreenFile: return .openScreenFile
        case .selectAll: return .selectAll
        case .pasteSelection: return .pasteSelection
        case .jumpToPreviousPrompt: return .jumpToPreviousPrompt
        case .jumpToNextPrompt: return .jumpToNextPrompt
        case .dismissToast: return .dismissToast
        case .dismissAllToasts: return .dismissAllToasts
        case .selectMachine: return .selectMachine
        case .selectWorkspace: return .selectWorkspace
        case .prevWorkspace: return .prevWorkspace
        case .nextWorkspace: return .nextWorkspace
        case .prevMachine: return .prevMachine
        case .nextMachine: return .nextMachine
        case .closeWorkspace: return .closeWorkspace
        case .renameWorkspace: return .renameWorkspace
        case .moveWorkspaceUp: return .moveWorkspaceUp
        case .moveWorkspaceDown: return .moveWorkspaceDown
        case .nextWaitingAgent: return .nextWaitingAgent
        case .toggleAgentPicker: return .toggleAgentPicker
        case .keepAwake: return .keepAwake
        case .turnOffKeepAwake: return .turnOffKeepAwake
        case .keepAwakeUntilAgentsFinish: return .keepAwakeUntilAgentsFinish
        case .keepAwakeForOneHour: return .keepAwakeForOneHour
        case .keepAwakeWithDisplay: return .keepAwakeWithDisplay
        case .newPage: return .newPage
        }
    }

    nonisolated var surfaces: Family.Surfaces {
        var surfaces = family.surfaces
        if case .toggleToolFloat(let id) = self, !ToolFloat.isBuiltIn(id) { surfaces.remove(.settings) }
        return surfaces
    }

    static var everyAction: [ReservedChord] { Family.allCases.flatMap(\.chords) }
}
