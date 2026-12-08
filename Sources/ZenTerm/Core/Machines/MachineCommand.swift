import Foundation
import TerminalKit
import os

// Blocking by design: callers own the hop off the main thread.
nonisolated enum MachineCommand {
    struct Invocation: Equatable, Sendable {
        let machine: Machine
        let argv: [String]
        let folder: URL?
        let timeout: TimeInterval
    }

    typealias RemoteTransport = @Sendable (Invocation) async throws -> Subprocess.Output
    typealias Runner = @Sendable (Invocation) -> Result<Subprocess.Output, Error>

    struct NoServer: Error, LocalizedError, Equatable {
        let machine: String

        var errorDescription: String? { "ZenTerm Server is not running, so \(machine) cannot be reached." }
    }

    private struct State {
        var remoteTransport: RemoteTransport?
        var remoteHomes: [String: URL] = [:]
        var runOverride: Runner?
        var homeOverride: URL?
    }

    private static let state = OSAllocatedUnfairLock(initialState: State())
    private static let homeTimeout: TimeInterval = 30

    #if DEBUG
        static var runOverrideForTesting: Runner? {
            get { state.withLock { $0.runOverride } }
            set { state.withLock { $0.runOverride = newValue } }
        }

        static var homeOverrideForTesting: URL? {
            get { state.withLock { $0.homeOverride } }
            set { state.withLock { $0.homeOverride = newValue } }
        }
    #endif

    static func useRemoteTransport(_ transport: RemoteTransport?) {
        state.withLock {
            $0.remoteTransport = transport
            $0.remoteHomes = [:]
        }
    }

    static func remoteTransport(through server: TerminalServer) -> RemoteTransport {
        { invocation in
            guard case .remote(let name) = invocation.machine else { throw NoServer(machine: "this Mac") }
            let result = try await server.exec(
                invocation.argv, in: invocation.folder?.path, on: name, timeout: invocation.timeout)
            guard !result.timedOut else { throw Subprocess.TimedOut() }
            return Subprocess.Output(
                status: result.code ?? -1,
                stdout: String(decoding: result.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines),
                stderr: String(decoding: result.stderr, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    static func run(_ argv: [String], in folder: URL?, on machine: Machine, timeout: TimeInterval)
        -> Result<Subprocess.Output, Error>
    {
        let invocation = Invocation(machine: machine, argv: argv, folder: folder, timeout: timeout)
        #if DEBUG
            if let runOverride = runOverrideForTesting { return runOverride(invocation) }
        #endif
        switch machine {
        case .thisMac:
            return Subprocess.run(URL(fileURLWithPath: "/usr/bin/env"), argv, in: folder, timeout: timeout)
        case .remote(let name):
            guard let transport = state.withLock({ $0.remoteTransport }) else {
                return .failure(NoServer(machine: name))
            }
            return wait(for: invocation, through: transport)
        }
    }

    // The server runs a command with no folder in that machine's home; asked once per transport.
    static func home(of machine: Machine) -> URL? {
        guard case .remote(let name) = machine else {
            #if DEBUG
                if let homeOverride = homeOverrideForTesting { return homeOverride }
            #endif
            return FileManager.default.homeDirectoryForCurrentUser
        }
        if let known = state.withLock({ $0.remoteHomes[name] }) { return known }
        guard case .success(let output) = run(["pwd"], in: nil, on: machine, timeout: homeTimeout),
            output.status == 0, output.stdout.hasPrefix("/")
        else { return nil }
        let home = URL(fileURLWithPath: output.stdout, isDirectory: true)
        state.withLock { $0.remoteHomes[name] = home }
        return home
    }

    // Callers run on their own queues, never the cooperative pool, so blocking one for the server's answer is safe.
    private static func wait(for invocation: Invocation, through transport: @escaping RemoteTransport)
        -> Result<Subprocess.Output, Error>
    {
        let answer = OSAllocatedUnfairLock<Result<Subprocess.Output, Error>?>(initialState: nil)
        // swiftlint:disable:next dispatch_semaphore - blocking by design: git callers are synchronous and run off-main
        let answered = DispatchSemaphore(value: 0)
        Task {
            let result: Result<Subprocess.Output, Error>
            do {
                result = .success(try await transport(invocation))
            } catch {
                result = .failure(error)
            }
            answer.withLock { $0 = result }
            answered.signal()
        }
        answered.wait()
        return answer.withLock { $0 } ?? .failure(NoServer(machine: "\(invocation.machine)"))
    }
}
