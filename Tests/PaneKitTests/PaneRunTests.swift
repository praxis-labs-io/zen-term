import CoreGraphics
import Testing
import ZenTermTestSupport

@testable import PaneKit

@Suite(.leakChecked)
struct PaneRunTests {
    private typealias Fixture = PaneLayoutFixture
    private let ids = SplitIDMint()

    private struct Generator {
        var state: UInt64

        mutating func next() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(state >> 11) / Double(1 << 53)
        }

        mutating func tree(leaves: Int, nextLeaf: inout Int, nextSplit: inout Int) -> PaneNode {
            guard leaves > 1 else {
                nextLeaf += 1
                return .leaf(PaneID(nextLeaf))
            }
            let inA = 1 + Int(next() * Double(leaves - 1))
            nextSplit += 1
            let id = SplitID(nextSplit)
            let axis: SplitAxis = next() < 0.5 ? .vertical : .horizontal
            let ratio = 0.2 + 0.6 * next()
            return .split(
                id: id, axis: axis, ratio: ratio,
                a: tree(leaves: inA, nextLeaf: &nextLeaf, nextSplit: &nextSplit),
                b: tree(leaves: leaves - inA, nextLeaf: &nextLeaf, nextSplit: &nextSplit))
        }
    }

    private func rebuildingEveryRun(_ node: PaneNode) -> PaneNode {
        guard var run = PaneRun(flattening: node) else { return node }
        run.mapNodes(rebuildingEveryRun)
        return run.rebuilt(newSplit: ids.mint)
    }

    private func worstOffset(_ first: [PaneID: CGRect]?, _ second: [PaneID: CGRect]?) -> Double {
        guard let first, let second else { return .infinity }
        return first.reduce(0) { worst, entry in
            guard let other = second[entry.key] else { return .infinity }
            let frame = entry.value
            return max(
                worst, abs(frame.minX - other.minX), abs(frame.minY - other.minY), abs(frame.maxX - other.maxX),
                abs(frame.maxY - other.maxY))
        }
    }

    @Test func aChainOfSplitsOnOneAxis_readsAsOneListOfMembersWithTheirShares() throws {
        let run = try #require(PaneRun(flattening: Fixture.example(rowWeights: (5, 2, 3)).root))
        #expect(run.axis == .vertical)
        #expect(run.members.map(\.node.ref) == [.leaf(Fixture.a), .leaf(Fixture.b), .split(SplitID(3))])
        for (weight, want) in zip(run.members.map(\.weight), [0.5, 0.2, 0.3]) { #expect(abs(weight - want) < 1e-9) }
    }

    @Test func aChainLeaningLeft_readsAsTheSameList() throws {
        let leaningLeft = Fixture.row(
            1, 0.7, Fixture.row(2, 5.0 / 7, Fixture.leaf(Fixture.a), Fixture.leaf(Fixture.b)),
            Fixture.column(3, 0.5, Fixture.leaf(Fixture.c), Fixture.leaf(Fixture.d)))
        let run = try #require(PaneRun(flattening: leaningLeft))
        #expect(run.members.map(\.node.ref) == [.leaf(Fixture.a), .leaf(Fixture.b), .split(SplitID(3))])
        for (weight, want) in zip(run.members.map(\.weight), [0.5, 0.2, 0.3]) { #expect(abs(weight - want) < 1e-9) }
    }

    @Test func flatteningThenRebuildingAnyTree_drawsTheSameFrames() {
        let canvas = CGRect(x: 0, y: 0, width: 1e8, height: 1e8)
        var generator = Generator(state: 1429)
        for round in 0..<300 {
            var nextLeaf = 0
            var nextSplit = 0
            let tree = generator.tree(leaves: 2 + round % 6, nextLeaf: &nextLeaf, nextSplit: &nextSplit)
            let rebuilt = rebuildingEveryRun(tree)
            #expect(rebuilt.leafIDs == tree.leafIDs)
            #expect(worstOffset(tree.frames(in: canvas, gap: 0), rebuilt.frames(in: canvas, gap: 0)) < 0.01)
        }
    }

    @Test func rebuilding_mintsNewSplitIDs() {
        let tree = Fixture.example().root
        let rebuilt = rebuildingEveryRun(tree)
        for split in [1, 2, 3] { #expect(rebuilt.path(to: .split(SplitID(split))).isEmpty) }
    }

    @Test func withAGap_aChainLeaningRightRebuildsExactly_andOneLeaningLeftShiftsByHalfAGapPerDividerAtMost() {
        let gap = 8.0
        let leaves = [Fixture.a, Fixture.b, Fixture.c, Fixture.d].map(Fixture.leaf)
        let leaningRight = Fixture.row(
            1, 0.4, leaves[0], Fixture.row(2, 0.3, leaves[1], Fixture.row(3, 0.6, leaves[2], leaves[3])))
        let leaningLeft = Fixture.row(
            1, 0.7, Fixture.row(2, 0.6, Fixture.row(3, 0.4, leaves[0], leaves[1]), leaves[2]), leaves[3])
        let right = worstOffset(
            leaningRight.frames(in: Fixture.canvas, gap: gap),
            rebuildingEveryRun(leaningRight).frames(in: Fixture.canvas, gap: gap))
        let left = worstOffset(
            leaningLeft.frames(in: Fixture.canvas, gap: gap),
            rebuildingEveryRun(leaningLeft).frames(in: Fixture.canvas, gap: gap))
        #expect(right < 0.001)
        #expect(left > 0.001)
        #expect(left <= 3 * gap / 2)
    }

    @Test(arguments: [0, 1, 2, 3])
    func aMemberJoiningARunOfThree_takesAQuarter_andTheOthersKeepTheirProportions(index: Int) throws {
        var run = try #require(PaneRun(flattening: Fixture.example(rowWeights: (5, 2, 3)).root))
        run.insert(.leaf(Fixture.new), at: index)
        #expect(run.members.count == 4)
        #expect(run.members[index].node.ref == .leaf(Fixture.new))
        #expect(abs(run.members[index].weight - 0.25) < 1e-9)
        var others = run.members
        others.remove(at: index)
        for (member, was) in zip(others, [0.5, 0.2, 0.3]) { #expect(abs(member.weight - was * 0.75) < 1e-9) }
    }

    @Test func aMemberJoiningARunOfTwo_takesAThird() throws {
        var run = try #require(PaneRun(flattening: Fixture.row(1, 0.25, .leaf(Fixture.a), .leaf(Fixture.b))))
        run.insert(.leaf(Fixture.new), at: 2)
        for (weight, want) in zip(run.members.map(\.weight), [1.0 / 6, 0.5, 1.0 / 3]) {
            #expect(abs(weight - want) < 1e-9)
        }
    }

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
        #expect(row.frames(in: CGRect(x: 0, y: 0, width: 976, height: 488), gap: 8) != nil)
        #expect(row.frames(in: CGRect(x: 0, y: 0, width: 975, height: 488), gap: 8) == nil)
        #expect(row.frames(in: CGRect(x: 0, y: 0, width: 976, height: 487), gap: 8) == nil)
    }
}
