import Foundation

struct SettingsResetPlan {
    let keys: Set<String>

    func resolve(confirmed: Bool, write: (Set<String>) -> Void) {
        guard confirmed else { return }
        write(keys)
    }
}
