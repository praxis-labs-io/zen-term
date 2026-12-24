import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
@Suite(.leakChecked)
struct ColorSwatchPickerTests {
    private let swatches = [
        ColorSwatch(name: "Red", color: .systemRed),
        ColorSwatch(name: "Green", color: .systemGreen),
        ColorSwatch(name: "Blue", color: .systemBlue),
    ]

    @Test func selectionBehindMoreIsStillSelected() {
        let picker = ColorSwatchPicker(swatches: swatches, selectedName: "Blue", hiddenNames: ["Blue"]) { _ in }

        #expect(picker.selectedName == "Blue")
    }

    @Test func keyboardOrderIncludesHiddenColors() throws {
        var changes: [String] = []
        let picker = ColorSwatchPicker(swatches: swatches, selectedName: "Green", hiddenNames: ["Blue"]) {
            changes.append($0)
        }
        picker.keyDown(with: try TypedKey.arrowRight.event())
        picker.keyDown(with: try TypedKey.returnKey.event())
        picker.keyDown(with: try TypedKey.arrowLeft.event())
        picker.keyDown(with: try TypedKey.space.event())

        #expect(changes == ["Blue", "Green"])
        #expect(picker.selectedName == "Green")
    }
}
