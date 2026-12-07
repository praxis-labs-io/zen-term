import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@MainActor
struct AppKeyRoutingTests {
    private final class RecordingKeyTarget: KeyTarget {
        var passesEveryChord = false
        var handled: [KeyInterceptor.ReservedChord] = []
        var reachedFocus: [NSEvent] = []

        var isModalOverlayOpen: Bool { false }
        var isConfirmOpen: Bool { false }
        var sessionCWD: URL? { nil }
        func handle(_ chord: KeyInterceptor.ReservedChord) { handled.append(chord) }
        func passesThrough(_ chord: Chord, as action: KeyInterceptor.ReservedChord, firstResponder: NSResponder?)
            -> Bool
        {
            passesEveryChord
        }
        func keyReachedFocus(_ event: NSEvent) { reachedFocus.append(event) }
        func markUsed() {}
        func showToast(_ content: ToastContent) {}
        func showFontSize(_ text: String) {}
    }

    private static let commandD = TypedKey.chord("d", .command, keyCode: 2)

    @Test func aChordReachesTheKeyWindowsHandle() throws {
        _ = NSApplication.shared
        let delegate = AppDelegate()
        let target = RecordingKeyTarget()
        let keys = delegate.wireKeysForTesting(to: target)
        let event = try Self.commandD.event()
        try #require(GeneralConfig.current.keymap[try #require(Chord(event: event))] == .splitVertical)

        #expect(keys.route(event) == nil, "the chrome did not claim ⌘D")

        #expect(target.handled == [.splitVertical])
        #expect(target.reachedFocus.isEmpty)
    }

    @Test func aChordTheKeyWindowPassesThroughReachesItsFocusInstead() throws {
        _ = NSApplication.shared
        let delegate = AppDelegate()
        let target = RecordingKeyTarget()
        target.passesEveryChord = true
        let keys = delegate.wireKeysForTesting(to: target)
        let event = try Self.commandD.event()
        try #require(GeneralConfig.current.keymap[try #require(Chord(event: event))] == .splitVertical)

        #expect(keys.route(event) === event)

        #expect(target.handled.isEmpty)
        #expect(target.reachedFocus == [event])
    }
}
