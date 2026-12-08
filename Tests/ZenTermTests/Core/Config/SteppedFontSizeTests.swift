import AppKit
import TerminalKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

// A surface opened after a font size step starts at the stepped size, not the config's.
@Suite(.leakChecked, .serialized)
@MainActor
final class SteppedFontSizeTests {
    private let originalConfig = GeneralConfig.current
    private var spawned: [RecordingSurface] = []

    init() {
        var config = GeneralConfig.builtIn
        config.fontSize = 14
        GeneralConfig.setCurrentForTesting(config)
        SessionFontSize.seed(from: config)
        SessionFontSize.step(by: 4)
    }

    isolated deinit {
        GeneralConfig.setCurrentForTesting(originalConfig)
        SessionFontSize.seed(from: GeneralConfig.builtIn)
    }

    private func makeSurface() -> RecordingSurface {
        let surface = RecordingSurface()
        spawned.append(surface)
        return surface
    }

    @Test func aPaneSplitAfterAStep_opensAtTheSteppedSize() throws {
        let tab = TabController(initialCWD: nil, makeSurface: makeSurface, startSurface: startSurfaceNow)
        defer { tab.shutdown() }
        tab.view.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
        tab.start()
        tab.view.layoutSubtreeIfNeeded()

        tab.split(.horizontal)

        #expect(spawned.count == 2, "the split spawned no surface")
        #expect(spawned.last?.lastConfig?.fontSize == 18)
    }

    @Test func aFloatOpenedAfterAStep_opensAtTheSteppedSize() throws {
        let floats = ToolFloatController(
            presentOverlay: { _ in }, sessionCWD: { nil }, yieldFocus: {}, restoreFocus: {},
            makeSurface: makeSurface, resolveRepoRoot: { $1(nil) })
        defer { floats.shutdown() }
        let btop = ToolFloat(
            id: "btop", order: 0, title: "btop", icon: ToolFloatParser.defaultIcon, command: "btop", dir: nil,
            widthFraction: 0.85, heightFraction: 0.85, requiresGitRepo: false, persist: .window,
            toggle: Chord(command: true, shift: true, key: "b"))

        floats.toggle(btop)

        #expect(spawned.count == 1, "the float spawned no surface")
        #expect(spawned.first?.lastConfig?.fontSize == 18)
    }
}
