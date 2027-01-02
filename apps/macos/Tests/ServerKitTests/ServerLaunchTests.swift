import XCTest
import ZenTermTestSupport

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

    // A server that never says hello, and a file it writes a line to each time a connect launches it.
    private func silentServer() -> (executable: URL, launches: URL) {
        let script = FileManager.default.temporaryDirectory.appendingPathComponent("zs-silent-\(UUID().uuidString)")
        let launches = script.appendingPathExtension("launches")
        FileManager.default.createFile(
            atPath: script.path, contents: Data("#!/bin/sh\necho launched >> '\(launches.path)'\nexec sleep 60\n".utf8))
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: script)
            try? FileManager.default.removeItem(at: launches)
        }
        return (script, launches)
    }

    private func closeOnceLaunched(_ connection: ServerConnection, _ launches: URL) async {
        await waitUntil("the connect to launch the server", timeout: .seconds(10)) {
            FileManager.default.fileExists(atPath: launches.path)
        }
        connection.close()
    }

    func test_closingWhileTwoConnectsAreOpeningEndsBothWithClosed() async {
        let server = silentServer()
        let connection = ServerConnection(endpoint: ServerEndpoint(executable: server.executable))
        let started = Date()
        async let first: Error? = {
            do {
                try await connection.connect()
                return nil
            } catch { return error }
        }()
        async let second: Error? = {
            do {
                try await connection.connect()
                return nil
            } catch { return error }
        }()
        await closeOnceLaunched(connection, server.launches)
        let errors = await [first, second]
        XCTAssertEqual(errors.map { $0 as? ServerError }, [.closed, .closed])
        XCTAssertLessThan(Date().timeIntervalSince(started), 5, "close left an open waiting out the hello deadline")
    }

    func test_closingWhileConnectingEndsTheConnectWithClosed() async {
        let server = silentServer()
        let connection = ServerConnection(endpoint: ServerEndpoint(executable: server.executable))
        let started = Date()
        async let connected: Error? = {
            do {
                try await connection.connect()
                return nil
            } catch { return error }
        }()
        await closeOnceLaunched(connection, server.launches)
        let error = await connected
        XCTAssertNotNil(error, "connected to a program that never says hello")
        XCTAssertEqual(error as? ServerError, .closed)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5, "close waited out the hello deadline")
    }
}
