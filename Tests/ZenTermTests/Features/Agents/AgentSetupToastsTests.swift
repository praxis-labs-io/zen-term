import AppKit
import Foundation
import Testing
import ZenTermTestSupport

@testable import AgentSetup
@testable import ZenTerm

@Suite(.leakChecked, .serialized)
@MainActor
final class AgentSetupToastsTests {
    private static let offerTitle = "Teach Pi to Use zen?"
    private static let updateTitle = "Update zen for Pi?"
    private static let updatedTitle = "Updated zen for Pi"
    private let files = BundledAgentFiles(
        [Data("extension".utf8)],
        shippedDigests: [
            BundledAgentFiles.digest(of: Data("older".utf8)),
            BundledAgentFiles.digest(of: Data("older extension".utf8)),
        ])
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("pi-setup-\(UUID().uuidString)")
    private let host = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
    private let presenter: ToastPresenter
    private let offer: AgentSetupOffer
    private let agentSetup: AgentSetupToasts

    init() throws {
        let offer = AgentSetupOffer(defaults: try TemporaryDefaults.make())
        AgentCodeSetup.testFiles[.pi] = files
        AgentCodeSetup.testEnvironments[.pi] = ["PI_CODING_AGENT_DIR": root.path]
        let presenter = ToastPresenter(host: host, topInset: 0, trailingInset: 0)
        self.presenter = presenter
        self.offer = offer
        agentSetup = AgentSetupToasts(toasts: { presenter }, offer: { offer })
    }

    isolated deinit {
        try? FileManager.default.removeItem(at: root)
        AgentCodeSetup.testFiles[.pi] = nil
        AgentCodeSetup.testEnvironments[.pi] = nil
    }

    private func piStarted() {
        offer.started(.pi) { [agentSetup] in agentSetup.showStartup($0, for: .pi) }
    }

    private func toast(titled title: String) -> ToastView? {
        descendants(of: host).compactMap { $0 as? ToastView }.first {
            !$0.isDismissing && descendants(of: $0).contains { ($0 as? NSTextField)?.stringValue == title }
        }
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { descendants(of: $0) }
    }

    private func installPriorPair(skill: Data) throws {
        for (path, data) in [("skills/zen/SKILL.md", skill), ("extensions/zenterm.js", Data("older extension".utf8))] {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
    }

    @Test func liveTourLeavesTheOfferUntilConfirmationAndRechecksForEdits() async throws {
        let tour = AgentOptIn.Setup.live(offers: offer)
        var dismissals = 0
        offer.trackPrompt(for: .pi) { dismissals += 1 }
        let before = await withCheckedContinuation { continuation in
            tour.read(.pi) { continuation.resume(returning: $0) }
        }
        #expect(before == .success(.notInstalled))
        #expect(dismissals == 0)
        let edit = Data("my extension".utf8)
        let file = root.appendingPathComponent("extensions/zenterm.js")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try edit.write(to: file)
        let result = await withCheckedContinuation { continuation in
            tour.connect(.pi, false) { continuation.resume(returning: $0) }
        }
        #expect(dismissals == 1)
        #expect(result == .success(.edited))
        #expect(try Data(contentsOf: file) == edit)
    }

    @Test func setUpInstallsAndConfirms() async throws {
        piStarted()
        await waitUntil("the Pi setup offer") { toast(titled: Self.offerTitle) != nil }

        let offered = try #require(toast(titled: Self.offerTitle))
        let setUp = try #require(
            descendants(of: offered).compactMap { $0 as? AppButton }.first { $0.title == "Set Up" })
        setUp.performClick(nil)

        await waitUntil("the Pi setup confirmation") { toast(titled: "Pi Can Use zen") != nil }
        #expect(try AgentSetup(.pi, files: files, environment: ["PI_CODING_AGENT_DIR": root.path]).state() == .current)
    }

    @Test func anOlderShippedSetupIsUpdatedInPlace() async throws {
        try installPriorPair(skill: Data("older".utf8))

        piStarted()

        await waitUntil("the Pi update notice") { toast(titled: Self.updatedTitle) != nil }
        #expect(try AgentSetup(.pi, files: files, environment: ["PI_CODING_AGENT_DIR": root.path]).state() == .current)
        #expect(toast(titled: Self.updateTitle) == nil)
    }

    @Test func anEditedSetupIsOfferedAndLeftAsItIs() async throws {
        let edited = Data("my own skill".utf8)
        try installPriorPair(skill: edited)

        piStarted()

        await waitUntil("the Pi update offer") { toast(titled: Self.updateTitle) != nil }
        #expect(try Data(contentsOf: root.appendingPathComponent("skills/zen/SKILL.md")) == edited)

        let offered = try #require(toast(titled: Self.updateTitle))
        let update = try #require(
            descendants(of: offered).compactMap { $0 as? AppButton }.first { $0.title == "Update" })
        update.performClick(nil)

        await withCheckedContinuation { continuation in
            AgentCodeSetup.refresh(.pi) { _ in continuation.resume() }
        }
        #expect(toast(titled: AgentSetupToasts.keptSkillToast().title) != nil)
        #expect(try Data(contentsOf: root.appendingPathComponent("skills/zen/SKILL.md")) == edited)
    }
}
