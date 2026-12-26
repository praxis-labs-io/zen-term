import Foundation
import Testing
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

@Suite(.leakChecked)
@MainActor
struct TerminalServerReattachCourseTests {
    private func terminal(state: String, reason: String? = nil) throws -> ServerTerminal {
        let ended = reason.map { #","reason":"\#($0)""# } ?? ""
        let json =
            #"{"address":"air/t7","state":"\#(state)"\#(ended),"argv":[],"cwd":"/","labels":{},"cols":80,"rows":24}"#
        return try JSONDecoder().decode(ServerTerminal.self, from: Data(json.utf8))
    }

    @Test func aRemovedNotFoundDuringPreAttachClosesOrReruns_insteadOfStartingFresh() {
        let removed = ServerError.refused(kind: "not_found", message: "no terminal", removed: true)
        let neverIssued = ServerError.refused(kind: "not_found", message: "no terminal", removed: false)
        let offline = ServerError.refused(kind: "unavailable", message: "offline", removed: false)

        #expect(TerminalServer.preAttachCourse(for: .failure(removed)) == .removed)
        #expect(TerminalServer.preAttachCourse(for: .failure(neverIssued)) == .startFresh)
        #expect(TerminalServer.preAttachCourse(for: .failure(offline)) == .attach(nil))
    }

    @Test func aLiveOrEndedForGoodRecordAttaches_andALostRecordStartsFresh() throws {
        let live = try terminal(state: "live")
        let exited = try terminal(state: "finished", reason: "exited")
        let lost = try terminal(state: "finished", reason: "lost")

        #expect(TerminalServer.preAttachCourse(for: .success(live)) == .attach(live))
        #expect(TerminalServer.preAttachCourse(for: .success(exited)) == .attach(exited))
        #expect(TerminalServer.preAttachCourse(for: .success(lost)) == .startFresh)
    }

    @Test func attachRefusalEndedForGoodRecognizesConfirmedRemoval() {
        #expect(TerminalServer.attachRefusalEndedForGood(kind: "not_found", removed: true) == true)
        #expect(TerminalServer.attachRefusalEndedForGood(kind: "not_found", removed: false) == false)
        #expect(TerminalServer.attachRefusalEndedForGood(kind: "finished", removed: false) == nil)
    }
}
