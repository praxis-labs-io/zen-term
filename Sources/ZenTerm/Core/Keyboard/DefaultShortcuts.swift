import Foundation
import ZenTermCore

nonisolated enum DefaultShortcuts {
    static let map: Keymap = defaultKeymap(platform: .mac)
}

nonisolated extension [KeyChord: KeyAction] {
    // In the order of their spelling, so every view names the same chord across launches.
    func chords(of action: KeyAction) -> [KeyChord] {
        filter { $0.value == action }.keys.sorted { $0.configToken < $1.configToken }
    }
}
