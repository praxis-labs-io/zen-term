import ControlProtocol
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct ControlRearrangeTests {
    private func refusal(_ cmd: ControlCommand, _ args: ControlArgs) -> ControlErrorCode? {
        var reply: ControlReply?
        ControlResponder(windows: { [] }, keyWindow: { nil }).respond(
            to: ControlRequest(id: 1, cmd: cmd, args: args)
        ) { reply = $0 }
        guard case .failure(let error)? = reply else { return nil }
        return error.code
    }

    @Test func eachVerbNeedsWhatItDoes_andAnOpenPane() {
        #expect(refusal(.paneMove, ControlArgs(pane: 5)) == .badRequest)
        #expect(refusal(.paneMove, ControlArgs(pane: 5, toward: .left)) == .notFound)
        #expect(refusal(.paneArrange, ControlArgs(pane: 5)) == .badRequest)
        #expect(refusal(.paneArrange, ControlArgs(pane: 5, arrangement: .rotate)) == .notFound)
    }

    @Test func eachRefusalHasItsCode() {
        let codes = [PaneRearrangeRefusal.drawer, .float, .focusMode, .nothingToChange, .tooSmall].map {
            ControlResponder.error($0, .moveLeft, pane: 5, verb: "pane.move").code
        }
        #expect(codes == [.badRequest, .badRequest, .refused, .refused, .failed])
    }

    @Test func eachWireArgumentRunsItsOwnCommand() {
        #expect(PaneSide.allCases.map(PaneRearrangement.init(moving:)) == [.moveLeft, .moveRight, .moveUp, .moveDown])
        #expect(
            PaneArrangement.allCases.map(PaneRearrangement.init)
                == [.flipVertical, .flipHorizontal, .rotate, .equalize, .equalizeAll])
    }
}
