import AppKit
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@Suite(.leakChecked, .reducedMotion, .scopedAppConfig)
struct PickerExampleTests {
    private final class Sample {
        var reports: [String] = []
        var cancels = 0
        private(set) var picker: PaletteOverlay!

        init(_ example: PickerExample, open: OpenWorkspaces = .home) {
            picker = PickerFixtures.picker(
                example, open: { open }, report: { [unowned self] in reports.append($0) },
                onCancel: { [unowned self] in cancels += 1 })
        }

        var selectable: [Int] { (0..<picker.numberOfRows()).filter { picker.isSelectable(at: $0) } }

        func offers() -> [String] {
            let before = reports
            for index in selectable { picker.activateRow(at: index) }
            defer { reports = before }
            return Array(reports.dropFirst(before.count))
        }

        func type(_ query: String) {
            picker.queryField.stringValue = query
            picker.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        }

        func press(_ command: Selector) {
            _ = picker.control(picker.queryField, textView: NSTextView(), doCommandBy: command)
        }

        func pressReturn() { press(#selector(NSResponder.insertNewline(_:))) }
    }

    private static func workspace(_ id: Int, _ name: String) -> RunningWorkspace {
        RunningWorkspace(
            window: 0, id: WorkspaceID(raw: id), name: name, folder: URL(fileURLWithPath: "/Examples/\(name)"),
            isWorktree: false, removedWorktreeName: nil)
    }

    @Test func workspacesAreTheOnesOpenAndOfferANewOneWhenNothingMatches() {
        let sample = Sample(.workspaces, open: OpenWorkspaces([Self.workspace(1, "Pulse"), Self.workspace(2, "Docs")]))
        #expect(sample.offers() == ["New Workspace", "Add Workspace", "Switch to Pulse", "Switch to Docs"])
        sample.type("docs")
        #expect(sample.offers().contains("Switch to Docs"))
        #expect(!sample.offers().contains("Switch to Pulse"))
        sample.type("zzzz")
        #expect(sample.offers() == ["New Workspace “zzzz”"])
        sample.pressReturn()
        #expect(sample.reports == ["New Workspace “zzzz”"])
    }

    @Test func stagedAndClosedFoldersAppearOnceAndPreviewOpening() {
        let local = Self.workspace(1, "Notes")
        var remote = Self.workspace(2, "Docs")
        remote.machine = "Lab"
        let running = Self.workspace(3, "Pulse")
        let sample = Sample(
            .workspaces,
            open: OpenWorkspaces([local, remote, running], opening: [WorkspaceID(raw: 1), WorkspaceID(raw: 2)]))
        let offers = sample.offers().filter { $0.hasPrefix("Open ") || $0.hasPrefix("Switch to ") }
        #expect(offers.sorted() == ["Open Docs", "Open Notes", "Switch to Pulse"])
    }

    @Test func noOpenWindowListsHome() {
        #expect(Sample(.workspaces).offers() == ["New Workspace", "Add Workspace", "Switch to Home"])
    }

    @Test func agentsFilterArrowsAndReturn() {
        let sample = Sample(.agents)
        sample.type("outage")
        #expect(sample.offers() == ["Focus Build the status page", "Focus Test outage alerts"])
        sample.type("")
        sample.press(#selector(NSResponder.moveDown(_:)))
        sample.pressReturn()
        sample.press(#selector(NSResponder.moveUp(_:)))
        sample.pressReturn()
        #expect(sample.reports == ["Focus Draft the release notes", "Focus Deploy to staging"])
        sample.type("zzzz")
        #expect(sample.offers().isEmpty)
        sample.pressReturn()
        #expect(sample.reports.count == 2)
    }

    @Test func commandsFilterAndReportInsteadOfRunning() {
        let sample = Sample(.commands)
        sample.type("awake")
        #expect(sample.offers() == ["Run Keep Awake"])
        sample.pressReturn()
        #expect(sample.reports == ["Run Keep Awake"])
        sample.type("zzzz")
        #expect(sample.offers().isEmpty)
        sample.pressReturn()
        #expect(sample.reports.count == 1)
    }

    @Test(arguments: PickerExample.allCases)
    func everyRowOnlyReports(_ example: PickerExample) {
        let sample = Sample(example)
        let rows = sample.selectable
        #expect(!rows.isEmpty)
        for index in rows { sample.picker.activateRow(at: index) }
        #expect(sample.reports.count == rows.count)
        #expect(sample.cancels == 0)
    }

    @Test(arguments: PickerExample.allCases)
    func samplesOfferNoActionsAndIgnoreTheBackdrop(_ example: PickerExample) {
        let sample = Sample(example)
        #expect(!sample.picker.owns(PaletteOverlay.actionsChord))
        sample.picker.dismiss()
        #expect(sample.cancels == 0)
        sample.picker.cancel()
        #expect(sample.cancels == 1)
    }

    @Test(arguments: PickerExample.allCases)
    func switchingBackStartsAtTheFirstRow(_ example: PickerExample) {
        let sample = Sample(example)
        let first = sample.picker.selected
        sample.press(#selector(NSResponder.moveDown(_:)))
        sample.picker.resetQuery()
        #expect(sample.picker.selected == first)
    }

    @Test func aTypedAddressOffersNoPage() throws {
        let sample = Sample(.commands)
        sample.type("example.com")
        let palette = try #require(sample.picker as? CommandPaletteOverlay)
        #expect(palette.pageLookup == nil)
        #expect(sample.offers().isEmpty)
    }

    @Test func theUsersFavoritesStayOutOfTheSample() {
        var config = LoadedConfig.builtIn
        config.general.favoriteCommands = [.command(.toggleAgentPicker)]
        AppConfig.state.config = config
        #expect(Sample(.commands).offers().first == "Run Open Workspace Picker")
    }

    @Test func shortcutsFollowTheKeymap() {
        var config = LoadedConfig.builtIn
        config.keymap = [KeyChord(command: true, key: "j"): .command(.toggleWorkspacePicker)]
        AppConfig.state.config = config
        #expect(PickerExample.workspaces.shortcut == KeyChord(command: true, key: "j").displayGlyph)
        #expect(PickerExample.agents.shortcut.isEmpty)
        #expect(StepShortcut.allCases.map(\.keys) == [KeyChord(command: true, key: "j").displayGlyph, nil, nil, nil])
    }

    @Test func theScreenOpensOnWorkspacesAndKeepsTheChosenPickerAcrossVisits() throws {
        let screen = PickersScreen(open: { .home })
        func visit() throws -> PickersView {
            let context = OnboardingStepContext(
                lifetime: ShowcaseLifetime(clock: ManualClock()), direction: .forward)
            return try #require(screen.mount(context).view as? PickersView)
        }
        let first = try visit()
        #expect(first.selected == .workspaces)
        first.picker.queryField.stringValue = "docs"
        first.select(.commands)
        #expect(first.picker.currentQuery.isEmpty)
        #expect(try visit().selected == .commands)
    }

    @Test func tabReachesTheFieldOfThePickerOnShow() throws {
        let view = PickersView(selected: .workspaces, open: { .home }, onSelect: { _ in })
        let first = view.picker.queryField
        #expect(view.focusStops.last === first)
        view.select(.agents)
        #expect(view.focusStops.last === view.picker.queryField)
        #expect(view.picker.queryField !== first)
    }

    @Test func aWindowThatOpensLateBringsItsWorkspaces() {
        var open = OpenWorkspaces.home
        let view = PickersView(selected: .workspaces, open: { open }, onSelect: { _ in })
        let rows = view.picker.numberOfRows()
        open = OpenWorkspaces([Self.workspace(1, "Pulse"), Self.workspace(2, "Docs")])
        view.refresh()
        #expect(view.picker.numberOfRows() == rows + 1)
    }

    @Test func aRebindReachesAStepOnShow() {
        let row = StepShortcutRow(.switchWorkspace)
        #expect(!row.isHidden)
        var config = LoadedConfig.builtIn
        config.keymap = [:]
        AppConfig.state.config = config
        NotificationCenter.default.post(name: .configDidChange, object: nil)
        #expect(row.isHidden)
    }

    @Test func escapeClearsTheSearchAndNothingElse() {
        let view = PickersView(selected: .commands, open: { .home }, onSelect: { _ in })
        view.picker.queryField.stringValue = "awake"
        view.picker.cancel()
        #expect(view.picker.currentQuery.isEmpty)
        view.picker.cancel()
        #expect(view.selected == .commands)
    }
}
