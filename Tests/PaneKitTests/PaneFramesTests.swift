import CoreGraphics
import PaneKit
import Testing
import ZenTermTestSupport

@Suite(.leakChecked)
struct PaneFramesTests {
    private typealias Fixture = PaneLayoutFixture

    @Test func framesFillTheRect_withTheGapBetweenPanes_andTheFirstSideAtTheOrigin() throws {
        let frames = try #require(
            Fixture.example().root.frames(in: CGRect(x: 10, y: 20, width: 3008, height: 1208), gap: 8))
        #expect(frames[Fixture.a] == CGRect(x: 10, y: 20, width: 3008.0 / 3 - 4, height: 1208))
        #expect(frames[Fixture.c]?.minY == 20)
        #expect(frames[Fixture.c]?.height == 600)
        #expect(frames[Fixture.d]?.minY == 628)
        #expect(frames[Fixture.d]?.maxY == 1228)
        #expect(frames[Fixture.d]?.maxX == 3018)
    }

    @Test func aPaneAtItsFloor_keepsItInTheFrames() throws {
        let narrow = Fixture.row(1, 0.1, .leaf(Fixture.a), .leaf(Fixture.b))
        let frames = try #require(narrow.frames(in: CGRect(x: 0, y: 0, width: 1000, height: 600), gap: 8))
        #expect(frames[Fixture.a]?.width == CGFloat(PaneFloor.width))
        #expect(frames[Fixture.b]?.minX == CGFloat(PaneFloor.width + 8))
    }

    @Test func aRectTooSmallForThePanesFloors_hasNoFrames() {
        let row = Fixture.example().root
        #expect(row.frames(in: CGRect(x: 0, y: 0, width: 736, height: 328), gap: 8) != nil)
        #expect(row.frames(in: CGRect(x: 0, y: 0, width: 735, height: 328), gap: 8) == nil)
        #expect(row.frames(in: CGRect(x: 0, y: 0, width: 736, height: 327), gap: 8) == nil)
    }
}
