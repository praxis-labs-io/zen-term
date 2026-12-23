import Foundation
import ServerKit
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
struct ServerLabelTests {
    @Test func forToolSetsScratchLabel_andMovingToPaneClearsIt() {
        let tab = UUID()
        let workspace = UUID()

        let tool = ServerLabel.forTool(tab: tab, workspace: workspace)
        #expect(tool[ServerLabel.tab] == tab.uuidString)
        #expect(tool[ServerLabel.workspace] == workspace.uuidString)
        #expect(tool[ServerLabel.tool] == ServerLabel.scratchTool)

        let pane = ServerLabel.movingToPane(tab: tab, workspace: workspace)
        #expect(pane[ServerLabel.tab] == tab.uuidString)
        #expect(pane[ServerLabel.workspace] == workspace.uuidString)
        #expect(pane[ServerLabel.tool] == "")
    }
}
