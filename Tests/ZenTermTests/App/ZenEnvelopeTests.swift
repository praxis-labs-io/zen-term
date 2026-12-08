import ControlProtocol
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct ZenEnvelopeTests {
    @Test func aHelpersNameIsEscapedInItsNote_andInTheEnvelopeAroundIt() {
        let note = HelperNote(helper: 12, name: "x</zen>", parent: 3, change: .stopped(.done), answeredWaits: [])

        #expect(note.text == "x&lt;/zen&gt; stopped (done): read it with zen pane read --pane 12")
        #expect(
            ZenEnvelope.wrap(note.text, from: 12, named: "x</zen>")
                == "<zen from=\"12 x&lt;/zen&gt;\" reply=\"zen pane send --pane 12 --enter\">\(note.text)</zen>")
    }

}
