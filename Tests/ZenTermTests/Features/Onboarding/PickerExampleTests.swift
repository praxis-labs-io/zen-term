import AppKit
import Testing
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

        var titles: [String] { picker.rowViews.compactMap { ($0 as? ListRow)?.title } }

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
            Array(sample.titles.dropFirst(2)) == [
                "Pulse", "incident-history", "outage-alerts", "Docs", "Pulse API", "retry-backoff",
                "Infrastructure", "Website",
            ])
        sample.type("docs")
        #expect(sample.titles.contains("Docs"))
        #expect(!sample.titles.contains("Infrastructure"))
        sample.type("zzzz")
        #expect(sample.titles == ["New Workspace “zzzz”"])
        sample.pressReturn()
        #expect(sample.reports == ["New Workspace “zzzz”"])
    }

    @Test func agentsFilterArrowsAndReturn() {
        let sample = Sample(.agents)
        sample.type("outage")
        #expect(sample.titles == ["Build the status page", "Test outage alerts"])
        sample.type("")
        for _ in 0..<3 { sample.press(#selector(NSResponder.moveDown(_:))) }
        sample.pressReturn()
        sample.press(#selector(NSResponder.moveUp(_:)))
        sample.pressReturn()
        #expect(sample.reports == ["Focus Deploy to staging", "Focus Check the chart on a narrow screen"])
        sample.type("zzzz")
        #expect(sample.titles.isEmpty)
        sample.pressReturn()
        #expect(sample.reports.count == 2)
    }

    @Test func commandsFilterAndReportInsteadOfRunning() {
        let sample = Sample(.commands)
        sample.type("awake")
        #expect(sample.titles == ["Keep Awake"])
        sample.pressReturn()
        #expect(sample.reports == ["Run Keep Awake"])
        sample.type("zzzz")
        #expect(sample.titles.isEmpty)
        sample.pressReturn()
        #expect(sample.reports.count == 1)
    }

    @Test(arguments: PickerExample.allCases)
    func everyRowOnlyReports(_ example: PickerExample) {
        let sample = Sample(example)
        let rows = sample.picker.rowViews.indices.filter { sample.picker.isSelectable(at: $0) }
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
        #expect(sample.titles.isEmpty)
    }

    @Test func theUsersFavoritesStayOutOfTheSample() {
        var config = GeneralConfig.builtIn
        config.favoriteCommands = [.toggleAgentPicker]
        AppConfig.state.general = config
        #expect(Sample(.commands).titles.first == "Open Workspace Picker")
    }

    @Test func shortcutsFollowTheKeymap() {
        var config = GeneralConfig.builtIn
        config.keymap = [Chord(command: true, key: "j"): .toggleRepoPicker]
        AppConfig.state.general = config
        #expect(PickerExample.workspaces.shortcut == Chord(command: true, key: "j").displayGlyph)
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
        first.select(.commands)
        #expect(screen.selected == .commands)
        #expect(try visit().selected == .commands)
        first.select(.workspaces)
        #expect(first.picker.queryField.stringValue.isEmpty)
    }
}
