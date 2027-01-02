import CryptoKit
import Foundation
import Synchronization

/// The app's only way to the network. It never sends the token, and hands on no answer until the bridge has shown that it
/// holds the same one. A `pass` made from the token stands in for it, and is good for one run of the bridge.
struct BridgeLine: Sendable {
    let bridge: Bridge

    private static let runs = Mutex<[Bridge: String]>([:])

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await proven(request) { try await URLSession.shared.data(for: $0) }
    }

    func bytes(for request: URLRequest) async throws -> (URLSession.AsyncBytes, HTTPURLResponse) {
        try await proven(request) { try await URLSession.shared.bytes(for: $0) }
    }

    /// Asks once more when the bridge has started again since the last answer, and so refused the pass without acting.
    private func proven<Body>(
        _ request: URLRequest, by load: (URLRequest) async throws -> (Body, URLResponse)
    ) async throws -> (Body, HTTPURLResponse) {
        let first = try await ask(request, by: load)
        return first.1.statusCode == 401 ? try await ask(request, by: load) : first
    }

    private func ask<Body>(
        _ request: URLRequest, by load: (URLRequest) async throws -> (Body, URLResponse)
    ) async throws -> (Body, HTTPURLResponse) {
        let challenge = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }.base64EncodedString()
        var request = request
        request.setValue(challenge, forHTTPHeaderField: "zenterm-challenge")
        if let run = Self.runs.withLock({ $0[bridge] }) {
            request.setValue("Bearer \(pass(for: run))", forHTTPHeaderField: "Authorization")
        }
        let (body, response) = try await load(request)
        guard let response = response as? HTTPURLResponse else { throw BridgeError.away }
        let run = try provenRun(in: response, for: challenge)
        Self.runs.withLock { $0[bridge] = run }
        return (body, response)
    }

    func pass(for run: String) -> String {
        Data(HMAC<SHA256>.authenticationCode(for: words("pass", run, host), using: key)).base64EncodedString()
    }

    /// Tailscale answers for a bridge that is down with a status of its own, which starts with a 5.
    func provenRun(in response: HTTPURLResponse, for challenge: String) throws -> String {
        guard let run = response.value(forHTTPHeaderField: "zenterm-run"),
            let proof = response.value(forHTTPHeaderField: "zenterm-proof")
        else { throw response.statusCode >= 500 ? BridgeError.away : BridgeError.unproven }
        guard let code = Data(base64Encoded: proof),
            HMAC<SHA256>.isValidAuthenticationCode(
                code, authenticating: words("proof", run, host, challenge), using: key)
        else { throw BridgeError.anotherBridge }
        return run
    }

    private var key: SymmetricKey { SymmetricKey(data: Data(bridge.token.utf8)) }

    private var host: String {
        let name = bridge.address.host() ?? ""
        return bridge.address.port.map { "\(name):\($0)" } ?? name
    }

    private func words(_ parts: String...) -> Data { Data(parts.joined(separator: "\n").utf8) }
}
