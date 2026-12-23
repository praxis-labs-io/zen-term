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

    @Test func aFloatThatOutlivesItsParentStillDoes_afterItFollowsAPaneToAnotherTab() throws {
        let token = floats.open(running: nil, cwd: nil, size: nil)
        floats.updateRecord(token: token) {
            $0.parent = 7
            $0.outlivesParent = true
        }

        floats.receive(try #require(floats.release(token: token)))

        #expect(try #require(floats.handles.first).record.outlivesParent)
    }

    @Test func aPaneAnotherMacDockedOutlivesItsParentHere_andOneItMovedToAFloatEndsWithIt() throws {
        let token = floats.open(running: nil, cwd: nil, size: nil)
        let float = try #require(floats.release(token: token))
        let docked = float.moved(toFloat: false)
        #expect(docked.record.outlivesParent)
        #expect(!float.moved(toFloat: true).record.outlivesParent)

        var tiled = docked
        tiled.wasFloat = false
        #expect(tiled.moved(toFloat: false).record.outlivesParent)
        #expect(!tiled.moved(toFloat: true).record.outlivesParent)
    }
}
