import AppKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

// XCTest, not Swift Testing: dequeuing an event inside a Swift Testing test ends the run.
@MainActor
final class HeldReturnInFieldTests: XCTestCase {
    private final class Picker: PopoverPicker {
        var onPick: () -> Void = {}
        override func listCatalog() -> PickerList.Catalog { PickerList.Catalog(titles: ["Alpha"]) }
        override func pick(_ index: Int) { onPick() }
    }

    private var activations = 0
    private let newline = #selector(NSResponder.insertNewline(_:))
    private let commandReturn = TypedKey.chord("\r", .command, keyCode: 36)

    private func expectOnePerPress(
        _ key: TypedKey = .returnKey, line: UInt = #line, command: () -> Bool
    ) throws {
        activations = 0
        defer { resetCurrentEvent() }
        for press in 1...2 {
            for isARepeat in [false, true, true] {
                makeCurrent(try key.event(isARepeat: isARepeat))
                XCTAssertTrue(command(), "the key was not consumed", line: line)
            }
            XCTAssertEqual(activations, press, line: line)
        }
    }

    private func makeCurrent(_ event: NSEvent) {
        NSApplication.shared.postEvent(event, atStart: true)
        _ = NSApplication.shared.nextEvent(matching: .keyDown, until: nil, inMode: .default, dequeue: true)
    }

    func test_aTabChip_renamesOnOnePress_andCommitsOnTheNext() throws {
        defer { resetCurrentEvent() }
        let chip = WorkspaceTabChip()
        chip.keyDown(with: try TypedKey.returnKey.event())
        XCTAssertTrue(chip.isRenaming)
        chip.onRename = { [unowned self] _ in activations += 1 }

        makeCurrent(try TypedKey.returnKey.event(isARepeat: true))
        XCTAssertTrue(chip.control(NSTextField(), textView: NSTextView(), doCommandBy: newline))
        XCTAssertTrue(chip.isRenaming)
        XCTAssertEqual(activations, 0)

        makeCurrent(try TypedKey.returnKey.event())
        XCTAssertTrue(chip.control(NSTextField(), textView: NSTextView(), doCommandBy: newline))
        XCTAssertFalse(chip.isRenaming)
        XCTAssertEqual(activations, 1)

        chip.keyDown(with: try TypedKey.returnKey.event(isARepeat: true))
        XCTAssertFalse(chip.isRenaming)
    }

    func test_returnInAField() throws {
        let act: () -> Void = { [unowned self] in activations += 1 }
        let box = FieldBox(placeholder: "")
        box.onEnter = act
        box.onSubmit = act
        for key in [TypedKey.returnKey, commandReturn] {
            try expectOnePerPress(key) { box.control(box.field, textView: NSTextView(), doCommandBy: newline) }
        }

        let area = TextAreaBox(placeholder: "")
        area.onSubmit = act
        try expectOnePerPress(commandReturn) { area.textView(NSTextView(), doCommandBy: newline) }

        let address = AddressPicker(anchor: NSView(), boundsView: NSView())
        address.onSubmit = { [unowned self] _ in
            activations += 1
            return true
        }
        try expectOnePerPress { address.control(NSTextField(), textView: NSTextView(), doCommandBy: newline) }

        let picker = Picker()
        picker.setQuery("Alpha")
        picker.onPick = act
        try expectOnePerPress { picker.control(NSTextField(), textView: NSTextView(), doCommandBy: newline) }
    }

    func test_returnInAPalette() throws {
        let palette = CommandPaletteOverlay(
            commands: { [PaletteCommand(title: "New Tab", shortcut: "", category: .tabs, chord: .command(.newTab))] },
            onRun: { [unowned self] _ in activations += 1 }, onDismiss: {})
        try expectOnePerPress { palette.control(NSTextField(), textView: NSTextView(), doCommandBy: newline) }
    }
}
