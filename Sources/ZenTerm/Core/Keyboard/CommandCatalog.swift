import Foundation
import PageKit
import TerminalKit
import WorktreeKit
import ZenTermCore

struct PaletteCommand {
    enum Action: Equatable {
        case chord(KeyAction)
        case openPage(address: String, placement: PagePlacement)
        case editToolFloat(ToolFloat)
        case setFavorite(KeyAction, Bool)
        case addMachine
        case machine(MachineAction)

        var chord: KeyAction? {
            guard case .chord(let chord) = self else { return nil }
            return chord
        }

        var machine: MachineAction? {
            guard case .machine(let action) = self else { return nil }
            return action
        }
    }

    let title: String
    let shortcut: String
    let category: CommandCategory
    let action: Action
    var ownIcon: ProcessIcon?

    init(
        title: String, shortcut: String, category: CommandCategory, chord: KeyAction,
        ownIcon: ProcessIcon? = nil
    ) {
        self.init(title: title, shortcut: shortcut, category: category, action: .chord(chord), ownIcon: ownIcon)
    }

    init(title: String, shortcut: String, category: CommandCategory, action: Action, ownIcon: ProcessIcon? = nil) {
        self.title = title
        self.shortcut = shortcut
        self.category = category
        self.action = action
        self.ownIcon = ownIcon
    }

    var chord: KeyAction? { action.chord }

    var icon: ProcessIcon { ownIcon ?? category.icon }
}

enum CommandCatalog {
    // Skips `spec`'s icon, which for a tool float can read an SVG from the bundle on the main thread.
    static func title(for chord: KeyAction) -> String {
        if case .toggleFloat(let id) = chord { return ToolFloatCatalog.byID(id)?.title ?? id }
        return spec(for: chord).title
    }

    static func spec(for chord: KeyAction) -> PaletteCommand {
        let glyph = displayGlyph(for: chord)
        switch chord {
        case .command(let command): return spec(for: command, glyph, chord)
        case .selectTab(let n): return tab("Select Tab \(n)", glyph, chord)
        case .selectWorkspace(let n): return workspace("Select Workspace \(n)", glyph, chord)
        case .selectMachine(let n): return workspace(n == 0 ? "Show All Machines" : "Select Machine \(n)", glyph, chord)
        case .toggleFloat(let id):
            let float = ToolFloatCatalog.byID(id)
            return .init(
                title: float?.title ?? id, shortcut: glyph, category: .tools, chord: chord,
                ownIcon: float.flatMap { ProcessIcon.toolFloat($0) })
        case .copyToClipboard, .pasteFromClipboard: return unbound(chord)
        }
    }

    // The Mac's keymap never holds one of these, so none has a title.
    private static func unbound(_ chord: KeyAction) -> PaletteCommand { app(chord.token(), "", chord) }

