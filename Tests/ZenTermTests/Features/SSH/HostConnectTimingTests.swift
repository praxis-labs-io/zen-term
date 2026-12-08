import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
@Suite(.leakChecked, .serialized)
final class HostConnectTimingTests {
    private var mediaTime: CFTimeInterval = 100
    private var scheduled: [(delay: TimeInterval, work: () -> Void)] = []
    private var handOffs = 0
    private var answersShown: [HostConnectView.Outcome] = []
    private let originalReduceMotion = Motion.isReduceMotionEnabled
    private let originalNow = HostConnectView.now
    private let originalAfter = HostConnectView.after

    init() {
        Motion.isReduceMotionEnabled = { false }
        HostConnectView.now = { [unowned self] in self.mediaTime }
        HostConnectView.after = { [unowned self] delay, work in self.scheduled.append((delay, work)) }
    }

    isolated deinit {
        Motion.isReduceMotionEnabled = originalReduceMotion
        HostConnectView.now = originalNow
        HostConnectView.after = originalAfter
    }

    private func connecting() -> HostConnectView {
        let view = HostConnectView(
            host: SSHHostID(alias: "devbox"), name: "devbox", status: .online, destination: nil, onConnect: {},
            onFocusRequest: {})
        view.onHandOff = { [unowned self] in self.handOffs += 1 }
        view.onAnswerShown = { [unowned self] in self.answersShown.append($0) }
        view.setLogin(HostConnectView.Login(question: nil, output: []))
        return view
    }

    private func runNext() throws -> TimeInterval {
        let next = try #require(scheduled.first, "nothing was scheduled")
        scheduled.removeFirst()
        mediaTime += next.delay
        next.work()
        return next.delay
    }

    @Test func aConnectedAnswerHandsOffOnceTheGlyphHasSettled() throws {
        let view = connecting()
        mediaTime += 1

        view.setLogin(nil)
        view.setOutcome(.connected)
        _ = try runNext()
        _ = try runNext()
        #expect(view.statusForTesting == "Connected")
        #expect(handOffs == 0)

        scheduled.removeLast().work()
        #expect(handOffs == 1)
    }

    @Test func anAnswerReplacedBeforeItLandsIsDropped() {
        let view = connecting()
        view.setLogin(nil)
        view.setOutcome(.connected)

        view.setOutcome(nil)
        for item in scheduled { item.work() }

        #expect(view.emblemForTesting.glyphForTesting == nil)
        #expect(handOffs == 0)
        #expect(answersShown.isEmpty)
    }

    @Test func whileTheAnswerFormsReturnDoesNotReconnect() throws {
        var connects = 0
        let view = HostConnectView(
            host: SSHHostID(alias: "devbox"), name: "devbox", status: .online, destination: nil,
            onConnect: { connects += 1 }, onFocusRequest: {})
        view.setLogin(HostConnectView.Login(question: nil, output: []))
        view.setLogin(nil)
        view.setOutcome(.failed(reason: nil))
        let returnKey = try TypedKey.returnKey.event()

        view.keyDown(with: returnKey)
        #expect(connects == 0)
        while !scheduled.isEmpty { _ = try runNext() }
        view.keyDown(with: returnKey)
        #expect(connects == 1, "Retry once the failure shows")
    }
}
