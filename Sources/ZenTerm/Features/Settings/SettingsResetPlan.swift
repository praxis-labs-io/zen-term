import Foundation

struct SettingsResetPlan {
    let keys: Set<String>

    func applying(to values: [String: String], confirmed: Bool) -> [String: String] {
        guard confirmed else { return values }
        var result = values
        for key in keys { result.removeValue(forKey: key) }
        return result
    }
}
