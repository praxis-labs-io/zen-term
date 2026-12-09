import Foundation
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct MachineTargetsTests {
    @Test func oldRemoteHostsComeFirst_thenConfigHosts_onceEach_withoutAddedTargets() {
        let suggested = MachineTargets.suggestions(
            remoteHosts: ["devbox", "me@air"], configHosts: ["work", "devbox", "box"], added: ["box"])

        #expect(suggested == ["devbox", "me@air", "work"])
    }

    @Test func anAddedTargetWithAPort_isNotSuggestedAgain() {
        let suggested = MachineTargets.suggestions(
            remoteHosts: ["me@box:2222"], configHosts: ["work"], added: ["ssh://me@box:2222"])

        #expect(suggested == ["work"])
    }

    @Test func loading_readsTheHostsOfTheConfigItIsGiven() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zt-targets-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let config = dir.appendingPathComponent("config")
        try "Host work\nHost *\n".write(to: config, atomically: true, encoding: .utf8)

        let suggested = await MachineTargets.load(remoteHosts: ["devbox"], added: [], config: config)

        #expect(suggested == ["devbox", "work"])
    }
}
