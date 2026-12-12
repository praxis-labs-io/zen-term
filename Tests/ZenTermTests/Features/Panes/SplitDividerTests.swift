import AppKit
import PaneKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized)
@MainActor
final class SplitDividerTests {
    private let originalConfig = GeneralConfig.current
    private let originalReduceMotion = Motion.isReduceMotionEnabled
    private let controller = PaneCanvasController(makeSurface: { RecordingSurface() })
    private let root = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))

    init() {
        Motion.isReduceMotionEnabled = { true }
        root.addSubview(controller.canvasView)
        controller.canvasView.frame = root.bounds
        controller.start()
        controller.canvasView.layoutSubtreeIfNeeded()
        controller.split(.vertical)
        controller.canvasView.layoutSubtreeIfNeeded()
    }

    isolated deinit {
        controller.shutdown(by: .agent)
        GeneralConfig.setCurrentForTesting(originalConfig)
        Motion.isReduceMotionEnabled = originalReduceMotion
    }

    private func dividers(in view: NSView) -> [SplitDivider] {
        view.subviews.flatMap { ($0 as? SplitDivider).map { [$0] } ?? dividers(in: $0) }
    }

    private func verticalDivider() throws -> SplitDivider {
        try #require(dividers(in: controller.canvasView).first { $0.axis == .vertical })
    }

    @Test func divider_isTheHitTargetInThePaneGap() throws {
        let divider = try verticalDivider()
        let center = divider.convert(CGPoint(x: divider.bounds.midX, y: divider.bounds.midY), to: root)

        #expect(root.hitTest(center) === divider, "the divider must sit above the panes it overlaps")
    }

    @Test func divider_doesNotMoveTheWindow() throws {
        #expect(try !verticalDivider().mouseDownCanMoveWindow)
    }
}
