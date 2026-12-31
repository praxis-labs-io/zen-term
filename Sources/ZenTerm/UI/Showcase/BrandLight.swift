import Foundation

// Where a light is, which trails what it follows and never passes it. A higher pull closes the gap sooner.
struct BrandLight {
    private static let longestStep = 0.1

    private let pull: Double
    private let stillness: Double
    private(set) var position: Double
    private var speed = 0.0

    init(at position: Double, pull: Double = 4, stillness: Double = 0.004) {
        self.position = position
        self.pull = pull
        self.stillness = stillness
    }

    func isSettled(on target: Double) -> Bool {
        abs(position - target) < stillness && abs(speed) < stillness
    }

    mutating func settle(on target: Double) {
        position = target
        speed = 0
    }

    mutating func follow(_ target: Double, for seconds: TimeInterval) {
        let time = min(Self.longestStep, max(0, seconds))
        let away = position - target
        let push = speed + pull * away
        let decay = exp(-pull * time)
        position = target + (away + push * time) * decay
        speed = (speed - pull * push * time) * decay
    }
}
