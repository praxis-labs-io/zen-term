import Foundation
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct NewWorktreeRefusalToastTests {
    private let start = Date(timeIntervalSinceReferenceDate: 0)

    @Test func rowsRefusedForDifferentReasonsEachSayWhy_insideTheThrottle() {
        var throttle = ToastThrottle<SidebarController.NewWorktreeRefusal>()

        let first = WindowController.newWorktreeRefusedToast(.worktree, throttle: &throttle, at: start)
        let second = WindowController.newWorktreeRefusedToast(
            .unconfigured, throttle: &throttle, at: start.addingTimeInterval(1))

        #expect(first == WindowController.newWorktreeRefusedToast(.worktree))
        #expect(second == WindowController.newWorktreeRefusedToast(.unconfigured))
    }

    @Test func theSameReasonAgainInsideTheThrottleShowsNothing() {
        var throttle = ToastThrottle<SidebarController.NewWorktreeRefusal>()
        _ = WindowController.newWorktreeRefusedToast(.worktree, throttle: &throttle, at: start)

        #expect(
            WindowController.newWorktreeRefusedToast(.worktree, throttle: &throttle, at: start.addingTimeInterval(1))
                == nil)
    }
}
