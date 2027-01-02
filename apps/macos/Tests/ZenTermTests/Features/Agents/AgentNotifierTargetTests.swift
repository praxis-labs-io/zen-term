import TabKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct AgentNotifierTargetTests {
    @Test func aNotificationsTargetSurvivesItsUserInfo_andATerminalsIdentifierNeverMatchesATabs() {
        let targets: [AgentNotifier.Target] = [.tab(windowID: 2, tabID: TabID(7)), .terminal("t7")]

        #expect(targets.map { AgentNotifier.Target(userInfo: $0.userInfo) } == targets)
        #expect(Set(targets.map(\.identifier)).count == 2)
        #expect(AgentNotifier.Target(userInfo: ["unrelated": 1]) == nil)
    }
}
