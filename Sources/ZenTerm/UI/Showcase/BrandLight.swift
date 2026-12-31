import Foundation

// The card the light is on. It trails the pointer and eases in without passing it.
struct BrandLight {
    private static let pull = 4.0
    private static let longestStep = 0.1
    private static let stillness = 0.004

    private(set) var card: Double
    private var speed = 0.0

    init(card: Double) { self.card = card }

    func isSettled(on target: Double) -> Bool {
        abs(card - target) < Self.stillness && abs(speed) < Self.stillness
    }

    mutating func settle(on target: Double) {
        card = target
        speed = 0
    }

    mutating func follow(_ target: Double, for seconds: TimeInterval) {
        let time = min(Self.longestStep, max(0, seconds))
        let away = card - target
        let push = speed + Self.pull * away
        let decay = exp(-Self.pull * time)
        card = target + (away + push * time) * decay
        speed = (speed - Self.pull * push * time) * decay
    }
}
