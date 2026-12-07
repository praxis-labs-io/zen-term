import Foundation

// Whether a last-window close that keeps programs running still has to say where ZenTerm went. Main-thread only.
final class LastWindowNotice {
    static let shared = LastWindowNotice()
    static let shownKey = "LastWindowNoticeShown"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    // The first close that leaves programs running says where to find them; later closes ask only when one stops.
    func closePrompt(stopsOutsideServer: Bool, keepsPrograms: Bool) -> ConfirmPrompt? {
        let pointsToMenuBar = keepsPrograms && !defaults.bool(forKey: Self.shownKey)
        if stopsOutsideServer { return CloseWarning.closeKeepingServerPanes(pointsToMenuBar: pointsToMenuBar) }
        return pointsToMenuBar ? CloseWarning.firstCloseKeepingPrograms : nil
    }

    func closed(keepingPrograms: Bool) {
        if keepingPrograms { defaults.set(true, forKey: Self.shownKey) }
    }
}