    private static func spec(for command: CommandId, _ glyph: String, _ chord: KeyAction) -> PaletteCommand {
        switch command {
        case .splitHorizontal: return pane("Split Horizontally", glyph, chord)
        case .splitVertical: return pane("Split Vertically", glyph, chord)
        case .splitBestFit: return pane("Split Best Fit", glyph, chord)
        case .navLeft: return pane("Focus Pane Left", glyph, chord)
        case .navDown: return pane("Focus Pane Down", glyph, chord)
        case .navUp: return pane("Focus Pane Up", glyph, chord)
        case .navRight: return pane("Focus Pane Right", glyph, chord)
        case .prevPane: return pane("Focus Previous Pane", glyph, chord)
        case .nextPane: return pane("Focus Next Pane", glyph, chord)
        case .resizeLeft: return pane("Resize Pane Left", glyph, chord)
        case .resizeDown: return pane("Resize Pane Down", glyph, chord)
        case .resizeUp: return pane("Resize Pane Up", glyph, chord)
        case .resizeRight: return pane("Resize Pane Right", glyph, chord)
        case .movePaneLeft: return pane("Move Pane Left", glyph, chord)
        case .movePaneRight: return pane("Move Pane Right", glyph, chord)
        case .movePaneUp: return pane("Move Pane Up", glyph, chord)
        case .movePaneDown: return pane("Move Pane Down", glyph, chord)
        case .flipVertical: return pane("Flip Vertical", glyph, chord)
        case .flipHorizontal: return pane("Flip Horizontal", glyph, chord)
        case .equalizePanes: return pane("Equalize Panes", glyph, chord)
        case .equalizeAllPanes: return pane("Equalize All Panes", glyph, chord)
        case .movePaneTo: return pane("Move Pane To…", glyph, chord)
        case .moveTabTo: return tab("Move Tab To…", glyph, chord)
        case .movePaneToNewTab: return pane("Move Pane to New Tab", glyph, chord)
        case .movePaneToBottomDrawer: return pane("Move Pane to Bottom Drawer", glyph, chord)
        case .movePaneToRightDrawer: return pane("Move Pane to Right Drawer", glyph, chord)
        case .movePaneToScratch: return pane("Move Pane to Scratch", glyph, chord)
        case .movePaneToLayout: return pane("Move Pane to Tab Layout", glyph, chord)
        case .movePaneToFloat: return pane("Move Pane to Float", glyph, chord)
        case .toggleFocusMode: return pane("Focus Mode", glyph, chord)
        case .fillScreen: return window("Fill Screen", glyph, chord)
        case .toggleSidebar: return window("Toggle Sidebar", glyph, chord)
        case .focusSidebar: return window("Focus Sidebar", glyph, chord)
        case .peekSidebar: return window("Peek Sidebar", glyph, chord)
        case .closePane: return pane("Close Pane", glyph, chord)
        case .dockFloat: return pane("Dock Float", glyph, chord)
        case .closeTab: return tab("Close Tab", glyph, chord)
        case .closeWindow: return window("Close Window", glyph, chord)
        case .newTab: return tab("New Tab", glyph, chord)
        case .prevTab: return tab("Previous Tab", glyph, chord)
        case .nextTab: return tab("Next Tab", glyph, chord)
        case .moveTabLeft: return tab("Move Tab Left", glyph, chord)
        case .moveTabRight: return tab("Move Tab Right", glyph, chord)
        case .renameTab: return tab("Rename Tab", glyph, chord)
        case .toggleBottomDrawer: return tab("Toggle Bottom Drawer", glyph, chord)
        case .toggleRightDrawer: return tab("Toggle Right Drawer", glyph, chord)
        case .toggleWorkspacePicker: return workspace("Open Workspace Picker", glyph, chord)
        case .newWorkspace: return workspace("New Workspace", glyph, chord)
        case .openSettings: return app("Settings…", glyph, chord)
        case .reloadConfig: return app("Reload Config", glyph, chord)
        case .checkForUpdates: return app("Check for Updates", glyph, chord)
        case .reportIssue: return app("Report an Issue…", glyph, chord)
        case .newToolFloat: return tool("New Tool Float…", glyph, chord)
        case .increaseFontSize: return app("Increase Font Size", glyph, chord)
        case .decreaseFontSize: return app("Decrease Font Size", glyph, chord)
        case .resetFontSize: return app("Reset Font Size", glyph, chord)
        case .toggleScrollMode: return terminal("Scroll Mode", glyph, chord, icon: .scrollMode)
        case .toggleSearch: return terminal("Find in Scrollback", glyph, chord, icon: .find)
        case .scrollToTop: return terminal("Scroll to Top", glyph, chord)
        case .scrollToBottom: return terminal("Scroll to Bottom", glyph, chord)
        case .scrollPageUp: return terminal("Scroll Page Up", glyph, chord)
        case .scrollPageDown: return terminal("Scroll Page Down", glyph, chord)
        case .searchSelection: return terminal("Find Selection", glyph, chord)
        case .clearScreen: return terminal("Clear Screen", glyph, chord)
        case .scrollToSelection: return terminal("Scroll to Selection", glyph, chord)
        case .jumpToPreviousPrompt: return terminal("Jump to Previous Prompt", glyph, chord)
        case .jumpToNextPrompt: return terminal("Jump to Next Prompt", glyph, chord)
        case .pasteSelection: return terminal("Paste Selection", glyph, chord)
        case .writeScreenFile: return terminal("Write Screen to File", glyph, chord)
        case .writeScreenFileCopy: return terminal("Write Screen to File, Copy Path", glyph, chord)
        case .writeScreenFileOpen: return terminal("Write Screen to File and Open", glyph, chord)
        case .dismissToast: return app("Dismiss Notice", glyph, chord)
        case .dismissAllToasts: return app("Dismiss All Notices", glyph, chord)
        case .newWindow: return window("New Window", glyph, chord)
        case .selectAll: return terminal("Select All", glyph, chord)
        case .toggleCommandPalette: return tool("Command Palette", glyph, chord)
        case .searchNext: return terminal("Find Next", glyph, chord)
        case .createWorktree: return workspace("New Worktree…", glyph, chord)
        case .removeWorktree: return workspace("Remove Worktree…", glyph, chord)
        case .searchPrevious: return terminal("Find Previous", glyph, chord)
        case .prevWorkspace: return workspace("Previous Workspace", glyph, chord)
        case .nextWorkspace: return workspace("Next Workspace", glyph, chord)
        case .prevMachine: return workspace("Previous Machine", glyph, chord)
        case .nextMachine: return workspace("Next Machine", glyph, chord)
        case .closeWorkspace: return workspace("Close Workspace", glyph, chord)
        case .renameWorkspace: return workspace("Rename Workspace", glyph, chord)
        case .moveWorkspaceUp: return workspace("Move Workspace Up", glyph, chord)
        case .moveWorkspaceDown: return workspace("Move Workspace Down", glyph, chord)
        case .nextWaitingAgent: return workspace("Jump to Waiting Agent", glyph, chord)
        case .toggleAgentPicker: return workspace("Open Agent Picker", glyph, chord)
        case .keepAwake: return app("Keep Awake", glyph, chord)
        case .keepAwakeOff: return app("Turn Off Keep Awake", glyph, chord)
        case .keepAwakeUntilAgentsFinish: return app("Keep Awake Until Agents Finish", glyph, chord)
        case .keepAwakeForOneHour: return app("Keep Awake for 1 Hour", glyph, chord)
        case .keepAwakeDisplay: return app("Keep Mac and Display Awake", glyph, chord)
        case .clearPageHistory: return page("Page: Clear History", glyph, chord)
        case .editAddress: return page("Page: Edit Address", glyph, chord)
        case .newPageTab: return page("New Page in New Tab", glyph, chord)
        case .newPageLeft: return page("New Page Left", glyph, chord)
        case .newPageRight: return page("New Page Right", glyph, chord)
        case .newPageUp: return page("New Page Up", glyph, chord)
        case .newPageDown: return page("New Page Down", glyph, chord)
        case .selectTab, .selectWorkspace, .selectMachine, .toggleToolFloat, .openPage, .editToolFloat, .setFavorite,
            .addMachine, .machineReconnect, .machineLogIn, .machineUpdate:
            return unbound(chord)
        }
    }

