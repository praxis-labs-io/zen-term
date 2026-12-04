import AppKit
import Darwin
import XCTest

@testable import ServerKit
@testable import TerminalKit

// What a pane in a server terminal costs, each measured beside a direct pane in the same run so load on the Mac lands
// on both. Opt-in through bin/measure-server-budgets: the rounds take minutes and their numbers swing with that load.
final class ServerTerminalBudgetTests: ServedSurfaceTestCase {
    private static let throughputRatio = 1.5
    private static let echoAddedMedian = 0.002
    private static let echoAddedP95 = 0.005
    private static let attachRatio = 2.0
    private static let attachMedian = 0.3
    private static let replayRatio = 1.25
    private static let idleBytesPerTerminal = 4.0 * 1024 * 1024
    private static let fullScrollbackRatio = 1.25

    private static let fixtureBytes = 32 << 20
    private static let fixtureLine =
        " the quick brown fox \u{1b}[1;31mjumps\u{1b}[0m over the lazy dog \u{1b}[32m0123456789\u{1b}[0m\n"
    private static let fixtureMarker = Data("the quick brown fox".utf8)
    private static let lineBytes = 7 + fixtureLine.utf8.count
    private static let keyCodes: [Character: UInt16] = ["a": 0, "s": 1, "d": 2, "f": 3, "j": 38, "k": 40, "l": 37]
    private static let echoColumns = 40

