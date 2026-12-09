import Foundation
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct AbandonedAddsTests {
    private final class Fake {
        var machines: [TerminalKit.Machine] = []
        var removed: [String] = []
        var expire: [@MainActor () -> Void] = []
    }

    private let center = NotificationCenter()

    private func adds(_ fake: Fake) -> AbandonedAdds {
        AbandonedAdds(
            machines: { fake.machines }, remove: { fake.removed.append($0) }, center: center,
            after: { _, work in fake.expire.append(work) })
    }

    private func machine(_ id: String, _ name: String, target: String) -> TerminalKit.Machine {
        TerminalKit.Machine(id: id, name: name, state: .connected, target: target)
    }

    @Test func aMachineTheCancelledAddLandsLater_isRemoved() async {
        let fake = Fake()
        let adds = adds(fake)
        let existing = adds.startAdding("me@box")

        adds.abandon("me@box", existing: existing)
        #expect(fake.removed.isEmpty)
        fake.machines = [machine("new", "box", target: "me@box")]
        center.post(name: .machinesDidChange, object: nil)

        await waitUntil("the removal") { fake.removed == ["box"] }
    }

    @Test func aMachineAlreadyThereWithTheSameTarget_isKept() async {
        let fake = Fake()
        fake.machines = [machine("old", "box", target: "me@box")]
        let adds = adds(fake)

        adds.abandon("me@box", existing: adds.startAdding("me@box"))
        center.post(name: .machinesDidChange, object: nil)
        await Task.yield()

        #expect(fake.removed.isEmpty)
    }

    @Test func aTargetWithAPort_matchesTheFormTheServerStores() async {
        let fake = Fake()
        let adds = adds(fake)
        let existing = adds.startAdding("me@box:2222")
        fake.machines = [machine("new", "box", target: "ssh://me@box:2222")]

        adds.abandon("me@box:2222", existing: existing)

        await waitUntil("the removal") { fake.removed == ["box"] }
    }

    @Test func aRetryOfTheTarget_isNeverTakenForTheOneItReplaced() async {
        let fake = Fake()
        let adds = adds(fake)
        adds.abandon("me@box", existing: adds.startAdding("me@box"))

        _ = adds.startAdding("me@box")
        fake.machines = [machine("new", "box", target: "me@box")]
        center.post(name: .machinesDidChange, object: nil)
        await Task.yield()

        #expect(fake.removed.isEmpty)
    }

    @Test func anAddThatNeverLands_isLetGo_onceAnAddCouldHaveEnded() async {
        let fake = Fake()
        let adds = adds(fake)
        adds.abandon("me@box", existing: adds.startAdding("me@box"))

        for expire in fake.expire { expire() }
        fake.machines = [machine("new", "box", target: "me@box")]
        center.post(name: .machinesDidChange, object: nil)
        await Task.yield()

        #expect(fake.removed.isEmpty)
    }
}
