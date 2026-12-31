import ZenTermCore

// The unit a stepper shows a number setting in. A share is stored as a fraction and shown as a percentage.
enum SettingsUnit {
    case percent, pixels, points, seconds, times

    var symbol: String {
        switch self {
        case .percent: "%"
        case .pixels: "px"
        case .points: "pt"
        case .seconds: "s"
        case .times: "x"
        }
    }

    func shown(_ value: Double) -> Double { self == .percent ? SettingsNumberConversion.percent(value) : value }

    func shown(_ range: ClosedRange<Double>) -> ClosedRange<Double> {
        shown(range.lowerBound)...shown(range.upperBound)
    }

    func written(_ value: Double) -> Double { self == .percent ? SettingsNumberConversion.fraction(value) : value }
}
