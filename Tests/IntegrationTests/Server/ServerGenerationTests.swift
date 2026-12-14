import ServerTestSupport
import Testing

@testable import ServerKit

@MainActor
@Suite(.leakChecked, .serialized, ServerSuite.serverBuilt, .testServer)
final class ServerGenerationTests: ServerSuite {
    @Test func aServerOfAnotherGenerationFailsWithTheGenerationError() async throws {
        let future = ServerConnection(endpoint: root.endpoint, generation: ServerConnection.generation + 1)
        defer { future.close() }
        do {
            try await future.connect()
            Issue.record("connected across protocol generations")
        } catch let error as ServerError {
            #expect(error == .unsupportedGeneration(app: ServerConnection.generation + 1, server: 1))
            #expect(
                error.localizedDescription
                    == "zen-server speaks protocol generation 1, and this app speaks generation 2.")
        }
    }
}
