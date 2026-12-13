import AppKit
import Foundation
import Testing
import ZenTermTestSupport

@testable import AgentSetup
@testable import ZenTerm

@Suite(.leakChecked, .serialized)
@MainActor
final class CodexSetupToastsTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("codex-setup-\(UUID())")
    private let suite = UUID().uuidString
    private let host = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
    private let defaults: UserDefaults
    private let files = BundledAgentFiles(
        [Data("skill".utf8), Data("hook".utf8)], shippedDigests: [BundledAgentFiles.digest(of: Data("older".utf8))])

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
        AgentCodeSetup.testEnvironments[.codex] = environment
        AgentCodeSetup.testFiles[.codex] = files
    }

    isolated deinit {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
        AgentCodeSetup.testEnvironments[.codex] = nil
        AgentCodeSetup.testFiles[.codex] = nil
    }

    private var environment: [String: String] { ["CODEX_HOME": root.path, "HOME": root.path] }
    private var skillURL: URL { root.appendingPathComponent("skills/zen/SKILL.md") }
    private var setup: AgentSetup { AgentSetup(.codex, files: files, environment: environment) }

    private func drainSetupQueue() async {
        await withCheckedContinuation { continuation in
            AgentCodeSetup.refresh(.codex) { _ in continuation.resume() }
        }
    }

    @Test func offersOncePerLaunch() async {
        let offer = AgentSetupOffer(defaults: defaults)
        var startups: [AgentCodeSetup.Startup] = []
        offer.started(.codex) { startups.append($0) }
        offer.started(.codex) { startups.append($0) }
        await drainSetupQueue()
        #expect(startups == [.notInstalled])

        let nextLaunch = AgentSetupOffer(defaults: defaults)
        nextLaunch.started(.codex) { startups.append($0) }
        await drainSetupQueue()
        #expect(startups == [.notInstalled, .notInstalled])
    }

    @Test(arguments: [true, false])
    func editedFilesStayQuiet(registered: Bool) async throws {
        if registered {
            _ = try setup.install()
        } else {
            try FileManager.default.createDirectory(
                at: skillURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        let edit = Data("local edit".utf8)
        try edit.write(to: skillURL)

        let offer = AgentSetupOffer(defaults: defaults)
        var startups: [AgentCodeSetup.Startup] = []
        offer.started(.codex) { startups.append($0) }
        await drainSetupQueue()

        #expect(startups.isEmpty)
        #expect(try Data(contentsOf: skillURL) == edit)
    }

    @Test func untouchedOlderFilesUpdateAndShowConfirmation() async throws {
        _ = try setup.install()
        try Data("older".utf8).write(to: skillURL)
        #expect(try setup.state() == .outdated)

        let offer = AgentSetupOffer(defaults: defaults)
        let presenter = ToastPresenter(host: host, topInset: 0, trailingInset: 0)
        let toasts = AgentSetupToasts(toasts: { presenter }, offer: { offer })
        offer.started(.codex) { toasts.showStartup($0, for: .codex) }
        await drainSetupQueue()

        #expect(try setup.state() == .current)
        let titles = labels(in: host)
        #expect(titles.contains("Updated zen for Codex"))
        #expect(!titles.contains("Update zen for Codex?"))
    }

    @Test func confirmationFitsTheToast() throws {
        let message = try #require(AgentSetupToasts.setUpToast(for: .codex).message)
        for line in message.split(separator: "\n") {
            let width = (String(line) as NSString).size(withAttributes: [.font: ToastView.messageFont]).width
            #expect(width <= ToastView.messageMaxWidth)
        }
    }

    private func labels(in view: NSView) -> [String] {
        view.subviews.flatMap { child in
            if let label = child as? NSTextField { return [label.stringValue] }
            return labels(in: child)
        }
    }
}
