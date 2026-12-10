import AppKit
import TerminalKit
import XCTest
import ZenTermTestSupport
import os

@testable import ZenTerm

@MainActor
final class RemoteFileLinkRoutingTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var controller: WindowController?

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalOverride = TerminalSurfaceFactory.makeOverride
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
    }

    override func tearDownWithError() throws {
        controller?.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        controller = nil
        TerminalSurfaceFactory.makeOverride = originalOverride
        try super.tearDownWithError()
    }

    func test_aFileLinkClickedInAPaneOnAnotherMachineReachesTheOpener() throws {
        // swiftlint:disable:next window_controller_in_tests - the link crosses the pane's delegate and the window's event route
        let c = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
            initialCWD: FileManager.default.temporaryDirectory)
        c.mountAndStart()
        controller = c
        let asked = expectation(description: "the opener asks the pane's machine for the file")
        let requests = OSAllocatedUnfairLock<[(path: String?, machine: String)]>(initialState: [])
        c.remoteFileOpener = RemoteFileOpener(
            exec: { argv, machine, _ in
                requests.withLock { $0.append((argv.last, machine)) }
                asked.fulfill()
                return MachineExecResult(code: 3, stdout: Data(), stderr: Data(), timedOut: false, truncated: false)
            },
            open: {
                XCTFail("a folder opened: \($0)")
                return false
            })
        let surface = try XCTUnwrap(c.focusedSurfaceForTesting)

        surface.delegate?.surface(surface, wantsToOpenRemoteFile: RemoteFileLink(path: "/srv/app", machine: "air"))

        wait(for: [asked], timeout: 5)
        let sent = requests.withLock { $0 }
        XCTAssertEqual(sent.map(\.path), ["/srv/app"])
        XCTAssertEqual(sent.map(\.machine), ["air"])
    }
}
