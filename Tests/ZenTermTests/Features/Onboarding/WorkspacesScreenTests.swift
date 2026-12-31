import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .scopedAppConfig)
struct WorkspacesScreenTests {
    private struct Released {
        weak var view: NSView?
    }

    @Test func leavingWorkspacesReleasesTheFolderControlsEvenWhileTheFocusCallbackSurvives() {
        let setup = OnboardingWorkspaceSetup(folders: [URL(fileURLWithPath: "/test/notes")])
        setup.refresh()
        let screen = WorkspacesScreen(setup: setup)
        for _ in 1...2 {
            let (views, focusStops) = autoreleasepool {
                let visit = ShowcaseLifetime(clock: ManualClock())
                let piece = screen.mount(OnboardingStepContext(lifetime: visit, direction: .forward))
                let views = ([piece.view] + piece.focusStops()).map { Released(view: $0) }
                visit.cancel()
                return (views, piece.focusStops)
            }
            #expect(views.count == 3)
            let retained = views.compactMap { $0.view.map { String(describing: type(of: $0)) } }
            #expect(retained.isEmpty)
            #expect(focusStops().isEmpty)
        }
    }
}
