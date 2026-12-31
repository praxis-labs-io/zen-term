import AppKit
import TerminalKit
import XCTest
import ZenTermCore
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

    private func float(_ id: String, key: String, persist: ToolFloat.Persistence = .window) -> ToolFloat {
        ToolFloat(
            id: id, order: 1, title: id, icon: "hammer", command: "", dir: nil, widthFraction: 0.6,
            heightFraction: 0.6, requiresGitRepo: false, persist: persist,
            toggle: KeyChord(command: true, control: true, key: key))
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { descendants(of: $0) }
    }

    private func makeWindow() -> WindowController {
        let c = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
            initialCWD: FileManager.default.temporaryDirectory)
        controller = c
        c.mountAndStart()
        return c
    }

    private func choose(_ title: String, onButtonOf float: ToolFloat, in c: WindowController) throws {
        let items = try XCTUnwrap(c.dock.toolFloatMenu?(float)).joined()
        try XCTUnwrap(items.first { $0.title == title }).run()
        drainMainQueue()
    }

    private func confirmClose(in c: WindowController) throws {
        let card = try XCTUnwrap(c.forms.confirmCard)
        try XCTUnwrap(descendants(of: card).compactMap { $0 as? AppButton }.first { $0.title == "Close" })
            .performClick(nil)
        drainMainQueue()
    }

    func test_closeOnAHiddenBusyFloat_asksFirst_thenEndsItAlone() throws {
        let c = makeWindow()
        let (clicked, shown) = (float("clicked", key: "p"), float("shown", key: "o"))
        c.floats.toggle(clicked)
        c.floats.toggle(shown)
        let (hidden, onScreen) = (spawned[spawned.count - 2], spawned[spawned.count - 1])
        XCTAssertTrue(c.floats.shownSurface === onScreen, "premise: the clicked float is hidden")
        hidden.isBusy = true
        onScreen.isBusy = true

        try choose("Close", onButtonOf: clicked, in: c)

        XCTAssertNil(hidden.closer, "it asks first")
        try confirmClose(in: c)

        XCTAssertEqual(hidden.closer, .user)
        XCTAssertEqual(spawned.filter { $0 !== hidden }.compactMap(\.closer), [])
        XCTAssertTrue(c.floats.shownSurface === onScreen)
        XCTAssertFalse(try XCTUnwrap(c.dock.toolFloatMenu?(clicked)).joined().contains { $0.title == "Close" })
    }

    func test_edit_asksBeforeEndingTheProgramOnScreen_andAnOpenCardHasNoMenuBesideIt() throws {
        let (edited, shown) = (float("edited", key: "p"), float("shown", key: "o", persist: .ephemeral))
        let state = AppConfig.State()
        state.general.floats = [edited, shown]
        try AppConfig.$scopedState.withValue(state) {
            let c = makeWindow()
            c.floats.toggle(shown)
            let onScreen = try XCTUnwrap(spawned.last)
            onScreen.isBusy = true

            try choose("Edit Tool Float…", onButtonOf: edited, in: c)
            XCTAssertNil(onScreen.closer, "it asks first")
            XCTAssertNil(c.modal)
            try confirmClose(in: c)

            XCTAssertEqual(onScreen.closer, .user)
            XCTAssertEqual(c.modal?.kind, .toolFloatForm)
            XCTAssertEqual(c.dock.toolFloatMenu?(edited).count, 0)
        }
    }
}
