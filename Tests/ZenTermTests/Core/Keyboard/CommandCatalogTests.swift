import TerminalKit
import WorktreeKit
import XCTest
import ZenTermCore

@testable import ZenTerm

final class CommandCatalogTests: XCTestCase {
    private var originalConfig = GeneralConfig.current

    override func setUp() {
        super.setUp()
        originalConfig = GeneralConfig.current
        GeneralConfig.setCurrentForTesting(.builtIn)
    }

    override func tearDown() {
        GeneralConfig.setCurrentForTesting(originalConfig)
        super.tearDown()
    }

    func test_title_matchesTheSpecsTitle_forEveryShortcutRow() {
        let actions = SettingsKeybindsSection.groups.flatMap(\.1)
        XCTAssertTrue(actions.contains(.toggleFloat(ToolFloat.scratch.id)), "a tool float is among them")
        for action in actions {
            XCTAssertEqual(
                CommandCatalog.title(for: action), CommandCatalog.spec(for: action).title, action.token())
        }
    }

    func test_renameWorkspace_isListedUnbound() {
        let entry = CommandCatalog.commands(tabCount: 1, workspaceCount: 1).first {
            $0.chord == .command(.renameWorkspace)
        }

        XCTAssertEqual(entry?.title, "Rename Workspace")
        XCTAssertEqual(entry?.shortcut, "", "Rename Workspace has no default binding")
    }

    func test_baseCommands_orderAndCount() {
        let names = CommandCatalog.commands(tabCount: 0, workspaceCount: 0)
            .filter { if case .toggleFloat = $0.chord { return false } else { return true } }
            .map(\.title)
        XCTAssertEqual(
            names,
            [
                "Open Workspace Picker", "New Workspace", "Previous Workspace", "Next Workspace",
                "Previous Machine", "Next Machine", "Move Workspace Up", "Move Workspace Down", "Rename Workspace",
                "Jump to Waiting Agent",
                "Open Agent Picker",
                "Close Workspace",
                "New Tab", "Previous Tab", "Next Tab", "Move Tab To…", "Rename Tab",
                "Toggle Bottom Drawer", "Toggle Right Drawer",
                "Close Tab",
                "Split Horizontally", "Split Vertically", "Split Best Fit",
                "Focus Pane Left", "Focus Pane Down", "Focus Pane Up", "Focus Pane Right",
                "Focus Previous Pane", "Focus Next Pane",
                "Resize Pane Left", "Resize Pane Down", "Resize Pane Up", "Resize Pane Right",
                "Move Pane Left", "Move Pane Right", "Move Pane Up", "Move Pane Down",
                "Flip Vertical", "Flip Horizontal", "Equalize Panes", "Equalize All Panes",
                "Move Pane To…", "Move Pane to New Tab", "Move Pane to Bottom Drawer", "Move Pane to Right Drawer",
                "Move Pane to Scratch", "Move Pane to Tab Layout", "Move Pane to Float", "Focus Mode", "Close Pane",
                "Scroll Mode", "Find in Scrollback", "Find Selection",
                "Scroll Page Up", "Scroll Page Down", "Scroll to Top", "Scroll to Bottom",
                "Jump to Previous Prompt", "Jump to Next Prompt", "Scroll to Selection",
                "Clear Screen", "Paste Selection", "Write Screen to File",
                "Write Screen to File, Copy Path", "Write Screen to File and Open",
                "New Page in New Tab", "New Page Left", "New Page Right", "New Page Up",
                "New Page Down", "Page: Clear History",
                "New Tool Float…",
                "Fill Screen", "Toggle Sidebar", "Focus Sidebar", "Peek Sidebar", "Close Window",
                "Settings…", "Reload Config", "Check for Updates",
                "Increase Font Size", "Decrease Font Size", "Reset Font Size",
                "Dismiss Notice", "Dismiss All Notices", "Report an Issue…",
                "Keep Awake", "Keep Awake for 1 Hour", "Keep Mac and Display Awake",
            ])
    }

