import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
@Suite(.leakChecked, .reducedMotion)
struct AgentPickerOverlayTests {
    private let home = SidebarAgentItem.Place(name: "zen-term", order: 0)
    private let notes = SidebarAgentItem.Place(name: "notes", order: 1)

    private func item(
        _ raw: Int, _ summary: String, role: SidebarAgentItem.Role = .agent, level: Int = 0,
        state: AttentionTone = .working, place: SidebarAgentItem.Place
    ) -> SidebarAgentItem {
        SidebarAgentItem(
            id: SurfaceID(raw: raw), state: state, summary: summary, detail: "", message: nil, role: role,
            level: level, place: place)
    }

    private var family: [SidebarAgentItem] {
        [
            item(1, "Fix the login bug", place: home),
            item(2, "Review the token store", role: .helper, level: 1, state: .blocked, place: home),
            item(3, "process", role: .process, level: 1, place: home),
            item(4, "claude", place: notes),
        ]
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func type(_ query: String, into picker: AgentPickerOverlay) throws {
        let field = try #require(
            descendants(of: picker).compactMap { $0 as? NSTextField }.first { $0.delegate === picker })
        field.stringValue = query
        picker.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
    }

    private func emptyState(in picker: AgentPickerOverlay) -> String? {
        descendants(of: picker).compactMap { $0 as? EmptyStateLabel }.first { !$0.isHidden }?.stringValue
    }

    @Test func search_narrowsTheRows_andAMatchingHelperKeepsItsParent() throws {
        let picker = AgentPickerOverlay(items: family, onFocus: { _ in }, onClose: { _ in }, onDismiss: {})

        try type("token store", into: picker)
        #expect(picker.rowsForTesting == ["# zen-term", "Fix the login bug", "  Review the token store"])

        try type("notes", into: picker)
        #expect(picker.rowsForTesting == ["# notes", "claude"], "a workspace name matches its agents")

        try type("zzzz", into: picker)
        #expect(picker.rowsForTesting == [])
    }

