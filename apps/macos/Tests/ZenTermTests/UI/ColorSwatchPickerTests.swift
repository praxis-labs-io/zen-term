import Testing

@testable import ZenTerm

@Suite(.leakChecked)
struct ColorSwatchPickerTests {
    @Test func arrowsSelectImmediatelyInDisplayedOrder() {
        var selection = ColorSwatchSelection(
            names: ["Black", "Red", "Green", "White"], selectedName: "Green", hiddenNames: ["Black", "White"])

        let changes = [-1, -1, 1, 1, 1, 1].map { delta -> String? in
            selection.move(delta) ? selection.selectedName : nil
        }
        #expect(changes == ["Red", nil, "Green", "Black", "White", nil])
        #expect(selection.selectedIsHidden)
    }

    @Test func arrowsStartAtTheRefreshedSelection() {
        var selection = ColorSwatchSelection(
            names: ["Red", "Green", "Blue"], selectedName: "Blue", hiddenNames: ["Blue"])
        #expect(selection.selectedIsHidden)
        _ = selection.select("Red")
        _ = selection.move(1)
        #expect(selection.selectedName == "Green")
        #expect(!selection.selectedIsHidden)
    }
}
