#if DEBUG
    import AppLog
    import Foundation
    import Sparkle

    // Plays Sparkle's part against the real update driver in a build without a feed, so a dev build can show every state.
    final class UpdateSimulator {
        enum Scenario: Int, CaseIterable {
            case offered, offeredCritical, offeredNoBullets, downloading, downloadingNoRelease, ready, readyQuitRefused
            case upToDate, couldNotCheck, clear

            var title: String {
                switch self {
                case .offered: return "Offered"
                case .offeredCritical: return "Offered: Security Update"
                case .offeredNoBullets: return "Offered: No Bullets"
                case .downloading: return "Downloading"
                case .downloadingNoRelease: return "Downloading: No Release"
                case .ready: return "Ready"
                case .readyQuitRefused: return "Ready: Quit Refused"
                case .upToDate: return "Up to Date"
                case .couldNotCheck: return "Couldn't Check"
                case .clear: return "Clear"
                }
            }
        }

        static let tickInterval: TimeInterval = 0.25
        private static let downloadLength: UInt64 = 20_000_000
        private static let chunkLength: UInt64 = 1_000_000
        static let ticksToReady = Int(downloadLength / chunkLength)

        static let release = AppUpdate.Release(
            version: "9.9.9",
            notes: ["Find keeps its place when the pane resizes", "Floats reopen at the size you left them"],
            notesURL: URL(string: "https://github.com/praxis-labs-io/zen-term/releases"), isCritical: false)
        static let criticalRelease = AppUpdate.Release(
            version: release.version, notes: release.notes, notesURL: release.notesURL, isCritical: true)
        static let releaseWithoutNotes = AppUpdate.Release(
            version: release.version, notes: [], notesURL: release.notesURL, isCritical: false)

        let appUpdate: AppUpdate
        private let driver = ZenUpdateDriver()
        let flow: UpdateFlow
        private let clock: MainClock
        private var stopTicker: MainClock.Cancel?
        private var received: UInt64 = 0
        // Bumped by each pick, so a step queued under the last one never lands on the new state.
        private var generation = 0
        private var refusesQuit = false

        init(clock: MainClock = TimerClock(), announce: @escaping (ToastContent) -> Void) {
            self.clock = clock
            appUpdate = AppUpdate()
            flow = UpdateFlow(appUpdate: appUpdate)
            driver.appUpdate = appUpdate
            driver.announce = announce
        }

        func run(_ scenario: Scenario) {
            generation += 1
            stopDownload()
            refusesQuit = scenario == .readyQuitRefused
            Log.info("update simulator: \(scenario.title)", category: .update)
            switch scenario {
            case .offered: driver.found(Self.release, stage: .notDownloaded, reply: reply)
            case .offeredCritical: driver.found(Self.criticalRelease, stage: .notDownloaded, reply: reply)
            case .offeredNoBullets: driver.found(Self.releaseWithoutNotes, stage: .notDownloaded, reply: reply)
            case .downloading:
                driver.found(Self.release, stage: .notDownloaded, reply: reply)
                startDownload()
            case .downloadingNoRelease:
                appUpdate.installed()
                startDownload()
            case .ready, .readyQuitRefused: driver.found(Self.release, stage: .downloaded, reply: reply)
            case .upToDate:
                driver.showUserInitiatedUpdateCheck {}
                driver.showUpdateNotFoundWithError(Self.error("no update")) { [weak self] in self?.endSession() }
            case .couldNotCheck:
                driver.showUserInitiatedUpdateCheck {}
                driver.showUpdaterError(Self.error("simulated failure")) { [weak self] in self?.endSession() }
            case .clear: appUpdate.installed()
            }
        }

        private var reply: AppUpdate.Reply {
            { [weak self] choice in
                MainActor.assumeIsolated { self?.answered(choice) }
            }
        }

        // Sparkle acts on a reply after it returns, so the next step waits a turn of the run loop too.
        private func answered(_ choice: SPUUserUpdateChoice) {
            let isReady = if case .ready = appUpdate.status { true } else { false }
            switch choice {
            case .install where isReady && refusesQuit:
                Log.info("update simulator: ZenTerm refused the quit", category: .update)
                next { simulator in
                    simulator.driver.showInstallingUpdate(withApplicationTerminated: false) { [weak simulator] in
                        simulator?.retriedQuit()
                    }
                }
            case .install where isReady:
                Log.info("update simulator: Sparkle would install and relaunch", category: .update)
                next { $0.driver.showUpdateInstalledAndRelaunched(false) {} }
            case .install:
                Log.info("update simulator: Sparkle would download", category: .update)
                next { $0.startDownload() }
            case .skip:
                Log.info("update simulator: Sparkle would skip this version", category: .update)
                next { $0.endSession() }
            default:
                Log.info("update simulator: Sparkle would close the session", category: .update)
                next { $0.endSession() }
            }
        }

        private func retriedQuit() {
            Log.info("update simulator: the quit went through, Sparkle would install and relaunch", category: .update)
            next { $0.driver.showUpdateInstalledAndRelaunched(false) {} }
        }

        private func endSession() { driver.dismissUpdateInstallation() }

        private func next(_ step: @escaping (UpdateSimulator) -> Void) {
            let queuedUnder = generation
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == queuedUnder else { return }
                step(self)
            }
        }

        private func startDownload() {
            stopDownload()
            received = 0
            driver.showDownloadInitiated {}
            driver.showDownloadDidReceiveExpectedContentLength(Self.downloadLength)
            stopTicker = clock.repeating(every: Self.tickInterval) { [weak self] in self?.tick() }
        }

        private func tick() {
            received += Self.chunkLength
            driver.showDownloadDidReceiveData(ofLength: Self.chunkLength)
            guard received >= Self.downloadLength else { return }
            stopDownload()
            driver.showDownloadDidStartExtractingUpdate()
            driver.showReady(toInstallAndRelaunch: reply)
        }

        private func stopDownload() {
            stopTicker?()
            stopTicker = nil
        }

        private static func error(_ reason: String) -> NSError {
            NSError(domain: "ZenTerm.UpdateSimulator", code: 0, userInfo: [NSLocalizedDescriptionKey: reason])
        }
    }
#endif
