import Foundation
import Testing

@testable import Companion

/// The route each call of `Bridge` asks. `everyRouteIsHere` holds this list to the source.
private let routes: [(path: String, ask: @Sendable (Bridge) async throws -> Void)] = [
    ("api/home", { for try await _ in $0.lists() {} }),
    ("theme.json", { _ = try await $0.theme() }),
    ("api/read", { _ = try await $0.read("t1", seen: nil, fit: nil) }),
    ("api/act", { _ = try await $0.act(TerminalAction(terminal: "t1", action: "message", text: "Go on")) }),
    ("api/pictures", { _ = try await $0.send(#require(await Picture(from: picture))) }),
    ("api/picture", { _ = try await $0.picture(0, of: "m", in: "t1") }),
    ("api/alerts", { _ = try await $0.sendsAppAlerts() }),
    ("api/alerts", { try await $0.allowAlerts(on: "0a") }),
    ("api/alerts", { try await $0.endAlerts(on: "0a") }),
]

private let picture = Data(
    base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!
private let list = #"{"serverConnected":true,"theme":"dark","rows":[],"waiting":[],"places":[]}"#

@Suite struct BridgeTests {
    enum Stranger: CaseIterable {
        case refuses
        case agrees
        case copiesAnOldProof

        func answer(_ request: StandIn.Request) -> StandIn.Response {
            switch self {
            case .refuses: .init(status: 401, body: Data(#"{"message":"Not allowed"}"#.utf8))
            case .agrees: .init(body: Data(#"{"app":true,"name":"picture","said":"Sent.","isBrief":true}"#.utf8))
            case .copiesAnOldProof:
                .init(headers: [
                    "zenterm-run": "cnVucnVucnVucnVucnVucnVucnVucnVucnVucnVucnU=",
                    "zenterm-proof": "W5rHzE0kPvSlvhCCOCrrh/Zd7/u7ld2MSJqvoBwyQ2g=",
                ])
            }
        }
    }

    @Test(arguments: Stranger.allCases)
    func anotherProgramGetsNoTokenAndIsNotBelieved(_ stranger: Stranger) async throws {
        let program = try await StandIn(stranger.answer)
        let bridge = MadeUpBridge.bridge(at: program.port)
        for (path, ask) in routes {
            await #expect(throws: stranger == .copiesAnOldProof ? BridgeError.anotherBridge : .unproven, "\(path)") {
                try await ask(bridge)
            }
        }
        #expect(program.heard.map(\.path) == routes.map { "/\($0.path)" }, "It is asked once, and never again")
        for request in program.heard {
            #expect(request.headers["authorization"] == nil)
            #expect(!"\(request)".contains(MadeUpBridge.token))
        }
    }

    @Test(arguments: Stranger.allCases)
    func aProgramThatTakesThePortLaterGetsNoTokenAndIsNotBelieved(_ stranger: Stranger) async throws {
        let made = try await MadeUpBridge { _ in .init(body: Data(#"{"said":"Sent."}"#.utf8)) }
        let message = TerminalAction(terminal: "t1", action: "message", text: "Go on")
        #expect(try await made.bridge.act(message).said == "Sent.")
        made.loseThePort(to: stranger.answer)
        for (path, ask) in routes {
            await #expect(throws: BridgeError.self, "\(path)") { try await ask(made.bridge) }
        }
        #expect(!"\(made.program.heard)".contains(MadeUpBridge.token))
        made.startAgain()
        let passes = Set(made.program.heard.compactMap { $0.headers["authorization"] })
        #expect(passes.count == 1, "The pass of the run that ended is all it got")
    }

    @Test func everyRouteIsHere() throws {
        let folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../Companion")
        let sources = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        let online = try sources.filter { file in
            let text = try String(contentsOf: file, encoding: .utf8)
            return ["URLSession", "NWConnection", "AsyncImage", "contentsOf:"].contains { text.contains($0) }
        }
        #expect(online.map(\.lastPathComponent) == ["BridgeLine.swift"], "Only this one reaches the network")
        let text = try String(contentsOf: folder.appending(path: "Bridge.swift"), encoding: .utf8)
        let asked = text.matches(of: /(?:request|post)\("([^"]+)"/).map { String($0.output.1) }
        #expect(asked.sorted() == routes.map(\.path).sorted())
    }

    /// `access.test.mjs` holds the same four values, so the app and the bridge cannot come to work them out differently.
    @Test func thePassAndTheProofAreWhatTheBridgeWorksOut() throws {
        let code = #"{"address":"https://mac.example.ts.net","token":"secret"}"#
        let line = BridgeLine(bridge: try #require(Bridge(code: code)))
        let run = "cnVucnVucnVucnVucnVucnVucnVucnVucnVucnVucnU="
        let headers = ["zenterm-run": run, "zenterm-proof": "h5/6yRxRoLqOc5HzMyHD5z91NQkEJf1ZO5u+xlWRLjc="]
        let answer = try #require(
            HTTPURLResponse(url: line.bridge.address, statusCode: 401, httpVersion: nil, headerFields: headers))
        #expect(line.pass(for: run) == "rpMpra1IaCAh7ItGoZ4iU5d82BnHs+SQECj0EnQ80y8=")
        #expect(try line.provenRun(in: answer, for: "Y2hhbGxlbmdlY2hhbGxlbmdlY2hhbGxlbmdlY2hhbGw=") == run)
        #expect(throws: BridgeError.anotherBridge) { try line.provenRun(in: answer, for: "another challenge") }
    }

    @Test func aBridgeThatStartsAgainUnderAnOpenListIsFollowedAgain() async throws {
        let made = try await MadeUpBridge { _ in .init(body: Data("\(list)\n".utf8), staysOpen: true) }
        var lists = made.bridge.lists().makeAsyncIterator()
        #expect(try await lists.next()?.serverConnected == true)
        made.startAgain()
        #expect((try? await lists.next()) == nil)
        lists = made.bridge.lists().makeAsyncIterator()
        #expect(try await lists.next()?.serverConnected == true)
        #expect(!"\(made.program.heard)".contains(MadeUpBridge.token))
    }

    @Test func aMacWithNothingOnThePortIsAwayAndNotAnotherProgram() async throws {
        let tailscale = try await StandIn { _ in .init(status: 502, body: Data()) }
        await #expect(throws: BridgeError.away) {
            _ = try await MadeUpBridge.bridge(at: tailscale.port).sendsAppAlerts()
        }
    }

    @Test(arguments: ["\u{2028}", "\u{2029}", "\u{85}"])
    func aListComesWholeWhateverBreaksAnAgentPutsInIt(_ lineBreak: String) async throws {
        let text = list.replacingOccurrences(of: "dark", with: "one\(lineBreak)two")
        let made = try await MadeUpBridge { _ in .init(body: Data("\n\(text)\n\n\(text)\n".utf8)) }
        var themes: [String] = []
        for try await list in made.bridge.lists() { themes.append(list.theme) }
        #expect(themes == ["one\(lineBreak)two", "one\(lineBreak)two"])
    }
}
