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

    func test_eachLinkTrouble_replacesTheChipAndName_keepsThePath_andHasATooltip() {
        var notices: [String] = []
        for state in [TerminalLinkState.direct, .reconnecting, .waiting] {
            let header = header()
            header.linkState = state
            XCTAssertNotEqual(header.chipForTesting, .shell, "\(state)")
            XCTAssertNotEqual(header.nameForTesting, "zsh", "\(state)")
            XCTAssertEqual(header.pathForTesting, "~/Dev/zen-term", "\(state)")
            XCTAssertNotNil(header.noticeTooltipForTesting, "\(state)")
            notices.append(header.nameForTesting)
        }
        XCTAssertEqual(Set(notices).count, 3, "two link states read the same")
    }

    func test_aConnectedPane_looksAsItDoesToday_alsoOnceItsLinkComesBack() {
        let header = header()
        XCTAssertEqual(header.chipForTesting, .shell)
        XCTAssertEqual(header.nameForTesting, "zsh")
        XCTAssertNil(header.noticeTooltipForTesting)

        header.linkState = .reconnecting
        header.linkState = .connected

        XCTAssertEqual(header.chipForTesting, .shell)
        XCTAssertEqual(header.nameForTesting, "zsh")
        XCTAssertNil(header.noticeTooltipForTesting)
    }

    func test_aPaneSizedByAnotherMac_namesIt_untilItSizesItself_andALinkNoticeComesFirst() {
        let header = header()
        header.sizeOwner = .machine("air")
        XCTAssertEqual(header.nameForTesting, "Sized by air")
        XCTAssertEqual(header.pathForTesting, "~/Dev/zen-term")
        XCTAssertEqual(header.noticeTooltipForTesting, "Type here to fit this pane.")

        header.linkState = .reconnecting
        XCTAssertEqual(header.nameForTesting, "Reconnecting")
        header.linkState = .connected
        XCTAssertEqual(header.nameForTesting, "Sized by air")

        header.sizeOwner = .anotherWindow
        XCTAssertEqual(header.nameForTesting, "Sized by Another Window")
        header.sizeOwner = nil
        XCTAssertEqual(header.chipForTesting, .shell)
        XCTAssertEqual(header.nameForTesting, "zsh")
        XCTAssertNil(header.noticeTooltipForTesting)
    }

    func test_withHeadersOff_aSizeNotice_showsTheHeader_untilThePaneSizesItself() throws {
        var config = GeneralConfig.builtIn
        config.paneHeaders = false
        GeneralConfig.setCurrentForTesting(config)
        let panel = mountedPanel()
        let header = try XCTUnwrap(panel.header)

        header.sizeOwner = .machine("air")
        XCTAssertTrue(panel.shownHeaderForTesting === header)

        header.sizeOwner = nil
        XCTAssertNil(panel.shownHeaderForTesting)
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