    override func setUp() async throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["ZENTERM_BUDGETS"] == "1",
            "server terminal budgets run through bin/measure-server-budgets")
        try await super.setUp()
    }

    @MainActor
    func test_throughputOfALargeCat() async throws {
        let fixture = try writeFixture()
        let server = makeServer()
        let script = "printf 'READY\\n'; read go; cat '\(fixture.path)'; printf 'DONE\\n'; exec sleep 600"
        var direct: [Double] = []
        var served: [Double] = []
        for _ in 0..<5 {
            direct.append(try await catTime(directSurface(script)))
            served.append(try await catTime(try await servedSurface(script, on: server)))
        }

        let ratio = median(served) / median(direct)
        report("throughput: 32 MiB cat, seconds", direct: direct, served: served)
        report("throughput: served median / direct median", ratio, budget: "<= \(Self.throughputRatio)")
        XCTAssertLessThanOrEqual(ratio, Self.throughputRatio, "throughput budget")
    }

    @MainActor
    func test_keystrokeEchoLatency() async throws {
        let server = makeServer()
        let script = "stty raw -echo; printf 'READY\\r\\n'; exec cat"
        var direct: [Double] = []
        var served: [Double] = []
        for _ in 0..<3 {
            direct += try await echoLatencies(directSurface(script), keys: 200)
            served += try await echoLatencies(try await servedSurface(script, on: server), keys: 200)
        }

        let addedMedian = median(served) - median(direct)
        let addedP95 = percentile(served, 0.95) - percentile(direct, 0.95)
        report("echo: keystroke to grid, seconds", direct: direct, served: served)
        report("echo: added median, seconds", addedMedian, budget: "<= \(Self.echoAddedMedian)")
        report("echo: added p95, seconds", addedP95, budget: "<= \(Self.echoAddedP95)")
        XCTAssertLessThanOrEqual(addedMedian, Self.echoAddedMedian, "echo median budget")
        XCTAssertLessThanOrEqual(addedP95, Self.echoAddedP95, "echo p95 budget")
    }

    @MainActor
    func test_attachTimeAndReplaySize_withAFullScrollback() async throws {
        let fixture = try writeFixture()
        var attach: [Double] = []
        var reference: [Double] = []
        var replayRatios: [Double] = []
        var replaySizes: [Double] = []
        var keptLines: [Double] = []
        for _ in 0..<5 {
            let (address, size) = try await filledTerminal(fixture)
            let replay = try await replayBytes(of: address, size: size)
            replaySizes.append(Double(replay.count))
            replayRatios.append(
                Double(replay.count) / Double(occurrences(of: Self.fixtureMarker, in: replay) * Self.lineBytes))
            keptLines.append(Double(try serverLines(of: address)))

            attach.append(try await attachTime(address))
            let replayFile = folder.appendingPathComponent("replay")
            try replay.write(to: replayFile)
            let script = "printf 'READY\\n'; read go; cat '\(replayFile.path)'; printf '\\nDONE\\n'; exec sleep 600"
            reference.append(try await catTime(directSurface(script)))
            _ = try await connection.kill(address)
        }

        let ratio = median(attach) / median(reference)
        report("attach: reattach to last line shown, seconds", direct: reference, served: attach)
        report("attach: lines the server keeps at 10 MiB", keptLines)
        report("attach: replay bytes", replaySizes)
        report("attach: served median / direct cat of the replay", ratio, budget: "<= \(Self.attachRatio)")
        report("attach: median, seconds", median(attach), budget: "<= \(Self.attachMedian)")
        report("replay: bytes / the lines' original bytes", replayRatios)
        report("replay: median ratio", median(replayRatios), budget: "<= \(Self.replayRatio)")
        XCTAssertLessThanOrEqual(ratio, Self.attachRatio, "attach ratio budget")
        XCTAssertLessThanOrEqual(median(attach), Self.attachMedian, "attach time budget")
        XCTAssertLessThanOrEqual(median(replayRatios), Self.replayRatio, "replay size budget")
    }

    @MainActor
    func test_serverMemoryPerTerminal_idleAndWithAFullScrollback() async throws {
        let fixture = try writeFixture()
        let pid = try XCTUnwrap(try hcJSON(["server", "status"])["pid"] as? Int)
        let count = 10
        var idle: [Double] = []
        var full: [Double] = []
        for _ in 0..<3 {
            let base = try footprint(pid_t(pid))
            var addresses: [String] = []
            for _ in 0..<count {
                addresses.append(try await run(["/bin/sh", "-c", "exec sleep 600"]).address)
            }
            try await Task.sleep(nanoseconds: 1_000_000_000)
            let idled = try footprint(pid_t(pid))
            var filling: [String] = []
            for _ in 0..<count {
                let script = "cat '\(fixture.path)'; printf 'FILLED\\n'; exec sleep 600"
                filling.append(try await run(["/bin/sh", "-c", script]).address)
            }
            for address in filling {
                let filled = await poll(every: 0.2, timeout: 120) {
                    ((try? self.hcJSON(["read", address]))?["text"] as? String)?.contains("FILLED") == true
                }
                XCTAssertNotNil(filled, "\(address) never finished its output")
            }
            try await Task.sleep(nanoseconds: 1_000_000_000)
            let filled = try footprint(pid_t(pid))
            idle.append((idled - base) / Double(count))
            full.append((filled - idled) / Double(count))
            for address in addresses + filling { _ = try? await connection.kill(address) }
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }

        let mib = 1024.0 * 1024
        let limit = Double(TerminalServer.scrollbackLimitBytes)
        report("memory: idle MiB per terminal", idle.map { $0 / mib })
        report("memory: full scrollback MiB per terminal", full.map { $0 / mib })
        report("memory: idle median, MiB", median(idle) / mib, budget: "<= \(Self.idleBytesPerTerminal / mib)")
        report(
            "memory: full median / scrollback limit", median(full) / limit, budget: "<= \(Self.fullScrollbackRatio)")
        XCTAssertLessThanOrEqual(median(idle), Self.idleBytesPerTerminal, "idle memory budget")
        XCTAssertLessThanOrEqual(median(full), Self.fullScrollbackRatio * limit, "full scrollback memory budget")
    }

    private func writeFixture() throws -> URL {
        var data = Data(capacity: Self.fixtureBytes + Self.lineBytes)
        var number = 0
        while data.count < Self.fixtureBytes {
            data.append(contentsOf: Array(String(format: "%07d", number).utf8))
            data.append(contentsOf: Array(Self.fixtureLine.utf8))
            number += 1
        }
        let url = folder.appendingPathComponent("fixture")
        try data.write(to: url)
        return url
    }

    @MainActor
    private func makeServer() -> TerminalServer {
        let server = TerminalServer(
            executable: endpoint.executable, session: endpoint.session, environment: endpoint.environment)
        self.server = server
        return server
    }

    @MainActor
    private func directSurface(_ script: String) -> GhosttySurface {
        let surface = mountedSurface(delegate: nil)
        surface.start(TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", script], workingDirectory: folder))
        return surface
    }

    @MainActor
    private func servedSurface(_ script: String, on server: TerminalServer) async throws -> GhosttySurface {
        let surface = mountedSurface(delegate: nil)
        server.start(
            surface, TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", script], workingDirectory: folder),
            labels: ["owner": tag])
        let served = await waitFor { surface.isStarted && server.address(of: surface) != nil }
        _ = try XCTUnwrap(served ? surface : nil, "the pane started directly, not in a server terminal")
        return surface
    }

    @MainActor
    private func dispose(_ surface: GhosttySurface) {
        surface.view.removeFromSuperview()
        surface.terminate()
        surfaces.removeAll { $0 === surface }
    }

    @MainActor
    private func readyGrid(_ surface: GhosttySurface) async throws -> TerminalGrid {
        let started = await waitFor { surface.grid != nil }
        let grid = try XCTUnwrap(started ? surface.grid : nil, "the surface never started")
        let ready = await awaitLine(grid) { $0 == "READY" }
        _ = try XCTUnwrap(ready, "the program never printed READY: \(screen(grid).suffix(5))")
        return grid
    }

    @MainActor
    private func catTime(_ surface: GhosttySurface) async throws -> Double {
        defer { dispose(surface) }
        let grid = try await readyGrid(surface)
        let start = ProcessInfo.processInfo.systemUptime
        surface.submit()
        let end = await poll(every: 0.002, timeout: 120) { self.lineAboveCursor(grid) == "DONE" }
        return try XCTUnwrap(end, "the cat never finished") - start
    }

    @MainActor
    private func echoLatencies(_ surface: GhosttySurface, keys: Int) async throws -> [Double] {
        defer { dispose(surface) }
        let grid = try await readyGrid(surface)
        surface.focus()
        let letters = Array(Self.keyCodes.keys)
        var latencies: [Double] = []
        for index in 0..<keys {
            let column = index % Self.echoColumns
            if column == 0, index > 0 {
                try press("\r", keyCode: 36)
                let returned = await poll(every: 0.0002, timeout: 5) { grid.cursorPoint?.column == 0 }
                _ = try XCTUnwrap(returned, "the carriage return never echoed")
            }
            let letter = letters[index % letters.count]
            let start = ProcessInfo.processInfo.systemUptime
            try press(letter, keyCode: Self.keyCodes[letter] ?? 0)
            let echoed = await poll(every: 0.0002, timeout: 5) { grid.cursorPoint?.column == column + 1 }
            latencies.append(try XCTUnwrap(echoed, "key \(index) never echoed") - start)
        }
        return latencies
    }

    @MainActor
    private func press(_ character: Character, keyCode: UInt16) throws {
        let window = try XCTUnwrap(window)
        for type: NSEvent.EventType in [.keyDown, .keyUp] {
            let event = try XCTUnwrap(
                NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: String(character),
                    charactersIgnoringModifiers: String(character), isARepeat: false, keyCode: keyCode))
            window.sendEvent(event)
        }
    }

    @MainActor
    private func filledTerminal(_ fixture: URL) async throws -> (String, (columns: Int, rows: Int)) {
        let server = makeServer()
        let script = "cat '\(fixture.path)'; printf 'FILLED\\n'; exec sleep 600"
        let surface = try await servedSurface(script, on: server)
        let grid = try XCTUnwrap(surface.grid)
        let filled = await poll(every: 0.01, timeout: 120) { self.lineAboveCursor(grid) == "FILLED" }
        _ = try XCTUnwrap(filled, "the terminal never finished its output")
        let address = try XCTUnwrap(server.address(of: surface))
        let size = try XCTUnwrap(surface.terminalSize)
        server.detachAll()
        dispose(surface)
        return (address, size)
    }

    private func replayBytes(of address: String, size: (columns: Int, rows: Int)) async throws -> Data {
        let received = Received()
        let attachment = try await connection.attach(
            address, columns: size.columns, rows: size.rows, history: TerminalServer.attachHistory, display: nil
        ) { event in
            if case .output(let bytes) = event { received.append(bytes) }
        }
        var last = -1
        while received.count != last || last == 0 {
            last = received.count
            try await Task.sleep(nanoseconds: 300_000_000)
        }
        attachment.detach()
        return received.data
    }

    @MainActor
    private func attachTime(_ address: String) async throws -> Double {
        let server = makeServer()
        _ = try await server.liveTerminals()
        let surface = mountedSurface(delegate: nil)
        defer { dispose(surface) }
        let start = ProcessInfo.processInfo.systemUptime
        server.reattach(
            surface, to: address,
            TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", "exit"], workingDirectory: folder), labels: [:])
        let shown = await poll(every: 0.001, timeout: 60) {
            surface.grid.map { self.lineAboveCursor($0) == "FILLED" } == true
        }
        let end = try XCTUnwrap(shown, "the reattached pane never showed the terminal's last line")
        server.detachAll()
        return end - start
    }

    private func serverLines(of address: String) throws -> Int {
        let text = try XCTUnwrap(try hcJSON(["read", address, "--lines", "1000000"])["text"] as? String)
        return text.split(separator: "\n", omittingEmptySubsequences: false).count
    }

    private func run(_ argv: [String]) async throws -> ServerTerminal {
        try await connection.run(
            TerminalRunRequest(argv: argv, cwd: folder.path, labels: ["owner": tag], columns: 100, rows: 30))
    }

    @MainActor
    private func lineAboveCursor(_ grid: TerminalGrid) -> String? {
        guard let cursor = grid.cursorPoint, cursor.row > 0, let row = grid.row(cursor.row - 1) else { return nil }
        return row.cells.map(\.text).joined().trimmingCharacters(in: .whitespaces)
    }

    // Yields to the main actor between checks: reattach and stream endings run there.
    @MainActor
    private func poll(every interval: TimeInterval, timeout: TimeInterval, _ done: () -> Bool) async -> Double? {
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while ProcessInfo.processInfo.systemUptime < deadline {
            if done() { return ProcessInfo.processInfo.systemUptime }
            let wake = ProcessInfo.processInfo.systemUptime + interval
            await Task.yield()
            let left = wake - ProcessInfo.processInfo.systemUptime
            if left > 0 { usleep(useconds_t(left * 1_000_000)) }
        }
        return done() ? ProcessInfo.processInfo.systemUptime : nil
    }

    private func hcJSON(_ arguments: [String]) throws -> [String: Any] {
        let process = Process()
        process.executableURL = endpoint.executable
        process.arguments = arguments + ["--json"]
        process.environment = ProcessInfo.processInfo.environment.merging(endpoint.environment) { $1 }
            .merging(["HC_SESSION": endpoint.session ?? ""]) { $1 }
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func footprint(_ pid: pid_t) throws -> Double {
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        XCTAssertEqual(status, 0, "could not read the server's footprint")
        return Double(info.ri_phys_footprint)
    }

    private func occurrences(of needle: Data, in haystack: Data) -> Int {
        var count = 0
        var range = haystack.startIndex..<haystack.endIndex
        while let found = haystack.range(of: needle, in: range) {
            count += 1
            range = found.upperBound..<haystack.endIndex
        }
        return max(count, 1)
    }

    private func median(_ values: [Double]) -> Double { percentile(values, 0.5) }

    private func percentile(_ values: [Double], _ fraction: Double) -> Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return .nan }
        return sorted[Int((Double(sorted.count - 1) * fraction).rounded())]
    }

    private func spread(_ values: [Double]) -> String {
        let format = { (value: Double) in String(format: "%.4f", value) }
        return "min \(format(values.min() ?? .nan)) median \(format(median(values))) "
            + "p95 \(format(percentile(values, 0.95))) max \(format(values.max() ?? .nan)) n \(values.count)"
    }

    private func report(_ name: String, direct: [Double], served: [Double]) {
        print("BUDGET \(name) | direct \(spread(direct)) | served \(spread(served))")
    }

    private func report(_ name: String, _ values: [Double]) {
        print("BUDGET \(name) | \(spread(values))")
    }

    private func report(_ name: String, _ value: Double, budget: String) {
        print("BUDGET \(name) | \(String(format: "%.4f", value)) | budget \(budget)")
    }
}

private final class Received: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes = Data()

    func append(_ chunk: Data) { lock.withLock { bytes.append(chunk) } }
    var count: Int { lock.withLock { bytes.count } }
    var data: Data { lock.withLock { bytes } }
}
