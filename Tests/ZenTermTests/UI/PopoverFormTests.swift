import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct PopoverFormTests {
    private static let rows = [
        PopoverForm.ChecklistRow(title: "Until I Turn It Off", isCurrent: true),
        PopoverForm.ChecklistRow(title: "Until Agents Finish", note: "3 working", isEnabled: false),
        PopoverForm.ChecklistRow(title: "For 30 Minutes"),
        PopoverForm.ChecklistRow(title: "For 1 Hour"),
    ]

    private let closedPopover = ListPopover(anchor: NSView())

    private func makeForm(rows: [PopoverForm.ChecklistRow] = rows) -> PopoverForm {
        PopoverForm(
            header: PopoverForm.Header(symbol: "cup.and.saucer", title: "Keep Awake", control: ToggleSwitch { _ in }),
            status: nil,
            sections: [
                PopoverForm.Section(
                    caption: "Keep awake",
                    control: SegmentedControl(options: ["This Mac", "Mac and Display"], fillsWidth: true) { _ in })
            ],
            checklistCaption: "Until", rows: rows
        ) { _ in }
    }

    @Test func showsEveryRow_withTheCheckAndTheCursorOnTheCurrentRow() {
        let form = makeForm()

        #expect(form.rowViewsForTesting.map(\.title) == Self.rows.map(\.title))
        #expect(form.rowViewsForTesting.map(\.content.trailing) == [.check, nil, nil, nil])
        #expect(form.rowViewsForTesting[1].content.note == "3 working", "the detail is the row's note")
        #expect(form.highlightedRow == 0, "the cursor opens on the current row")
    }

    @Test func arrows_moveTheCursor_skipTheDisabledRow_andStopAtTheEnds() throws {
        let form = makeForm()

        form.keyDown(with: try TypedKey.arrowDown.event())
        #expect(form.highlightedRow == 2, "the cursor landed on a disabled row")
        form.keyDown(with: try TypedKey.arrowDown.event())
        form.keyDown(with: try TypedKey.arrowDown.event())
        #expect(form.highlightedRow == 3, "the cursor ran past the last row")
        form.keyDown(with: try TypedKey.arrowUp.event())
        form.keyDown(with: try TypedKey.arrowUp.event())
        form.keyDown(with: try TypedKey.arrowUp.event())
        #expect(form.highlightedRow == 0, "the cursor ran past the first row")
    }

    @Test func highlightedRow_refusesADisabledRow() {
        let form = makeForm()

        form.highlightedRow = 1
        #expect(form.highlightedRow == nil)
        form.highlightedRow = 9
        #expect(form.highlightedRow == nil)
        form.highlightedRow = 2
        #expect(form.highlightedRow == 2)
    }

    @Test func aDisabledRow_isDisabledForAccessibility() {
        let form = makeForm()

        #expect(form.rowViewsForTesting.map { $0.isAccessibilityEnabled() } == [true, false, true, true])
    }

    @Test func render_updatesRowsInPlace() {
        let form = makeForm()
        let before = form.rowViewsForTesting
        var rows = Self.rows
        rows[0].isCurrent = false
        rows[1].isEnabled = true
        rows[1].isCurrent = true
        rows[1].note = "2 working"

        form.render(status: nil, rows: rows, in: closedPopover)

        #expect(form.rowViewsForTesting.elementsEqual(before, by: ===), "the rows were rebuilt")
        #expect(form.rowViewsForTesting.map(\.content.trailing) == [nil, .check, nil, nil])
        #expect(form.rowViewsForTesting[1].content.note == "2 working")
    }

    @Test func render_addsANewRow() {
        let form = makeForm()

        form.render(
            status: nil, rows: Self.rows + [PopoverForm.ChecklistRow(title: "For 2 Hours")], in: closedPopover)

        #expect(form.rowViewsForTesting.count == Self.rows.count + 1)
    }
}
