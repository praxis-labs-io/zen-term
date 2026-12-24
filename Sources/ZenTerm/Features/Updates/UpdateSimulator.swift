#if DEBUG
    import AppLog
    import Foundation
    import Sparkle

    // Plays Sparkle's part against the real update driver in a build without a feed, so a dev build can show every state.
    final class UpdateSimulator: UpdateChecker {
        enum Scenario: Int, CaseIterable {
            case offered, offeredCritical, offeredNoBullets, downloading, downloadingUnknownLength, downloadingNoRelease
            case preparing, ready, readyQuitRefused
            case failed, failedRetryFindsNewer, failedRetryFindsNothing, failedRetryCannotCheck
            case upToDate, couldNotCheck, clear

            var title: String {
                switch self {
                case .offered: return "Offered"
                case .offeredCritical: return "Offered: Security Update"
                case .offeredNoBullets: return "Offered: No Bullets"
                case .downloading: return "Downloading"
                case .downloadingUnknownLength: return "Downloading: Unknown Length"
                case .downloadingNoRelease: return "Downloading: No Release"
                case .preparing: return "Preparing"
                case .ready: return "Ready"
                case .readyQuitRefused: return "Ready: Quit Refused"
                case .failed: return "Download Failed"
                case .failedRetryFindsNewer: return "Download Failed: Retry Finds a Newer Version"
                case .failedRetryFindsNothing: return "Download Failed: Retry Finds Nothing"
                case .failedRetryCannotCheck: return "Download Failed: Retry Can't Check"
                case .upToDate: return "Up to Date"
                case .couldNotCheck: return "Couldn't Check"
                case .clear: return "Clear"
                }
            }
        }

        static let tickInterval: TimeInterval = 0.25
        private static let downloadLength: UInt64 = 20_000_000
        private static let chunkLength: UInt64 = 1_000_000
        private static let ticksToDownload = Int(downloadLength / chunkLength)
        private static let ticksToPrepare = 8
        private static let ticksUntilProgress = 4
        static let ticksToReady = ticksToDownload + ticksToPrepare
        static let ticksToCheck = 4

        static let release = AppUpdate.Release(
            version: "9.9.9",
            notes: ["Find keeps its place when the pane resizes", "Floats reopen at the size you left them"],
            notesURL: URL(string: "https://github.com/praxis-labs-io/zen-term/releases"), isCritical: false)
        static let criticalRelease = AppUpdate.Release(
            version: release.version, notes: release.notes, notesURL: release.notesURL, isCritical: true)
        static let newerRelease = AppUpdate.Release(
            version: "9.9.10", notes: ["Search opens where you left it"], notesURL: release.notesURL, isCritical: false)
        static let releaseWithoutNotes = AppUpdate.Release(
            version: release.version, notes: [], notesURL: release.notesURL, isCritical: false)

        let appUpdate: AppUpdate
        private let driver = ZenUpdateDriver()
        let flow: UpdateFlow
        private let clock: MainClock
        private var stopTicker: MainClock.Cancel?
        private(set) var sessionInProgress = false
        private var scenario = Scenario.clear
        // Bumped by each pick, so a step queued under the last one never lands on the new state.
        private var generation = 0

        init(clock: MainClock = TimerClock(), announce: @escaping (ToastContent) -> Void) {
            self.clock = clock
            appUpdate = AppUpdate()
            flow = UpdateFlow(appUpdate: appUpdate)
            driver.appUpdate = appUpdate
            driver.announce = announce
            driver.isDialogVisible = { [weak flow] in flow?.isDialogVisible ?? false }
            appUpdate.checker = self
        }

        func run(_ scenario: Scenario) {
            generation += 1
            stopTicking()
            self.scenario = scenario
            Log.info("update simulator: \(scenario.title)", category: .update)
            appUpdate.installed()
            sessionInProgress = scenario != .clear
            switch scenario {
            case .offered: offer(Self.release)
            case .offeredCritical: offer(Self.criticalRelease)
            case .offeredNoBullets: offer(Self.releaseWithoutNotes)
            case .downloading, .downloadingUnknownLength:
                offer(Self.release)
                startDownload()
            case .downloadingNoRelease: startDownload()
            case .preparing:
                offer(Self.release)
                startPreparing()
            case .ready, .readyQuitRefused:
                driver.found(Self.release, stage: .installing, reply: reply { $0.relaunch() })
            case .failed, .failedRetryFindsNewer, .failedRetryFindsNothing, .failedRetryCannotCheck:
                offer(Self.release)
                startDownload()
                fail()
            case .upToDate:
                driver.showUserInitiatedUpdateCheck {}
                findNothing()
            case .couldNotCheck:
                driver.showUserInitiatedUpdateCheck {}
                fail()
            case .clear: break
            }
        }

        func checkForUpdates() {
            sessionInProgress = true
            driver.showUserInitiatedUpdateCheck {}
            tick(times: Self.ticksToCheck) { _ in
            } then: { simulator in
                switch simulator.scenario {
                case .failedRetryFindsNewer: simulator.offer(Self.newerRelease)
                case .failedRetryFindsNothing: simulator.findNothing()
                case .failedRetryCannotCheck: simulator.fail()
                default: simulator.offer(Self.release)
                }
            }
        }

        private func offer(_ release: AppUpdate.Release) {
            driver.found(release, stage: .notDownloaded, reply: reply { $0.startDownload() })
        }

        private func fail() {
            stopTicking()
            driver.showUpdaterError(Self.error("simulated failure")) { [weak self] in self?.next { $0.endSession() } }
        }

        private func findNothing() {
            driver.showUpdateNotFoundWithError(Self.error("no update")) { [weak self] in
                self?.next { $0.endSession() }
            }
        }

        // Sparkle acts on a reply after it returns, so the next step waits a turn of the run loop too.
        private func reply(install: @escaping @MainActor (UpdateSimulator) -> Void) -> AppUpdate.Reply {
            { [weak self] choice in
                MainActor.assumeIsolated {
                    let installs = choice == .install
                    Log.info("update simulator: Sparkle got \(installs ? "install" : "skip")", category: .update)
                    self?.next { installs ? install($0) : $0.endSession() }
                }
            }
        }

        private func relaunch() {
            guard scenario == .readyQuitRefused else { return finishInstall() }
            Log.info("update simulator: ZenTerm refused the quit", category: .update)
            driver.showInstallingUpdate(withApplicationTerminated: false) { [weak self] in
                self?.next { $0.finishInstall() }
            }
        }

        private func finishInstall() {
            Log.info("update simulator: Sparkle would install and relaunch", category: .update)
            driver.showUpdateInstalledAndRelaunched(false) {}
            sessionInProgress = false
        }

        private func endSession() {
            driver.dismissUpdateInstallation()
            sessionInProgress = false
            appUpdate.sessionFinished()
        }

        private func next(_ step: @escaping (UpdateSimulator) -> Void) {
            let queuedUnder = generation
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == queuedUnder else { return }
                step(self)
            }
        }

        private func startDownload() {
            driver.showDownloadInitiated {}
            if scenario != .downloadingUnknownLength {
                driver.showDownloadDidReceiveExpectedContentLength(Self.downloadLength)
            }
            tick(times: Self.ticksToDownload) { simulator in
                simulator.driver.showDownloadDidReceiveData(ofLength: Self.chunkLength)
            } then: {
                $0.startPreparing()
            }
        }

        private func startPreparing() {
            driver.showDownloadDidStartExtractingUpdate()
            var ticks = 0
            tick(times: Self.ticksToPrepare) { simulator in
                ticks += 1
                guard ticks > Self.ticksUntilProgress else { return }
                let measured = Self.ticksToPrepare - Self.ticksUntilProgress
                simulator.driver.showExtractionReceivedProgress(
                    Double(ticks - Self.ticksUntilProgress) / Double(measured))
            } then: { simulator in
                simulator.driver.showReady(toInstallAndRelaunch: simulator.reply { $0.relaunch() })
            }
        }

        private func tick(
            times: Int, _ step: @escaping (UpdateSimulator) -> Void, then finish: @escaping (UpdateSimulator) -> Void
        ) {
            stopTicking()
            var remaining = times
            stopTicker = clock.repeating(every: Self.tickInterval) { [weak self] in
                guard let self else { return }
                remaining -= 1
                step(self)
                guard remaining == 0 else { return }
                stopTicking()
                finish(self)
            }
        }

        private func stopTicking() {
            stopTicker?()
            stopTicker = nil
        }

        private static func error(_ reason: String) -> NSError {
            NSError(domain: "ZenTerm.UpdateSimulator", code: 0, userInfo: [NSLocalizedDescriptionKey: reason])
        }
    }
#endif
