import ControlProtocol
import Foundation
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized)
@MainActor
final class PaneFloatsTests {
    private let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("zt-pane-floats-\(UUID().uuidString)", isDirectory: true)
    private var spawned: [RecordingSurface] = []
    private var exits: [LaunchedPaneExit] = []
    private lazy var floats: PaneFloats = {
        let floats = PaneFloats(
            env: [:], backingScale: nil,
            makeSurface: { [unowned self] in
                let surface = RecordingSurface()
                spawned.append(surface)
                return surface
            },
            startSurface: startSurfaceNow)
        floats.onLaunchedPaneExited = { [unowned self] in exits.append($0) }
        return floats
    }()

    init() {
        RunOutput.folderOverrideForTesting = folder
    }

    isolated deinit {
        floats.shutdown()
        RunOutput.folderOverrideForTesting = nil
        try? FileManager.default.removeItem(at: folder)
    }

    @Test func aFloatPaneHasItsOwnTokenAndControlSocket_andIsHandledAsAFloat() throws {
        let first = floats.open(running: nil, cwd: nil, size: nil)
        let second = floats.open(running: nil, cwd: nil, size: nil)

        #expect(first != second)
        let launched = try #require(spawned.first?.lastConfig?.environment)
        #expect(launched[ControlEndpoint.environmentKey] == ControlServer.socketPath)
        #expect(launched["ZEN_PANE"] == "\(first)")
        #expect(floats.handles.map(\.token) == [first, second])
        #expect(floats.handles.allSatisfy { $0.location == .float })
    }

    @Test func aLaunchedFloatPaneWhoseExitMarkTrailsItsExit_waitsForTheMark_andKeepsItsCode() async throws {
        let token = floats.open(
            running: PaneProgram(command: "npm test", exitClosesPane: true, marksExit: true), cwd: nil, size: nil)
        let program = try #require(spawned.first)

        program.delegate?.surfaceDidExit(program, code: 0)
        #expect(floats.contains(token: token), "closed before its exit mark could land")
        program.delegate?.surface(program, commandDidFinish: TerminalCommandResult(exitCode: 3, duration: 1))

        await waitUntil("the float pane to close") { !floats.contains(token: token) }
        #expect(exits.map(\.token) == [token])
        #expect(exits.first?.exitCode == 3)
        #expect(program.terminated)
    }
}
