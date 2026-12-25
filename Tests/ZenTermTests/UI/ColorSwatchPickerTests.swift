import Testing
@testable import ZenTerm

@Suite(.leakChecked)
struct ColorSwatchPickerTests {
    @Test func selectionBehindMoreRemainsSelected() {
        let selection = ColorSwatchSelection(
            names: ["Red", "Green", "Blue"], selectedName: "Blue", hiddenNames: ["Blue"])

        #expect(selection.selectedName == "Blue")
        #expect(selection.selectedIsHidden)
        #expect(selection.cursorName == "Blue")
        #expect(selection.cursorIsHidden)
    }

    @Test func cursorMovesThroughHiddenColorsBeforeCommit() {
        var selection = ColorSwatchSelection(
            names: ["Red", "Green", "Blue"], selectedName: "Green", hiddenNames: ["Blue"])

        let moved = selection.move(1)
        #expect(moved)
        #expect(selection.cursorName == "Blue")
        #expect(selection.selectedName == "Green")
        #expect(selection.selectCursor() == "Blue")
        #expect(selection.selectedName == "Blue")
    }

    @Test func cursorStopsAtEnds() {
        var selection = ColorSwatchSelection(
            names: ["Red", "Green"], selectedName: "Red", hiddenNames: ["Green"])

        let beforeStart = selection.move(-1)
        let toEnd = selection.move(1)
        let pastEnd = selection.move(1)
        #expect(!beforeStart)
        #expect(toEnd)
        #expect(!pastEnd)
    }

    @Test func selectingSameColorResetsCursor() {
        var selection = ColorSwatchSelection(
            names: ["Red", "Green"], selectedName: "Red", hiddenNames: ["Green"])

        let moved = selection.move(1)
        let selected = selection.select("Red")
        #expect(moved)
        #expect(selected)
        #expect(selection.cursorName == "Red")
    }
}
