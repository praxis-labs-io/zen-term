import AppKit
import AppLog
import Sparkle
import ZenTermCore

final class UpdateController: UpdateChecker {
    /// Only a packaged build carries `SUFeedURL`, so the updater stays inert in a `swift run` build.
    static var isSupported: Bool {
        Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil
    }

    private let updater: SPUUpdater
    private let driver: ZenUpdateDriver
    private let announce: (ToastContent) -> Void
    private var sessionObservation: NSKeyValueObservation?

    /// `start()` can throw on a packaged build with a malformed Sparkle plist, which `isSupported` does not catch.
    private var started = false

    let appUpdate = AppUpdate()
    private(set) lazy var flow = UpdateFlow(appUpdate: appUpdate)

    init(announce: @escaping (ToastContent) -> Void) {
        self.announce = announce
        let driver = ZenUpdateDriver()
        self.driver = driver
        self.updater = SPUUpdater(
            hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: nil)
        driver.appUpdate = appUpdate
        driver.announce = announce
        driver.isDialogVisible = { [weak flow] in flow?.isDialogVisible ?? false }
        appUpdate.checker = self
        observeSession()
    }

    // Not `didFinishUpdateCycleFor`: Sparkle reopens the session after it to schedule the next check, and closes that one unannounced.
    private func observeSession() {
        sessionObservation = updater.observe(\.sessionInProgress) { [weak appUpdate] _, _ in
            DispatchQueue.main.async { appUpdate?.sessionChanged() }
        }
    }

    func start() {
        guard Self.isSupported else {
            Log.info("update checks inert — unpackaged build (no feed URL)", category: .update)
            return
        }
        do {
            try updater.start()
        } catch {
            Log.warning(
                "ZenTerm: update checks unavailable — \(error.localizedDescription)", category: .update)
            return
        }
        started = true
        Log.info(
            "update checks live (auto-check \(GeneralConfig.current.automaticUpdateChecks ? "on" : "off"))",
            category: .update)
        applyAutoCheckSetting()
    }

    func applyAutoCheckSetting() {
        guard started else { return }
        updater.automaticallyChecksForUpdates = GeneralConfig.current.automaticUpdateChecks
    }

    /// Two lines because each has to fit `ToastView.messageMaxWidth` on its own.
    static let inertNotice = ToastContent(
        variant: .info, title: "Updates Are Off in This Build",
        message: "Run from source, so there's no feed.\nThe installed app updates itself.")

    static let updaterDidNotStartNotice = ToastContent(
        variant: .warning, title: "Couldn't Check for Updates",
        message: "The updater didn't start. See the log for details.")

    var sessionInProgress: Bool { updater.sessionInProgress }

    func checkForUpdates() {
        guard started else {
            announce(Self.updaterDidNotStartNotice)
            return
        }
        updater.checkForUpdates()
    }
}
