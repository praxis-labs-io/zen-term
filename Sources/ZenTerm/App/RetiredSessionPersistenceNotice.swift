import Foundation

// Tells a config that still turns `session-persistence` off, once, that panes run in ZenTerm Server regardless.
@MainActor
final class RetiredSessionPersistenceNotice {
    static let shownKey = "RetiredSessionPersistenceNoticeShown"
    static let toast = ToastContent(
        variant: .info, title: "Session Persistence Removed",
        message: "The session-persistence setting is gone.\nPrograms keep running in ZenTerm Server.")

    private let defaults: UserDefaults
    private let show: (ToastContent) -> Bool
    private var toast: ToastContent?
    private var launchWindowsOpen = false
    private var shownThisLaunch = false

    init(defaults: UserDefaults = .standard, show: @escaping (ToastContent) -> Bool) {
        self.defaults = defaults
        self.show = show
    }

    func readConfig(at url: URL) {
        guard !defaults.bool(forKey: Self.shownKey) else { return }
        DispatchQueue.global(qos: .utility).async {
            let text = (try? ConfigFileIO.readExistingOrEmpty(url)) ?? ""
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.configRead(text) }
            }
        }
    }

    func configRead(_ text: String) {
        guard !defaults.bool(forKey: Self.shownKey), Self.turnsOff(text) else { return }
        toast = Self.toast
        if launchWindowsOpen { surface() }
    }

    func launchWindowsOpened() {
        launchWindowsOpen = true
        if !shownThisLaunch { surface() }
    }

    func windowHoldingItClosed() {
        surface()
    }

    private func surface() {
        guard let toast, show(toast) else { return }
        shownThisLaunch = true
        defaults.set(true, forKey: Self.shownKey)
    }

    private static func turnsOff(_ configText: String) -> Bool {
        var value: String?
        for rawLine in configText.split(whereSeparator: \.isNewline) {
            let line = ConfigText.stripComment(String(rawLine))
            guard let equals = line.firstIndex(of: "="),
                line[..<equals].trimmingCharacters(in: .whitespaces) == "session-persistence"
            else { continue }
            let assigned = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces).lowercased()
            if assigned == "true" || assigned == "false" { value = assigned }
        }
        return value == "false"
    }
}
