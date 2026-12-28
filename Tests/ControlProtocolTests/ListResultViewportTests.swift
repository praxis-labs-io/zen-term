import ControlProtocol
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
struct ListResultViewportTests {
    @Test func aPaneKeepsItsViewportThroughEveryCopy() {
        let size = ListResult.Size(width: 390, height: 844)
        let pane = ListResult.Pane(
            token: 41, drawer: nil, title: "", cwd: nil, busy: false, agent: nil, kind: "page", viewport: size)

        #expect(
            pane.overlaying(token: 41, process: nil, name: nil, parent: nil, parentAddress: nil).viewport == size)
        #expect(pane.carrying(firstTask: nil).viewport == size)
        #expect(pane.placing(bounds: nil, boundsIn: nil).viewport == size)
        #expect(pane.carrying(canvas: nil).viewport == size)
    }
}
