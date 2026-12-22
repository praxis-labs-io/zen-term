import CoreGraphics
import PaneKit
import Testing

enum PaneLayoutFixture {
    static let a = PaneID(1)
    static let b = PaneID(2)
    static let c = PaneID(3)
    static let d = PaneID(4)
    static let e = PaneID(5)
    static let new = PaneID(9)
    static let canvas = CGRect(x: 0, y: 0, width: 6000, height: 3000)

    static func leaf(_ id: PaneID) -> PaneNode { .leaf(id) }

    static func row(_ id: Int, _ ratio: Double, _ first: PaneNode, _ second: PaneNode) -> PaneNode {
        .split(id: SplitID(id), axis: .vertical, ratio: ratio, a: first, b: second)
    }

    static func column(_ id: Int, _ ratio: Double, _ first: PaneNode, _ second: PaneNode) -> PaneNode {
        .split(id: SplitID(id), axis: .horizontal, ratio: ratio, a: first, b: second)
    }

    static func tree(_ root: PaneNode, focused: PaneID = a) -> PaneTree { PaneTree(root: root, focusedLeaf: focused) }

    static func example(rowWeights: (Double, Double, Double) = (1, 1, 1), top: Double = 0.5) -> PaneTree {
        let total = rowWeights.0 + rowWeights.1 + rowWeights.2
        return tree(
            row(
                1, rowWeights.0 / total, leaf(a),
                row(2, rowWeights.1 / (rowWeights.1 + rowWeights.2), leaf(b), column(3, top, leaf(c), leaf(d)))))
    }

    static func nested() -> PaneTree {
        tree(
            row(
                1, 1.0 / 3, leaf(a),
                row(2, 0.5, column(3, 0.5, row(4, 0.5, leaf(b), leaf(c)), leaf(d)), leaf(e))))
    }

    static func cell(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> CGRect {
        CGRect(x: x * canvas.width, y: y * canvas.height, width: width * canvas.width, height: height * canvas.height)
    }

    static func frames(_ tree: PaneTree) -> [PaneID: CGRect] { tree.root.frames(in: canvas, gap: 0) ?? [:] }

    static func expectFrames(
        _ tree: PaneTree?, _ expected: [PaneID: CGRect], tolerance: Double = 0.001,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        guard let tree else {
            Issue.record("the operation changed nothing", sourceLocation: sourceLocation)
            return
        }
        let drawn = frames(tree)
        #expect(Set(drawn.keys) == Set(expected.keys), sourceLocation: sourceLocation)
        for (id, want) in expected {
            guard let got = drawn[id] else { continue }
            let offsets = [
                got.minX - want.minX, got.minY - want.minY, got.width - want.width, got.height - want.height,
            ]
            #expect(
                offsets.allSatisfy { abs($0) <= tolerance }, "pane \(id.raw) drew \(got), not \(want)",
                sourceLocation: sourceLocation)
        }
    }
}

final class SplitIDMint {
    private var next = 100

    func mint() -> SplitID {
        next += 1
        return SplitID(next)
    }
}
