import AppKit
import Testing
import WorktreeKit
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
@Suite(.serialized, .leakChecked, .reducedMotion, .fakeRunner)
final class PaletteInteractionTests {
    private let git = FakeRunnerScope.current

    init() {
        GitRepoStatus.resetForTesting()
    }

    isolated deinit {
        GitRepoStatus.resetForTesting()
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func searchField(
        in overlay: PaletteOverlay, sourceLocation: SourceLocation = #_sourceLocation
    ) -> NSTextField {
        guard
            let field = descendants(of: overlay).compactMap({ $0 as? NSTextField })
                .first(where: { $0.delegate === overlay })
        else {
            Issue.record("no search field (delegated to the overlay) found", sourceLocation: sourceLocation)
            return NSTextField()
        }
        return field
    }

    private func type(_ query: String, into overlay: PaletteOverlay) {
        let field = searchField(in: overlay)
        field.stringValue = query
        overlay.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: field))
    }

    private func pressReturn(on overlay: PaletteOverlay) {
        overlay.activate(index: overlay.selected, modifiers: [])
    }

    @discardableResult
    private func send(_ selector: Selector, to overlay: PaletteOverlay) -> Bool {
        overlay.control(searchField(in: overlay), textView: NSTextView(), doCommandBy: selector)
    }

    private func mount(_ overlay: PaletteOverlay) {
        overlay.translatesAutoresizingMaskIntoConstraints = true
        overlay.frame = NSRect(x: 0, y: 0, width: 560, height: 420)
    }

    private func rows(in overlay: PaletteOverlay) -> [SelectableRowView] {
        descendants(of: overlay).compactMap { $0 as? SelectableRowView }
    }

    private func rowsStack(
        in overlay: PaletteOverlay, sourceLocation: SourceLocation = #_sourceLocation
    ) -> NSStackView {
        guard
            let stack = descendants(of: overlay).compactMap({ $0 as? NSStackView })
                .first(where: { $0.arrangedSubviews.contains { $0 is PaletteRowView } })
        else {
            Issue.record("no row stack found", sourceLocation: sourceLocation)
            return NSStackView()
        }
        return stack
    }

    private func click(_ row: SelectableRowView, landingInside: Bool = true) {
        let inside = CGPoint(x: row.bounds.midX, y: row.bounds.midY)
        let outside = CGPoint(x: row.bounds.maxX + 400, y: row.bounds.midY)
        func event(_ type: NSEvent.EventType, _ local: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(
                with: type, location: row.convert(local, to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: row.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1,
                pressure: 1)!
        }
        row.mouseDown(with: event(.leftMouseDown, inside))
        row.mouseUp(with: event(.leftMouseUp, landingInside ? inside : outside))
    }

    private static let moveDown = #selector(NSResponder.moveDown(_:))
    private static let moveUp = #selector(NSResponder.moveUp(_:))

    private func makeCommandPalette(
        onRun: @escaping (KeyAction) -> Void = { _ in },
        onDismiss: @escaping () -> Void = {}
    ) -> CommandPaletteOverlay {
        let commands = [
            PaletteCommand(
                title: "Split Vertically", shortcut: "⌘D", category: .panes, chord: .command(.splitVertical)),
            PaletteCommand(title: "Close Pane", shortcut: "⌘W", category: .panes, chord: .command(.closePane)),
            PaletteCommand(title: "New Tab", shortcut: "⌘T", category: .tabs, chord: .command(.newTab)),
        ]
        return CommandPaletteOverlay(
            commands: { commands },
            onRun: { if case .chord(let chord) = $0 { onRun(chord) } }, onDismiss: onDismiss)
    }

    @Test func commandPalette_buildsEachRowOnce() {
        let overlay = makeCommandPalette()
        mount(overlay)
        overlay.layoutSubtreeIfNeeded()
        let rows = overlay.rowViews.compactMap { $0 as? SelectableRowView }
        #expect(rows.count == 3)
        #expect(rows.map(\.buildsForTesting) == [1, 1, 1])
    }

    @Test func repoPicker_buildsEachWorkspaceRowOnce() {
        let overlay = makeRepoPicker(entries: [workspace("alpha"), workspace("beta")])
        mount(overlay)
        overlay.layoutSubtreeIfNeeded()
        let rows = overlay.rowViews.compactMap { $0 as? SelectableRowView }
        #expect(rows.filter { $0 is WorkspacePickerRowView }.count == 2)
        #expect(rows.map(\.buildsForTesting) == [1, 1, 1, 1])
    }

    @Test func agentPicker_buildsEachRowOnce() {
        let items = (1...2).map {
            SidebarAgentItem(
                id: SurfaceID(raw: $0), state: .idle, summary: "Agent \($0)", detail: "Work", message: nil,
                place: SidebarAgentItem.Place(name: "Work", order: 0))
        }
        let overlay = AgentPickerOverlay(items: items, onFocus: { _ in }, onClose: { _ in }, onDismiss: {})
        mount(overlay)
        overlay.layoutSubtreeIfNeeded()
        let rows = overlay.rowViews.compactMap { $0 as? AgentPickerOverlay.AgentRowView }
        #expect(rows.map(\.buildsForTesting) == [1, 1])
    }

    @Test func commandPalette_returnRunsFirstCommandSkippingHeader() {
        var ran: KeyAction?
        let overlay = makeCommandPalette(onRun: { ran = $0 })
        mount(overlay)
        pressReturn(on: overlay)
        #expect(ran == .command(.splitVertical))
    }

    @Test func commandPalette_singleClickRunsTheRow() {
        var ran: KeyAction?
        let overlay = makeCommandPalette(onRun: { ran = $0 })
        mount(overlay)
        overlay.layoutSubtreeIfNeeded()
        click(rows(in: overlay)[0])
        #expect(ran == .command(.splitVertical), "a single click must run the row, no double-click")
    }

    @Test func commandPalette_theArrowStopsAtTheEnds() {
        var ran: [KeyAction] = []
        let overlay = makeCommandPalette(onRun: { ran.append($0) })
        mount(overlay)

        send(Self.moveUp, to: overlay)
        pressReturn(on: overlay)
        for _ in 0..<4 { send(Self.moveDown, to: overlay) }
        pressReturn(on: overlay)

        #expect(ran == [.command(.splitVertical), .command(.newTab)])
    }

    @Test func commandPalette_pressThenDragOff_doesNotRun() {
        var ran: KeyAction?
        let overlay = makeCommandPalette(onRun: { ran = $0 })
        mount(overlay)
        overlay.layoutSubtreeIfNeeded()
        click(rows(in: overlay)[0], landingInside: false)
        #expect(ran == nil, "releasing off the row cancels, like a button drag-off")
    }

    @Test func commandPalette_arrowDownSkipsTheHeaderBetweenGroups() {
        var ran: KeyAction?
        let overlay = makeCommandPalette(onRun: { ran = $0 })
        mount(overlay)
        send(Self.moveDown, to: overlay)
        send(Self.moveDown, to: overlay)
        pressReturn(on: overlay)
        #expect(ran == .command(.newTab))
    }

    @Test func commandPalette_filterFlattensAndFuzzyRanks() {
        var ran: KeyAction?
        let overlay = makeCommandPalette(onRun: { ran = $0 })
        mount(overlay)
        type("close", into: overlay)
        #expect(overlay.numberOfRows() == 1)
        pressReturn(on: overlay)
        #expect(ran == .command(.closePane))
    }

    @Test func commandPalette_anAddressLeadsWithItsOpenRows_andReturnOpensItInANewTab() async {
        var ran: PaletteCommand.Action?
        let overlay = CommandPaletteOverlay(
            commands: { CommandCatalog.commands(tabCount: 1, workspaceCount: 1) }, onRun: { ran = $0 },
            onDismiss: {})
        mount(overlay)

        type("linear.app", into: overlay)
        await waitUntil("the open rows") { self.rows(in: overlay).first?.title == "Open linear.app in New Tab" }

        #expect(
            rows(in: overlay).prefix(5).map(\.title) == [
                "Open linear.app in New Tab", "Open linear.app in New Pane Left", "Open linear.app in New Pane Right",
                "Open linear.app in New Pane Up", "Open linear.app in New Pane Down",
            ])
        pressReturn(on: overlay)
        #expect(ran == .openPage(address: "linear.app", placement: .newTab))
    }

    @Test func commandPalette_aCommandSearch_listsNoOpenRows() {
        let overlay = catalogPalette()
        mount(overlay)

        type("new page", into: overlay)

        #expect(rows(in: overlay).allSatisfy { !$0.title.hasPrefix("Open ") || $0.title.hasPrefix("Open Workspace") })
        #expect(rows(in: overlay).first?.title.hasPrefix("New Page") == true)
    }

    private func catalogPalette(
        matching keep: @escaping (PaletteCommand) -> Bool = { _ in true }
    ) -> CommandPaletteOverlay {
        CommandPaletteOverlay(
            commands: { CommandCatalog.commands(tabCount: 3, workspaceCount: 1).filter(keep) }, onRun: { _ in },
            onDismiss: {})
    }

    private func details(in overlay: PaletteOverlay) -> [String: String] {
        Dictionary(
            rows(in: overlay).map { ($0.title, $0.detailLabel.isHidden ? "" : $0.detail) },
            uniquingKeysWith: { first, _ in first })
    }

    @Test func commandPalette_filtering_namesEachRowsCategory() {
        let overlay = catalogPalette { $0.title == "Close Tab" || $0.title == "Close Pane" || $0.title == "New Tab" }
        mount(overlay)
        type("close", into: overlay)

        let shown = details(in: overlay)
        #expect(shown["Close Tab"] == "Tabs")
        #expect(shown["Close Pane"] == "Panes")
        #expect(!overlay.rowViews.contains { $0 is PaletteSectionHeader }, "a filtered list has no headers")
    }

    @Test func commandPalette_emptyQuery_groupsUnderHeadersWithNoDetail() {
        let overlay = makeCommandPalette()
        mount(overlay)
        type("close", into: overlay)
        type("", into: overlay)

        #expect(overlay.rowViews.contains { $0 is PaletteSectionHeader })
        #expect(Set(details(in: overlay).values) == [""], "a header already names the category")
    }

    @Test func commandPalette_everyRowLeadsWithItsCommandsChip() {
        let overlay = catalogPalette()
        mount(overlay)
        let commands = CommandCatalog.commands(tabCount: 3, workspaceCount: 1)
        let shown = rows(in: overlay)
        #expect(shown.count == commands.count)
        for (row, command) in zip(shown, commands) {
            #expect(row.title == command.title)
            #expect(row.content.leading == .process(command.icon), Comment(rawValue: command.title))
        }
    }

    @Test func commandPalette_aToolFloatsChipDrawsItsConfiguredIcon() throws {
        let overlay = catalogPalette { $0.title == ToolFloat.scratch.title }
        mount(overlay)
        let scratch = try #require(rows(in: overlay).first { $0.title == ToolFloat.scratch.title })
        let chip = try #require(scratch.processBadgeForTesting, "a float row leads with a chip")

        #expect(chip.process.mark == ToolFloat.scratch.icon)
        #expect(chip.iconImageForTesting != nil, "the chip draws nothing for the float's icon")
        type("scratch", into: overlay)
        #expect(scratch.detail == CommandCategory.tools.title)
    }

    @Test func commandPalette_scrollModeAndFindRowsWearTheirOwnChips() throws {
        let targets: [(String, ProcessIcon)] = [("Scroll Mode", .scrollMode), ("Find in Scrollback", .find)]
        let titles = Set(targets.map(\.0))
        let overlay = catalogPalette { titles.contains($0.title) }
        mount(overlay)
        let shown = rows(in: overlay)
        for (title, icon) in targets {
            let row = try #require(shown.first { $0.title == title }, Comment(rawValue: title))
            let chip = try #require(row.processBadgeForTesting, Comment(rawValue: title))
            #expect(chip.process == icon, Comment(rawValue: title))
            #expect(chip.iconImageForTesting != nil, "\(title)'s mark \(icon.mark) is not in the bundle")
        }
    }

    @Test func aToolFloatWhoseIconDrawsNothing_fallsBackToTheToolsChip() {
        let typo = ToolFloat(
            id: "typo", order: 1, title: "Typo", icon: "hammer.fil", command: "", dir: nil, widthFraction: 0.5,
            heightFraction: 0.5, requiresGitRepo: false, persist: .ephemeral, toggle: KeyChord(command: true, key: "y"))
        #expect(ProcessIcon.toolFloat(typo) == nil)
        #expect(ProcessIcon.toolFloat(.scratch) != nil)
        let command = PaletteCommand(
            title: typo.title, shortcut: "", category: .tools, chord: .toggleFloat(typo.id),
            ownIcon: ProcessIcon.toolFloat(typo))
        #expect(command.icon == CommandCategory.tools.icon)
    }

    @Test func commandCategory_everyChipsMarkIsBundled() {
        for category in CommandCategory.allCases {
            #expect(category.icon.image != nil, "\(category.title)'s mark \(category.icon.mark) is not in the bundle")
        }
    }

    @Test func commandPalette_searchingSectionName_surfacesTheWholeSection() {
        let overlay = makeCommandPalette()
        mount(overlay)
        type("panes", into: overlay)
        #expect(overlay.numberOfRows() == 2, "the section name surfaces every command in that section")
    }

    @Test func commandPalette_titleMatchOutranksCategoryOnlyMatch() {
        var ran: KeyAction?
        let commands = [
            PaletteCommand(title: "Open Settings", shortcut: "⌘,", category: .app, chord: .command(.openSettings)),
            PaletteCommand(
                title: "Write Screen to File and Open", shortcut: "", category: .terminal,
                chord: .command(.writeScreenFileOpen)),
        ]
        let overlay = CommandPaletteOverlay(
            commands: { commands },
            onRun: { if case .chord(let chord) = $0 { ran = chord } }, onDismiss: {})
        mount(overlay)
        type("ap", into: overlay)
        #expect(overlay.numberOfRows() == 2, "Write Screen to File and Open by title, Open Settings by category")
        pressReturn(on: overlay)
        #expect(ran == .command(.writeScreenFileOpen))
    }

    private func workspace(_ title: String, path: URL = FileManager.default.temporaryDirectory) -> Workspace {
        Workspace(
            title: title, path: path, tabs: [], env: [:])
    }

    private func workspaceRow(_ title: String, in overlay: RepoPickerOverlay) -> WorkspacePickerRowView {
        overlay.rowViews.compactMap { $0 as? WorkspacePickerRowView }.first { $0.title == title }!
    }

    private func makeRepoPicker(
        entries: [Workspace],
        onChoose: @escaping (Workspace, WorktreeOrigin?) -> Void = { _, _ in },
        onAddWorkspace: @escaping () -> Void = {},
        onNewWorkspace: @escaping (String?) -> Void = { _ in },
        onDismiss: @escaping () -> Void = {}
    ) -> RepoPickerOverlay {
        RepoPickerOverlay(
            entries: entries,
            onChoose: onChoose, onAddWorkspace: onAddWorkspace, onNewWorkspace: onNewWorkspace,
            onDismiss: onDismiss)
    }

    @Test func repoPicker_returnOnAnEmptyQuery_makesANewWorkspace() throws {
        var chosen: Workspace?
        var made = false
        let overlay = makeRepoPicker(
            entries: [workspace("alpha"), workspace("beta")],
            onChoose: { ws, _ in chosen = ws }, onNewWorkspace: { _ in made = true })
        mount(overlay)
        pressReturn(on: overlay)
        #expect(made)
        #expect(chosen == nil)
    }

    @Test func repoPicker_returnOnAQueryThatMatchesNothing_stillMakesAWorkspace() throws {
        var chosen: Workspace?
        var made = false
        let overlay = makeRepoPicker(
            entries: [workspace("alpha"), workspace("beta")],
            onChoose: { ws, _ in chosen = ws }, onNewWorkspace: { _ in made = true })
        mount(overlay)
        type("zzzz", into: overlay)
        pressReturn(on: overlay)
        #expect(made)
        #expect(chosen == nil)
    }

    @Test func aLeadingSpace_isNoPartOfTheQuery() {
        let overlay = makeRepoPicker(entries: [workspace("alpha"), workspace("beta")])
        mount(overlay)
        send(Self.moveDown, to: overlay)
        let selected = overlay.selected

        type(" ", into: overlay)
        #expect(overlay.selected == selected, "a reload would take the selection back to the first row")

        type(" beta", into: overlay)
        #expect(overlay.currentQuery == "beta")
    }

    @Test func repoPicker_downArrowReachesAddRowAndActivatesIt() throws {
        var chosen: Workspace?
        var addOpened = false
        let overlay = makeRepoPicker(
            entries: [workspace("alpha")],
            onChoose: { ws, _ in chosen = ws }, onAddWorkspace: { addOpened = true })
        mount(overlay)
        send(Self.moveDown, to: overlay)
        pressReturn(on: overlay)
        #expect(addOpened)
        #expect(chosen == nil)
    }

    @Test func repoPicker_reusedRows_keepTheirViewsAndFollowTheFilterOrder() {
        let overlay = makeRepoPicker(entries: [workspace("zeta"), workspace("alpha")])
        mount(overlay)
        let built = overlay.rowViews
        let (addRow, header, zetaRow, alphaRow) = (built[2], built[3], built[4], built[5])

        type("a", into: overlay)

        let arranged = rowsStack(in: overlay).arrangedSubviews
        #expect(
            Array(arranged.dropFirst()) == [addRow, header, alphaRow, zetaRow],
            "every listed row is reused, re-ordered by the filter rather than rebuilt")
        #expect((arranged.first as? WorkspacePickerActionRowView)?.title == "New Workspace “a”")
    }

    @Test func repoPicker_clickingAReusedRow_runsWhereItNowSits() {
        var chosen: Workspace?
        let overlay = makeRepoPicker(
            entries: [workspace("alpha"), workspace("beta")], onChoose: { ws, _ in chosen = ws })
        mount(overlay)
        overlay.layoutSubtreeIfNeeded()
        let betaRow = workspaceRow("beta", in: overlay)

        type("bet", into: overlay)
        overlay.layoutSubtreeIfNeeded()

        #expect(rows(in: overlay).contains { $0 === betaRow }, "beta's row must be the reused one")
        click(betaRow)
        #expect(chosen?.title == "beta", "a reused row runs its current index, not the one it was built at")
    }

    @Test func commandPalette_commandsSharingATitle_keepTheirOwnShortcut() {
        var ran: KeyAction?
        let shortcuts: [KeyAction: String] = [.command(.newTab): "⌘T", .toggleFloat("nt"): "⌘⇧J"]
        let overlay = CommandPaletteOverlay(
            commands: {
                [
                    PaletteCommand(title: "New Tab", shortcut: "⌘T", category: .tabs, chord: .command(.newTab)),
                    PaletteCommand(
                        title: "New Tab", shortcut: "⌘⇧J", category: .tools,
                        chord: .toggleFloat("nt")),
                ]
            },
            onRun: { if case .chord(let chord) = $0 { ran = chord } }, onDismiss: {})
        mount(overlay)
        overlay.layoutSubtreeIfNeeded()

        type("new", into: overlay)
        overlay.layoutSubtreeIfNeeded()

        #expect(rows(in: overlay).count == 2)
        for row in rows(in: overlay) {
            let rendered = descendants(of: row).compactMap { ($0 as? KeycapView)?.shortcut }
            click(row)
            #expect(
                rendered == [ran.flatMap { shortcuts[$0] }].compactMap { $0 },
                "the keycap on a row must be the chord that row runs")
        }
    }

    @Test func commandPalette_reusesTheRowOfACommandThatSurvivesTheFilter() {
        let overlay = makeCommandPalette()
        mount(overlay)
        let closeRow = rows(in: overlay)[1]

        type("close", into: overlay)

        #expect(rows(in: overlay).count == 1)
        #expect(rows(in: overlay)[0] === closeRow, "the surviving command keeps its row view")
    }

    @Test func reapplyTheme_rebuildsRowsRatherThanReusingStaleColors() {
        let overlay = makeCommandPalette()
        mount(overlay)
        let before = rows(in: overlay)

        overlay.reapplyThemeTree()

        let after = rows(in: overlay)
        #expect(after.count == before.count)
        #expect(
            zip(before, after).allSatisfy { $0 !== $1 },
            "a theme swap must rebuild every row, not reuse one carrying the old palette")
    }

    @Test func repoPicker_branchAppearsWhenTheBackgroundProbeLands() async throws {
        let repo = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-picker-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        git.repo(at: repo, branch: "feature/zen-450")
        defer { try? FileManager.default.removeItem(at: repo) }

        let overlay = makeRepoPicker(entries: [workspace("repo", path: repo)])
        mount(overlay)
        let row = workspaceRow("repo", in: overlay)
        func showsBranch() -> Bool {
            descendants(of: row).contains { ($0 as? NSTextField)?.stringValue == "feature/zen-450" }
        }
        #expect(!showsBranch(), "nothing has probed the folder yet")

        await waitUntil("the branch to land when the probe does") { showsBranch() }
    }

    @Test func repoPicker_filterNarrowsWorkspacesToTheMatch() throws {
        var chosen: Workspace?
        let overlay = makeRepoPicker(
            entries: [workspace("alpha"), workspace("beta")], onChoose: { ws, _ in chosen = ws })
        mount(overlay)
        type("bet", into: overlay)
        #expect(overlay.numberOfRows() == 3, "New Workspace, This Mac's heading and the one match")
        pressReturn(on: overlay)
        #expect(chosen?.title == "beta", "a query that matches takes the selection off New Workspace")
    }

    @Test func commandPalette_refreshCommands_preservesSelectionAndDropsStaleEntries() {
        var workspaceCount = 3
        var ran: KeyAction?
        let overlay = CommandPaletteOverlay(
            commands: { CommandCatalog.commands(tabCount: 1, workspaceCount: workspaceCount) },
            onRun: { if case .chord(let chord) = $0 { ran = chord } }, onDismiss: {})
        mount(overlay)
        type("select workspace", into: overlay)
        #expect(overlay.numberOfRows() == 3)

        send(#selector(NSResponder.moveDown(_:)), to: overlay)
        let second = overlay.selected
        #expect(second == 1)

        overlay.refreshCommands()
        #expect(overlay.selected == second)

        workspaceCount = 2
        overlay.refreshCommands()
        #expect(overlay.numberOfRows() == 2)
        #expect(overlay.selected == second)

        workspaceCount = 1
        overlay.refreshCommands()
        #expect(overlay.numberOfRows() == 1)
        pressReturn(on: overlay)
        #expect(ran == .selectWorkspace(1))
    }
}
