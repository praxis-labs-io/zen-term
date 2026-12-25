import Foundation

enum SettingsNumberConversion {
    static func percent(_ fraction: Double) -> Double {
        let scale = 1_000_000.0
        return (fraction * 100 * scale).rounded() / scale
    }
    static func fraction(_ percent: Double) -> Double { percent / 100 }
    static func isWhole(_ value: Double) -> Bool { value.rounded() == value }
}
