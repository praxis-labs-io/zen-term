import AppKit
import PaneKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized, .scopedMotion)
@MainActor
final class TabShortDragTests {
    private let mounted = MountedTab(size: NSSize(width: 1468, height: 1216))

    init() {
        tab.split(.horizontal)
        tab.split(.horizontal)
        mounted.settle()
        mounted.resize(to: NSSize(width: 1468, height: 912))
        mounted.settle()
        tab.onPaneDrop = { [weak tab = mounted.tab] in tab?.place(pane: $0, at: $1, focusing: true) }
    }

    isolated deinit {
        mounted.shutdown()
    }

    private var tab: TabController { mounted.tab }

    private func pointer(_ point: CGPoint) -> NSPoint {
        let gutter = ChromeMetrics.windowGutter
        return mounted.root.convert(
            NSPoint(x: gutter + point.x, y: mounted.root.bounds.height - gutter - point.y), to: nil)
    }

    @Test func aShortDragEndedWithEscapeLeavesEveryRowItsHeight() throws {
        let before = tab.tiledFrames.map(\.frame)
        #expect(before.map(\.height) == [408, 240, 240])
        for (token, frame) in tab.tiledFrames {
            for (dx, dy) in [(7.0, 0.0), (0, 7), (0, -7), (-7, -7), (0, -20), (0, 30)] {
                let press = CGPoint(x: frame.midX, y: frame.minY + 12)
                let to = CGPoint(x: press.x + dx, y: press.y + dy)
                tab.dragPane(token, .began, at: pointer(press))
                tab.dragPane(token, .moved, at: pointer(to))
                #expect(KeyInterceptor().route(try TypedKey.escape.event()) == nil)
                tab.dragPane(token, .moved, at: pointer(to))
                tab.dragPane(token, .ended, at: pointer(to))
                mounted.settle()
                #expect(tab.tiledFrames.map(\.frame) == before, "\(token) \(dx) \(dy)")
            }
        }
    }
}
