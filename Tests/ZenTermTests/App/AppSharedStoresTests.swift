import AppKit
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class AppSharedStoresTests: WindowTestCase {
    private var originalConfig: GeneralConfig!

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalConfig = GeneralConfig.current
        GeneralConfig.setCurrentForTesting(.builtIn)
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
    }

    override func tearDownWithError() throws {
        TerminalSurfaceFactory.makeOverride = nil
        GeneralConfig.setCurrentForTesting(originalConfig)
        try super.tearDownWithError()
    }

    func test_everyWindowAndTheControlResponderShareTheAppsStores() throws {
        let delegate = AppDelegate()
        delegate.addWindowForTesting()
        delegate.addWindowForTesting()
        let windows = delegate.windowsForTesting
        XCTAssertEqual(windows.count, 2)
        let responder = delegate.controlResponderForTesting()
        defer {
            for window in windows { window.windowWillClose(Notification(name: NSWindow.willCloseNotification)) }
        }

        for window in windows {
            XCTAssertTrue(window.launchedPaneExits === responder.launchedPaneExits, "exits kept apart")
            XCTAssertTrue(window.paneWaits === responder.paneWaits, "waits kept apart")
            XCTAssertTrue(window.paneDrafts === responder.paneDrafts, "drafts kept apart")
        }
    }
}
