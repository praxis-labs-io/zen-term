import XCTest
import ZenTermTestSupport

@testable import ZenTerm

final class PaneDraftsTests: XCTestCase {
    private let drafts = PaneDrafts()
    private let surface = SurfaceID(raw: 1)
    private let clock = ManualClock()
    private var delivered: [(name: String, overDraft: Bool)] = []
    private var dropped: [String] = []

    override func setUp() {
        super.setUp()
        drafts.clock = clock
    }

    private func message(
        _ name: String, setsDraftAside: @escaping () -> Bool = { true }, isBlocked: @escaping () -> Bool = { false }
    ) -> PaneDrafts.Message {
        PaneDrafts.Message(
            isTask: false, setsDraftAside: setsDraftAside, isBlocked: isBlocked,
            deliver: { [unowned self] in delivered.append((name, $0)) },
            drop: { [unowned self] _ in dropped.append(name) })
    }

    func test_aMessageBehindADroppedOneIsJudgedOnItsOwn_soOneThatCannotSetTheDraftAsideWaits() {
        var blocked = true
        drafts.typed(.add("mine"), into: surface)
        drafts.queue(surface, message("submits", isBlocked: { blocked }))
        drafts.queue(surface, message("only pastes", setsDraftAside: { false }))

        clock.advance(by: PaneDrafts.draftWait)
        for _ in 0...Int(PaneDrafts.longestBlockedHold) {
            if dropped.isEmpty { clock.advance(by: PaneDrafts.blockedRecheck) } else { blocked = false }
        }
        clock.advance(by: 3600)

        XCTAssertEqual(dropped, ["submits"])
        XCTAssertTrue(delivered.isEmpty, "\(delivered)")
    }

    func test_anAgentThatCanSetTheDraftAsideOnlyLaterStillGetsTheMinute() {
        var canSetAside = false
        drafts.typed(.add("mine"), into: surface)
        drafts.queue(surface, message("go", setsDraftAside: { canSetAside }))
        canSetAside = true

        clock.advance(by: PaneDrafts.draftWait)

        XCTAssertEqual(delivered.map(\.name), ["go"])
        XCTAssertEqual(delivered.map(\.overDraft), [true])
    }
}
