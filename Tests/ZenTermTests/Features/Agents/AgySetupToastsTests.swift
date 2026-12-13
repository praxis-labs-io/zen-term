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
        let copies = ["skill", "script", "hooks", "digests", "manifest"].map { Data($0.utf8) }
        let files = BundledAgentFiles(copies, shippedDigests: [BundledAgentFiles.digest(of: copies[0])])
        let environment = ["HOME": root.path]
        let defaults = try #require(UserDefaults(suiteName: suite))
        AgentCodeSetup.testEnvironments[.agy] = environment
        AgentCodeSetup.testFiles[.agy] = files
        let offer = AgentSetupOffer(defaults: defaults)
        var startups: [AgentCodeSetup.Startup] = []
        offer.identified("antigravity") { _, startup in startups.append(startup) }
        await drainSetupQueue()
        #expect(startups == [.notInstalled])
        offer.identified("agy") { _, startup in startups.append(startup) }
        await drainSetupQueue()
        #expect(startups == [.notInstalled])

        _ = try AgentSetup(.agy, files: files, environment: environment).install()
        let replacement = BundledAgentFiles(
            [Data("new skill".utf8)] + files.contents.dropFirst(), shippedDigests: files.shippedDigests)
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