    func test_findNextAndPreviousAreNotInThePalette() {
        let titles = CommandCatalog.commands(tabCount: 3, workspaceCount: 0).map(\.title)
        XCTAssertFalse(titles.contains("Find Next"))
        XCTAssertFalse(titles.contains("Find Previous"))
        XCTAssertTrue(titles.contains("Find Selection"))
    }

    func test_selectAll_isNotInThePalette() {
        let titles = CommandCatalog.commands(tabCount: 3, workspaceCount: 0).map(\.title)
        XCTAssertFalse(titles.contains("Select All"))
    }

    func test_addWorkspace_isNotInThePalette() {
        let titles = CommandCatalog.commands(tabCount: 3, workspaceCount: 0).map(\.title)
        XCTAssertFalse(titles.contains { $0.localizedCaseInsensitiveContains("add workspace") })
    }

    func test_categories_areContiguousInOrder() {
        let categories = CommandCatalog.commands(tabCount: 3, workspaceCount: 3).map(\.category.title)
        var seen: [String] = []
        for category in categories where seen.last != category {
            XCTAssertFalse(seen.contains(category), "category \(category) is not contiguous")
            seen.append(category)
        }
        XCTAssertEqual(seen, ["Workspaces", "Tabs", "Panes", "Terminal", "Pages", "Tools", "Window", "App"])
    }

    func test_selectTab_expandsPerTab() {
        let three = CommandCatalog.commands(tabCount: 3, workspaceCount: 0)
        let selects = three.filter { $0.title.hasPrefix("Select Tab") }
        XCTAssertEqual(selects.map(\.title), ["Select Tab 1", "Select Tab 2", "Select Tab 3"])
        XCTAssertEqual(selects.map(\.shortcut), ["⌘1", "⌘2", "⌘3"])
    }

    func test_selectTab_cappedAtNine() {
        let selects = CommandCatalog.commands(tabCount: 12, workspaceCount: 0).filter {
            $0.title.hasPrefix("Select Tab")
        }
        XCTAssertEqual(selects.count, 9)
        XCTAssertEqual(selects.last?.title, "Select Tab 9")
    }

    func test_paletteAndNewWindow_notSurfaced() {
        let titles = CommandCatalog.commands(tabCount: 5, workspaceCount: 0).map(\.title)
        XCTAssertFalse(titles.contains("Command Palette"))
        XCTAssertFalse(titles.contains("New Window"))
    }

    func test_openWorkspacePicker_mapsToRepoPickerChord() {
        let entry = CommandCatalog.commands(tabCount: 0, workspaceCount: 0).first {
            $0.title == "Open Workspace Picker"
        }
        XCTAssertNotNil(entry)
        if case .command(.toggleWorkspacePicker) = entry!.chord {} else { XCTFail("expected .toggleWorkspacePicker") }
    }

    func test_reloadConfig_mapsToReloadConfigChord() {
        let entry = CommandCatalog.commands(tabCount: 0, workspaceCount: 0).first { $0.title == "Reload Config" }
        XCTAssertNotNil(entry)
        if case .command(.reloadConfig) = entry!.chord {} else { XCTFail("expected .reloadConfig") }
    }

    func test_checkForUpdates_isPresent_andUnboundByDefault() {
        let entry = CommandCatalog.commands(tabCount: 0, workspaceCount: 0).first { $0.title == "Check for Updates" }
        XCTAssertNotNil(entry)
        if case .command(.checkForUpdates) = entry!.chord {} else { XCTFail("expected .checkForUpdates") }
        XCTAssertEqual(entry!.shortcut, "", "Check for Updates has no default binding")
    }

    func test_theScreenActions_showTheirChords() {
        let entries = CommandCatalog.commands(tabCount: 3, workspaceCount: 0)
        for (title, shortcut) in [
            ("Clear Screen", "⌘K"), ("Scroll to Selection", "⌘J"),
            ("Write Screen to File", "⌘⇧J"), ("Write Screen to File, Copy Path", "⌘⇧⌃J"),
            ("Write Screen to File and Open", "⌘⇧⌥J"),
        ] {
            XCTAssertEqual(entries.first { $0.title == title }?.shortcut, shortcut, title)
        }
    }