    private static func displayGlyph(for chord: KeyAction) -> String {
        Chord.displayed(chord, in: GeneralConfig.current.keymap)?.displayGlyph ?? ""
    }

    // `machines` is nil while no server can add one.
    static func commands(
        tabCount: Int, workspaceCount: Int, keepAwakeIsOn: Bool = false,
        agentsWorking: Bool = false, machines: [TerminalKit.Machine]? = nil
    ) -> [PaletteCommand] {
        var chords: [KeyAction] = .commands(
            .toggleWorkspacePicker, .newWorkspace, .prevWorkspace, .nextWorkspace, .prevMachine, .nextMachine)
        chords += (1...9).prefix(workspaceCount).map { .selectWorkspace($0) }
        chords += .commands(
            .moveWorkspaceUp, .moveWorkspaceDown, .renameWorkspace, .nextWaitingAgent, .toggleAgentPicker,
            .closeWorkspace)
        chords += .commands(.newTab, .prevTab, .nextTab)
        chords += (1...9).prefix(tabCount).map { .selectTab($0) }
        chords += .commands(.moveTabTo, .renameTab, .toggleBottomDrawer, .toggleRightDrawer, .closeTab)
        chords += .commands(
            .splitHorizontal, .splitVertical, .splitBestFit,
            .navLeft, .navDown, .navUp, .navRight, .prevPane, .nextPane,
            .resizeLeft, .resizeDown, .resizeUp, .resizeRight)
        chords += PaneRearrangement.allCases.map { .command($0.command) }
        chords += .commands(
            .movePaneTo, .movePaneToNewTab, .movePaneToBottomDrawer, .movePaneToRightDrawer, .movePaneToScratch,
            .movePaneToLayout, .movePaneToFloat, .toggleFocusMode, .closePane)
        chords += .commands(
            .toggleScrollMode, .toggleSearch, .searchSelection,
            .scrollPageUp, .scrollPageDown, .scrollToTop, .scrollToBottom,
            .jumpToPreviousPrompt, .jumpToNextPrompt, .scrollToSelection,
            .clearScreen, .pasteSelection, .writeScreenFile,
            .writeScreenFileCopy, .writeScreenFileOpen)
        chords += PagePlacement.allCases.map { .command($0.command) } + .commands(.clearPageHistory)
        chords += ToolFloatCatalog.all.map { .toggleFloat($0.id) }
        chords += .commands(.newToolFloat)
        chords += .commands(.fillScreen, .toggleSidebar, .focusSidebar, .peekSidebar, .closeWindow)
        chords += .commands(
            .openSettings, .reloadConfig, .checkForUpdates,
            .increaseFontSize, .decreaseFontSize, .resetFontSize,
            .dismissToast, .dismissAllToasts, .reportIssue)
        chords += .commands(keepAwakeIsOn ? .keepAwakeOff : .keepAwake)
        if agentsWorking { chords += .commands(.keepAwakeUntilAgentsFinish) }
        chords += .commands(.keepAwakeForOneHour, .keepAwakeDisplay)
        return chords.map { spec(for: $0) } + (machines.map { machineCommands($0) } ?? [])
    }

