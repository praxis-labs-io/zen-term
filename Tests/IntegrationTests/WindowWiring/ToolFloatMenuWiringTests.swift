import AppKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@MainActor
final class ToolFloatMenuWiringTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var controller: WindowController?
    private var spawned: [RecordingSurface] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalOverride = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { [weak self] in
            let surface = RecordingSurface()
            self?.spawned.append(surface)
            return surface
        }
    }

    override func tearDownWithError() throws {
        controller?.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        controller.map { AttentionCenter.shared.forget(windowID: $0.windowID) }
        controller = nil
        spawned = []
        TerminalSurfaceFactory.makeOverride = originalOverride
        try super.tearDownWithError()
    }

    private func float(_ id: String, key: String) -> ToolFloat {
        ToolFloat(
            id: id, order: 1, title: id, icon: "hammer", command: "", dir: nil, widthFraction: 0.6,
            heightFraction: 0.6, requiresGitRepo: false, persist: .window,
            toggle: Chord(command: true, control: true, key: key))
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { descendants(of: $0) }
    }

    func test_closeOnAHiddenBusyFloat_asksFirst_thenEndsItAlone() throws {
        let c = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
            initialCWD: FileManager.default.temporaryDirectory)
        controller = c
        c.mountAndStart()
        let (clicked, shown) = (float("clicked", key: "p"), float("shown", key: "o"))
        c.floats.toggle(clicked)
        c.floats.toggle(shown)
        let (hidden, onScreen) = (spawned[spawned.count - 2], spawned[spawned.count - 1])
        XCTAssertTrue(c.floats.shownSurface === onScreen, "premise: the clicked float is hidden")
        hidden.isBusy = true
        onScreen.isBusy = true

        let items = try XCTUnwrap(c.dock.toolFloatMenu?(clicked)).joined()
        try XCTUnwrap(items.first { $0.title == "Close" }).run()
        drainMainQueue()

        XCTAssertNil(hidden.closer, "it asks first")
        let card = try XCTUnwrap(c.forms.confirmCard)
        try XCTUnwrap(descendants(of: card).compactMap { $0 as? AppButton }.first { $0.title == "Close" })
            .performClick(nil)
        drainMainQueue()

        XCTAssertEqual(hidden.closer, .user)
        XCTAssertEqual(spawned.filter { $0 !== hidden }.compactMap(\.closer), [])
        XCTAssertTrue(c.floats.shownSurface === onScreen)
        XCTAssertFalse(try XCTUnwrap(c.dock.toolFloatMenu?(clicked)).joined().contains { $0.title == "Close" })
    }
}
