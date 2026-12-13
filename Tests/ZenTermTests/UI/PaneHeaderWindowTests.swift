import AppKit
import PageKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class PaneHeaderWindowTests: WindowTestCase {
    private let shell = PaneHeader.Content(process: .shell, name: "zsh", path: "~/Dev/zen-term")
    private var chosen: [PaneHeader.Control] = []
    private let previousEntry = PageHistoryEntry(
        offset: -1, url: URL(string: "https://example.com/")!, title: "Example Domain")

    override func setUp() {
        super.setUp()
        chosen = []
    }

    private func mounted(
        width: CGFloat = 480, controls: [PaneHeader.Control] = [.splitHorizontal, .splitVertical, .focusMode, .close]
    ) -> (PaneHeader, NSWindow) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width + 40, height: 80),
            styleMask: [.borderless], backing: .buffered, defer: false)
        let header = PaneHeader(content: shell, controls: controls) { [weak self] in self?.chosen.append($0) }
        window.contentView?.addSubview(header)
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor, constant: 20),
            header.widthAnchor.constraint(equalToConstant: width),
            header.topAnchor.constraint(equalTo: window.contentView!.topAnchor, constant: 20),
        ])
        window.contentView?.layoutSubtreeIfNeeded()
        header.updateConstraintsForSubtreeIfNeeded()
        return (header, window)
    }

    private func click(_ button: IconButton, in window: NSWindow) throws {
        let point = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            if type == .leftMouseDown { button.mouseDown(with: event) } else { button.mouseUp(with: event) }
        }
    }

    func test_aControl_reportsItselfOnRelease() throws {
        let (header, window) = mounted()
        header.isActive = true

        try click(try XCTUnwrap(header.buttonForTesting(.splitVertical)), in: window)

        XCTAssertEqual(chosen, [.splitVertical])
    }

    func test_aClickInTheAddressFieldsPadding_editsTheFullAddress_andEscPutsTheShortOneBack() throws {
        let (header, window) = mounted()
        let full = "https://www.example.com/docs/start"
        header.content = PaneHeader.Content(
            process: .web, name: "Example Domain", address: HeaderAddress.site(try XCTUnwrap(URL(string: full))))
        header.onAddressSubmit = { _ in true }
        header.onAddressEnd = { window.makeFirstResponder(nil) }
        window.contentView?.layoutSubtreeIfNeeded()
        let field = header.addressFieldForTesting
        let point = field.convert(CGPoint(x: field.bounds.maxX - 2, y: field.bounds.midY), to: nil)
        XCTAssertTrue(window.contentView?.hitTest(point) === field, "the field's padding takes the click")

        let press = try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        field.mouseDown(with: press)

        let editor = try XCTUnwrap(field.text.currentEditor() as? NSTextView)
        XCTAssertEqual(editor.string, full)
        XCTAssertEqual(field.ringForTesting, Theme.current.chrome.focusRing.cgColor)

        editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))

        XCTAssertNil(field.text.currentEditor())
        XCTAssertEqual(header.pathForTesting, "example.com/docs/start")
        XCTAssertNotEqual(field.ringForTesting, Theme.current.chrome.focusRing.cgColor)
    }

    private func listing(_ window: NSWindow) throws -> (PaneHeader, picks: () -> [PageAddressList.Pick]) {
        let header = try XCTUnwrap(window.contentView?.subviews.first as? PaneHeader)
        let full = "https://www.example.com/docs/start"
        header.content = PaneHeader.Content(
            process: .web, name: "Getting Started", address: HeaderAddress.site(try XCTUnwrap(URL(string: full))))
        header.onAddressSubmit = { _ in true }
        header.onAddressEnd = { window.makeFirstResponder(nil) }
        header.addressList = { [previousEntry] in
            PageAddressList(
                history: [
                    PageHistoryEntry(offset: 0, url: URL(string: full)!, title: "Getting Started"),
                    previousEntry,
                ],
                openPages: [], workspace: nil)
        }
        var picks: [PageAddressList.Pick] = []
        header.onAddressPick = { picks.append($0) }
        window.contentView?.layoutSubtreeIfNeeded()
        return (header, { picks })
    }

    private func press(at point: NSPoint, in window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    func test_aClickOnTheAddress_opensItsListUnderTheField_andTheFieldKeepsTheKeyboard() throws {
        let (_, window) = mounted()
        let (header, _) = try listing(window)
        let field = header.addressFieldForTesting
        let point = field.convert(CGPoint(x: field.bounds.minX + 2, y: field.bounds.midY), to: nil)
        XCTAssertTrue(window.contentView?.hitTest(point) === field, "the field takes the click")

        field.mouseDown(with: try press(at: point, in: window))

        let list = header.addressSuggestionsForTesting.listForTesting
        XCTAssertTrue(list.isOpen)
        XCTAssertEqual(list.rowsForTesting.map(\.title), ["Getting Started", "Example Domain"])
        XCTAssertNotNil(field.text.currentEditor(), "the field gave up the keyboard")
        let card = try XCTUnwrap(list.cardForTesting)
        let anchor = field.convert(field.bounds, to: window.contentView)
        XCTAssertEqual(card.frame.minX, anchor.minX, accuracy: 0.5)
        header.addressSuggestionsForTesting.close()
    }

    func test_theChevron_opensTheListOfAFieldAlreadyBeingEdited() throws {
        let (_, window) = mounted()
        let (header, _) = try listing(window)
        let field = header.addressFieldForTesting
        header.editAddress()
        let editor = try XCTUnwrap(field.text.currentEditor() as? NSTextView)
        editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        XCTAssertFalse(header.addressSuggestionsForTesting.isOpen)
        XCTAssertNotNil(field.text.currentEditor(), "Esc closed the list and left the field")
        let chevron = try XCTUnwrap(field.chevronForTesting)
        let point = chevron.convert(CGPoint(x: chevron.bounds.midX, y: chevron.bounds.midY), to: nil)
        let hit = try XCTUnwrap(window.contentView?.hitTest(point))
        XCTAssertTrue(hit.isDescendant(of: field))

        hit.mouseDown(with: try press(at: point, in: window))

        XCTAssertTrue(header.addressSuggestionsForTesting.isOpen)
        XCTAssertNotNil(field.text.currentEditor())
        header.addressSuggestionsForTesting.close()
    }

    func test_focusFromTheKeyboard_opensTheList_andDownThenReturnTakeARow() throws {
        let (_, window) = mounted()
        let (header, picks) = try listing(window)
        window.makeKey()

        XCTAssertTrue(window.makeFirstResponder(header.addressFieldForTesting.text))
        XCTAssertTrue(header.addressSuggestionsForTesting.isOpen)

        window.sendEvent(try TypedKey.arrowDown.event(in: window))
        window.sendEvent(try TypedKey.arrowDown.event(in: window))
        window.sendEvent(try TypedKey.returnKey.event(in: window))

        XCTAssertEqual(picks(), [.history(previousEntry.id)])
        XCTAssertFalse(header.addressSuggestionsForTesting.isOpen)
        XCTAssertNil(header.addressFieldForTesting.text.currentEditor())
    }
}
