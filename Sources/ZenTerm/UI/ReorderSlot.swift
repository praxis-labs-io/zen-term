import CoreGraphics

enum ReorderSlot {
    // The place the item at `index` takes in its list when dropped at `point`: past each other item whose middle is
    // before it.
    static func index(moving index: Int, to point: CGFloat, among spans: [ClosedRange<CGFloat>]) -> Int {
        spans.indices.count { $0 != index && (spans[$0].lowerBound + spans[$0].upperBound) / 2 < point }
    }
}
