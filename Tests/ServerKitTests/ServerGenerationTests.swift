import XCTest

@testable import ServerKit

final class ServerGenerationTests: ServerTestCase {
    func test_aServerOfAnotherGenerationFailsWithTheGenerationError() async throws {
        let future = ServerConnection(endpoint: endpoint, generation: ServerConnection.generation + 1)
        defer { future.close() }
        do {
            try await future.connect()
            XCTFail("connected across protocol generations")
        } catch let error as ServerError {
            XCTAssertEqual(error, .unsupportedGeneration(app: ServerConnection.generation + 1, server: 1))
            XCTAssertEqual(
                error.localizedDescription, "zen-server speaks protocol generation 1, and this app speaks generation 2."
            )
        }
    }
}
