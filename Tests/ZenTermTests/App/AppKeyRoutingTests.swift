import AppKit
import TerminalKit
import Testing
import ZenTermCore
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct AppKeyRoutingTests {
    private final class RecordingKeyTarget: KeyTarget {
        var passesEveryChord = false
        var handled: [KeyAction] = []
        var reachedFocus: [NSEvent] = []

        var isModalOverlayOpen: Bool { false }
        var isConfirmOpen: Bool { false }
        var sessionCWD: URL? { nil }
        func handle(_ chord: KeyAction) { handled.append(chord) }
        func passesThrough(_ chord: KeyChord, as action: KeyAction, firstResponder: NSResponder?)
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

    private func wiredKeys(of delegate: AppDelegate, to target: RecordingKeyTarget) throws -> KeyInterceptor {
        _ = NSApplication.shared
        try #require(
            GeneralConfig.builtIn.keymap[try #require(KeyChord(event: try Self.commandD.event()))]
                == .command(.splitVertical))
        return delegate.wireKeysForTesting(to: target)
    }

    @Test func aChordReachesTheKeyWindowsHandle() throws {
        let delegate = AppDelegate()
        let target = RecordingKeyTarget()
        let keys = try wiredKeys(of: delegate, to: target)
        let event = try Self.commandD.event()

        #expect(keys.route(event) == nil, "the chrome did not claim ⌘D")

        #expect(target.handled == [.command(.splitVertical)])
        #expect(target.reachedFocus.isEmpty)
        withExtendedLifetime(delegate) {}
    }

    @Test func aControlVWithAnImageIntoAPaneOnAnotherMachineIsTaken() async throws {
        let delegate = AppDelegate()
        let target = RecordingKeyTarget()
        let surface = RecordingSurface()
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("com.zenterm.tests.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setData(Data([0x89, 0x50, 0x4E, 0x47]), forType: .png)
        delegate.clipboardPaste = ClipboardPaste(
            pasteboard: pasteboard, remotePane: { _ in ("air/t7", surface) }, put: { _, name, _ in "/there/\(name)" })
        let keys = try wiredKeys(of: delegate, to: target)
        let event = try TypedKey.controlV.event()

        #expect(keys.route(event) == nil, "the program would read that machine's own clipboard")

        #expect(target.reachedFocus.isEmpty, "a taken key answers no agent")
        await waitUntil("the image's path to paste") { !surface.inputs.isEmpty }
        pasteboard.clearContents()
        pasteboard.setString("echo hi", forType: .string)
        #expect(keys.route(event) === event, "text leaves Ctrl+V to the program")
        withExtendedLifetime(delegate) {}
    }

    @Test func aChordTheKeyWindowPassesThroughReachesItsFocusInstead() throws {
        let delegate = AppDelegate()
        let target = RecordingKeyTarget()
        target.passesEveryChord = true
        let keys = try wiredKeys(of: delegate, to: target)
        let event = try Self.commandD.event()

        #expect(keys.route(event) === event)

        #expect(target.handled.isEmpty)
        #expect(target.reachedFocus == [event])
        withExtendedLifetime(delegate) {}
    }
}
