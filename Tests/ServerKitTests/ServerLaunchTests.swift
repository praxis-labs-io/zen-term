import XCTest

@testable import ServerKit

final class ServerLaunchTests: XCTestCase {
    func test_aServerThatEndsBeforeHelloFailsWithWhatItPrinted() async {
        let connection = ServerConnection(endpoint: ServerEndpoint(executable: URL(fileURLWithPath: "/bin/sh")))
        defer { connection.close() }
        do {
            try await connection.connect()
            XCTFail("connected to a program that is not a server")
        } catch ServerError.launchFailed(let detail) {
            XCTAssertTrue(detail.contains("connect"), detail)
        } catch {
            XCTFail("\(error)")
        }
    }

    func test_closingWhileConnectingEndsTheConnectWithClosed() async {
        let script = FileManager.default.temporaryDirectory.appendingPathComponent("zs-silent-\(UUID().uuidString)")
        FileManager.default.createFile(atPath: script.path, contents: Data("#!/bin/sh\nexec sleep 60\n".utf8))
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        defer { try? FileManager.default.removeItem(at: script) }
        let connection = ServerConnection(endpoint: ServerEndpoint(executable: script))
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { connection.close() }
        let started = Date()
        do {
            try await connection.connect()
            XCTFail("connected to a program that never says hello")
        } catch {
            XCTAssertEqual(error as? ServerError, .closed)
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 5, "close waited out the hello deadline")
    }
}
