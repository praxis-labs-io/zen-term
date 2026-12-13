import AppKit
import Testing
import ZenTermTestSupport

@testable import AgentSetup
@testable import ZenTerm

@Suite(.leakChecked, .serialized)
@MainActor
final class AgySetupToastsTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("agy-startup-\(UUID())")
    private let suite = UUID().uuidString

    isolated deinit {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
        AgentCodeSetup.testEnvironments[.agy] = nil
        AgentCodeSetup.testFiles[.agy] = nil
    }

    private func drainSetupQueue() async {
        await withCheckedContinuation { continuation in
            AgentCodeSetup.refresh(.agy) { _ in continuation.resume() }
        }
    }

    @Test func antigravityOffersOnceAndUpdatesAnOlderPluginOnNextLaunch() async throws {
        let copies = ["digests", "skill", "script", "hooks", "manifest"].map { Data($0.utf8) }
        let files = BundledAgentFiles(copies)
        let environment = ["HOME": root.path]
        let defaults = try #require(UserDefaults(suiteName: suite))
        AgentCodeSetup.testEnvironments[.agy] = environment
        AgentCodeSetup.testFiles[.agy] = files
        let offer = AgentSetupOffer(defaults: defaults)
        var startups: [AgentCodeSetup.Startup] = []
        let launcher = PaneSurfaceLauncher(terminalServer: nil, reattachments: nil)
        let remote = RecordingSurface()
        let customHome = RecordingSurface()
        launcher.startDirect(remote, .init(machine: "air"))
        launcher.startDirect(customHome, .init(environment: ["HOME": root.path]))
        for surface in [remote, customHome] {
            offer.identified("antigravity", profile: launcher.agentSetupProfile(for: surface)) { _, startup in
                startups.append(startup)
            }
        }
        await drainSetupQueue()
        #expect(startups.isEmpty)

        let customCodex = RecordingSurface()
        launcher.startDirect(customCodex, .init(environment: ["CODEX_HOME": root.path]))
        offer.identified("antigravity", profile: launcher.agentSetupProfile(for: customCodex)) { _, startup in
            startups.append(startup)
        }
        await drainSetupQueue()
        #expect(startups == [.notInstalled])
        offer.identified("agy") { _, startup in startups.append(startup) }
        await drainSetupQueue()
        #expect(startups == [.notInstalled])

        _ = try AgentSetup(.agy, files: files, environment: environment).install()
        let replacement = BundledAgentFiles([Data("new digests".utf8), Data("new skill".utf8)] + copies.dropFirst(2))
        AgentCodeSetup.testFiles[.agy] = replacement
        let nextLaunch = AgentSetupOffer(defaults: defaults)
        nextLaunch.identified("agy") { _, startup in startups.append(startup) }
        await drainSetupQueue()
        #expect(startups == [.notInstalled, .updated])
        #expect(try AgentSetup(.agy, files: replacement, environment: environment).state() == .current)
    }

    @Test func antigravityToastCopyFitsTheMessageColumn() throws {
        let contents = [
            AgentSetupToasts.setupPrompt(for: .agy, in: ManagedAgent.agy.defaultConfigFolder).content,
            AgentSetupToasts.setUpToast(for: .agy),
            AgentSetupToasts.updatedToast(for: .agy),
        ]
        for content in contents {
            let message = try #require(content.message)
            for line in message.split(separator: "\n") {
                let width = (String(line) as NSString).size(withAttributes: [.font: ToastView.messageFont]).width
                #expect(width <= ToastView.messageMaxWidth, "\(line)")
            }
        }
    }
}
