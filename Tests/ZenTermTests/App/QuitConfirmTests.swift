import AppKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class QuitConfirmTests: WindowTestCase {
    private var spawned: [RecordingSurface] = []
    private var originalConfig: GeneralConfig!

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
        try super.tearDownWithError()
    }

    private func twoWindows() throws -> (AppDelegate, [WindowController]) {
        let delegate = AppDelegate()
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

    private func drainMainQueue() {
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 2)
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

    func test_quitWithAHiddenDrawerBusy_namesTheDrawer() throws {
        let delegate = AppDelegate()
        delegate.addWindowForTesting()
        let c = try XCTUnwrap(delegate.windowsForTesting.first)
        c.handle(.toggleBottomDrawer)
        let drawer = try XCTUnwrap(spawned.last)
        c.handle(.toggleBottomDrawer)
        drawer.isBusy = true

        XCTAssertEqual(delegate.applicationShouldTerminate(NSApp), .terminateLater)
        defer { NSApp.reply(toApplicationShouldTerminate: false) }

        XCTAssertTrue(c.isConfirmOpen)
        XCTAssertTrue(
            texts(in: c).contains(
                "Quitting will close your tab and stop everything running in it, including the bottom drawer."))
        try press(button: "Quit", in: c)
        XCTAssertTrue(spawned.allSatisfy { $0.terminated }, "Quit tears every shell down")
    }

    func test_quitAcrossWindows_namesNothing_becauseEachWindowNamesOnlyWhatItHides() throws {
        let (delegate, windows) = try twoWindows()
        windows[0].handle(.toggleBottomDrawer)
        let drawer = try XCTUnwrap(spawned.last)
        windows[0].handle(.toggleBottomDrawer)
        drawer.isBusy = true
        let visible = try XCTUnwrap(windows[1].focusedSurfaceForTesting as? RecordingSurface)
        visible.isBusy = true

        XCTAssertEqual(delegate.applicationShouldTerminate(NSApp), .terminateLater)
        defer { NSApp.reply(toApplicationShouldTerminate: false) }

        let asking = try XCTUnwrap(windows.first { $0.isConfirmOpen })
        XCTAssertTrue(
            texts(in: asking).contains(
                "Quitting will close 2 tabs in 2 windows and stop everything running in them."),
            "a partial list would hide the other window's running pane")
    }

    func test_quitCopy_countsTabsAndWindowsInEveryCombination() {
        func message(_ tabs: Int, _ windows: Int) -> String? {
            guard case .message(let text) = CloseWarning.quit(tabCount: tabs, windowCount: windows, naming: []).body
            else { return nil }
            return text
        }
        XCTAssertEqual(message(1, 1), "Quitting will close your tab and stop everything running in it.")
        XCTAssertEqual(message(3, 1), "Quitting will close all 3 tabs and stop everything running in them.")
        XCTAssertEqual(message(0, 1), "Quitting will close the window and stop everything running in it.")
        XCTAssertEqual(message(1, 2), "Quitting will close 1 tab in 2 windows and stop everything running in them.")
        XCTAssertEqual(message(4, 2), "Quitting will close 4 tabs in 2 windows and stop everything running in them.")
        XCTAssertEqual(message(0, 2), "Quitting will close 2 windows and stop everything running in them.")
    }
}