    @Test func aHelpersChildListsUnderThatHelper_andAMatchKeepsEveryRowAboveIt() throws {
        var items = family
        items.insert(item(5, "unit-tests", role: .process, level: 2, place: home), at: 2)
        let picker = AgentPickerOverlay(items: items, onFocus: { _ in }, onClose: { _ in }, onDismiss: {})
        let rows = picker.rowViews.compactMap { $0 as? AgentPickerOverlay.AgentRowView }
        #expect(rows.prefix(3).map(\.surface) == [SurfaceID(raw: 1), SurfaceID(raw: 2), SurfaceID(raw: 5)])
        #expect(rows.prefix(3).map(\.nestingLevelForTesting) == [0, 1, 2])

        try type("unit-tests", into: picker)

        #expect(
            picker.rowsForTesting == ["# zen-term", "Fix the login bug", "  Review the token store", "    unit-tests"])
    }

    @Test func aWindowWithNoAgents_saysNoneAreRunning_andAQueryWithNoMatchSaysSo() throws {
        let picker = AgentPickerOverlay(items: [], onFocus: { _ in }, onClose: { _ in }, onDismiss: {})
        #expect(emptyState(in: picker) == AgentPickerOverlay.noAgentsText)

        try type("zzzz", into: picker)
        #expect(emptyState(in: picker) == "No matching agents")

        try type("", into: picker)
        #expect(emptyState(in: picker) == AgentPickerOverlay.noAgentsText)
    }

    @Test func onAnAgentThatCannotClose_theBarOffersFocusAlone_andClosePaneDoesNothing() {
        withClosePaneBound(to: [Chord(command: true, key: "w")]) {
            var closed: [SurfaceID] = []
            let picker = AgentPickerOverlay(
                items: family, onFocus: { _ in }, onClose: { closed.append($0) }, onDismiss: {})

            #expect(picker.barHintsForTesting.map(\.label) == [AgentPickerOverlay.returnAction])
            #expect(!press(.closePane, in: picker))
            #expect(closed.isEmpty)
        }
    }

    @Test func closePane_closesTheSelectedAgent_notTheOneOnScreen() {
        var closed: [SurfaceID] = []
        let picker = AgentPickerOverlay(
            items: closableFamily, onScreen: SurfaceID(raw: 1), onFocus: { _ in }, onClose: { closed.append($0) },
            onDismiss: {})

        #expect(press(.closePane, in: picker))
        #expect(!press(.closeTab, in: picker))

        #expect(closed == [SurfaceID(raw: 2)])
    }

    @Test func theBar_offersCloseWithTheKeymapsShortcut_andFollowsARebind() {
        withClosePaneBound(to: [Chord(command: true, key: "w")]) {
            let picker = AgentPickerOverlay(
                items: closableFamily, onFocus: { _ in }, onClose: { _ in }, onDismiss: {})
            let labels = [AgentPickerOverlay.returnAction, AgentPickerOverlay.closeAction]
            #expect(picker.barHintsForTesting.map(\.label) == labels)
            #expect(picker.barHintsForTesting.last?.keys == "⌘W")

            bindClosePane(to: [Chord(control: true, key: "x")])
            picker.reapplyKeymap()
            #expect(picker.barHintsForTesting.map(\.label) == labels)
            #expect(picker.barHintsForTesting.last?.keys == "⌃X")

            bindClosePane(to: [])
            picker.reapplyKeymap()
            #expect(picker.barHintsForTesting.map(\.label) == [AgentPickerOverlay.returnAction])
        }
    }

    @Test func opening_thenReturn_focusesTheFirstAgentThatNeedsAnAnswer() {
        var offline = item(2, "Offline", state: .blocked, place: home)
        offline.offlineState = .unreachable
        let items = [
            item(1, "On screen", state: .blocked, place: home),
            offline,
            item(3, "Working", place: home),
            item(4, "First waiting", state: .done, place: notes),
            item(5, "Second waiting", state: .blocked, place: notes),
        ]
        var focused: [SurfaceID] = []
        let picker = AgentPickerOverlay(
            items: items, onScreen: SurfaceID(raw: 1), onFocus: { focused.append($0) }, onClose: { _ in },
            onDismiss: {})

        picker.activate(index: picker.selected, modifiers: [])

        #expect(focused == [SurfaceID(raw: 4)])
    }

    @Test func openedFromAnAgentsFloat_skipsThatAgent_notThePaneUnderIt() {
        let items = [
            item(1, "Under the float", state: .blocked, place: home),
            item(2, "In the float", role: .helper, level: 1, state: .blocked, place: home),
        ]
        let select = { (items: [SidebarAgentItem]) in
            let picker = AgentPickerOverlay(
                items: items, onScreen: SurfaceID(raw: 1), leaving: SurfaceID(raw: 2), onFocus: { _ in },
                onClose: { _ in }, onDismiss: {})
            return picker.rowIdentity(at: picker.selected)
        }

        #expect(select(items) == AnyHashable(SurfaceID(raw: 1)))
        #expect(
            select([item(1, "Under the float", place: home), items[1], item(3, "Next", state: .blocked, place: notes)])
                == AnyHashable(SurfaceID(raw: 3)))
    }

    @Test func onceTheAgentItWasOpenedFromCloses_skipsTheOneOnScreen() throws {
        let items = (1...3).map { item($0, "Agent \($0)", state: .blocked, place: home) }
        let picker = AgentPickerOverlay(
            items: items, onScreen: SurfaceID(raw: 1), leaving: SurfaceID(raw: 1), onFocus: { _ in },
            onClose: { _ in }, onDismiss: {})

        picker.show(Array(items.dropFirst()), machines: [], onScreen: SurfaceID(raw: 2))
        try type("Agent", into: picker)
        try type("", into: picker)

        #expect(picker.rowIdentity(at: picker.selected) == AnyHashable(SurfaceID(raw: 3)))
    }

    @Test func whenTheSelectedAgentLeaves_theNextOneIsSelected() {
        let picker = AgentPickerOverlay(
            items: closableFamily, onScreen: SurfaceID(raw: 1), onFocus: { _ in }, onClose: { _ in }, onDismiss: {})
        picker.activateRow(at: 1)
        #expect(picker.rowsForTesting[picker.selected] == "Fix the login bug", "precondition")

        picker.show(Array(closableFamily.dropFirst()), machines: [], onScreen: SurfaceID(raw: 4))

        #expect(picker.rowsForTesting[picker.selected].contains("Review the token store"))
    }

    @Test func aConfigReload_keepsTheSelectedAgent_soClosePaneStillEndsIt() {
        var closed: [SurfaceID] = []
        let picker = AgentPickerOverlay(
            items: closableFamily, onFocus: { _ in }, onClose: { closed.append($0) }, onDismiss: {})
        picker.activateRow(at: 2)

        picker.reapplyKeymap()

        #expect(press(.closePane, in: picker))
        #expect(closed == [closableFamily[1].id])
    }

    @Test func aConfirm_leavesWithTheAgentItAsksAbout_andStaysWhenAnotherLeaves() {
        let picker = AgentPickerOverlay(items: closableFamily, onFocus: { _ in }, onClose: { _ in }, onDismiss: {})
        picker.activateRow(at: 1)
        #expect(press(.closePane, in: picker))
        picker.presentConfirm(CloseWarning.prompt(closing: .tab)) {}

        picker.show(Array(closableFamily.dropLast()), machines: [], onScreen: nil)
        #expect(picker.confirm.card != nil)

        picker.show(Array(closableFamily.dropFirst()), machines: [], onScreen: nil)
        #expect(picker.confirm.card == nil)
    }

    @Test func aCommandFromZen_neverClosesTheSelectedAgent() {
        #expect(ModalKind.agentPicker.ignoresFromZen(.closePane))
        #expect(!ModalKind.agentPicker.ignoresFromZen(.toggleAgentPicker))
        #expect(!ModalKind.commandPalette.ignoresFromZen(.closePane))
    }

    private var closableFamily: [SidebarAgentItem] {
        family.map { item in
            var closable = item
            closable.canClose = true
            return closable
        }
    }

    private func press(_ chord: ReservedChord, in overlay: any ModalOverlay) -> Bool {
        overlay.handle(chord)
    }

    private func bindClosePane(to chords: [Chord]) {
        var config = GeneralConfig.builtIn
        config.keymap = KeymapDefaults.map.filter { $0.value != .closePane }
        for chord in chords { config.keymap[chord] = .closePane }
        GeneralConfig.setCurrentForTesting(config)
    }

    private func withClosePaneBound(to chords: [Chord], _ body: () -> Void) {
        let original = GeneralConfig.current
        defer { GeneralConfig.setCurrentForTesting(original) }
        bindClosePane(to: chords)
        body()
    }

    @Test func aQuery_selectsTheFirstRowThatMatchesIt_notAnAncestorKeptAboveIt() throws {
        let place = SidebarAgentItem.Place(name: "Zen Term", order: 0)
        let family: [(String, SidebarAgentItem.Role, Int)] = [
            ("Session persistence project ticket sequencing", .agent, 0),
            ("ZEN-1081 server restart after binary replace", .helper, 1),
            ("gate", .process, 2),
            ("gate rerun", .process, 2),
        ]
        let items = family.enumerated().map { index, row in
            item(index + 1, row.0, role: row.1, level: row.2, place: place)
        }
        let picker = AgentPickerOverlay(items: items, onFocus: { _ in }, onClose: { _ in }, onDismiss: {})
        #expect(picker.rowsForTesting[picker.selected] == family[0].0, "no query starts on the first agent")

        try type("gate", into: picker)

        #expect(
            picker.rowsForTesting == ["# Zen Term", family[0].0, "  " + family[1].0, "    gate", "    gate rerun"],
            "precondition: the ancestors stay")
        #expect(picker.rowsForTesting[picker.selected] == "    gate")
    }

    private var onTwoMachines: [SidebarAgentItem] {
        [
            item(1, "Fix the login bug", place: home),
            item(2, "Tag the notes", place: SidebarAgentItem.Place(name: "notes", order: 1, machine: "air-id")),
        ]
    }

    @Test func withTwoMachines_eachHeaderNamesItsMachine() {
        let picker = AgentPickerOverlay(
            items: onTwoMachines, machines: [(id: nil, name: "pro"), (id: "air-id", name: "air")], onFocus: { _ in },
            onClose: { _ in }, onDismiss: {})

        #expect(picker.rowsForTesting == ["# zen-term · pro", "Fix the login bug", "# notes · air", "Tag the notes"])
    }

    @Test func withOneMachine_aHeaderIsTheWorkspaceAlone() {
        let picker = AgentPickerOverlay(
            items: family, machines: [(id: nil, name: "pro")], onFocus: { _ in }, onClose: { _ in }, onDismiss: {})

        #expect(picker.rowsForTesting.filter { $0.hasPrefix("#") } == ["# zen-term", "# notes"])
    }

    @Test func typingAMachinesName_keepsOnlyItsAgents() throws {
        let picker = AgentPickerOverlay(
            items: onTwoMachines, machines: [(id: nil, name: "pro"), (id: "air-id", name: "air")], onFocus: { _ in },
            onClose: { _ in }, onDismiss: {})

        try type("air", into: picker)

        #expect(picker.rowsForTesting == ["# notes · air", "Tag the notes"])
    }

    @Test func anAgentsName_showsWithItsTitle_notInTheTrailingColumn() {
        var item = SidebarAgentItem(
            id: SurfaceID(raw: 1), state: .working, summary: "Fix the login bug", detail: "zen-term", message: nil)
        item.agentLabel = "Codex"
        let row = AgentPickerOverlay.AgentRowView(item)
        row.frame = NSRect(x: 0, y: 0, width: PaletteOverlay.width, height: ChromeMetrics.Height.lg)
        row.layoutSubtreeIfNeeded()

        let fields = descendants(of: row).compactMap { $0 as? NSTextField }
        #expect(fields.contains { $0.stringValue == "Fix the login bug" })
        #expect(fields.contains { $0.stringValue == "Codex" }, "the agent's name is not shown")
        #expect(row.detail == "", "the trailing column holds no qualifier")
    }
}
