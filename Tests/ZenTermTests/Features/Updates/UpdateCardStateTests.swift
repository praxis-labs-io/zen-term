import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct UpdateCardStateTests {
    private let release = AppUpdate.Release(version: "9.9.9", notes: [], notesURL: nil, isCritical: false)
    private let critical = AppUpdate.Release(version: "9.9.9", notes: [], notesURL: nil, isCritical: true)
    private let appUpdate = AppUpdate()
    private let flow: UpdateFlow

    init() { flow = UpdateFlow(appUpdate: appUpdate) }

    @Test func aStateExists_onlyWhileAnUpdateIsOffered() {
        #expect(UpdateCardView.State(flow) == nil, "no update, no state")

        appUpdate.found(release, stage: .notDownloaded, reply: { _ in })
        #expect(UpdateCardView.State(flow) == .offer(release))

        appUpdate.downloading(fraction: 0.4)
        #expect(UpdateCardView.State(flow) == .downloading(release, fraction: 0.4))

        appUpdate.preparing(fraction: nil)
        #expect(UpdateCardView.State(flow) == .preparing(release, fraction: nil))

        appUpdate.ready(reply: { _ in })
        #expect(UpdateCardView.State(flow) == .ready(release))

        _ = appUpdate.failed(userInitiated: false)
        #expect(UpdateCardView.State(flow) == .failed(release))

        appUpdate.retry()
        #expect(UpdateCardView.State(flow) == .retrying(release))

        appUpdate.installed()
        #expect(UpdateCardView.State(flow) == nil)
    }

    @Test func theTitle_namesTheVersion() {
        #expect(UpdateCardView.State.offer(release).title == "ZenTerm 9.9.9")
    }

    @Test func theRole_isAccent_orWarningForASecurityUpdateUntilItIsReady() {
        #expect(UpdateCardView.State.offer(release).role == \.accent)
        #expect(UpdateCardView.State.offer(critical).role == \.warning)
        #expect(
            UpdateCardView.State.downloading(critical, fraction: 0.4).role == \.warning,
            "a critical download stays critical")
        #expect(UpdateCardView.State.ready(critical).role == \.accent, "ready takes the card's accent, critical or not")
    }
}
