import Foundation
import Synchronization

// Blocking by design: callers own the hop off the main thread.
public nonisolated enum MachineCommand {
    public struct Invocation: Equatable, Sendable {
        public let machine: Machine
        public let argv: [String]
        public let folder: URL?
        public let timeout: TimeInterval

        public init(machine: Machine, argv: [String], folder: URL?, timeout: TimeInterval) {
            self.machine = machine
            self.argv = argv
            self.folder = folder
            self.timeout = timeout
        }
    }

    public typealias RemoteTransport = @Sendable (Invocation) async throws -> Subprocess.Output
    public typealias Runner = @Sendable (Invocation) -> Result<Subprocess.Output, Error>

    public struct NoServer: Error, LocalizedError, Equatable, Sendable {
        public let machine: String

        public init(machine: String) {
            self.machine = machine
        }

        public var errorDescription: String? { "ZenTerm Server is not running, so \(machine) cannot be reached." }
    }

    public struct Truncated: Error, LocalizedError, Equatable, Sendable {
        public let program: String

        public init(program: String) {
            self.program = program
        }

        public var errorDescription: String? {
            "\(program) wrote more than ZenTerm Server keeps, so its output was cut."
        }
    }

    private struct State {
        var remoteTransport: RemoteTransport?
        var remoteHomes: [String: URL] = [:]
        var runOverride: Runner?
        var homeOverride: URL?
    }

    private static let state = Mutex(State())
    private static let homeTimeout: TimeInterval = 30
    private static let fileCheckTimeout: TimeInterval = 30
    // Past the server's own deadline at the default `machine_timeout` (30 s to dial, 30 s plus the exec's to answer).
    private static let wedgedServerGuard: TimeInterval = 300

    #if DEBUG
        public static var runOverrideForTesting: Runner? {
            get { state.withLock { $0.runOverride } }
            set { state.withLock { $0.runOverride = newValue } }
        }

        public static var homeOverrideForTesting: URL? {
            get { state.withLock { $0.homeOverride } }
            set { state.withLock { $0.homeOverride = newValue } }
        }
    #endif

    public static func useRemoteTransport(_ transport: RemoteTransport?) {
        state.withLock {
            $0.remoteTransport = transport
            $0.remoteHomes = [:]
        }
    }

    public static func run(
        _ argv: [String], in folder: URL?, on machine: Machine, timeout: TimeInterval,
        gate: Subprocess.LaunchGate? = nil
    ) -> Result<Subprocess.Output, Error> {
        guard gate?.isClosed != true else { return .failure(Subprocess.Cancelled()) }
        let invocation = Invocation(machine: machine, argv: argv, folder: folder, timeout: timeout)
        #if DEBUG
            if let runOverride = runOverrideForTesting { return runOverride(invocation) }
        #endif
        switch machine {
        case .thisMac:
            return Subprocess.run(URL(fileURLWithPath: "/usr/bin/env"), argv, in: folder, timeout: timeout, gate: gate)
        case .remote(let name):
            guard let transport = state.withLock({ $0.remoteTransport }) else {
                return .failure(NoServer(machine: name))
            }
            return wait(for: invocation, through: transport)
        }
    }

    // The server runs a command with no folder in that machine's home; asked once per transport.
    public static func home(of machine: Machine) -> URL? {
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

    // Never blocks: nil until `home(of:)` has asked the machine.
    public static func knownHome(of name: String) -> URL? {
        state.withLock { $0.remoteHomes[name] }
    }

    // Nil when the check itself could not run, which a caller must not read as missing.
    public static func fileExists(_ path: URL, on machine: Machine) -> Bool? {
        guard machine != .thisMac else { return FileManager.default.fileExists(atPath: path.path) }
        guard
            case .success(let output) = run(["test", "-e", path.path], in: nil, on: machine, timeout: fileCheckTimeout)
        else { return nil }
        switch output.status {
        case 0: return true
        case 1: return false
        default: return nil
        }
    }

    // Callers run on their own dispatch queues, never main or the cooperative pool, which the transport's Task needs.
    private static func wait(for invocation: Invocation, through transport: @escaping RemoteTransport)
        -> Result<Subprocess.Output, Error>
    {
        let answer = Answer()
        // swiftlint:disable:next dispatch_semaphore - blocking by design: git callers are synchronous and run off-main
        let answered = DispatchSemaphore(value: 0)
        Task {
            let result: Result<Subprocess.Output, Error>
            do {
                result = .success(try await transport(invocation))
            } catch {
                result = .failure(error)
            }
            answer.result.withLock { $0 = result }
            answered.signal()
        }
        guard answered.wait(timeout: .now() + invocation.timeout + wedgedServerGuard) == .success else {
            return .failure(Subprocess.TimedOut())
        }
        return answer.result.withLock { $0 } ?? .failure(NoServer(machine: invocation.machine.name))
    }

    // A `Mutex` cannot be copied into the transport's Task, so the Task shares this reference to it.
    private final class Answer: Sendable {
        let result = Mutex<Result<Subprocess.Output, Error>?>(nil)
    }
}
