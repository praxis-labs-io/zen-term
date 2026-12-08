import AppKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm

class WindowTestCase: XCTestCase {
    /// Captured at init, before any setup hook can pin it.
    private let originalReduceMotion = Motion.isReduceMotionEnabled
    private let originalLanding = Motion.landing
    let landings = MotionLandings()
    let clock = ManualClock()
    private let originalClock = MainActor.assumeIsolated { WindowController.clock }
    private let originalConnectAfter = MainActor.assumeIsolated { HostConnectView.after }
    private let originalConnectNow = MainActor.assumeIsolated { HostConnectView.now }
    private let originalTooltipClock = TooltipPresenter.shared.clock
    // A window probes git for its sidebar on its own, so git answers from a stand-in unless a test opts out.
    private(set) var git: FakeRunner!

    // Fixtures open worktrees at never-created folders the removal check reads as deleted, and Settings writes agent folders.
    override func setUpWithError() throws {
        try super.setUpWithError()
        Motion.isReduceMotionEnabled = { true }
        Motion.landing = landings.hold
        MainActor.assumeIsolated { WindowController.clock = clock }
        TooltipPresenter.shared.clock = clock
        GitRepoStatus.resetForTesting()
        git = FakeRunner.install()
        WorktreeStore.isRemovedOverrideForTesting = { _ in false }
        PointerRest.resetForTesting()
        MainActor.assumeIsolated {
            SidebarController.resetLastChoiceForTesting()
            HostConnectView.after = { _, work in work() }
        }
        ClaudeCodeSetup.configRootOverrideForTesting = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-claude-\(UUID().uuidString)")
        PiCodeSetup.configRootOverrideForTesting = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-pi-\(UUID().uuidString)")
        RunOutput.folderOverrideForTesting = FileManager.default.temporaryDirectory
            .appendingPathComponent("zenterm-run-output-\(UUID().uuidString)")
    }

    // For a test whose assertions are about what real git answers; call it before the window is built.
    func useRealGit() {
        MachineCommand.runOverrideForTesting = nil
        git = nil
    }

    /// Not `tearDown`, which runs first and would close windows before a subclass's own teardown.
    override func tearDownWithError() throws {
        try super.tearDownWithError()
        TooltipPresenter.shared.dismiss()
        TooltipPresenter.shared.clock = originalTooltipClock
        Self.closeAllWindows()
        MainActor.assumeIsolated { resetCurrentEvent() }
        landings.discard()
        Motion.isReduceMotionEnabled = originalReduceMotion
        Motion.landing = originalLanding
        MainActor.assumeIsolated {
            WindowController.clock = originalClock
            HostConnectView.after = originalConnectAfter
            HostConnectView.now = originalConnectNow
            SidebarController.resetLastChoiceForTesting()
        }
        WorktreeStore.isRemovedOverrideForTesting = nil
        MachineCommand.runOverrideForTesting = nil
        GitRepoStatus.resetForTesting()
        if let folder = RunOutput.folderOverrideForTesting { try? FileManager.default.removeItem(at: folder) }
        RunOutput.folderOverrideForTesting = nil
        PointerRest.resetForTesting()
        ClaudeCodeSetup.configRootOverrideForTesting.map { try? FileManager.default.removeItem(at: $0) }
        ClaudeCodeSetup.configRootOverrideForTesting = nil
        PiCodeSetup.configRootOverrideForTesting.map { try? FileManager.default.removeItem(at: $0) }
        PiCodeSetup.configRootOverrideForTesting = nil
    }

    @MainActor
    func toastTexts(in c: WindowController) -> [String] {
        guard let content = c.window.contentView else { return [] }
        return Self.descendants(of: content).compactMap { $0 as? ToastView }
            .flatMap { Self.descendants(of: $0).compactMap { ($0 as? NSTextField)?.stringValue } }
    }

    @MainActor
    func confirmTexts(in c: WindowController) -> [String] {
        guard let content = c.window.contentView else { return [] }
        return Self.descendants(of: content).compactMap { $0 as? ConfirmCard }
            .flatMap { Self.descendants(of: $0).compactMap { ($0 as? NSTextField)?.stringValue } }
    }

    private static func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    /// Clears `isReleasedWhenClosed`, or `close()` over-releases a window `WindowController` still owns.
    static func closeAllWindows() {
        for window in NSApplication.shared.windows {
            window.isReleasedWhenClosed = false
            window.close()
        }
    }

    @MainActor
    func takesAClickAtItsCenter(_ view: NSView) throws -> Bool {
        let contentView = try XCTUnwrap(view.window?.contentView)
        contentView.layoutSubtreeIfNeeded()
        let center = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: contentView)
        return contentView.hitTest(center)?.isDescendant(of: view) == true
    }
}
