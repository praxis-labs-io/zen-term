import AppKit
import XCTest
import ZenTermTestSupport

@testable import TerminalKit
@testable import ZenTerm
@testable import ZenTermAppTestSupport

final class QuitTeardownTests: WindowTestCase {
    private var spawned: [RecordingSurface] = []
    private var controller: WindowController?

    override func setUp() {
        super.setUp()
        spawned = []
        TerminalSurfaceFactory.makeOverride = { [weak self] in
            let surface = RecordingSurface()
            self?.spawned.append(surface)
            return surface
        }
    }

    override func tearDown() {
        TerminalSurfaceFactory.makeOverride = nil
        controller?.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        controller = nil
        super.tearDown()
    }

    private func makeController() -> WindowController {
        let c = WindowController(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 560), initialCWD: nil)
        controller = c
        c.mountAndStart()
        return c
    }

    func test_tearDownForQuitTerminatesEverySurface() {
        let c = makeController()
        XCTAssertFalse(spawned.isEmpty, "no surface was created")
        XCTAssertFalse(spawned.contains { $0.terminated }, "surfaces died before the quit")

        c.tearDownForQuit()

        XCTAssertTrue(spawned.allSatisfy { $0.terminated }, "quit left surfaces running")
    }

    func test_tearDownForQuitTerminatesDrawerSurfaces() {
        let c = makeController()
        c.handle(.toggleBottomDrawer)
        XCTAssertGreaterThanOrEqual(spawned.count, 2, "drawer surface was never created")

        c.tearDownForQuit()

        XCTAssertTrue(spawned.allSatisfy { $0.terminated }, "quit left the drawer's shell running")
    }

    func test_quitTeardownTerminatesEverySurfaceThenCompletesOnce() {
        let delegate = AppDelegate()
        delegate.addWindowForTesting()
        XCTAssertFalse(spawned.isEmpty, "no surface was created")
        XCTAssertFalse(spawned.contains { $0.terminated }, "surfaces died before the quit")

        let clock = ManualClock()
        let original = ShellSessionReaper.shared.expireDrain
        ShellSessionReaper.shared.expireDrain = { _ = clock.schedule(after: $0, $1) }
        defer { ShellSessionReaper.shared.expireDrain = original }
        var completions = 0
        let done = expectation(description: "quit teardown completed")
        delegate.quitTeardownForTesting {
            completions += 1
            if completions == 1 { done.fulfill() }
        }
        wait(for: [done], timeout: 10)

        XCTAssertTrue(spawned.allSatisfy { $0.terminated }, "quit left surfaces running")

        clock.advance(by: ShellSessionReaper.quitSweepBudget)
        drainMainQueue()
        XCTAssertEqual(completions, 1, "quit must complete exactly once")
    }

    func test_tearDownForQuit_stopsTheGitProbeOfTheSettingsItShows() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-quit-settings-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let workspace = root.appendingPathComponent("alpha", isDirectory: true)
        try "[Alpha]\npath = \(workspace.path)\n"
            .write(to: root.appendingPathComponent("workspaces"), atomically: true, encoding: .utf8)
        ConfigLoader.defaultRootOverrideForTesting = root
        GitRepoStatus.suspendProbesForTesting(true)
        defer {
            GitRepoStatus.suspendProbesForTesting(false)
            ConfigLoader.defaultRootOverrideForTesting = nil
            try? FileManager.default.removeItem(at: root)
        }
        let c = makeController()
        c.openSettings(landing: .workspaces)
        waitUntil(GitRepoStatus.walksGitEntryForTesting(workspace), "Settings to queue its workspace's probe")

        c.tearDownForQuit()
        GitRepoStatus.suspendProbesForTesting(false)
        waitUntil(GitRepoStatus.branchProbesIdleForTesting, "the queued probes to finish")

        let probed = git.ran.filter { $0.argv.contains(workspace.path) || $0.folder == workspace }
        XCTAssertTrue(probed.isEmpty, "quit left Settings' probe to run \(probed.map(\.argv))")
    }

    func test_tearDownForQuitIsIdempotentWithTheCloseButton() {
        let c = makeController()
        c.tearDownForQuit()
        c.windowWillClose(Notification(name: NSWindow.willCloseNotification))

        XCTAssertTrue(spawned.allSatisfy { $0.terminated })
    }
}
