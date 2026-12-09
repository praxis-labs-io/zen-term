import Foundation
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct InFlightAddsTests {
    private final class Fake {
        var machines: [TerminalKit.Machine] = []
        var removed: [String] = []
        var expire: [@MainActor () -> Void] = []
    }

    private let center = NotificationCenter()

    private func adds(_ fake: Fake) -> InFlightAdds {
        InFlightAdds(
            machines: { fake.machines }, remove: { fake.removed.append($0) }, center: center,
            after: { _, work in fake.expire.append(work) })
    }

    private func machine(_ id: String, _ name: String, target: String) -> TerminalKit.Machine {
        TerminalKit.Machine(id: id, name: name, state: .connected, target: target)
    }

    @Test func aMachineTheCancelledAddLandsLater_isRemoved() async throws {
        let fake = Fake()
        let adds = adds(fake)
        let claim = try #require(adds.claim("me@box"))

        claim.abandon()
        #expect(fake.removed.isEmpty)
        fake.machines = [machine("new", "box", target: "me@box")]
        center.post(name: .machinesDidChange, object: nil)

        await waitUntil("the removal") { fake.removed == ["box"] }
    }

    @Test func aMachineAlreadyThereWithTheSameTarget_isKept() async throws {
        let fake = Fake()
        fake.machines = [machine("old", "box", target: "me@box")]
        let adds = adds(fake)

        try #require(adds.claim("me@box")).abandon()
        center.post(name: .machinesDidChange, object: nil)
        await Task.yield()

        #expect(fake.removed.isEmpty)
    }

    @Test func aTargetWithAPort_matchesTheFormTheServerStores() async throws {
        let fake = Fake()
        let adds = adds(fake)
        let claim = try #require(adds.claim("me@box:2222"))
        fake.machines = [machine("new", "box", target: "ssh://me@box:2222")]

        claim.abandon()

        await waitUntil("the removal") { fake.removed == ["box"] }
    }

    @Test func aSecondAddOfTheTarget_isRefusedWhileTheFirstRuns_andTakesItOnceItEnds() throws {
        let adds = adds(Fake())
        let first = try #require(adds.claim("me@box:2222"))

        #expect(adds.claim("me@box:2222") == nil, "another window's add of the target runs")
        #expect(adds.claim("ssh://me@box:2222") == nil, "the same address, as the server stores it")
        #expect(adds.claim("me@air") != nil)

        first.release()

        #expect(adds.claim("me@box:2222") != nil)
    }

    @Test func anotherWindowsAddAfterACancel_keepsItsMachine() async throws {
        let fake = Fake()
        let adds = adds(fake)
        try #require(adds.claim("me@box")).abandon()

        let other = try #require(adds.claim("me@box"))
        fake.machines = [machine("new", "box", target: "me@box")]
        center.post(name: .machinesDidChange, object: nil)
        await Task.yield()
        other.release()

        #expect(fake.removed.isEmpty)
    }

    @Test func aClaimEndsOnce_soALateAbandonNeverTakesTheNextAdd() async throws {
        let fake = Fake()
        let adds = adds(fake)
        let first = try #require(adds.claim("me@box"))
        first.release()
        let second = try #require(adds.claim("me@box"))

        first.abandon()
        fake.machines = [machine("new", "box", target: "me@box")]
        center.post(name: .machinesDidChange, object: nil)
        await Task.yield()

        #expect(fake.removed.isEmpty)
        #expect(adds.claim("me@box") == nil, "the second add still holds the target")
        second.release()
    }

    @Test func anAddThatNeverLands_isLetGo_onceAnAddCouldHaveEnded() async throws {
        let fake = Fake()
        let adds = adds(fake)
        try #require(adds.claim("me@box")).abandon()

        for expire in fake.expire { expire() }
        fake.machines = [machine("new", "box", target: "me@box")]
        center.post(name: .machinesDidChange, object: nil)
        await Task.yield()

        #expect(fake.removed.isEmpty)
    }
}
