import AppKit
import TerminalKit
import XCTest
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class FileDropWiringTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var controller: WindowController?
    private let pasteboard = NSPasteboard(name: NSPasteboard.Name("com.zenterm.tests.\(UUID().uuidString)"))

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalOverride = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
    }

    override func tearDownWithError() throws {
        pasteboard.releaseGlobally()
        controller?.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        controller = nil
        TerminalSurfaceFactory.makeOverride = originalOverride
        try super.tearDownWithError()
    }

    func test_filesDroppedOnAPane_pasteTheirPathsThereAndFocusIt() throws {
        let controller = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
            initialCWD: FileManager.default.temporaryDirectory)
        self.controller = controller
        controller.clipboardPaste = ClipboardPaste(remotePane: { _ in nil }, put: { _, name, _ in name })
        controller.window.fileDrop = FileDrop(window: controller)
        controller.mountAndStart()
        let target = try XCTUnwrap(controller.modeTarget?.surface as? RecordingSurface)
        controller.handle(.command(.splitVertical))
        controller.window.contentView?.layoutSubtreeIfNeeded()
        let other = try XCTUnwrap(controller.modeTarget?.surface as? RecordingSurface)
        XCTAssertFalse(other === target)

        pasteboard.clearContents()
        pasteboard.writeObjects([
            URL(fileURLWithPath: "/tmp/My Shot.png") as NSURL, URL(fileURLWithPath: "/tmp/b.png") as NSURL,
        ])
        let center = target.view.convert(NSPoint(x: target.view.bounds.midX, y: target.view.bounds.midY), to: nil)
        let drag = Drag(pasteboard: pasteboard, location: center)

        XCTAssertEqual(controller.window.draggingEntered(drag), .copy)
        XCTAssertTrue(controller.window.performDragOperation(drag))
        XCTAssertEqual(target.pastes, [#"/tmp/My\ Shot.png /tmp/b.png"#])
        XCTAssertEqual(other.pastes, [])
        XCTAssertTrue(controller.modeTarget?.surface === target)

        controller.handle(.command(.toggleScrollMode))
        XCTAssertTrue(controller.scrollMode.isActive)
        XCTAssertTrue(controller.window.performDragOperation(drag))
        XCTAssertTrue(controller.scrollMode.isActive)
        XCTAssertEqual(target.pastes.count, 2)
        controller.scrollMode.end()

        let edge = target.view.convert(target.view.bounds, to: nil).maxX
        let next = other.view.convert(other.view.bounds, to: nil).minX
        let gutter = Drag(pasteboard: pasteboard, location: NSPoint(x: (edge + next) / 2, y: center.y))
        XCTAssertEqual(controller.window.draggingUpdated(gutter), [])
        XCTAssertFalse(controller.window.performDragOperation(gutter))
        XCTAssertEqual(target.pastes.count + other.pastes.count, 2)

        controller.floats.toggle(
            ToolFloat(
                id: "tool", order: 1, title: "tool", icon: "hammer", command: "", dir: nil, widthFraction: 0.6,
                heightFraction: 0.6, requiresGitRepo: false, persist: .window,
                toggle: KeyChord(command: true, control: true, key: "p")))
        controller.window.contentView?.layoutSubtreeIfNeeded()
        let float = try XCTUnwrap(controller.floats.shownSurface as? RecordingSurface)
        XCTAssertTrue(controller.window.performDragOperation(gutter))
        XCTAssertEqual(float.pastes, [#"/tmp/My\ Shot.png /tmp/b.png"#])
        let corner = target.view.convert(NSPoint(x: 5, y: 5), to: nil)
        XCTAssertFalse(controller.window.performDragOperation(Drag(pasteboard: pasteboard, location: corner)))
        XCTAssertEqual(target.pastes.count, 2)
    }
}

@MainActor
private final class Drag: NSObject, @preconcurrency NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    let draggingLocation: NSPoint

    init(pasteboard: NSPasteboard, location: NSPoint) {
        draggingPasteboard = pasteboard
        draggingLocation = location
    }

    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .every }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(
        options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any],
        using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
}
