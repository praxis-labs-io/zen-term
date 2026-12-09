import AppKit
import Foundation
import Testing
import ZenTermTestSupport

@testable import AgentSetup
@testable import ZenTerm

@Suite(.leakChecked, .serialized)
@MainActor
final class ClaudeSetupToastsTests {
    private static let offerTitle = "Teach Claude Code to Use zen?"
    private static let updateTitle = "Update zen for Claude Code?"
    private static let updatedTitle = "Updated zen for Claude Code"
    private let files = ClaudeSetupFiles(
        skill: Data("skill".utf8), hook: Data("hook".utf8),
        shippedDigests: [
            ClaudeSetupFiles.digest(of: Data("older".utf8)), ClaudeSetupFiles.digest(of: Data("hook".utf8)),
        ])
    private let edited = Data("my own skill".utf8)
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(
        "claude-setup-\(UUID().uuidString)")
    private let suiteName = "zenterm-claude-offer-\(UUID().uuidString)"
    private let host = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
    private let offer: ClaudeSetupOffer
    private let agentSetup: AgentSetupToasts

    init() throws {
        ClaudeCodeSetup.filesOverrideForTesting = files
        ClaudeCodeSetup.configRootOverrideForTesting = root
        let presenter = ToastPresenter(host: host, topInset: 0, trailingInset: 0)
        let offer = ClaudeSetupOffer(defaults: try #require(UserDefaults(suiteName: suiteName)))
        self.offer = offer
        agentSetup = AgentSetupToasts(toasts: { presenter }, claudeOffer: { offer }, piOffer: { nil })
    }

    isolated deinit {
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: root)
        ClaudeCodeSetup.filesOverrideForTesting = nil
        ClaudeCodeSetup.configRootOverrideForTesting = nil
    }

    private func claudeStarted() {
        offer.claudeStarted { [agentSetup] in agentSetup.showClaudeStartup($0) }
    }

    private func toast(titled title: String) -> ToastView? {
        descendants(of: host).compactMap { $0 as? ToastView }.first {
            !$0.isDismissing && descendants(of: $0).contains { ($0 as? NSTextField)?.stringValue == title }
        }
    }

    private var toastTexts: [String] {
        descendants(of: host).compactMap { $0 as? ToastView }
            .flatMap { descendants(of: $0).compactMap { ($0 as? NSTextField)?.stringValue } }
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap { descendants(of: $0) }
    }

    private func press(_ title: String, on toast: ToastView) throws {
        let button = try #require(descendants(of: toast).compactMap { $0 as? AppButton }.first { $0.title == title })
        button.performClick(nil)
    }

    private func install(skill: Data) throws {
        let setup = ClaudeSetup(configRoot: root, files: files)
        _ = try setup.install()
        try skill.write(to: setup.skillURL)
    }

    private func installedSkill() throws -> Data {
        try Data(contentsOf: ClaudeSetup(configRoot: root, files: files).skillURL)
    }

    private func state() throws -> ClaudeSetup.State {
        try ClaudeSetup(configRoot: root, files: files).state()
    }

    @Test func anOlderShippedSetupIsUpdatedInPlace() async throws {
        try install(skill: Data("older".utf8))

        claudeStarted()

        await waitUntil("the update notice") { toast(titled: Self.updatedTitle) != nil }
        #expect(try state() == .current)
        #expect(toast(titled: Self.updateTitle) == nil)
    }

    @Test func anUpdateThatCannotWriteSaysWhy() async throws {
        try install(skill: Data("older".utf8))
        let folder = root.appendingPathComponent("skills/zen")
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }

        claudeStarted()

        await waitUntil("the failure") { toastTexts.contains(AgentSetupToasts.claudeUpdateFailedTitle) }
        #expect(toast(titled: Self.updatedTitle) == nil)
        #expect(try installedSkill() == Data("older".utf8))
    }

    @Test func anEditedSetupIsOfferedAndLeftAsItIs() async throws {
        try install(skill: edited)

        claudeStarted()

        await waitUntil("the update offer") { toast(titled: Self.updateTitle) != nil }
        #expect(toastTexts.contains(AgentSetupToasts.claudeUpdateOfferMessage))
        #expect(try installedSkill() == edited)
    }

    @Test func updateReplacesAnEditedSetup() async throws {
        try install(skill: edited)
        claudeStarted()
        await waitUntil("the update offer") { toast(titled: Self.updateTitle) != nil }

        try press("Update", on: try #require(toast(titled: Self.updateTitle)))

        await waitUntil("the update confirmation") { toast(titled: Self.updatedTitle) != nil }
        #expect(!toastTexts.contains("Claude Code Can Use zen"))
        #expect(try state() == .current)
    }

    @Test func setUpInstallsAndConfirms() async throws {
        claudeStarted()
        await waitUntil("the setup offer") { toast(titled: Self.offerTitle) != nil }

        try press("Set Up", on: try #require(toast(titled: Self.offerTitle)))

        await waitUntil("the confirmation") { toastTexts.contains("Claude Code Can Use zen") }
        #expect(try state() == .current)
    }

    @Test func theOfferNamesTheFolderItInstallsTo() async throws {
        claudeStarted()

        await waitUntil("the setup offer") { toast(titled: Self.offerTitle) != nil }
        let folder = PathDisplay.abbreviatingHome(root.path)
        #expect(toastTexts.contains(AgentSetupToasts.claudeSetupOfferMessage(in: folder)), "\(toastTexts)")
    }
}
