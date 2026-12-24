import CoreGraphics
import Testing
import ZenTermTestSupport

@testable import TerminalKit

@Suite(.leakChecked)
struct GridPlacementTests {
    private func placement(drawn: GridPlacement.Size? = nil, cursorBottom: CGFloat? = nil) -> GridPlacement {
        GridPlacement(
            bounds: CGSize(width: 400, height: 300), scale: 2, cellWidthPixels: 16, cellHeightPixels: 32, inset: 4,
            drawn: drawn, cursorBottom: cursorBottom)
    }

    @Test func aPaneFitsTheWholeCellsInsideItsPadding() {
        #expect(placement().fitted == GridPlacement.Size(columns: 49, rows: 18))
        #expect(placement().pixelSize == (800, 600))
    }

    @Test func aLargerGridIsDrawnAtItsOwnPixelSize_fromThePanesTopLeft() {
        let larger = placement(drawn: GridPlacement.Size(columns: 60, rows: 25))

        #expect(larger.pixelSize == (976, 816))
        #expect(larger.canvasFrame == CGRect(x: 0, y: -108, width: 488, height: 408))
        #expect(larger.hiddenTop == 0)
    }

    @Test func aSmallerGridIsPaddedOutToThePane() {
        let smaller = placement(drawn: GridPlacement.Size(columns: 30, rows: 10))

        #expect(smaller.pixelSize == (496, 336))
        #expect(smaller.canvasFrame == CGRect(x: 0, y: 0, width: 400, height: 300))
    }

    @Test func aCursorBelowThePaneShiftsTheGridUpJustEnoughToShowItsRow() {
        let rows = GridPlacement.Size(columns: 60, rows: 25)
        let twentieth = placement(drawn: rows, cursorBottom: (8 + 20 * 32) / 2)
        let last = placement(drawn: rows, cursorBottom: (8 + 25 * 32) / 2)
        let inView = placement(drawn: rows, cursorBottom: (8 + 5 * 32) / 2)

        #expect(twentieth.hiddenTop == 28)
        #expect(twentieth.canvasFrame.maxY == 328)
        #expect(last.hiddenTop == 108)
        #expect(last.canvasFrame.minY == 0)
        #expect(inView.hiddenTop == 0)
    }

    @Test func aZeroSizedUnmountedDrawerPushesTheDrawnServerGridWithoutMarkingThePaneLaidOut() {
        let closedEmpty = GridPlacement(
            bounds: .zero, scale: 2, cellWidthPixels: 16, cellHeightPixels: 32, inset: 4, drawn: nil)
        #expect(closedEmpty.sizePush(backing: .zero) == nil)
        #expect(closedEmpty.sizePush(backing: nil) == nil)

        let closedDrawn = GridPlacement(
            bounds: .zero, scale: 2, cellWidthPixels: 16, cellHeightPixels: 32, inset: 4,
            drawn: GridPlacement.Size(columns: 62, rows: 52))
        let expectedClosed = GridPlacement.SizePush(pixels: (1008, 1680), laysOutPane: false, fitted: nil)
        #expect(closedDrawn.sizePush(backing: .zero) == expectedClosed)
        #expect(closedDrawn.sizePush(backing: nil) == expectedClosed)

        let openDrawn = placement(drawn: GridPlacement.Size(columns: 60, rows: 25))
        #expect(
            openDrawn.sizePush(backing: CGSize(width: 800, height: 600))
                == GridPlacement.SizePush(
                    pixels: (976, 816), laysOutPane: true, fitted: GridPlacement.Size(columns: 49, rows: 18)))
    }
}
