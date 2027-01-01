import Foundation
import Security
import Synchronization
import Testing
import UIKit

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

    @Test func aPhoneThatScansANewCodeEndsItsAlertsAndGetsThemAgainFromTheSameBridge() async throws {
        let made = try await MadeUpBridge { _ in
            .init(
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
        await alerts.check(made.bridge)
        await alerts.named(device)
        following.cancel()
        let told = made.program.heard.filter { $0.path == "/api/alerts" && $0.method != "GET" }
            .filter { $0.headers["authorization"] != nil }
        #expect(told.map(\.method) == ["POST", "DELETE", "POST"])
        #expect(told.allSatisfy { $0.text == #"{"device":"\#(name)"}"# })
    }

    @Test func anAppClosedRightAfterTheTapOpensWithoutItsOldMac() async throws {
        let (answers, mac) = AsyncStream<Void>.makeStream()
        let program = try await StandIn { _ in
            for await _ in answers { break }
            return .init(hangsUp: true)
        }
        KeptBridge.write(MadeUpBridge.bridge(at: program.port))
        let companion = Companion()
        let alerts = Alerts()
        await alerts.named(device)
        companion.disconnect(from: alerts)
        #expect(Companion().bridge == nil)
        try await until { !program.heard.isEmpty }
        #expect(program.heard.map(\.method) == ["DELETE"])
        mac.finish()
    }

    @Test func whatAlertsSayStaysWhileTheMacDoesNotAnswer() async throws {
        let isAway = Mutex(false)
        let made = try await MadeUpBridge { _ in
            .init(body: Data(#"{"app":true}"#.utf8), hangsUp: isAway.withLock { $0 })
        }
        let alerts = Alerts()
        await alerts.check(made.bridge)
        let (isOffered, isHidden) = (alerts.isOffered, alerts.isHidden)
        #expect(isOffered || isHidden, "Delete the app first. Its alerts are on, so it has nothing to say")
        isAway.withLock { $0 = true }
        await alerts.check(made.bridge)
        #expect((alerts.isOffered, alerts.isHidden) == (isOffered, isHidden))
    }

    @Test func aMessageToAMacThatWasLetGoComesBackInItsNews() async throws {
        let made = try await MadeUpBridge()
        let companion = Companion()
        companion.connect(with: try code(of: made.bridge))
        let terminal = companion.terminal("t1")
        terminal.draft.text = "Use blue"
        let image = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { _ in }
        terminal.draft.pictures = [try #require(await Picture(from: image.pngData() ?? Data()))]
        companion.disconnect(from: Alerts())
        companion.cameBack(to: terminal, named: "Docs", because: "No answer came back.")
        #expect(
            companion.returned == [
                .init(address: nil, name: "Docs", why: "No answer came back.\n\nUse blue\n\nIt had a picture.")
            ])
    }

    private func code(of bridge: Bridge) throws -> String {
        String(decoding: try JSONEncoder().encode(bridge), as: UTF8.self)
    }
}
