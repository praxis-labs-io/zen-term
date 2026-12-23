import ControlProtocol
import Foundation
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .serialized)
@MainActor
final class PaneFloatsTests {
    private var spawned: [RecordingSurface] = []
    private lazy var floats: PaneFloats = {
        let floats = PaneFloats(
            env: [:], backingScale: nil,
            makeSurface: { [unowned self] in
                let surface = RecordingSurface()
                spawned.append(surface)
                return surface
            },
            startSurface: startSurfaceNow)
        return floats
    }()

    isolated deinit {
        floats.shutdown(by: .agent)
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

    @Test func aPaneThatOutlivedItsParentEndsWithItAgain_onceItArrivesAsAFloat() throws {
        let token = floats.open(running: nil, cwd: nil, size: nil)
        var docked = try #require(floats.release(token: token))
        docked.record.parent = 7
        docked.record.outlivesParent = true

        floats.receive(docked)

        let record = try #require(floats.handles.first).record
        #expect(record.parent == 7)
        #expect(!record.outlivesParent)
    }
}
