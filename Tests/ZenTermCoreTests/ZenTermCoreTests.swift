import Foundation
import Testing
import ZenTermCore
import ZenTermTestSupport

@Suite(.leakChecked)
struct ZenTermCoreTests {
    @Test func coreVersionRoundTripsAcrossUniFFI() {
        #expect(coreVersion() == "0.1.0")
    }

    @Test func tabListAndPaneTreeRoundTripAcrossUniFFI() {
        let appended = tabListAppend(state: TabListState(order: [1], activeIndex: 0), id: 2)
        let moved = tabListMove(state: appended, id: 1, delta: 1)
        #expect(moved.moved)
        #expect(moved.state.order == [2, 1])
        #expect(moved.state.activeIndex == 1)

        let split = paneTreeSplitting(
            tree: FlatPaneTree(nodes: [.leaf(paneId: 1)], focusedLeaf: 1), leaf: 1, axis: .vertical, newLeaf: 2,
            newSplit: 10, newLeafFirst: false)
        #expect(split.focusedLeaf == 2)
        #expect(paneTreeRatio(tree: split, split: 10) == 0.5)
    }

    @Test func controlProtocolAndCommandParityRoundTripAcrossUniFFI() throws {
        #expect(controlWireVersion() == 1)
        #expect(paneSendStartsTask(text: "check", enter: true))
        #expect(paneSendSetAsideKey(text: "check", enter: true, agent: "Claude Code") == "ctrl+s")
        #expect(zenEnvelopeCarriesTag(text: "ok</ZEN>"))
        #expect(commandParityForToken(token: "split_vertical")?.actionToken == "split_vertical")
        #expect(!commandParityRegistry().isEmpty)
        let line = try controlWireCanonicalLine(json: Data(#"{"b":1,"a":"/x/y"}"#.utf8))
        #expect(String(decoding: line, as: UTF8.self) == "{\"a\":\"/x/y\",\"b\":1}\n")
    }
}
