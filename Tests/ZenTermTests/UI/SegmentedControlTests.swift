import AppKit
import XCTest

@testable import ZenTerm

final class SegmentedControlTests: WindowTestCase {
    private var window: NSWindow!

    override func setUpWithError() throws {
        try super.setUpWithError()
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 200),
            styleMask: [.borderless], backing: .buffered, defer: false)
    }

    private func mount(selected: Int = 0, onChange: @escaping (Int) -> Void = { _ in }) -> SegmentedControl {
        let control = SegmentedControl(options: ["Off", "Auto", "On"], selectedIndex: selected, onChange: onChange)
        window.contentView?.addSubview(control)
        NSLayoutConstraint.activate([
            control.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor, constant: 20),
            control.topAnchor.constraint(equalTo: window.contentView!.topAnchor, constant: 20),
        ])
        window.contentView?.layoutSubtreeIfNeeded()
        return control
    }

    private func mouse(_ type: NSEvent.EventType, at point: NSPoint) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    private func click(segment index: Int, of control: SegmentedControl) throws {
        let segment = control.segmentsForTesting[index]
        let point = segment.convert(NSPoint(x: segment.bounds.midX, y: segment.bounds.midY), to: nil)
        let target = try XCTUnwrap(window.contentView?.hitTest(point), "nothing takes the click")
        target.mouseDown(with: try mouse(.leftMouseDown, at: point))
        target.mouseUp(with: try mouse(.leftMouseUp, at: point))
    }

    private func arrow(_ code: UInt16) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [.function, .numericPad], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                isARepeat: false, keyCode: code))
    }

    func test_clickingASegment_selectsIt() throws {
        var changes: [Int] = []
        let control = mount { changes.append($0) }

        try click(segment: 2, of: control)

        XCTAssertEqual(control.selectedIndex, 2)
        XCTAssertEqual(changes, [2])
    }

    func test_arrowKeys_moveTheSelection() throws {
        var changes: [Int] = []
        let control = mount { changes.append($0) }
        XCTAssertTrue(window.makeFirstResponder(control))

        window.sendEvent(try arrow(124))
        window.sendEvent(try arrow(124))
        window.sendEvent(try arrow(123))

        XCTAssertEqual(changes, [1, 2, 1])
    }

    func test_aDisabledControl_ignoresClicks_andLeavesTheKeyLoop() throws {
        var changes: [Int] = []
        let control = mount { changes.append($0) }
        control.isEnabled = false

        try click(segment: 2, of: control)

        XCTAssertEqual(changes, [])
        XCTAssertEqual(control.selectedIndex, 0)
        XCTAssertFalse(control.acceptsFirstResponder, "the key loop would stop on a disabled control")
    }

    func test_aPressThatEndsAfterTheControlIsDisabled_selectsNothing() throws {
        var changes: [Int] = []
        let control = mount { changes.append($0) }
        let segment = control.segmentsForTesting[2]
        let point = segment.convert(NSPoint(x: segment.bounds.midX, y: segment.bounds.midY), to: nil)
        let target = try XCTUnwrap(window.contentView?.hitTest(point))

        target.mouseDown(with: try mouse(.leftMouseDown, at: point))
        control.isEnabled = false
        target.mouseUp(with: try mouse(.leftMouseUp, at: point))

        XCTAssertEqual(changes, [])
        XCTAssertEqual(control.selectedIndex, 0)
    }

    func test_eachSegmentIsARadioButtonVoiceOverCanPress() {
        var changes: [Int] = []
        let control = mount { changes.append($0) }
        let segment = control.segmentsForTesting[1]

        XCTAssertEqual(control.accessibilityRole(), .radioGroup)
        XCTAssertEqual(segment.accessibilityRole(), .radioButton)
        XCTAssertEqual(segment.accessibilityLabel(), "Auto")
        XCTAssertTrue(segment.accessibilityPerformPress())

        XCTAssertEqual(changes, [1])
        XCTAssertEqual(segment.accessibilityValue() as? Bool, true)
    }
}
