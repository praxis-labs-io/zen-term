import AppKit
import AppLog
import Sparkle

// No `SPUStandardUserDriver` fallback: `SUEnableAutomaticChecks` in the plist suppresses Sparkle's permission prompt.
final class ZenUpdateDriver: NSObject, SPUUserDriver {
    static var upToDateNotice: ToastContent {
        ToastContent(variant: .positive, title: "You're on the Latest", message: "ZenTerm \(AppVersion.current)")
    }

    static let checkFailedNotice = ToastContent(
        variant: .warning, title: "Couldn't Check for Updates", message: "Something went wrong. Try again later.")

    static let downloadFailedNotice = ToastContent(
        variant: .warning, title: "Couldn't Download Update", message: "Try again from the sidebar.")

    weak var appUpdate: AppUpdate?
    var announce: (ToastContent) -> Void = { _ in }
    var isDialogVisible: () -> Bool = { false }

    private var expectedLength: UInt64?
    private var receivedLength: UInt64 = 0

    private var userInitiated = false

    func show(
        _ request: SPUUpdatePermissionRequest,
        reply: @escaping @Sendable (SUUpdatePermissionResponse) -> Void
    ) {
        reply(.init(automaticUpdateChecks: true, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        userInitiated = true
        Log.info("manual update check started", category: .update)
    }

    func showUpdateFound(
        with appcastItem: SUAppcastItem,
        state: SPUUserUpdateState,
        reply: @escaping @Sendable (SPUUserUpdateChoice) -> Void
    ) {
        found(Self.release(from: appcastItem), stage: state.stage, reply: reply)
    }

    func found(_ release: AppUpdate.Release, stage: SPUUserUpdateStage, reply: @escaping AppUpdate.Reply) {
        userInitiated = false
        Log.info(
            "update found: \(release.version) (stage \(Self.label(stage)), critical \(release.isCritical))",
            category: .update)
        appUpdate?.found(release, stage: stage, reply: reply)
    }

    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {
    }

    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {
    }

    func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        Log.info("no update available: \(error.localizedDescription)", category: .update)
        if appUpdate?.notFound(userInitiated: userInitiated) == true { announce(Self.upToDateNotice) }
        userInitiated = false
        acknowledgement()
    }

    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        Log.warning("update failed: \(error.localizedDescription)", category: .update)
        switch appUpdate?.failed(userInitiated: userInitiated) {
        case .attempt: if !isDialogVisible() { announce(Self.downloadFailedNotice) }
        case .retryCheck: if !isDialogVisible() { announce(Self.checkFailedNotice) }
        case .userCheck: announce(Self.checkFailedNotice)
        case .backgroundCheck, nil: break
        }
        userInitiated = false
        acknowledgement()
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        resetDownload()
        Log.info("update download started", category: .update)
        appUpdate?.downloading(fraction: nil)
    }

    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {
        expectedLength = expectedContentLength
        Log.info("update download expected length: \(expectedContentLength) bytes", category: .update)
        appUpdate?.downloading(fraction: downloadFraction)
    }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        receivedLength += length
        appUpdate?.downloading(fraction: downloadFraction)
    }

    func showDownloadDidStartExtractingUpdate() {
        Log.info("update download complete, extracting", category: .update)
        resetDownload()
        appUpdate?.preparing(fraction: nil)
    }

    // Sparkle fires this continuously through extraction, so only start and finish are logged.
    func showExtractionReceivedProgress(_ progress: Double) {
        if progress <= 0 || progress >= 1 {
            Log.info("update extraction progress: \(Int(progress * 100))%", category: .update)
        }
        appUpdate?.preparing(fraction: min(max(progress, 0), 1))
    }

    func showReady(toInstallAndRelaunch reply: @escaping @Sendable (SPUUserUpdateChoice) -> Void) {
        appUpdate?.ready(reply: reply)
        Log.info(
            "update ready to install: \(appUpdate?.status?.release?.version ?? "unknown version")",
            category: .update)
    }

    func showInstallingUpdate(
        withApplicationTerminated applicationTerminated: Bool,
        retryTerminatingApplication: @escaping () -> Void
    ) {
        Log.info("update installing (app terminated: \(applicationTerminated))", category: .update)
        guard !applicationTerminated else { return }
        appUpdate?.installing(retryQuit: retryTerminatingApplication)
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        Log.info("update installed and relaunched: \(relaunched)", category: .update)
        appUpdate?.installed()
        acknowledgement()
    }

    func showUpdateInFocus() {
        Log.info("update session brought to focus", category: .update)
    }

    func dismissUpdateInstallation() {
        Log.info("update installation dismissed", category: .update)
        appUpdate?.sessionDismissed()
    }

    private func resetDownload() {
        expectedLength = nil
        receivedLength = 0
    }

    private var downloadFraction: Double? {
        guard let expectedLength, expectedLength > 0 else { return nil }
        return min(Double(receivedLength) / Double(expectedLength), 1)
    }

    static func release(from item: SUAppcastItem) -> AppUpdate.Release {
        AppUpdate.Release(
            version: item.displayVersionString, notes: bullets(from: item.itemDescription),
            notesURL: item.releaseNotesURL, isCritical: item.isCriticalUpdate)
    }

    private static func label(_ stage: SPUUserUpdateStage) -> String {
        switch stage {
        case .notDownloaded: return "not-downloaded"
        case .downloaded: return "downloaded"
        case .installing: return "installing"
        @unknown default: return "unknown"
        }
    }

    static func bullets(from description: String?) -> [String] {
        guard let description else { return [] }
        return
            description
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .compactMap { line -> String? in
                guard line.hasPrefix("- ") || line.hasPrefix("* ") else { return nil }
                return String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            }
            .filter { !$0.isEmpty }
            .prefix(6)
            .map { $0 }
    }
}

extension ZenUpdateDriver: SPUUpdaterDelegate {
    func updater(
        _ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?
    ) {
        appUpdate?.sessionFinished()
    }
}