    // Text that would only run a search lists none, so an ordinary command search keeps its rows.
    static func pageCommands(for query: String, folder: URL?, local: Bool = true) async -> [PaletteCommand] {
        let address = query.trimmingCharacters(in: .whitespaces)
        guard await namesPage(address, folder: folder, local: local) else { return [] }
        return PagePlacement.allCases.map {
            PaletteCommand(
                title: $0.openTitle(address), shortcut: "", category: .pages,
                action: .openPage(address: address, placement: $0))
        }
    }

    @concurrent private static func namesPage(_ address: String, folder: URL?, local: Bool) async -> Bool {
        (try? TypedAddress.page(from: address, folder: folder, local: local)) != nil
    }

    private static func machineCommands(_ machines: [TerminalKit.Machine]) -> [PaletteCommand] {
        [PaletteCommand(title: MachineAction.addTitle, shortcut: "", category: .app, action: .addMachine)]
            + machines.compactMap { MachineAction.offered(for: $0) }.map {
                PaletteCommand(title: $0.title, shortcut: "", category: .app, action: .machine($0))
            }
    }

    private static func pane(
        _ title: String, _ shortcut: String, _ chord: KeyAction
    ) -> PaletteCommand {
        .init(title: title, shortcut: shortcut, category: .panes, chord: chord)
    }
    private static func terminal(
        _ title: String, _ shortcut: String, _ chord: KeyAction, icon: ProcessIcon? = nil
    ) -> PaletteCommand {
        .init(title: title, shortcut: shortcut, category: .terminal, chord: chord, ownIcon: icon)
    }
    private static func page(
        _ title: String, _ shortcut: String, _ chord: KeyAction
    ) -> PaletteCommand {
        .init(title: title, shortcut: shortcut, category: .pages, chord: chord)
    }
    private static func tab(
        _ title: String, _ shortcut: String, _ chord: KeyAction
    ) -> PaletteCommand {
        .init(title: title, shortcut: shortcut, category: .tabs, chord: chord)
    }
    private static func window(
        _ title: String, _ shortcut: String, _ chord: KeyAction
    ) -> PaletteCommand {
        .init(title: title, shortcut: shortcut, category: .window, chord: chord)
    }
    private static func tool(
        _ title: String, _ shortcut: String, _ chord: KeyAction
    ) -> PaletteCommand {
        .init(title: title, shortcut: shortcut, category: .tools, chord: chord)
    }
    private static func app(
        _ title: String, _ shortcut: String, _ chord: KeyAction
    ) -> PaletteCommand {
        .init(title: title, shortcut: shortcut, category: .app, chord: chord)
    }
    private static func workspace(
        _ title: String, _ shortcut: String, _ chord: KeyAction
    ) -> PaletteCommand {
        .init(title: title, shortcut: shortcut, category: .workspaces, chord: chord)
    }
}
