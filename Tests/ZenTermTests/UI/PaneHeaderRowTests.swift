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

    @Test(arguments: [33.5, 200] as [CGFloat], [60, 145, 240, 450] as [CGFloat])
    func aWideningRow_neverHidesItsTitleOrBringsBackControlsItLaterDrops(title: CGFloat, address: CGFloat) {
        var previous = webRow(100, title: title, address: address)
        for width in stride(from: CGFloat(101), through: 900, by: 1) {
            let row = webRow(width, title: title, address: address)
            #expect(row.showsTitle || !previous.showsTitle, "the title hid as the row widened to \(width)")
            #expect(
                !row.collapsesControls || previous.collapsesControls, "controls dropped as the row widened to \(width)")
            previous = row
        }
    }

    @Test func aTerminalRow_keepsItsTitle_andDropsControlsOnTheNameAlone() {
        let row = PaneHeaderRow.fitting(
            .init(row: 300, chip: 20, title: 100, address: nil, controls: controls, collapsedControls: close))

        #expect(row == PaneHeaderRow(collapsesControls: false, showsTitle: true))
    }
}
