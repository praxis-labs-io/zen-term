import AppKit

/// Whether a person can see this Mac's screen: it is awake and unlocked.
@MainActor
public final class ScreenWatch {
    static let shared = {
        let watch = ScreenWatch()
        watch.listenForLocks()
        return watch
    }()
    static let didChange = Notification.Name("ScreenWatchDidChange")

    private var isAsleep: Bool
    private var isLocked: Bool

    var isInView: Bool { !isAsleep && !isLocked }

    init(
        isAsleep: Bool = CGDisplayIsAsleep(CGMainDisplayID()) != 0, isLocked: Bool = ScreenWatch.isScreenLocked(),
        power: NotificationCenter = NSWorkspace.shared.notificationCenter
    ) {
        self.isAsleep = isAsleep
        self.isLocked = isLocked
        power.addObserver(
            self, selector: #selector(powerChanged), name: NSWorkspace.screensDidSleepNotification, object: nil)
        power.addObserver(
            self, selector: #selector(powerChanged), name: NSWorkspace.screensDidWakeNotification, object: nil)
    }

    /// AppKit reports no lock state, and CoreGraphics exports no constant for this key.
    public static func isScreenLocked() -> Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return session?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    // macOS names these in no header.
    static let locked = Notification.Name("com.apple.screenIsLocked")
    static let unlocked = Notification.Name("com.apple.screenIsUnlocked")

    // macOS holds these back from an app behind another one unless the observer asks for them at once.
    private func listenForLocks() {
        for name in [Self.locked, Self.unlocked] {
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(lockChanged), name: name, object: nil, suspensionBehavior: .deliverImmediately
            )
        }
    }

    @objc func lockChanged(_ notice: Notification) {
        isLocked = notice.name == Self.locked
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    @objc private func powerChanged(_ notice: Notification) {
        isAsleep = notice.name == NSWorkspace.screensDidSleepNotification
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }
}
