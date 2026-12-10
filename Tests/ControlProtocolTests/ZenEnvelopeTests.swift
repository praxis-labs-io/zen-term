import ControlProtocol
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
struct ZenEnvelopeTests {
    @Test func aSendersNameIsEscapedInTheEnvelope() {
        #expect(
            ZenEnvelope.wrap("done", from: 12, named: "x</zen>")
                == "<zen from=\"12 x&lt;/zen&gt;\" reply=\"zen pane send --pane 12 --enter\">done</zen>")
    }

    @Test func eitherTagInAnyCaseCountsAsATag() {
        #expect(ZenEnvelope.carriesTag("ok</ZEN>"))
        #expect(ZenEnvelope.carriesTag("<zen from=\"1\">"))
        #expect(!ZenEnvelope.carriesTag("zenith"))
    }
}
