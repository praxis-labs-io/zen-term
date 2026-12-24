import Foundation

enum PaneFlightPlan {
    struct Step: Equatable {
        let token: Int
        let start: CGRect
        let end: CGRect
        let lifts: Bool
    }

    static func steps(from starts: [Int: CGRect], to ends: [Int: CGRect], moving: Int) -> [Step] {
        guard let start = starts[moving], let end = ends[moving], valid(start), valid(end) else { return [] }
        return ends.compactMap { token, end in
            guard let start = starts[token], valid(start), valid(end), start != end else { return nil }
            return Step(token: token, start: start, end: end, lifts: token == moving)
        }
    }

    private static func valid(_ frame: CGRect) -> Bool {
        !frame.isEmpty && !frame.isInfinite && [frame.minX, frame.minY, frame.maxX, frame.maxY].allSatisfy(\.isFinite)
    }
}
