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

    override func setUpWithError() throws {
        try super.setUpWithError()
        Motion.isReduceMotionEnabled = { true }
        MainActor.assumeIsolated { WindowController.clock = clock }
        TooltipPresenter.shared.clock = clock
        GitRepoStatus.resetForTesting()
        _ = FakeRunner.install()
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

    override func tearDownWithError() throws {
        try super.tearDownWithError()
        TooltipPresenter.shared.dismiss()
        TooltipPresenter.shared.clock = originalTooltipClock
        Self.closeAllWindows()
        MainActor.assumeIsolated { resetCurrentEvent() }
        Motion.isReduceMotionEnabled = originalReduceMotion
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

    static func closeAllWindows() {
        for window in NSApplication.shared.windows {
            window.isReleasedWhenClosed = false
            window.close()
        }
    }
}
