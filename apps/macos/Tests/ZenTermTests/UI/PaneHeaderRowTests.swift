import AppKit
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct PaneHeaderRowTests {
    @Test func metricsTokens_haveExpectedValues_andPaletteReadsModalPalette() {
        #expect(ChromeMetrics.ControlWidth.paneAddressMin == 120)
        #expect(ChromeMetrics.ControlWidth.paneTitleMin == 48)
        #expect(ChromeMetrics.ControlWidth.paneTitleMax == 160)
        #expect(ChromeMetrics.Modal.palette == 560)
        #expect(PaletteOverlay.width == ChromeMetrics.Modal.palette)
    }

    @Test func hidingUnavailableControls_reclaimsWidthInPaneHeader() throws {
        let url = try #require(URL(string: "https://linear.app/zenterm/issue/ZEN-1361"))
        let header = PaneHeader(
            content: .init(
                process: .web, name: "ZEN-1361 Hide unavailable pane header buttons",
                address: AddressLabel.site(url)),
            controls: [.back, .reload, .splitHorizontal, .splitVertical, .focusMode, .close],
            onControl: { _ in })
        header.onAddressSubmit = { _ in true }
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 40))
        container.addSubview(header)
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            header.topAnchor.constraint(equalTo: container.topAnchor),
        ])
        container.layoutSubtreeIfNeeded()

        #expect(header.visibleControlsForTesting == [.close], "premise: all six controls collapse at 260pt")

        header.setEnabled(false, .back)
        header.setEnabled(false, .focusMode)
        container.layoutSubtreeIfNeeded()

        #expect(
            header.visibleControlsForTesting == [.reload, .splitHorizontal, .splitVertical, .close],
            "omitting hidden controls lets the remaining four fit without collapsing")

        header.setEnabled(true, .back)
        header.setEnabled(true, .focusMode)
        container.layoutSubtreeIfNeeded()
        #expect(header.visibleControlsForTesting == [.close], "bringing both back collapses the narrow row again")
    }

    @Test func aPageHeader_hasReadOnlyAddressPill_noChevron_andNoTextFieldDelegate() throws {
        let url = try #require(URL(string: "https://linear.app/zenterm/issue/ZEN-1363"))
        let header = PaneHeader(
            content: .init(process: .web, name: "ZEN-1363", address: AddressLabel.site(url)),
            controls: [.back, .reload, .splitHorizontal, .splitVertical, .focusMode, .close],
            onControl: { _ in })
        header.onAddressSubmit = { _ in true }
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 40))
        container.addSubview(header)
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            header.topAnchor.constraint(equalTo: container.topAnchor),
        ])
        container.layoutSubtreeIfNeeded()

        #expect(!(header is NSTextFieldDelegate))
        let pill = try #require(header.subviews.compactMap { $0 as? PaneAddressField }.first)
        #expect(!pill.text.isEditable)
        #expect(!pill.text.isSelectable)
        #expect(pill.bounds.width >= ChromeMetrics.ControlWidth.paneAddressMin)
        let chevron = pill.subviews.compactMap { $0 as? NSImageView }.first {
            $0.image?.name() == "chevron.down"
        }
        #expect(chevron == nil)
        #expect(pill.subviews.compactMap { $0 as? NSImageView }.count == 1, "only the leading security/loopback glyph")
    }

    @Test func aControlReenabledWhileCollapsed_staysHiddenUntilTheHeaderWidens() {
        let header = PaneHeader(
            content: .init(process: .shell, name: "really-long-pane-name-that-fills-the-header", path: nil),
            controls: [.back, .reload, .focusMode, .close],
            onControl: { _ in })
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 140, height: 40))
        container.addSubview(header)
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            header.topAnchor.constraint(equalTo: container.topAnchor),
        ])
        container.layoutSubtreeIfNeeded()
        #expect(header.visibleControlsForTesting == [.close], "premise: narrow header is collapsed")

        header.setEnabled(false, .back)
        header.setEnabled(false, .focusMode)
        header.setEnabled(true, .back)
        container.layoutSubtreeIfNeeded()

        #expect(header.buttonForTesting(.back)?.isEnabled == true)
        #expect(header.buttonForTesting(.back)?.isHidden == true, "stays hidden while header is collapsed")

        container.setFrameSize(NSSize(width: 480, height: 40))
        container.layoutSubtreeIfNeeded()

        #expect(header.visibleControlsForTesting == [.back, .reload, .close])
        #expect(header.buttonForTesting(.focusMode)?.isHidden == true, "still unavailable after uncollapsing")
    }
}
