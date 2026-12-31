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

        init(_ example: PickerExample) {
            picker = PickerFixtures.picker(
                example, report: { [unowned self] in reports.append($0) }, onCancel: { [unowned self] in cancels += 1 })
        }

        var selectable: [Int] { (0..<picker.numberOfRows()).filter { picker.isSelectable(at: $0) } }

        // What the listed rows would do, in order, leaving the reports as they were.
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

    @Test func workspacesFilterAndOfferANewOneWhenNothingMatches() {
        let sample = Sample(.workspaces)
        #expect(
            sample.offers() == [
                "New Workspace", "Add Workspace", "Switch to Pulse", "Switch to incident-history",
                "Switch to outage-alerts", "Switch to Docs", "Switch to Pulse API", "Switch to retry-backoff",
                "Switch to Infrastructure", "Switch to Website",
            ])
        sample.type("docs")
        #expect(sample.offers().contains("Switch to Docs"))
        #expect(!sample.offers().contains("Switch to Infrastructure"))
        sample.type("zzzz")
        #expect(sample.offers() == ["New Workspace “zzzz”"])
        sample.pressReturn()
        #expect(sample.reports == ["New Workspace “zzzz”"])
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
    }

    @Test func theScreenKeepsTheChosenPickerAcrossVisits() throws {
        let screen = PickersScreen()
        func visit() throws -> PickersView {
            let context = OnboardingScreenContext(
                lifetime: ShowcaseLifetime(clock: ManualClock()), direction: .forward, advance: {})
            return try #require(screen.mount(context).content as? PickersView)
        }
        let first = try visit()
        first.picker.queryField.stringValue = "docs"
        #expect(screen.selected == .commands)
        first.select(.workspaces)
        #expect(screen.selected == .workspaces)
        #expect(try visit().selected == .workspaces)
        first.select(.commands)
        #expect(first.picker.currentQuery.isEmpty)
    }
}
