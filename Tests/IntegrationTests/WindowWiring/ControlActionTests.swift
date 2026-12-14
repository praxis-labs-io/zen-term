import AppKit
import ControlProtocol
import TerminalKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm
@testable import zen

@MainActor
final class ControlActionTests: WindowTestCase {
    private var originalOverride: (() -> TerminalSurface)?
    private var originalConfig: GeneralConfig!

    override func setUpWithError() throws {
        try super.setUpWithError()
        originalOverride = TerminalSurfaceFactory.makeOverride
        originalConfig = GeneralConfig.current
        TerminalSurfaceFactory.makeOverride = { RecordingSurface() }
        GeneralConfig.setCurrentForTesting(.builtIn)
    }

    override func tearDownWithError() throws {
        TerminalSurfaceFactory.makeOverride = originalOverride
        GeneralConfig.setCurrentForTesting(originalConfig)
        try super.tearDownWithError()
    }

    @concurrent
    private static func splitOverSocket(at path: String) async throws {
        let client = ControlClient(path: path, caller: nil, replyTimeout: 2)
        _ = try client.send(.action, ControlArgs(name: "split_vertical"), expecting: NoPayload.self)
    }

    private func paneCount(_ controller: WindowController) -> Int {
        controller.listing().workspaces[0].tabs[0].panes.count
    }

    func test_aNamedActionRunsInTheFrontWindowOverTheSocket() async throws {
        let suite = "zenterm-control-smoke-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let delegate = AppDelegate(windowFrames: WindowFrameMemory(defaults: defaults))
        defer { Self.closeAllWindows() }
        delegate.addWindowForTesting()
        delegate.addWindowForTesting()
        let front = try XCTUnwrap(delegate.windowsForTesting.last)
        let back = try XCTUnwrap(delegate.windowsForTesting.first)
        XCTAssertEqual(paneCount(front), 1)
        XCTAssertEqual(paneCount(back), 1)

        let folder = URL(fileURLWithPath: "/tmp").appendingPathComponent(suite)
        let controlPath = folder.appendingPathComponent("control.sock").path
        let control = delegate.startControlSocket(placement: .fixed(controlPath))
        defer {
            control.stop()
            try? FileManager.default.removeItem(at: folder)
        }
        try await Self.splitOverSocket(at: controlPath)

        XCTAssertEqual(paneCount(front), 2)
        XCTAssertEqual(paneCount(back), 1)
    }
}
