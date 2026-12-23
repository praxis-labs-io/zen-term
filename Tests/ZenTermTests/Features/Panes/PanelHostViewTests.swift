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

    @Test func aPanelAndItsHeaderRefuseToMoveTheWindow() {
        let paneHeader = header([.close])
        let panel = PanelHostView(content: NSView(), header: paneHeader, onFocusRequest: {})

        #expect(!panel.mouseDownCanMoveWindow)
        #expect(!paneHeader.mouseDownCanMoveWindow)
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
