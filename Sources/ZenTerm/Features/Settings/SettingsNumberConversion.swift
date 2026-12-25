import Foundation

enum SettingsNumberConversion {
    static func percent(_ fraction: Double) -> Double { fraction * 100 }
    static func fraction(_ percent: Double) -> Double { percent / 100 }
    static func isWhole(_ value: Double) -> Bool { value.rounded() == value }
}
