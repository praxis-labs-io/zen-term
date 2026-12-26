import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@MainActor
@Suite(.leakChecked, ReducedMotion(enabled: false))
struct PaletteTransitionTests {
    private final class Picker: PaletteOverlay {
        var titles: [String]
        private var shown: [String] = []
        private(set) var ran: [String] = []

        init(_ titles: [String]) {
            self.titles = titles
            super.init(placeholder: "Search", emptyText: "None") {}
            applyFilter(query: "")
            refreshRows()
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func numberOfRows() -> Int { shown.count }
        override func makeRow(at index: Int) -> PaletteRowView {
            SelectableRowView(ListRow.Content(title: shown[index]))
        }
        override func rowIdentity(at index: Int) -> AnyHashable? { shown[index] }
        override func applyFilter(query: String) {
            shown = titles.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
        }
        override func activate(index: Int, modifiers: NSEvent.ModifierFlags) { ran.append(shown[index]) }

        func show(_ next: [String], animated: Bool = false) {
            titles = next
            applyFilter(query: currentQuery)
            refreshRows(animated: animated)
        }
    }

    private let host = NSView(frame: NSRect(x: 0, y: 0, width: 700, height: 560))

    private func mount(_ picker: Picker) {
        picker.translatesAutoresizingMaskIntoConstraints = true
        picker.frame = host.bounds
        host.addSubview(picker)
    }

    private func switching(from old: Picker, to next: Picker) {
        mount(old)
        mount(next)
        next.takePlace(of: old)
    }

    // AppKit lets go of a removed view on a later turn of the main queue, never within the one that removed it.
    private func nextMainTurn() async {
        await withCheckedContinuation { turn in OperationQueue.main.addOperation { turn.resume() } }
    }

    private func press(_ selector: Selector, in picker: Picker) {
        _ = picker.control(NSTextField(), textView: NSTextView(), doCommandBy: selector)
    }

    @Test func rowsStartInOrder_andTheLongestWaitIsCapped() {
        let delays = (0..<40).map(Motion.Palette.delay(ofRow:))

        #expect(delays[0] == 0)
        #expect(delays[1] == Motion.Palette.stagger)
        #expect(delays == delays.sorted())
        #expect(delays.max() == Motion.Palette.longestDelay)
    }

    @Test func aReplacedPicker_isReleased() {
        weak let old: Picker?
        let next = Picker(["Beta"])
        old = autoreleasepool {
            let picker = Picker(["Alpha"])
            switching(from: picker, to: next)
            return picker
        }

        #expect(old == nil)
    }

    @Test(arguments: [
        #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)), #selector(NSResponder.insertTab(_:)),
        #selector(NSResponder.insertNewline(_:)),
    ])
    func aKey_settlesTheArrival(_ selector: Selector) {
        let next = Picker(["Beta", "Gamma"])
        mount(next)
        next.animateIn()

        press(selector, in: next)

        #expect(next.transition.arriving.isEmpty)
    }

    @Test func return_onTheFirstFrame_runsTheNewPickersRow_andNeverTheOldOnes() {
        let old = Picker(["Alpha"])
        let next = Picker(["Beta"])
        switching(from: old, to: next)

        press(#selector(NSResponder.insertNewline(_:)), in: next)

        #expect(next.ran == ["Beta"])
        #expect(old.ran.isEmpty)
    }

    @Test func typing_settlesTheArrival() {
        let next = Picker(["Beta"])
        mount(next)
        next.animateIn()

        next.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))

        #expect(next.transition.arriving.isEmpty)
    }

    @Test func aLiveUpdate_neitherReplaysNorEndsTheArrival() {
        let next = Picker(["Beta"])
        mount(next)
        next.animateIn()
        let arriving = next.transition.arriving

        next.show(["Beta", "Gamma"])

        #expect(next.transition.arriving == arriving)
    }

    @Test func aRowRemovedMidArrival_isReleased_withNoFurtherInput() async {
        let picker = Picker(["Alpha", "Beta"])
        weak let removed = autoreleasepool {
            mount(picker)
            picker.animateIn()
            return picker.rowViews.last
        }
        let arrived = autoreleasepool { picker.transition.arriving.contains { $0 === removed } }

        autoreleasepool { picker.show(["Alpha"]) }
        await nextMainTurn()

        #expect(arrived)
        #expect(removed == nil)
        #expect(picker.transition.arriving.count == 1)
    }

    @Test func anOrdinaryResize_isNotCutShort_byAKeyOrAScroll() {
        let panel = Picker(["Alpha"])
        mount(panel)
        panel.animateIn()
        panel.show(["Alpha", "Beta", "Gamma"], animated: true)

        press(#selector(NSResponder.moveDown(_:)), in: panel)
        panel.settlePresentation()

        #expect(panel.isResizingList)
    }

    @Test func aSwitch_isImmediate() {
        let old = Picker(["Alpha"])
        let next = Picker(["Beta", "Gamma", "Delta"])

        switching(from: old, to: next)

        #expect(old.superview == nil)
        #expect(next.transition.arriving.isEmpty)
        #expect(!next.isResizingList)
    }

}
