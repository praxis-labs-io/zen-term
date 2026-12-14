import AppKit
import ControlProtocol
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
final class QuitConfirmTests: WindowTestCase {
    private var spawned: [RecordingSurface] = []
    private var originalConfig: GeneralConfig!
    private let defaultsSuite = "zenterm-quit-smoke-\(UUID().uuidString)"

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalConfig = GeneralConfig.current
        GeneralConfig.setCurrentForTesting(.builtIn)
        spawned = []
        TerminalSurfaceFactory.makeOverride = { [weak self] in
            let surface = RecordingSurface()
            self?.spawned.append(surface)
            return surface
        }
    }

    override func tearDownWithError() throws {
        TerminalSurfaceFactory.makeOverride = nil
        GeneralConfig.setCurrentForTesting(originalConfig)
        spawned = []
        defer { UserDefaults(suiteName: defaultsSuite)?.removePersistentDomain(forName: defaultsSuite) }
        try super.tearDownWithError()
    }

    private func twoWindows() throws -> (AppDelegate, [WindowController]) {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsSuite))
        let delegate = AppDelegate(windowFrames: WindowFrameMemory(defaults: defaults))
        delegate.addWindowForTesting()
        delegate.addWindowForTesting()
        let windows = delegate.windowsForTesting
        XCTAssertEqual(windows.count, 2)
        XCTAssertTrue(windows.allSatisfy { $0.tabCount == 1 }, "precondition: every window holds a tab")
        return (delegate, windows)
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func texts(in c: WindowController) -> [String] {
        guard let content = c.window.contentView else { return [] }
        return descendants(of: content).compactMap { ($0 as? NSTextField)?.stringValue }
    }

    private func press(button title: String, in c: WindowController) throws {
        let content = try XCTUnwrap(c.window.contentView)
        let button = try XCTUnwrap(
            descendants(of: content).compactMap { $0 as? AppButton }.first { $0.title == title })
        button.performClick(nil)
        drainMainQueue()
    }

    func test_quitWithOnlyIdleShells_closesEveryWindowWithoutAsking() throws {
        let (delegate, windows) = try twoWindows()
        XCTAssertFalse(spawned.isEmpty, "no surface was created")

        XCTAssertEqual(delegate.applicationShouldTerminate(NSApp), .terminateLater)
        defer { NSApp.reply(toApplicationShouldTerminate: false) }

        XCTAssertFalse(windows.contains { $0.isConfirmOpen }, "idle shells are nothing to warn about")
        XCTAssertTrue(spawned.allSatisfy { $0.terminated }, "quitting without asking still tears every shell down")
    }

    func test_quitWithAPaneBusyInAnotherWindow_asks_andCancelKeepsEverything() throws {
        let (delegate, windows) = try twoWindows()
        let busy = try XCTUnwrap(windows.last?.focusedSurfaceForTesting as? RecordingSurface)
        busy.isBusy = true

        XCTAssertEqual(delegate.applicationShouldTerminate(NSApp), .terminateLater)
        defer { NSApp.reply(toApplicationShouldTerminate: false) }

        let asking = try XCTUnwrap(windows.first { $0.isConfirmOpen }, "a busy pane in any window asks first")
        XCTAssertTrue(texts(in: asking).contains("Quit ZenTerm"))
        XCTAssertTrue(
            texts(in: asking).contains(
                "Quitting will close 2 tabs in 2 windows and stop everything running in them."))
        try press(button: "Cancel", in: asking)
        XCTAssertFalse(spawned.contains { $0.terminated }, "Cancel stops nothing")
    }

    func test_confirmingBusyQuitTerminatesItsSurfaces() throws {
        let (delegate, windows) = try twoWindows()
        let busy = try XCTUnwrap(windows.last?.focusedSurfaceForTesting as? RecordingSurface)
        busy.isBusy = true

        XCTAssertEqual(delegate.applicationShouldTerminate(NSApp), .terminateLater)
        defer { NSApp.reply(toApplicationShouldTerminate: false) }
        XCTAssertFalse(busy.terminated)
        let asking = try XCTUnwrap(windows.first { $0.isConfirmOpen })

        try press(button: "Quit", in: asking)
        XCTAssertTrue(spawned.allSatisfy { $0.terminated })
    }
}
