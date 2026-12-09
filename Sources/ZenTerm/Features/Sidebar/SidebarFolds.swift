import Foundation

extension Notification.Name {
    static let sidebarFoldsDidChange = Notification.Name("ZenTerm.sidebarFoldsDidChange")
}

// Which machines' sidebar sections are folded. Kept on this Mac, by machine id so a rename keeps the fold.
final class SidebarFolds {
    static var shared = SidebarFolds()
    static let thisMac = "this-mac"
    private static let key = "sidebarFoldedMachines"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func isFolded(_ machine: String) -> Bool { folded.contains(machine) }

    func setFolded(_ isFolded: Bool, _ machine: String) {
        var next = folded
        if isFolded { next.insert(machine) } else { next.remove(machine) }
        guard next != folded else { return }
        defaults.set(next.sorted(), forKey: Self.key)
        NotificationCenter.default.post(name: .sidebarFoldsDidChange, object: self)
    }

    private var folded: Set<String> { Set(defaults.stringArray(forKey: Self.key) ?? []) }
}
