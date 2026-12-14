import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct PaneHeaderRowTests {
    private let controls: CGFloat = 152
    private let close: CGFloat = 20

    private func webRow(_ row: CGFloat, title: CGFloat?, address: CGFloat) -> PaneHeaderRow {
        PaneHeaderRow.fitting(
            .init(row: row, chip: 20, title: title, address: address, controls: controls, collapsedControls: close))
    }

    @Test func aShortTitle_countsTheAddress_soAnUnfocusedRowDropsItsControlsBeforeTheTitle() {
        let row = webRow(275, title: 33.5, address: 145)

        #expect(row == PaneHeaderRow(collapsesControls: true, showsTitle: true))
    }

    @Test func aTitle_hidesWhole_onceItWouldGetLessThanItsMinimum() {
        let floor = ChromeMetrics.ControlWidth.paneTitleMin
        let fits = 20 + 8 + floor + 8 + 145 + 8 + controls

        #expect(webRow(fits, title: 200, address: 145) == PaneHeaderRow(collapsesControls: false, showsTitle: true))
        #expect(webRow(fits - 1, title: 200, address: 145).collapsesControls)
        #expect(!webRow(20 + 8 + floor + 8 + 145 + 8 + close - 1, title: 200, address: 145).showsTitle)
    }

    @Test func aTitleShorterThanTheMinimum_showsOnlyWhole() {
        let whole = 20 + 8 + 33.5 + 8 + 145 + 8 + close

        #expect(webRow(whole, title: 33.5, address: 145).showsTitle)
        #expect(!webRow(whole - 1, title: 33.5, address: 145).showsTitle)
    }

    @Test func aTerminalRow_keepsItsTitle_andDropsControlsOnTheNameAlone() {
        let row = PaneHeaderRow.fitting(
            .init(row: 300, chip: 20, title: 100, address: nil, controls: controls, collapsedControls: close))

        #expect(row == PaneHeaderRow(collapsesControls: false, showsTitle: true))
    }
}
