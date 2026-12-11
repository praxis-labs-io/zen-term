import CoreGraphics
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
@Suite(.leakChecked)
struct MachineTileLayoutTests {
    private let width: CGFloat = 224

    private func layout(_ count: Int, current: Int? = 0) -> MachineTileLayout {
        MachineTileLayout.make(count: count, current: current, width: width, nameWidth: 60, nameHeight: 13)
    }

    @Test func upToFour_tilesAreNamed_andSplitTheRowEvenly() {
        for count in 2...4 {
            let row = layout(count)
            #expect(row.mode == .named)
            #expect(row.nameFrame == nil)
            let widths = Set(row.tiles.map { $0.frame.width })
            #expect(widths.count == 1)
            #expect(abs((row.tiles.last?.frame.maxX ?? 0) - width) < 0.001)
        }
    }

    @Test func fiveToSeven_tilesFillTheRow_andTheCurrentOneIsATenthLarger() {
        for count in 5...7 {
            let row = layout(count, current: 2)
            #expect(row.mode == .scaled)
            #expect(abs(row.contentWidth - width) < 0.001)
            let current = row.tiles[2].frame.width
            let other = row.tiles[0].frame.width
            #expect(abs(current - other * 1.1) < 0.001)
            #expect(other >= MachineTileLayout.minimumSide)
        }
    }

    @Test func eightAndUp_tilesStayAtTheMinimum_andTheRowOverflows() {
        let row = layout(10, current: 9)
        #expect(row.mode == .scrolling)
        #expect(row.tiles.allSatisfy { $0.frame.width == MachineTileLayout.minimumSide })
        #expect(row.contentWidth > width)
    }

    @Test func theCurrentName_centersOnItsTile_butNeverLeavesTheRow() {
        let middle = layout(6, current: 3)
        let tile = middle.tiles[3].frame
        #expect(abs((middle.nameFrame?.midX ?? 0) - tile.midX) < 0.001)
        let first = layout(6, current: 0)
        #expect(first.nameFrame?.minX == 0)
        let last = layout(6, current: 5)
        #expect(abs((last.nameFrame?.maxX ?? 0) - last.contentWidth) < 0.001)
    }

    @Test func theEmblem_growsWithItsTile_toTheLargestSize() {
        #expect(layout(5).tiles[0].emblemSide == MachineTileView.largestEmblemSide)
        #expect(layout(10).tiles[0].emblemSide < MachineTileView.largestEmblemSide)
    }
}
