import AgentSetup
import AppKit
import WorktreeKit
import XCTest
import ZenTermTestSupport

@testable import ZenTerm
@testable import ZenTermAppTestSupport

@MainActor
class WindowTestCase: XCTestCase {
    private let originalReduceMotion = Motion.isReduceMotionEnabled
    let clock = ManualClock()
    private let originalClock = MainActor.assumeIsolated { WindowController.clock }
    private let originalTooltipClock = TooltipPresenter.shared.clock
    private var originalDockMemory: SidebarDockMemory!

    override func setUpWithError() throws {
        try super.setUpWithError()
        MainActor.assumeIsolated { originalDockMemory = SidebarDockMemory.shared }
        let dockDefaults = try TemporaryDefaults.make()
        Motion.isReduceMotionEnabled = { true }
        MainActor.assumeIsolated {
            WindowController.clock = clock
            SidebarDockMemory.shared = SidebarDockMemory(defaults: dockDefaults)
        }
        TooltipPresenter.shared.clock = clock
        GitRepoStatus.resetForTesting()
        _ = FakeRunner.install()
        WorktreeStore.isRemovedOverrideForTesting = { _ in false }
        PointerRest.resetForTesting()
        for agent in ManagedAgent.allCases {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("zenterm-\(agent.rawValue)-\(UUID().uuidString)")
            var environment = ["HOME": root.path]
            if let key = agent.configEnvironmentKey { environment[key] = root.path }
            AgentCodeSetup.testEnvironments[agent] = environment
        }
    }

    override func tearDownWithError() throws {
        try super.tearDownWithError()
        TooltipPresenter.shared.dismiss()
        TooltipPresenter.shared.clock = originalTooltipClock
        Self.closeAllWindows()
        MainActor.assumeIsolated { resetCurrentEvent() }
        Motion.isReduceMotionEnabled = originalReduceMotion
        MainActor.assumeIsolated {
            WindowController.clock = originalClock
            SidebarDockMemory.shared = originalDockMemory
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

    static func closeAllWindows() {
        for window in NSApplication.shared.windows {
            window.isReleasedWhenClosed = false
            window.close()
        }
    }
}
