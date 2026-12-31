import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct ToolFloatMenuTests {
    private func titles(showsInToolbar: Bool, isRunning: Bool) -> [[String]] {
        let float = ToolFloat(
            id: "probe", order: 1, title: "Probe", icon: "hammer", command: "true", dir: nil, widthFraction: 0.6,
            heightFraction: 0.6, requiresGitRepo: false, persist: .window,
            toggle: KeyChord(command: true, control: true, key: "p"), showsInToolbar: showsInToolbar)
        return ToolFloatMenu.groups(of: float, isRunning: isRunning) { _ in }
            .map { $0.map(\.title) }.filter { !$0.isEmpty }
    }

    @Test func closeShowsOnlyWhileTheFloatRuns_andHideOnlyWhileItIsNotHidden() {
        #expect(titles(showsInToolbar: true, isRunning: false) == [["Edit Tool Float…", "Hide from Toolbar"]])
        #expect(
            titles(showsInToolbar: true, isRunning: true) == [["Edit Tool Float…", "Hide from Toolbar"], ["Close"]])
        #expect(titles(showsInToolbar: false, isRunning: true) == [["Edit Tool Float…"], ["Close"]])
    }
}
