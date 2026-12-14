import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized, .scopedMotion)
@MainActor
final class TabSplitRefusalTests {
    private let mounted: MountedTab

    init() {
        mounted = MountedTab()
    }

    isolated deinit {
        mounted.shutdown()
    }

    private var tab: TabController { mounted.tab }

    @Test func aSplitCheck_answersAsTheSplitWould_andOpensNothing() throws {
        let token = try #require(tab.paneHandles.first?.token)
        #expect(tab.splitRefusal(pane: token, axis: .vertical) == nil)

        mounted.resize(to: NSSize(width: 600, height: 700))
        #expect(tab.splitRefusal(pane: token, axis: .vertical) == .tooSmall)
        #expect(tab.splitRefusal(pane: token, axis: .horizontal) == nil)
        mounted.resize(to: NSSize(width: 300, height: 700))
        #expect(tab.splitRefusal(pane: token, axis: .horizontal) == .tooSmall, "both panes would be under 320 pt wide")
        #expect(tab.split(pane: token, axis: .vertical, command: nil, cwd: nil) == .tooSmall)

        #expect(mounted.spawned.count == 1, "a split check opened a pane")
        mounted.resize(to: NSSize(width: 1200, height: 700))
        tab.split(.vertical)
        tab.toggleZoom()
        mounted.settle()
        #expect(tab.splitRefusal(pane: token, axis: .vertical) == .focusMode)
    }
}
