import AppKit
import GhosttyKit
import Testing
import ZenTermTestSupport

@testable import TerminalKit

@MainActor
@Suite(.serialized, .leakChecked)
final class GhosttyOpenURLTests: SurfaceHostSuite {
    private final class LinkRecorder: TerminalSurfaceDelegate {
        private(set) var links: [RemoteFileLink] = []
        func surface(_ s: TerminalSurface, wantsToOpenRemoteFile link: RemoteFileLink) { links.append(link) }
    }

    private final class QuietHost: ExternalTerminalIO {
        func surfaceWrote(_ bytes: Data) {}
        func surfaceAnswered(_ bytes: Data) {}
        func surfaceResized(columns: Int, rows: Int, cellWidth: Int, cellHeight: Int) {}
        func surfaceFocused(_ focused: Bool) {}
        func surfaceThemed(_ theme: TerminalTheme) {}
        func surfaceTerminated(by closer: TerminalCloser) {}
    }

    private func open(_ link: String, in surface: GhosttySurface) -> Bool {
        link.withCString { ptr in
            var action = ghostty_action_s()
            action.tag = GHOSTTY_ACTION_OPEN_URL
            action.action.open_url = ghostty_action_open_url_s(
                kind: GHOSTTY_ACTION_OPEN_URL_KIND_UNKNOWN, url: ptr, len: UInt(link.utf8.count))
            return surface.handle(action)
        }
    }

    @Test func aPathOpenedInAPaneOnAnotherMachineGoesToTheDelegateNamingThatMachine() throws {
        let host = QuietHost()
        let recorder = LinkRecorder()
        let surface = mount(GhosttySurface())
        surface.delegate = recorder
        _ = surface.startExternal(TerminalSurfaceConfig(machine: "air"), host: host)
        try requireStarted(surface)

        #expect(open("/Users/drew/a.md", in: surface))
        #expect(open("file:///Users/drew/b.md", in: surface))

        #expect(
            recorder.links == [
                RemoteFileLink(path: "/Users/drew/a.md", machine: "air"),
                RemoteFileLink(path: "/Users/drew/b.md", machine: "air"),
            ])
        withExtendedLifetime(host) {}
    }
}
