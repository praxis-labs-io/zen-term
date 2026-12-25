enum SettingsNavigation {
    case blocked, confirm, deferShortcuts, select

    static func resolve(
        busy: Bool, covered: Bool, protectsDraft: Bool, dirty: Bool, passingShortcuts: Bool
    ) -> Self {
        if busy || covered { return .blocked }
        if protectsDraft && dirty { return .confirm }
        return passingShortcuts ? .deferShortcuts : .select
    }
}
