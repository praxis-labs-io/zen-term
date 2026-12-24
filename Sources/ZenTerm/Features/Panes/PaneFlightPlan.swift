import Foundation

enum PaneFlightPlan {
    struct Step: Equatable {
        let token: Int
        let start: CGRect
        let end: CGRect
        let lifts: Bool
    }

    static func steps(
        from starts: [Int: CGRect], to ends: [Int: CGRect], moving: Int, fallback: Int? = nil
    ) -> [Step] {
        let lead = [moving, fallback].compactMap(\.self).first { token in
            guard let start = starts[token], let end = ends[token] else { return false }
            return valid(start) && valid(end)
        }
        guard let lead else { return [] }
        return ends.compactMap { token, end in
            guard let start = starts[token], valid(start), valid(end), start != end else { return nil }
            return Step(token: token, start: start, end: end, lifts: token == lead)
        }
    }

    private static func valid(_ frame: CGRect) -> Bool {
        !frame.isEmpty && !frame.isInfinite && [frame.minX, frame.minY, frame.maxX, frame.maxY].allSatisfy(\.isFinite)
    }
}
