import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized, .scopedAppConfig)
@MainActor
final class PanelHostViewTests {
    private let root = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))

    private func mount(_ panel: PanelHostView) {
        panel.translatesAutoresizingMaskIntoConstraints = true
        root.addSubview(panel)
        panel.frame = root.bounds
        panel.layoutSubtreeIfNeeded()
    }

    private func header(_ controls: [PaneHeader.Control] = [.splitHorizontal, .splitVertical, .focusMode, .close])
        -> PaneHeader
    {
        PaneHeader(
            content: PaneHeader.Content(process: .shell, name: "zsh", path: "~"), controls: controls,
            onControl: { _ in })
    }

    @Test func aPressAnywhereOnTheCard_hitsAViewThatDoesNotMoveTheWindow() {
        let content = NSView()
        let panel = PanelHostView(content: content, header: header([.close]), onFocusRequest: {})
        mount(panel)

        var padding = 0
        for x in stride(from: CGFloat(1), to: 300, by: 7) {
            for y in stride(from: CGFloat(1), to: 200, by: 3) {
                guard let hit = panel.hitTest(NSPoint(x: x, y: y)), !hit.isDescendant(of: content),
                    !sequence(first: hit, next: \.superview).contains(where: { $0 is IconButton })
                else { continue }
                if hit === panel { padding += 1 }
                #expect(!hit.mouseDownCanMoveWindow, "\(type(of: hit)) at \(x),\(y)")
            }
        }
        #expect(padding > 50, "the card's padding was pressed")
    }

    @Test func paneHeadersOff_appliedLive_removesAndRestoresTheHeader() {
        let panel = PanelHostView(content: NSView(), header: header(), onFocusRequest: {})
        mount(panel)

        var config = GeneralConfig.builtIn
        config.paneHeaders = false
        GeneralConfig.setCurrentForTesting(config)
        panel.reapplyChromeLayout()
        panel.layoutSubtreeIfNeeded()

        #expect(panel.shownHeaderForTesting == nil)

        config.paneHeaders = true
        GeneralConfig.setCurrentForTesting(config)
        panel.reapplyChromeLayout()
        panel.layoutSubtreeIfNeeded()

        #expect(panel.shownHeaderForTesting != nil)
    }

    @Test func noHeader_neverShowsOne() {
        let panel = PanelHostView(content: NSView(), onFocusRequest: {})
        mount(panel)
        #expect(panel.shownHeaderForTesting == nil)
        panel.isZoomed = true
        #expect(panel.shownHeaderForTesting == nil)
    }

    @Test func aRaisedVeil_leavesThePaneTakingClicks() {
        let content = NSView()
        let panel = PanelHostView(content: content, onFocusRequest: {})
        mount(panel)
        let center = NSPoint(x: 150, y: 100)

        #expect(root.hitTest(center) === content, "at rest")

        panel.floatCoverDidChange(true)

        #expect(panel.isVeiledForTesting)
        #expect(
            root.hitTest(center) === content,
            "the veil sits frontmost, so taking the hit would kill clicks, drags and scroll in every pane")
    }
}