    func test_everyEntry_hasTitle_andShortcut() {
        let listed: Set<String> = [
            KeyAction.command(.checkForUpdates).token(),
            KeyAction.command(.reportIssue).token(),
            KeyAction.command(.clearPageHistory).token(),
            KeyAction.command(.newToolFloat).token(),
            KeyAction.command(.renameTab).token(),
            KeyAction.command(.flipVertical).token(),
            KeyAction.command(.flipHorizontal).token(),
            KeyAction.command(.equalizePanes).token(),
            KeyAction.command(.equalizeAllPanes).token(),
            KeyAction.command(.renameWorkspace).token(),
            KeyAction.command(.moveWorkspaceUp).token(),
            KeyAction.command(.moveWorkspaceDown).token(),
            KeyAction.command(.focusSidebar).token(),
            KeyAction.command(.fillScreen).token(),
            KeyAction.command(.keepAwake).token(),
            KeyAction.command(.keepAwakeOff).token(),
            KeyAction.command(.keepAwakeUntilAgentsFinish).token(),
            KeyAction.command(.keepAwakeForOneHour).token(),
            KeyAction.command(.keepAwakeDisplay).token(),
            KeyAction.command(.movePaneTo).token(),
            KeyAction.command(.moveTabTo).token(),
            KeyAction.command(.movePaneToNewTab).token(),
            KeyAction.command(.movePaneToBottomDrawer).token(),
            KeyAction.command(.movePaneToRightDrawer).token(),
            KeyAction.command(.movePaneToScratch).token(),
            KeyAction.command(.movePaneToLayout).token(),
            KeyAction.command(.movePaneToFloat).token(),
        ]
        let unbound = listed.union(
            PagePlacement.allCases.map { KeyAction.command($0.command).token() })
        for command in CommandCatalog.commands(
            tabCount: 9, workspaceCount: 9, keepAwakeIsOn: true, agentsWorking: true)
        {
            XCTAssertFalse(command.title.isEmpty)
            guard let chord = command.chord, !unbound.contains(chord.token()) else { continue }
            XCTAssertFalse(command.shortcut.isEmpty, "\(command.title) should show a shortcut")
        }
    }

    func test_thePaletteListsExactlyTheActionsThatSayTheyAreInIt() {
        let listed = Set(
            [true, false].flatMap {
                CommandCatalog.commands(tabCount: 9, workspaceCount: 9, keepAwakeIsOn: $0, agentsWorking: true)
            }
            .compactMap(\.chord))
        let claimed = Set(commandActions(floatIds: ToolFloatCatalog.all.map(\.id)).filter { $0.surfaces().palette })

        XCTAssertEqual(
            claimed.subtracting(listed).map { $0.token() }.sorted(), [],
            "these say they are in the palette and commands(tabCount:) has no entry, so nothing on screen runs them")
        XCTAssertEqual(
            listed.subtracting(claimed).map { $0.token() }.sorted(), [],
            "these have a palette entry and the core says they are not in the palette")
    }

    func test_aRowWithNoKeyAction_isACommandTheCoreListsInThePaletteOnly() throws {
        let rows: [PaletteCommand.Action] = [
            .openPage(address: "linear.app", placement: .newTab), .editToolFloat(.scratch),
            .setFavorite(.command(.splitVertical), true), .addMachine, .machine(.reconnect(machine: "air")),
            .machine(.logIn(machine: "air")), .machine(.update(machine: "air")),
        ]
        for row in rows {
            let command = KeyAction.command(try XCTUnwrap(commandId(of: row)))
            XCTAssertEqual(
                command.surfaces(), CommandSurfaces(settings: false, palette: true, zen: false), command.token())
            XCTAssertNil(commandAction(token: command.token()), command.token())
        }
    }

    // No `default`, so a new kind of row does not compile until the core has its command.
    private func commandId(of row: PaletteCommand.Action) -> CommandId? {
        switch row {
        case .chord(let action): action.commandId()
        case .openPage: .openPage
        case .editToolFloat: .editToolFloat
        case .setFavorite: .setFavorite
        case .addMachine: .addMachine
        case .machine(.reconnect): .machineReconnect
        case .machine(.logIn): .machineLogIn
        case .machine(.update): .machineUpdate
        }
    }

