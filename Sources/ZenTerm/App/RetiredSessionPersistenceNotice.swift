import Foundation

// Tells a config that still turns `session-persistence` off, once, that panes run in ZenTerm Server regardless.
@MainActor
final class RetiredSessionPersistenceNotice {
    static let shownKey = "RetiredSessionPersistenceNoticeShown"
    static let toast = ToastContent(
        variant: .info, title: "Session Persistence Removed",
        message: "The session-persistence setting is gone.\nPrograms keep running in ZenTerm Server.")

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func surface(configURL: URL, show: @escaping @MainActor @Sendable (ToastContent) -> Bool) {
        guard !defaults.bool(forKey: Self.shownKey) else { return }
        DispatchQueue.global(qos: .utility).async {
            let text = (try? ConfigFileIO.readExistingOrEmpty(configURL)) ?? ""
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let toast = self.pending(configText: text), show(toast) else { return }
                    self.shown()
                }
            }
        }
    }

    func pending(configText: String) -> ToastContent? {
        guard !defaults.bool(forKey: Self.shownKey), Self.turnsOff(configText) else { return nil }
        return Self.toast
    }

    func shown() {
        defaults.set(true, forKey: Self.shownKey)
    }

    private static func turnsOff(_ configText: String) -> Bool {
        configText.split(whereSeparator: \.isNewline).contains { rawLine in
            let line = ConfigText.stripComment(String(rawLine))
            guard let equals = line.firstIndex(of: "=") else { return false }
            let key = line[..<equals].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            return key == "session-persistence" && value.lowercased() == "false"
        }
    }
}
