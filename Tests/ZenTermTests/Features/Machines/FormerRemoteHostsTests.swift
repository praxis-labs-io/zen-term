import Foundation
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
struct FormerRemoteHostsTests {
    @Test func readsEachAliasOnce_inOrder_droppingTheShownName() {
        let config = """
            font-size = 14
            ssh-host = devbox
            ssh-host = prod: Production  # the live box
            ssh-host = deploy@fe80::1: Router
            ssh-host = devbox: Later
            # ssh-host = commented
            ssh-host-off = devbox2
            """

        #expect(FormerRemoteHosts.aliases(inConfig: config) == ["devbox", "prod", "deploy@fe80::1"])
    }

    @Test func dropsALineThatWouldReadAsAnSSHOptionOrHasNoAlias() {
        let config = "ssh-host = -oProxyCommand=x\nssh-host = devbox Build box\nssh-host = : Name\nssh-host =\n"

        #expect(FormerRemoteHosts.aliases(inConfig: config) == [])
    }

    @Test func readsTheConfigFileAtTheRootItIsGiven() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zt-former-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try "ssh-host = devbox\n".write(to: dir.appendingPathComponent("config"), atomically: true, encoding: .utf8)

        #expect(FormerRemoteHosts.aliases(configRoot: dir) == ["devbox"])
        #expect(FormerRemoteHosts.aliases(configRoot: dir.appendingPathComponent("missing")) == [])
    }
}
