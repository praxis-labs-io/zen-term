import ControlProtocol
import Foundation
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
struct ControlWireGoldenTests {
    private func text(_ data: Data) -> String { String(decoding: data, as: UTF8.self) }

    @Test func goldenRequestAndResponseLinesMatchSharedWireFormat() throws {
        let request = ControlRequest(
            id: 2, cmd: .pageOpen,
            args: ControlArgs(address: "x", waitFor: "Ready", height: .points(440), outliveParent: true))
        let wire = try ControlWire.line(request)
        #expect(
            text(wire)
                == "{\"args\":{\"address\":\"x\",\"height\":\"440pt\",\"outlive_parent\":true,\"wait_for\":\"Ready\"},\"cmd\":\"page.open\",\"id\":2,\"v\":1}\n"
        )
        #expect(try ControlRequest.decode(wire).get() == request)

        let hello = try HelloResult(app: "1.2.3").responseLine(id: 4)
        #expect(text(hello) == "{\"id\":4,\"ok\":true,\"result\":{\"app\":\"1.2.3\",\"protocol\":1},\"v\":1}\n")

        let err = try ControlError(.unknownCommand, "There is no command named x.").responseLine(id: 2)
        #expect(
            text(err)
                == "{\"error\":{\"code\":\"unknown_command\",\"message\":\"There is no command named x.\"},\"id\":2,\"ok\":false,\"v\":1}\n"
        )

        let snapshot = SnapshotResult(
            pane: 55, address: "t7", path: "/tmp/55-1.png", width: 1100, height: 2200, scale: 2)
        #expect(
            text(try ControlWire.line(snapshot))
                == "{\"address\":\"t7\",\"capture\":\"window\",\"height\":2200,\"pane\":55,\"path\":\"/tmp/55-1.png\",\"scale\":2,\"width\":1100}\n"
        )

        let evalAnimate = ControlRequest(
            id: 8, cmd: .pageEval, args: ControlArgs(pane: 55, script: "", animate: true))
        let evalWire = try ControlWire.line(evalAnimate)
        #expect(try ControlRequest.decode(evalWire).get() == evalAnimate)
    }

    @Test func shortcutRequestAndUnboundReplyRoundTrip() throws {
        let request = ControlRequest(id: 5, cmd: .shortcut, args: ControlArgs(name: "toggle_sidebar"))
        let wire = try ControlWire.line(request)
        #expect(text(wire) == #"{"args":{"name":"toggle_sidebar"},"cmd":"shortcut","id":5,"v":1}"# + "\n")
        #expect(try ControlRequest.decode(wire).get() == request)

        let unbound = ShortcutResult(name: "toggle_sidebar", shortcut: nil)
        let reply = try unbound.responseLine(id: 5)
        #expect(
            text(reply) == #"{"id":5,"ok":true,"result":{"name":"toggle_sidebar","shortcut":null},"v":1}"# + "\n")
        #expect(try JSONDecoder().decode(ControlResponse<ShortcutResult>.self, from: reply).result == unbound)
    }

    @Test func rejectsTrailingDataTaggedEnumObjectsAndDeeplyNestedLines() {
        let trailing = ControlRequest.decode(Data(#"{"v":1,"id":1,"cmd":"view"} trailing"#.utf8))
        guard case .failure(let trailingRejection) = trailing else {
            Issue.record("trailing data decoded")
            return
        }
        #expect(trailingRejection.error.code == .badRequest)

        let tagged = ControlRequest.decode(
            Data(#"{"v":1,"id":12,"cmd":"pane.move","args":{"side":{"right":null}}}"#.utf8))
        guard case .failure(let taggedRejection) = tagged else {
            Issue.record("externally tagged enum decoded")
            return
        }
        #expect(taggedRejection.id == 12)
        #expect(taggedRejection.error.code == .badRequest)

        let deep = String(repeating: "[", count: 200) + String(repeating: "]", count: 200)
        guard case .failure(let deepRejection) = ControlRequest.decode(Data(deep.utf8)) else {
            Issue.record("deeply nested line decoded")
            return
        }
        #expect(deepRejection.error.code == .badRequest)
    }

    @Test func wireDeadlinesMatchSharedRules() {
        #expect(ControlWire.setsOwnDeadline(.sshAskpass))
        #expect(ControlWire.setsOwnDeadline(.pageWait))
        #expect(!ControlWire.setsOwnDeadline(.view))
        #expect(ControlWire.answerWait(for: .sshAskpass) == 605)
        #expect(ControlWire.answerWait(for: .pageWait) == 605)
        #expect(ControlWire.answerWait(for: .view) == 300)
    }
}
