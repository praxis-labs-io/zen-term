import AgentSetup
import AppKit
import WorktreeKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

class WindowTestCase: XCTestCase {
    /// Captured at init, before any setup hook can pin it.
    private let originalReduceMotion = Motion.isReduceMotionEnabled
    private let originalLanding = Motion.landing
    let landings = MotionLandings()
    let clock = ManualClock()
    private let originalClock = MainActor.assumeIsolated { WindowController.clock }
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
        }
        for agent in ManagedAgent.allCases {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("zenterm-\(agent.rawValue)-\(UUID().uuidString)")
            var environment = ["HOME": root.path]
            if let key = agent.configEnvironmentKey { environment[key] = root.path }
            AgentCodeSetup.testEnvironments[agent] = environment
        }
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
            SidebarController.resetLastChoiceForTesting()
        }
        WorktreeStore.isRemovedOverrideForTesting = nil
        MachineCommand.runOverrideForTesting = nil
        GitRepoStatus.resetForTesting()
        PointerRest.resetForTesting()
        for agent in ManagedAgent.allCases {
            let key = agent.configEnvironmentKey ?? "HOME"
            if let folder = AgentCodeSetup.testEnvironments.removeValue(forKey: agent)?[key] {
                try? FileManager.default.removeItem(atPath: folder)
            }
        }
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
    func click(at point: NSPoint, in window: NSWindow) {
        func mouse(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        NSApp.postEvent(mouse(.leftMouseUp), atStart: false)
        NSApp.sendEvent(mouse(.leftMouseDown))
        if let release = NSApp.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .default, dequeue: true) {
            NSApp.sendEvent(release)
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
