import AppKit
import Testing
import ZenTermAppTestSupport
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
@Suite(.leakChecked, .reducedMotion)
struct PaletteShellTests {
    private final class StubPalette: PaletteOverlay {
        struct Entry {
            let title: String
            let action: String?
            let hasMoreActions: Bool
        }

        let all: [Entry]
        private(set) var shown: [Entry]

        init(_ entries: [Entry]) {
            all = entries
            shown = entries
            super.init(placeholder: "Search stubs", emptyText: "No stubs") {}
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func numberOfRows() -> Int { shown.count }

        override func makeRow(at index: Int) -> PaletteRowView {
            SelectableRowView(ListRow.Content(title: shown[index].title))
        }

        override func applyFilter(query: String) {
            shown = query.isEmpty ? all : all.filter { $0.title.localizedCaseInsensitiveContains(query) }
        }

        override func activate(index: Int, modifiers: NSEvent.ModifierFlags) {}

        override func returnAction(at index: Int) -> String? { shown[index].action }

        override var offersActions: Bool { true }

        override func menuGroups(at index: Int) -> [[RowMenu.Item]] {
            let run = RowMenu.Item(title: "Run", shortcut: .returnKey) {}
            return shown[index].hasMoreActions ? [[run], [RowMenu.Item(title: "More", shortcut: nil) {}]] : [[run]]
        }
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func mount(_ overlay: PaletteOverlay) {
        overlay.translatesAutoresizingMaskIntoConstraints = true
        overlay.frame = NSRect(x: 0, y: 0, width: 700, height: 560)
        overlay.layoutSubtreeIfNeeded()
    }

    private func searchField(in overlay: PaletteOverlay) throws -> NSTextField {
        try #require(descendants(of: overlay).compactMap { $0 as? NSTextField }.first { $0.delegate === overlay })
    }

    private func bar(in overlay: PaletteOverlay) throws -> HintFooter {
        try #require(descendants(of: overlay).compactMap { $0 as? HintFooter }.first)
    }

    private func barText(in overlay: PaletteOverlay) throws -> [String] {
        func read(_ view: NSView) -> [String] {
            if view.isHidden { return [] }
            if let keycap = view as? KeycapView { return [keycap.shortcut] }
            if let label = view as? NSTextField { return [label.stringValue] }
            return view.subviews.flatMap(read)
        }
        return read(try bar(in: overlay))
    }

    private func press(_ selector: Selector, in overlay: PaletteOverlay) throws {
        _ = overlay.control(try searchField(in: overlay), textView: NSTextView(), doCommandBy: selector)
    }

    private func type(_ query: String, into overlay: PaletteOverlay) throws {
        let field = try searchField(in: overlay)
        field.stringValue = query
        overlay.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
    }

    private func makeStub() -> StubPalette {
        StubPalette([
            .init(title: "Alpha", action: "Run", hasMoreActions: false),
            .init(title: "Beta", action: "Open", hasMoreActions: true),
            .init(title: "Gamma", action: "Switch", hasMoreActions: false),
        ])
    }

    @Test func theBar_namesTheSelectedRowsReturnAction_labelThenKey() throws {
        let overlay = makeStub()
        mount(overlay)

        #expect(try barText(in: overlay) == ["Run", "⏎"])
    }

    @Test func theBar_followsTheSelection_showingActionsOnlyWhereARowHasMore() throws {
        let overlay = makeStub()
        mount(overlay)

        try press(#selector(NSResponder.moveDown(_:)), in: overlay)
        #expect(try barText(in: overlay) == ["Open", "⏎", "Actions", "⌘K"])

        try press(#selector(NSResponder.moveDown(_:)), in: overlay)
        #expect(try barText(in: overlay) == ["Switch", "⏎"], "Actions leaves with the row that had it")

        try press(#selector(NSResponder.moveUp(_:)), in: overlay)
        #expect(try barText(in: overlay) == ["Open", "⏎", "Actions", "⌘K"])
    }

    @Test func theBar_followsThePointer() throws {
        let overlay = makeStub()
        mount(overlay)
        let rows = descendants(of: overlay).compactMap { $0 as? SelectableRowView }

        rows[2].onPointerEnter?()

        #expect(try barText(in: overlay) == ["Switch", "⏎"])
    }

    @Test func theBar_followsTheFilter_andEmptiesWithNoMatch() throws {
        let overlay = makeStub()
        mount(overlay)

        try type("gam", into: overlay)
        #expect(try barText(in: overlay) == ["Switch", "⏎"])

        try type("zzz", into: overlay)
        #expect(try barText(in: overlay) == [], "nothing to run, so the bar names nothing")
    }

    private func emptyState(in overlay: PaletteOverlay) -> String? {
        descendants(of: overlay).compactMap { $0 as? EmptyStateLabel }.first { !$0.isHidden }?.stringValue
    }

    @Test func theEmptyState_keepsAPanelsFixedText_forAnyQuery_unlessThePanelSuppliesItsOwn() throws {
        let stub = StubPalette([])
        mount(stub)
        #expect(emptyState(in: stub) == "No stubs", "no rows and no query")
        try type("zzz", into: stub)
        #expect(emptyState(in: stub) == "No stubs", "no match")

        let palette = CommandPaletteOverlay(
            commands: { [PaletteCommand(title: "New Tab", shortcut: "", category: .tabs, chord: .command(.newTab))] },
            onRun: { _ in }, onDismiss: {})
        mount(palette)
        try type("zzz", into: palette)
        #expect(emptyState(in: palette) == "No matching commands")
    }

    private func command(_ number: Int) -> PaletteCommand {
        PaletteCommand(title: "Command \(number)", shortcut: "", category: .tabs, action: .editToolFloat(.scratch))
    }

    @Test func aLongCommandListOpensWithTheRowsInView_andFillsInTheRest() {
        let clock = ManualClock()
        let commands = (1...80).map(command)
        let palette = CommandPaletteOverlay(
            commands: { commands }, onRun: { _ in }, fillsInOn: clock, onDismiss: {})
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 700, height: 560))
        host.addSubview(palette)
        mount(palette)
        let atOpen = palette.rowViews.count
        #expect(atOpen < 80)

        palette.animateIn()
        clock.advance(by: 1)

        #expect(palette.rowViews.count == palette.numberOfRows())
        #expect(palette.rowViews.count > atOpen)
    }

    @Test func aTypedAddress_offersAPage_onlyWhileOneCanOpen() async throws {
        var opensPages = false
        let palette = CommandPaletteOverlay(
            commands: { [] }, opensPages: { opensPages }, onRun: { _ in }, onDismiss: {})
        mount(palette)

        try type("linear.app", into: palette)
        await palette.pageLookup?.value
        #expect(palette.numberOfRows() == 0)

        opensPages = true
        palette.reapplyKeymap()
        await palette.pageLookup?.value
        #expect(palette.numberOfRows() > 0)

        opensPages = false
        palette.reapplyKeymap()
        #expect(palette.numberOfRows() == 0)
    }

    @Test func aQueryTypedBeforeTheListFillsIn_searchesEveryCommand() throws {
        let commands = (1...80).map(command)
        let palette = CommandPaletteOverlay(
            commands: { commands }, onRun: { _ in }, fillsInOn: ManualClock(), onDismiss: {})
        mount(palette)

        try type("Command 80", into: palette)

        #expect(palette.rowViews.count == palette.numberOfRows())
        #expect(palette.numberOfRows() > 0)
    }
}
