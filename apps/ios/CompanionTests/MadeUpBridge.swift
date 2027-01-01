import CryptoKit
import Foundation
import Synchronization

@testable import Companion

/// A stand-in that proves itself as the bridge does, until another program takes its port. It sends the bridge's `nosniff`
/// too, without which iOS holds a short answer back to guess its type.
final class MadeUpBridge: Sendable {
    typealias Stranger = @Sendable (StandIn.Request) -> StandIn.Response

    static let token = "a-token-nobody-else-holds"

    private final class Way: Sendable {
        let run = Mutex(MadeUpBridge.random())
        let stranger = Mutex<Stranger?>(nil)
    }

    private let way: Way
    let program: StandIn

    /// Answers what it lets in with `answer`.
    init(_ answer: @escaping @Sendable (StandIn.Request) async -> StandIn.Response = { _ in .init() }) async throws {
        let way = Way()
        self.way = way
        program = try await StandIn { request in
            if let stranger = way.stranger.withLock({ $0 }) { return stranger(request) }
            let run = way.run.withLock { $0 }
            let host = request.headers["host"] ?? ""
            let isLetIn = request.headers["authorization"] == "Bearer \(Self.keyed("pass", run, host))"
            var response = isLetIn ? await answer(request) : .init(status: 401)
            response.headers["x-content-type-options"] = "nosniff"
            response.headers["zenterm-run"] = run
            response.headers["zenterm-proof"] = Self.keyed(
                "proof", run, host, request.headers["zenterm-challenge"] ?? "")
            return response
        }
    }

    var bridge: Bridge { Self.bridge(at: program.port) }

    func startAgain() {
        way.run.withLock { $0 = Self.random() }
        program.hangUp()
    }

    func loseThePort(to stranger: @escaping Stranger) {
        way.stranger.withLock { $0 = stranger }
        program.hangUp()
    }

    static func bridge(at port: UInt16) -> Bridge {
        Bridge(code: #"{"address":"http://localhost:\#(port)","token":"\#(token)"}"#)!
    }

    private static func random() -> String {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }.base64EncodedString()
    }

    private static func keyed(_ parts: String...) -> String {
        let words = Data(parts.joined(separator: "\n").utf8)
        return Data(HMAC<SHA256>.authenticationCode(for: words, using: SymmetricKey(data: Data(token.utf8))))
            .base64EncodedString()
    }
}
