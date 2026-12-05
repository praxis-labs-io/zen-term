import AppKit
import XCTest

@testable import ZenTerm

final class PanelHostViewTests: WindowTestCase {
    private var originalConfig: GeneralConfig!
    private var window: NSWindow!

    override func setUp() {
        super.setUp()
        originalConfig = GeneralConfig.current
        GeneralConfig.setCurrentForTesting(.builtIn)
    }

    override func tearDown() {
        GeneralConfig.setCurrentForTesting(originalConfig)
        super.tearDown()
    }

    private func mount(_ panel: PanelHostView) {
        panel.translatesAutoresizingMaskIntoConstraints = true
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView?.addSubview(panel)
        panel.frame = NSRect(x: 0, y: 0, width: 300, height: 200)
        panel.layoutSubtreeIfNeeded()
    }

    private func header(_ controls: [PaneHeader.Control] = [.splitHorizontal, .splitVertical, .focusMode, .close])
        -> PaneHeader
    {
        PaneHeader(
            content: PaneHeader.Content(process: .shell, name: "zsh", path: "~"), controls: controls,
            onControl: { _ in })
    }

    func test_paneHeadersOff_appliedLive_removesAndRestoresTheHeader() throws {
        let content = NSView()
        let panel = PanelHostView(content: content, header: header(), onFocusRequest: {})
        mount(panel)

        var config = GeneralConfig.builtIn
        config.paneHeaders = false
        GeneralConfig.setCurrentForTesting(config)
        panel.reapplyChromeLayout()
        panel.layoutSubtreeIfNeeded()

        XCTAssertNil(panel.shownHeaderForTesting)

        config.paneHeaders = true
        GeneralConfig.setCurrentForTesting(config)
        panel.reapplyChromeLayout()
        panel.layoutSubtreeIfNeeded()

        XCTAssertNotNil(panel.shownHeaderForTesting)
    }

    func test_focusMode_lightsTheHeadersFocusModeButton() throws {
        let panel = PanelHostView(content: NSView(), header: header(), onFocusRequest: {})
        mount(panel)
        let button = try XCTUnwrap(panel.header?.buttonForTesting(.focusMode))
        XCTAssertFalse(button.isActive)

        panel.isZoomed = true
        XCTAssertTrue(button.isActive, "the button stays lit while the pane is zoomed")

        panel.isZoomed = false
        XCTAssertFalse(button.isActive)
    }

    func test_beingWhereFocusSits_showsTheHeadersControls_evenWithoutTheHalo() throws {
        let panel = PanelHostView(content: NSView(), header: header(), onFocusRequest: {})
        mount(panel)
        let shown = try XCTUnwrap(panel.header)
        XCTAssertFalse(shown.controlsShownForTesting, "premise: an unfocused pane hides its controls")

        panel.isActive = true

        XCTAssertFalse(panel.isFocused, "premise: a lone pane wears no halo")
        XCTAssertTrue(shown.controlsShownForTesting)
    }

    func test_noHeader_neverShowsOne() {
        let panel = PanelHostView(content: NSView(), onFocusRequest: {})
        mount(panel)
        XCTAssertNil(panel.shownHeaderForTesting)
        panel.isZoomed = true
        XCTAssertNil(panel.shownHeaderForTesting)
    }

    func test_aRaisedVeil_leavesThePaneTakingClicks() {
        let content = NSView()
        let panel = PanelHostView(content: content, onFocusRequest: {})
        mount(panel)
        let center = NSPoint(x: 150, y: 100)

        XCTAssertTrue(panel.window?.contentView?.hitTest(center) === content, "at rest")

        panel.floatCoverDidChange(true)

        XCTAssertTrue(panel.isVeiledForTesting)
        XCTAssertTrue(
            panel.window?.contentView?.hitTest(center) === content,
            "the veil sits frontmost, so taking the hit would kill clicks, drags and scroll in every pane")
    }
}
