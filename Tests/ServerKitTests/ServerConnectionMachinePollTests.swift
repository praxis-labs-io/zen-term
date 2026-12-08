import Foundation
import ServerTestSupport
import Testing
import ZenTermTestSupport
import os

@testable import ServerKit

@MainActor
@Suite(.enabled(if: FileManager.default.isExecutableFile(atPath: TestServerRoot.executable.path)))
struct ServerConnectionMachinePollTests {
    @Test func aServerWhoseHelloLacksMachineEventsIsPolledForItsMachines() async throws {
        let root = try TestServerRoot()
        defer { root.end() }
        let connection = ServerConnection(
            endpoint: root.endpoint, generation: ServerConnection.generation, machinePollInterval: 0.01,
            ignoredFeatures: ["machine_events"])
        defer { connection.close() }
        let lists = OSAllocatedUnfairLock(initialState: 0)
        try await connection.connect()

        connection.watchTerminals(.init(onMachines: { _ in lists.withLock { $0 += 1 } }))

        await waitUntil("machine.list to answer twice past the snapshot", timeout: .seconds(5)) {
            lists.withLock { $0 } >= 3
        }
    }
}
