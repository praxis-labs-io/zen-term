import AppKit
import AppLog
import Sparkle

@MainActor
final class UpdateController {
    /// Only a packaged build carries `SUFeedURL`, so the updater stays inert in a `swift run` build.
    static var isSupported: Bool {
        Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil
    }

    private let updater: SPUUpdater
    private let driver: ZenUpdateDriver
    private let keyController: () -> WindowController?

    /// `start()` can throw on a packaged build with a malformed Sparkle plist, which `isSupported` does not catch.
    private var started = false

    let appUpdate = AppUpdate()
    private(set) lazy var flow = UpdateFlow(appUpdate: appUpdate) { [weak self] in self?.checkForUpdates() }

    init(keyController: @escaping () -> WindowController?) {
        self.keyController = keyController
        let driver = ZenUpdateDriver()
        self.driver = driver
        self.updater = SPUUpdater(
            hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: nil)
        driver.appUpdate = appUpdate
        driver.announce = { [weak self] in self?.announce($0) }
        _ = flow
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

    func checkForUpdates() {
        guard started else {
            announce(Self.updaterDidNotStartNotice)
            return
        }
        updater.checkForUpdates()
    }

    func announce(_ content: ToastContent) {
        keyController()?.showToast(content)
    }
}