    func test_withAServer_thePaletteAddsAMachine_andOffersEachMachineItsAction() {
        let machines = [
            TerminalKit.Machine(id: "c1", name: "air", state: .needsLogin),
            TerminalKit.Machine(id: "c2", name: "box", state: .needsUpdate),
            TerminalKit.Machine(id: "c3", name: "pro", state: .connected),
            TerminalKit.Machine(id: "c4", name: "lab", state: .unreachable),
        ]
        let listed = CommandCatalog.commands(tabCount: 1, workspaceCount: 1, machines: machines)
            .filter { $0.chord == nil }

        XCTAssertEqual(listed.map(\.title), ["Add Machine…", "Log In to air", "Update box", "Reconnect lab"])
        XCTAssertEqual(
            listed.map(\.action),
            [
                .addMachine, .machine(.logIn(machine: "air")), .machine(.update(machine: "box")),
                .machine(.reconnect(machine: "lab")),
            ])
        XCTAssertTrue(
            CommandCatalog.commands(tabCount: 1, workspaceCount: 1).allSatisfy { $0.chord != nil },
            "with no server, nothing can add a machine")
    }

    func test_selectWorkspace_expandsPerOpenWorkspace_cappedAtNine() {
        let two = CommandCatalog.commands(tabCount: 1, workspaceCount: 2)
            .filter { $0.title.hasPrefix("Select Workspace") }
        XCTAssertEqual(two.map(\.title), ["Select Workspace 1", "Select Workspace 2"])
        XCTAssertEqual(two.map(\.shortcut), ["⌘⌃1", "⌘⌃2"])

        let selects = CommandCatalog.commands(tabCount: 1, workspaceCount: 12)
            .filter { $0.title.hasPrefix("Select Workspace") }
        XCTAssertEqual(selects.count, 9)
    }

    func test_keepAwake_listsOnWhileOff_offWhileOn_andUntilAgentsFinishOnlyWhileOneWorks() {
        func chords(on: Bool, working: Bool) -> [KeyAction] {
            CommandCatalog.commands(tabCount: 1, workspaceCount: 1, keepAwakeIsOn: on, agentsWorking: working)
                .compactMap(\.chord)
        }
        let always: [KeyAction] = [.command(.keepAwakeForOneHour), .command(.keepAwakeDisplay)]

        XCTAssertTrue(Set(always).isSubset(of: chords(on: false, working: false)))
        XCTAssertTrue(Set(always).isSubset(of: chords(on: true, working: false)))
        XCTAssertTrue(chords(on: false, working: false).contains(.command(.keepAwake)))
        XCTAssertFalse(chords(on: true, working: false).contains(.command(.keepAwake)), "Keep Awake only turns it on")
        XCTAssertFalse(chords(on: false, working: false).contains(.command(.keepAwakeOff)))
        XCTAssertFalse(chords(on: false, working: false).contains(.command(.keepAwakeUntilAgentsFinish)))
        XCTAssertTrue(chords(on: true, working: false).contains(.command(.keepAwakeOff)))
        XCTAssertTrue(chords(on: false, working: true).contains(.command(.keepAwakeUntilAgentsFinish)))
    }

    func test_keepAwakeCommands_areAppCommands_withNoDefaultShortcut() {
        let chords: [KeyAction] = [
            .command(.keepAwake), .command(.keepAwakeOff), .command(.keepAwakeUntilAgentsFinish),
            .command(.keepAwakeForOneHour), .command(.keepAwakeDisplay),
        ]
        for chord in chords {
            let spec = CommandCatalog.spec(for: chord)
            XCTAssertEqual(spec.category, .app, spec.title)
            XCTAssertEqual(spec.shortcut, "", spec.title)
            XCTAssertTrue(chord.surfaces().settings, spec.title)
            XCTAssertEqual(commandAction(token: chord.token()), chord, spec.title)
        }
    }

