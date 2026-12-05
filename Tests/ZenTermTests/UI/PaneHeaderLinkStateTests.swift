import AppKit
import TerminalKit
import XCTest

@testable import ZenTerm

final class PaneHeaderLinkStateTests: WindowTestCase {
    private var originalConfig: GeneralConfig!

    override func setUp() {
        super.setUp()
        originalConfig = GeneralConfig.current
        GeneralConfig.setCurrentForTesting(.builtIn)
        Motion.isReduceMotionEnabled = { true }
    }

    override func tearDown() {
        GeneralConfig.setCurrentForTesting(originalConfig)
        super.tearDown()
    }

    private func header() -> PaneHeader {
        PaneHeader(
            content: PaneHeader.Content(process: .shell, name: "zsh", path: "~/Dev/zen-term"),
            controls: [.splitHorizontal, .splitVertical, .focusMode, .close], onControl: { _ in })
    }

    func test_eachLinkTrouble_takesTheChipAndName_keepsThePath_andExplainsItself() {
        let cases: [(TerminalLinkState, ProcessIcon, String, String)] = [
            (
                .direct, .disconnected, "Disconnected",
                "Quitting ZenTerm ends this pane. It could not reach the ZenTerm server, so its shell runs directly."
            ),
            (
                .reconnecting, .reconnecting, "Reconnecting",
                "The ZenTerm server stopped answering. What you type is held and sent when it reconnects."
            ),
            (
                .waiting, .waiting, "Waiting",
                "The ZenTerm server has not answered for 2 minutes. What you type now is not sent. "
                    + "This pane reconnects when the server answers."
            ),
        ]
        for (state, chip, name, tooltip) in cases {
            let header = header()
            header.linkState = state
            XCTAssertEqual(header.chipForTesting, chip, "\(state)")
            XCTAssertEqual(header.nameForTesting, name, "\(state)")
            XCTAssertEqual(header.pathForTesting, "~/Dev/zen-term", "\(state)")
            XCTAssertEqual(header.linkTooltipForTesting, tooltip, "\(state)")
        }
    }

    func test_aConnectedPane_looksAsItDoesToday_alsoOnceItsLinkComesBack() {
        let header = header()
        XCTAssertEqual(header.chipForTesting, .shell)
        XCTAssertEqual(header.nameForTesting, "zsh")
        XCTAssertNil(header.linkTooltipForTesting)

        header.linkState = .reconnecting
        header.linkState = .connected

        XCTAssertEqual(header.chipForTesting, .shell)
        XCTAssertEqual(header.nameForTesting, "zsh")
        XCTAssertNil(header.linkTooltipForTesting)
    }

    private func mountedPanel() -> PanelHostView {
        let panel = PanelHostView(content: NSView(), header: header(), onFocusRequest: {})
        panel.translatesAutoresizingMaskIntoConstraints = true
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless], backing: .buffered,
            defer: false)
        window.contentView?.addSubview(panel)
        panel.frame = NSRect(x: 0, y: 0, width: 300, height: 200)
        panel.layoutSubtreeIfNeeded()
        return panel
    }

    func test_withHeadersOff_aLinkNotice_showsTheHeaderWithoutControls_untilTheLinkIsBack() throws {
        var config = GeneralConfig.builtIn
        config.paneHeaders = false
        GeneralConfig.setCurrentForTesting(config)
        let panel = mountedPanel()
        let header = try XCTUnwrap(panel.header)
        XCTAssertNil(panel.shownHeaderForTesting)

        header.linkState = .direct
        XCTAssertTrue(panel.shownHeaderForTesting === header)
        XCTAssertFalse(header.showsControlsForTesting)

        header.linkState = .connected
        XCTAssertNil(panel.shownHeaderForTesting)
    }

    func test_aHeaderAlreadyWaiting_whenItsPaneIsBuilt_hidesItsControlsAndFadesTheTerminal() throws {
        var config = GeneralConfig.builtIn
        config.paneHeaders = false
        GeneralConfig.setCurrentForTesting(config)
        let waiting = header()
        waiting.linkState = .waiting

        let panel = PanelHostView(content: NSView(), header: waiting, onFocusRequest: {})

        XCTAssertTrue(panel.shownHeaderForTesting === waiting)
        XCTAssertFalse(waiting.showsControlsForTesting)
        XCTAssertTrue(panel.isLinkVeiledForTesting)
    }

    func test_withHeadersOn_aLinkNotice_keepsTheControls() throws {
        let panel = mountedPanel()
        let header = try XCTUnwrap(panel.header)
        header.linkState = .waiting
        XCTAssertTrue(header.showsControlsForTesting)
    }

    func test_onlyWaiting_fadesTheTerminal() throws {
        let panel = mountedPanel()
        let header = try XCTUnwrap(panel.header)
        for state in [TerminalLinkState.direct, .reconnecting] {
            header.linkState = state
            XCTAssertFalse(panel.isLinkVeiledForTesting, "\(state)")
        }
        header.linkState = .waiting
        XCTAssertTrue(panel.isLinkVeiledForTesting)
        header.linkState = .connected
        XCTAssertFalse(panel.isLinkVeiledForTesting)
    }
}
