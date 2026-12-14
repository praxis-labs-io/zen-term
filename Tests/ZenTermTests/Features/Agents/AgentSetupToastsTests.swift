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
        [Data("skill".utf8), Data("extension".utf8)],
        shippedDigests: [
            BundledAgentFiles.digest(of: Data("older".utf8)), BundledAgentFiles.digest(of: Data("extension".utf8)),
        ])
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("pi-setup-\(UUID().uuidString)")
    private let suiteName = "zenterm-pi-offer-\(UUID().uuidString)"
    private let host = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
    private let presenter: ToastPresenter
    private let offer: AgentSetupOffer
    private let agentSetup: AgentSetupToasts

    init() throws {
        AgentCodeSetup.testFiles[.pi] = files
        AgentCodeSetup.testEnvironments[.pi] = ["PI_CODING_AGENT_DIR": root.path]
        let presenter = ToastPresenter(host: host, topInset: 0, trailingInset: 0)
        let offer = AgentSetupOffer(defaults: try #require(UserDefaults(suiteName: suiteName)))
        self.presenter = presenter
        self.offer = offer
        agentSetup = AgentSetupToasts(toasts: { presenter }, offer: { offer })
    }

    isolated deinit {
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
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

    private func install(skill: Data) throws {
        let setup = AgentSetup(.pi, files: files, environment: ["PI_CODING_AGENT_DIR": root.path])
        _ = try setup.install()
        try skill.write(to: root.appendingPathComponent("skills/zen/SKILL.md"))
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
        try install(skill: Data("older".utf8))

        piStarted()

        await waitUntil("the Pi update notice") { toast(titled: Self.updatedTitle) != nil }
        #expect(try AgentSetup(.pi, files: files, environment: ["PI_CODING_AGENT_DIR": root.path]).state() == .current)
        #expect(toast(titled: Self.updateTitle) == nil)
    }

    @Test func anEditedSetupIsOfferedAndLeftAsItIs() async throws {
        let edited = Data("my own skill".utf8)
        try install(skill: edited)

        piStarted()

        await waitUntil("the Pi update offer") { toast(titled: Self.updateTitle) != nil }
        #expect(try Data(contentsOf: root.appendingPathComponent("skills/zen/SKILL.md")) == edited)
    }
}
