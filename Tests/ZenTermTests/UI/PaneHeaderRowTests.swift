import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct PaneHeaderRowTests {
    private let tiledControls: CGFloat = 130
    private let drawerControls: CGFloat = 108
    private let floatControls: CGFloat = 64
    private let close: CGFloat = 20

    private func webRow(
        _ row: CGFloat, title: CGFloat?, address: CGFloat, controls: CGFloat = 130, chip: CGFloat = 16
    ) -> PaneHeaderRow {
        PaneHeaderRow.fitting(
            .init(row: row, chip: chip, title: title, address: address, controls: controls, collapsedControls: close))
    }

    private func fileRow(_ row: CGFloat, title: CGFloat, controls: CGFloat = 130) -> PaneHeaderRow {
        PaneHeaderRow.fitting(
            .init(
                row: row, chip: 16, title: title, address: 450, controls: controls, collapsedControls: close,
                addressAhead: 200))
    }

    @Test func metricsTokens_haveExpectedValues_andPaletteReadsModalPalette() {
        #expect(ChromeMetrics.ControlWidth.paneAddressMin == 120)
        #expect(ChromeMetrics.Modal.palette == 560)
        #expect(PaletteOverlay.width == ChromeMetrics.Modal.palette)
    }

    @Test func aNarrowWebRow_hidesItsTitleBeforeCollapsingControls_andProtectsAddressFloor() {
        let floor = ChromeMetrics.ControlWidth.paneTitleMin
        let addressMin = ChromeMetrics.ControlWidth.paneAddressMin
        let fitsWithTitle = 16 + 8 + floor + 8 + addressMin + 8 + tiledControls
        let fitsWithoutTitle = 16 + 8 + addressMin + 8 + tiledControls

        #expect(
            webRow(fitsWithTitle, title: 200, address: 145)
                == PaneHeaderRow(collapsesControls: false, showsTitle: true, titleWidth: floor))
        #expect(
            webRow(fitsWithTitle - 1, title: 200, address: 145)
                == PaneHeaderRow(collapsesControls: false, showsTitle: false, titleWidth: nil),
            "title hides before controls collapse")
        #expect(
            webRow(fitsWithoutTitle, title: 200, address: 145)
                == PaneHeaderRow(collapsesControls: false, showsTitle: false, titleWidth: nil),
            "controls stay intact while paneAddressMin fits")
        #expect(
            webRow(fitsWithoutTitle - 1, title: 200, address: 145)
                == PaneHeaderRow(collapsesControls: true, showsTitle: false, titleWidth: nil),
            "controls collapse only once paneAddressMin can no longer fit alongside them")
    }

    @Test func aMinimumWidthTiledWebPane_keepsControlsAndAddressFloor() {
        let row = webRow(300, title: 200, address: 240, controls: tiledControls)

        #expect(!row.collapsesControls)
        #expect(!row.showsTitle)
        let addressRoom = 300 - 16 - 8 - 8 - tiledControls
        #expect(addressRoom >= ChromeMetrics.ControlWidth.paneAddressMin)
    }

    @Test func aTitleShorterThanTheMinimum_showsOnlyWhole_andHidesBeforeControlsCollapse() {
        let addressMin = ChromeMetrics.ControlWidth.paneAddressMin
        let whole = 16 + 8 + 33.5 + 8 + addressMin + 8 + tiledControls

        #expect(
            webRow(whole, title: 33.5, address: 145)
                == PaneHeaderRow(collapsesControls: false, showsTitle: true, titleWidth: 33.5))
        #expect(
            webRow(whole - 1, title: 33.5, address: 145) == PaneHeaderRow(collapsesControls: false, showsTitle: false))
    }

    @Test func aShortAddress_stillProtectsPaneAddressMinAheadOfTitleGrowth() {
        let floor = ChromeMetrics.ControlWidth.paneTitleMin
        let addressMin = ChromeMetrics.ControlWidth.paneAddressMin
        let fitsWithTitle = 16 + 8 + floor + 8 + addressMin + 8 + tiledControls

        let row = webRow(fitsWithTitle, title: 200, address: 60)

        #expect(row == PaneHeaderRow(collapsesControls: false, showsTitle: true, titleWidth: floor))
        let pillRoom = fitsWithTitle - 16 - 8 - floor - 8 - 8 - tiledControls
        #expect(pillRoom == addressMin)
    }

    @Test func aWideningRow_givesTheTitleItsFloor_thenTheWholeAddress_thenTheTitleUpToItsCap() {
        let floor = ChromeMetrics.ControlWidth.paneTitleMin
        let cap = ChromeMetrics.ControlWidth.paneTitleMax
        let wholeAddress = 16 + 8 + floor + 8 + 450 + 8 + tiledControls

        #expect(!webRow(wholeAddress - 200, title: 300, address: 450).collapsesControls)
        #expect(webRow(wholeAddress - 200, title: 300, address: 450).titleWidth == floor)
        #expect(webRow(wholeAddress, title: 300, address: 450).titleWidth == floor)
        #expect(webRow(wholeAddress + 30, title: 300, address: 450).titleWidth == floor + 30)
        #expect(webRow(wholeAddress + cap - floor, title: 300, address: 450).titleWidth == cap)
        #expect(webRow(wholeAddress + cap - floor + 50, title: 300, address: 450).titleWidth == cap)
    }

    @Test func aFilesFolders_takeRoomOnlyOnceTheTitleReachesItsCap() {
        let floor = ChromeMetrics.ControlWidth.paneTitleMin
        let cap = ChromeMetrics.ControlWidth.paneTitleMax
        let named = 16 + 8 + floor + 8 + 200 + 8 + tiledControls

        #expect(fileRow(named, title: 300).titleWidth == floor)
        #expect(fileRow(named + 30, title: 300).titleWidth == floor + 30)
        #expect(fileRow(named + cap - floor, title: 300).titleWidth == cap)
        var previous = fileRow(100, title: 300)
        for width in stride(from: CGFloat(101), through: 900, by: 1) {
            let row = fileRow(width, title: 300)
            #expect(row.showsTitle || !previous.showsTitle, "the title hid as the row widened to \(width)")
            #expect(
                (row.titleWidth ?? 0) >= (previous.titleWidth ?? 0),
                "the title narrowed as the row widened to \(width)")
            #expect(
                !row.collapsesControls || previous.collapsesControls, "controls dropped as the row widened to \(width)")
            previous = row
        }
    }

    @Test func theFieldShowsNoEmptySpace_whileTheTitleIsTruncated() {
        for width in stride(from: CGFloat(100), through: 900, by: 1) {
            let row = webRow(width, title: 300, address: 450)
            guard row.showsTitle, let title = row.titleWidth else { continue }
            let rowControls = row.collapsesControls ? close : tiledControls
            let field = width - 16 - 8 - title - 8 - 8 - rowControls
            #expect(
                title == ChromeMetrics.ControlWidth.paneTitleMax || field <= 450,
                "the title held \(title) beside a \(field) field at \(width)")
        }
    }

    @Test func aShortTitle_showsWhole_whereverItShows() {
        for width in stride(from: CGFloat(100), through: 900, by: 1) {
            let row = webRow(width, title: 33.5, address: 450)
            #expect(!row.showsTitle || row.titleWidth == 33.5, "the title truncated at \(width)")
        }
    }

    @Test(arguments: [33.5, 200] as [CGFloat], [60, 145, 240, 450] as [CGFloat])
    func aWideningRow_neverHidesItsTitleOrBringsBackControlsItLaterDrops(title: CGFloat, address: CGFloat) {
        for controls in [tiledControls, drawerControls, floatControls] {
            var previous = webRow(100, title: title, address: address, controls: controls)
            for width in stride(from: CGFloat(101), through: 900, by: 1) {
                let row = webRow(width, title: title, address: address, controls: controls)
                #expect(
                    row.showsTitle || !previous.showsTitle,
                    "the title hid as the row widened to \(width) with controls \(controls)")
                #expect(
                    (row.titleWidth ?? 0) >= (previous.titleWidth ?? 0),
                    "the title narrowed as the row widened to \(width) with controls \(controls)")
                #expect(
                    !row.collapsesControls || previous.collapsesControls,
                    "controls dropped as the row widened to \(width) with controls \(controls)")
                #expect(
                    !(row.showsTitle && row.collapsesControls),
                    "title never appears while controls are collapsed at \(width) with controls \(controls)")
                previous = row
            }
        }
    }

    @Test func aTerminalRow_keepsItsTitle_andDropsControlsOnTheNameAlone() {
        let row = PaneHeaderRow.fitting(
            .init(row: 300, chip: 20, title: 100, address: nil, controls: tiledControls, collapsedControls: close))

        #expect(row == PaneHeaderRow(collapsesControls: false, showsTitle: true))
    }

    @Test func fewerAvailableControls_reclaimWidthInRowFitting() {
        let full = PaneHeaderRow.fitting(
            .init(row: 450, chip: 16, title: 300, address: 220, controls: tiledControls, collapsedControls: close))
        let reduced = PaneHeaderRow.fitting(
            .init(row: 450, chip: 16, title: 300, address: 220, controls: 86, collapsedControls: close))

        #expect(!full.collapsesControls && !reduced.collapsesControls)
        #expect((reduced.titleWidth ?? 0) > (full.titleWidth ?? 0))

        let narrowFull = PaneHeaderRow.fitting(
            .init(row: 260, chip: 16, title: 300, address: 145, controls: tiledControls, collapsedControls: close))
        let narrowReduced = PaneHeaderRow.fitting(
            .init(row: 260, chip: 16, title: 300, address: 145, controls: 86, collapsedControls: close))

        #expect(narrowFull.collapsesControls)
        #expect(!narrowReduced.collapsesControls)
    }

    @Test func hidingUnavailableControls_reclaimsWidthInPaneHeader() throws {
        let url = try #require(URL(string: "https://linear.app/zenterm/issue/ZEN-1361"))
        let header = PaneHeader(
            content: .init(
                process: .web, name: "ZEN-1361 Hide unavailable pane header buttons",
                address: HeaderAddress.site(url)),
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

    @Test func aWebPaneHeader_hasReadOnlyAddressPill_noChevron_andNoTextFieldDelegate() throws {
        let url = try #require(URL(string: "https://linear.app/zenterm/issue/ZEN-1363"))
        let header = PaneHeader(
            content: .init(process: .web, name: "ZEN-1363", address: HeaderAddress.site(url)),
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
