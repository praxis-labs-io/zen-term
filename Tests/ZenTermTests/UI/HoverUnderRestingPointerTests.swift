import AppKit
import XCTest

@testable import ZenTerm

final class HoverUnderRestingPointerTests: WindowTestCase {
    private final class PointedWindow: NSWindow {
        var pointer = NSPoint(x: 100, y: 36)
        override var isKeyWindow: Bool { true }
        override var mouseLocationOutsideOfEventStream: NSPoint { pointer }
    }

    private var window: PointedWindow!

    override func setUpWithError() throws {
        try super.setUpWithError()
        Motion.isReduceMotionEnabled = { false }
        window = PointedWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.borderless], backing: .buffered, defer: false)
        PointerRest.pointerLocation = { [unowned self] in window.pointer }
    }

    private var hover: CGColor { Theme.current.chrome.fill(.hover).cgColor }

    private var hoverFilledControls: [(String, NSView)] {
        [
            ("AppButton", AppButton(title: "Add", variant: .secondary)),
            ("IconButton", IconButton(symbol: "plus", accessibilityLabel: "New tab") {}),
            ("NavRow", NavRow(title: "General") {}),
            ("ListRow", ListRow(ListRow.Content(title: "Rename")) {}),
            ("WorkspaceTabChip", WorkspaceTabChip()),
            ("DrawerRail", DrawerRail(region: .bottom)),
        ]
    }

    private func mount(_ view: NSView) -> NSView {
        window.contentView?.subviews.forEach { $0.removeFromSuperview() }
        view.translatesAutoresizingMaskIntoConstraints = true
        window.contentView?.addSubview(view)
        view.frame = NSRect(x: 20, y: 20, width: 160, height: ChromeMetrics.Height.control)
        view.updateTrackingAreas()
        return view
    }

    private func crossing(_ type: NSEvent.EventType) throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.enterExitEvent(
                with: type, location: window.pointer, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
    }

    private func move() throws -> NSEvent {
        try XCTUnwrap(
            NSEvent.mouseEvent(
                with: .mouseMoved, location: window.pointer, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
    }

    private func type(_ key: TypedKey) throws {
        if let passed = KeyInterceptor().route(try key.event(in: window)) { window.sendEvent(passed) }
    }

    func test_aKeyPress_clearsTheHoverUnderTheStillPointer() throws {
        for (name, control) in hoverFilledControls {
            PointerRest.resetForTesting()
            PointerRest.pointerLocation = { [unowned self] in window.pointer }
            let view = mount(control)
            view.mouseEntered(with: try crossing(.mouseEntered))
            XCTAssertEqual(view.layer?.backgroundColor, hover, "\(name) shows no hover fill")

            try type(.character("a"))

            XCTAssertNotEqual(view.layer?.backgroundColor, hover, "\(name) keeps hover under a resting pointer")
        }
    }

    func test_aControlEnteredUnderARestingPointer_staysClear() throws {
        for (name, control) in hoverFilledControls {
            PointerRest.resetForTesting()
            PointerRest.pointerLocation = { [unowned self] in window.pointer }
            let view = mount(control)
            try type(.arrowDown)

            view.mouseEntered(with: try crossing(.mouseEntered))

            XCTAssertNotEqual(view.layer?.backgroundColor, hover, "\(name) lit up under a pointer that has not moved")
        }
    }

    func test_thePointerMovingInsideTheControl_bringsItsHoverBack() throws {
        for (name, control) in hoverFilledControls {
            PointerRest.resetForTesting()
            PointerRest.pointerLocation = { [unowned self] in window.pointer }
            let view = mount(control)
            view.mouseEntered(with: try crossing(.mouseEntered))
            try type(.character("a"))
            XCTAssertTrue(
                view.trackingAreas.contains { $0.options.contains(.mouseMoved) },
                "\(name) never hears a move that stays inside it")

            window.pointer.x += 1
            view.mouseMoved(with: try move())

            XCTAssertEqual(view.layer?.backgroundColor, hover, "\(name) stays clear after the pointer moved")
            window.pointer.x -= 1
        }
    }

    func test_hoverSetByCode_survivesThePointerMovingAgain() throws {
        let pinned = NavRow(title: "Pinned") {}
        let pointed = mount(NavRow(title: "Pointed") {})
        pinned.translatesAutoresizingMaskIntoConstraints = true
        window.contentView?.addSubview(pinned)
        pinned.frame = NSRect(x: 20, y: 200, width: 160, height: ChromeMetrics.Height.control)
        pinned.setHovered(true)
        try type(.character("a"))

        window.pointer.x += 1
        pointed.mouseEntered(with: try crossing(.mouseEntered))

        XCTAssertEqual(pinned.layer?.backgroundColor, hover, "the pointer's return wiped hover it never set")
    }

    func test_aTooltip_comesBackWhenThePointerMovesAgainInsideItsControl() throws {
        let button = mount(IconButton(symbol: "plus", accessibilityLabel: "New tab") {})
        button.mouseEntered(with: try crossing(.mouseEntered))
        try type(.character("a"))
        XCTAssertNil(TooltipPresenter.shared.tooltipForTesting, "a tooltip shows under a resting pointer")

        window.pointer.x += 1
        button.mouseMoved(with: try move())

        probe("after move")
        let names: [Notification.Name] = [NSApplication.didResignActiveNotification, NSApplication.didBecomeActiveNotification, NSWindow.didResignKeyNotification, NSWindow.willCloseNotification, NSWindow.didBecomeKeyNotification]
        let obs = names.map { n in NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { note in print("PROBE note \(n.rawValue) \(String(describing: note.object.map { Swift.type(of: $0) }))") } }
        waitUntil(TooltipPresenter.shared.tooltipForTesting != nil, "the tooltip")
        probe("after wait")
        obs.forEach { NotificationCenter.default.removeObserver($0) }
        TooltipPresenter.shared.dismiss()
    }

    private func probe(_ when: String) {
        let m = Mirror(reflecting: TooltipPresenter.shared)
        let owner = m.children.first { $0.label == "owner" }?.value
        let pending = m.children.first { $0.label == "pending" }?.value
        print("PROBE \(when): owner=\(String(describing: owner)) pending=\(String(describing: pending)) tooltip=\(String(describing: TooltipPresenter.shared.tooltipForTesting)) resting=\(PointerRest.isResting) active=\(NSApp.isActive) key=\(String(describing: NSApp.keyWindow)) mouse=\(NSEvent.mouseLocation)")
        for w in NSApp.windows {
            let hs = w.contentView?.descendants(ofType: (any HoverSuppressing).self) ?? []
            let shown = hs.compactMap { $0 as? ControlView }.filter { $0.showsHover }
            print("PROBE   win \(Swift.type(of: w)) visible=\(w.isVisible) key=\(w.isKeyWindow) hs=\(hs.count) showsHover=\(shown.map { String(describing: Swift.type(of: $0)) })")
        }
    }
}
