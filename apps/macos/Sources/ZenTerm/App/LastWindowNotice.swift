import Foundation

// Whether a last-window close that keeps programs running still has to say where ZenTerm went. Main-thread only.
final class LastWindowNotice {
    static let shared = LastWindowNotice()
    static let shownKey = "LastWindowNoticeShown"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func closePrompt(stopsOutsideServer: Bool, keepsPrograms: Bool) -> ConfirmPrompt? {
        let pointsToMenuBar = keepsPrograms && !defaults.bool(forKey: Self.shownKey)
        if stopsOutsideServer { return CloseWarning.prompt(keeping: .closeWindow(pointsToMenuBar: pointsToMenuBar)) }
        return pointsToMenuBar ? CloseWarning.prompt(keeping: .firstCloseWindow) : nil
    }

    func closed(keepingPrograms: Bool) {
        if keepingPrograms { defaults.set(true, forKey: Self.shownKey) }
    }
}