    func test_pageCommands_arePageCommands_withNoDefaultShortcut() {
        for placement in PagePlacement.allCases {
            let chord = KeyAction.command(placement.command)
            let spec = CommandCatalog.spec(for: chord)
            XCTAssertEqual(spec.category, .pages, spec.title)
            XCTAssertEqual(spec.icon, .web, spec.title)
            XCTAssertEqual(spec.shortcut, "", spec.title)
            XCTAssertTrue(chord.surfaces().settings, spec.title)
            XCTAssertEqual(commandAction(token: chord.token()), chord, spec.title)
        }
    }

    func test_theMoveCommandsShipOnArrows_andTheLayoutCommandsShipUnbound() {
        let shortcuts = PaneRearrangement.allCases.map { CommandCatalog.spec(for: .command($0.command)).shortcut }
        XCTAssertEqual(shortcuts, ["⌘⇧⌥←", "⌘⇧⌥→", "⌘⇧⌥↑", "⌘⇧⌥↓", "", "", "", ""])
        for change in PaneRearrangement.allCases {
            let chord = KeyAction.command(change.command)
            XCTAssertTrue(chord.surfaces().settings, chord.token())
            XCTAssertEqual(commandAction(token: chord.token()), chord, chord.token())
        }
    }

    func test_clearPageHistory_isAPaletteCommand_withNoDefaultShortcut() {
        let entry = CommandCatalog.commands(tabCount: 1, workspaceCount: 1).first {
            $0.chord == .command(.clearPageHistory)
        }

        XCTAssertEqual(entry?.category, .pages)
        XCTAssertEqual(entry?.title, "Page: Clear History")
        XCTAssertEqual(entry?.shortcut, "")
        XCTAssertEqual(commandAction(token: "clear_page_history"), .command(.clearPageHistory))
    }

    func test_aPageCommand_showsTheShortcutTheKeymapBindsIt() {
        var config = GeneralConfig.builtIn
        config.keymap[Chord(command: true, option: true, key: "w")] = .command(.newPageRight)
        GeneralConfig.setCurrentForTesting(config)

        let right = CommandCatalog.commands(tabCount: 1, workspaceCount: 1).first {
            $0.chord == .command(.newPageRight)
        }
        XCTAssertEqual(right?.shortcut, "⌘⌥W")
    }

    func test_eachPlacementOpensOnItsSide_andTheTabPlacementOnNone() {
        XCTAssertEqual(PagePlacement.allCases.map(\.side), [nil, .left, .right, .up, .down])
    }

    func test_aQueryThatNamesAPage_listsOpenRowsForEveryPlacement_tabFirst() async {
        let rows = await CommandCatalog.pageCommands(for: " linear.app ", folder: nil)

        XCTAssertEqual(
            rows.map(\.title),
            [
                "Open linear.app in New Tab", "Open linear.app in New Pane Left", "Open linear.app in New Pane Right",
                "Open linear.app in New Pane Up", "Open linear.app in New Pane Down",
            ])
        XCTAssertEqual(
            rows.map(\.action), PagePlacement.allCases.map { .openPage(address: "linear.app", placement: $0) })
        XCTAssertTrue(rows.allSatisfy { $0.category == .pages && $0.shortcut.isEmpty && $0.icon == .web })
    }

    func test_aRemotePathListsOpenRowsWithoutLookingOnThisMac() async {
        let folder = URL(fileURLWithPath: "/project", isDirectory: true)
        let query = "/project/report.html"
        let remote = await CommandCatalog.pageCommands(for: query, folder: folder, local: false)
        XCTAssertEqual(remote.count, 5)
        XCTAssertEqual(remote.first?.action, .openPage(address: query, placement: .newTab))
    }

    func test_onlyAQueryThatNamesAPage_listsOpenRows() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("palette-page-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data().write(to: folder.appendingPathComponent("spec.html"))

        for page in ["localhost:3000", "https://example.com", "example.com/docs", "spec.html"] {
            let commands = await CommandCatalog.pageCommands(for: page, folder: folder)
            XCTAssertEqual(commands.count, 5, page)
        }
        for search in ["", "split", "new tab", "close.", "keep awake", "localhost 3000", folder.path] {
            let commands = await CommandCatalog.pageCommands(for: search, folder: folder)
            XCTAssertEqual(commands.count, 0, search)
        }
    }
}
