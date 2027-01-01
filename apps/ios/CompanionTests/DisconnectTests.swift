import Foundation
import Security
import Synchronization
import Testing

@testable import Companion

/// The keychain and the name Apple gave are the app's own, so these run one after the other and leave none behind.
@MainActor @Suite(.serialized) final class DisconnectTests {
    private let device = Data(repeating: 0x0a, count: 32)
    private let name = String(repeating: "0a", count: 32)

    deinit {
        KeptBridge.write(nil)
        UserDefaults.standard.removeObject(forKey: "nameAtApple")
    }

    @Test func aPhonePairedBeforeTheBridgeProvedItselfIsStillPaired() throws {
        KeptBridge.write(nil)
        let kept: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: "bridge", kSecAttrAccount: "companion",
            kSecValueData: Data(#"{"address":"https:\/\/mac.example.ts.net","token":"secret"}"#.utf8),
            kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        #expect(SecItemAdd(kept as CFDictionary, nil) == errSecSuccess)
        let bridge = try #require(KeptBridge.read())
        #expect(bridge == Bridge(code: #"{"address":"https://mac.example.ts.net","token":"secret"}"#))
    }

    @Test func aPhoneThatScansANewCodeEndsItsAlertsBeforeItsCodeGoesAndGetsThemAgainFromTheSameBridge() async throws {
        let hadCode = Mutex<Bool?>(nil)
        let made = try await MadeUpBridge { request in
            if request.method == "DELETE" { hadCode.withLock { $0 = KeptBridge.read() != nil } }
            return .init(
                body: Data(
                    "\(#"{"app":false,"serverConnected":true,"theme":"","rows":[],"waiting":[],"places":[]}"#)\n".utf8))
        }
        KeptBridge.write(made.bridge)
        let companion = Companion()
        let alerts = Alerts()
        await alerts.check(made.bridge)
        await alerts.named(device)
        companion.disconnect(from: alerts)
        #expect(companion.bridge == nil)
        companion.connect(with: try code(of: made.bridge))
        let following = Task { await companion.follow() }
        try await until { companion.list != nil }
        #expect(hadCode.withLock { $0 } == true)
        await alerts.check(made.bridge)
        await alerts.named(device)
        following.cancel()
        let told = made.program.heard.filter { $0.path == "/api/alerts" && $0.method != "GET" }
            .filter { $0.headers["authorization"] != nil }
        #expect(told.map(\.method) == ["POST", "DELETE", "POST"])
        #expect(told.allSatisfy { $0.text == #"{"device":"\#(name)"}"# })
    }

    @Test func theCodeGoesWhenTheMacIsAway() async throws {
        let program = try await StandIn { _ in .init(hangsUp: true) }
        KeptBridge.write(MadeUpBridge.bridge(at: program.port))
        let companion = Companion()
        let alerts = Alerts()
        await alerts.named(device)
        companion.disconnect(from: alerts)
        try await until { KeptBridge.read() == nil }
        #expect(program.heard.map(\.method) == ["DELETE"])
    }

    private func code(of bridge: Bridge) throws -> String {
        String(decoding: try JSONEncoder().encode(bridge), as: UTF8.self)
    }
}
