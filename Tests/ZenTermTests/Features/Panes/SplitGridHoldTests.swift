import AppKit
import PaneKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized, .scopedMotion)
@MainActor
final class SplitGridHoldTests {
    private let originalLanding = Motion.landing
    private let landings = MotionLandings()

    init() {
        Motion.landing = landings.hold
    }

    isolated deinit {
        landings.discard()
        Motion.landing = originalLanding
    }

    private func makeSplit() -> (root: NSView, container: SplitContainerView) {
        let node = PaneNode.split(
            id: SplitID(1), axis: .vertical, ratio: 0.5, a: .leaf(PaneID(1)), b: .leaf(PaneID(2)))
        let container = SplitContainerView(node: node) { _ in NSView() }
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        root.addSubview(container)
        container.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            container.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            container.topAnchor.constraint(equalTo: root.topAnchor),
            container.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        root.layoutSubtreeIfNeeded()
        return (root, container)
    }

    @Test(arguments: [false, true])
    func containerTornOutMidSlide_releasesTheGridHold(newLeafFirst: Bool) {
        let (root, container) = makeSplit()
        var holds: [Bool] = []
        container.animateSplitIn(
            newLeafFirst: newLeafFirst, duration: 0.28, timing: CAMediaTimingFunction(name: .easeOut),
            suspendGrids: { holds.append($0) })
        #expect(holds == [true], "the slide should have taken the hold")

        container.removeFromSuperview()

        #expect(
            holds == [true, false],
            "torn out mid-slide, the container releases its hold: its weak animation completion never runs")
        withExtendedLifetime(root) {}
    }

    @Test(arguments: [false, true])
    func settledSlide_doesNotReleaseAgainOnTeardown(newLeafFirst: Bool) {
        let (root, container) = makeSplit()
        var holds: [Bool] = []
        container.animateSplitIn(
            newLeafFirst: newLeafFirst, duration: 0.28, timing: CAMediaTimingFunction(name: .easeOut),
            suspendGrids: { holds.append($0) })

        container.setRatio(0.5)
        #expect(holds == [true, false])

        container.removeFromSuperview()

        #expect(holds == [true, false], "an already-settled slide has no hold left to release")
        withExtendedLifetime(root) {}
    }
}
