import Foundation

// The user's last dock or collapse, for a window that opens with no restored sidebar state, this launch or the next.
final class SidebarDockMemory {
    static var shared = SidebarDockMemory()
    static let key = "SidebarDocked"

    private let defaults: UserDefaults
    // Read once, so a write by another process sharing the domain never changes this launch's choice.
    private(set) var isDocked: Bool

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isDocked = defaults.object(forKey: Self.key) as? Bool ?? true
    }

    func remember(_ docked: Bool) {
        isDocked = docked
        defaults.set(docked, forKey: Self.key)
    }

    func forget() {
        isDocked = true
        defaults.removeObject(forKey: Self.key)
    }
}
