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
        private(set) var held: [HeldLink] = []
        private(set) var pages: [RemoteWebLink] = []
        func surface(_ s: TerminalSurface, wantsToOpenRemoteFile link: RemoteFileLink) { links.append(link) }
        func surface(_ s: TerminalSurface, heldLink link: HeldLink) { held.append(link) }
        func surface(_ s: TerminalSurface, wantsToOpenRemotePage link: RemoteWebLink) { pages.append(link) }
    }

    private final class QuietHost: ExternalTerminalIO {
        func surfaceWrote(_ bytes: Data) {}
        func surfaceAnswered(_ bytes: Data) {}
        func surfaceResized(columns: Int, rows: Int, cellWidth: Int, cellHeight: Int) {}
        func surfaceFocused(_ focused: Bool) {}
        func surfaceThemed(_ theme: TerminalTheme) {}
        func surfaceTerminated(by closer: TerminalCloser) {}
    }

    private func open(
        _ link: String, in surface: GhosttySurface,
        kind: ghostty_action_open_url_kind_e = GHOSTTY_ACTION_OPEN_URL_KIND_UNKNOWN
    ) -> Bool {
        link.withCString { ptr in
            var action = ghostty_action_s()
            action.tag = GHOSTTY_ACTION_OPEN_URL
            action.action.open_url = ghostty_action_open_url_s(kind: kind, url: ptr, len: UInt(link.utf8.count))
            return surface.handle(action)
        }
    }

    @Test func aLinkInAPaneOnAnotherMachineReachesTheDelegateOnlyOnceTheClickReturns() async throws {
        let host = QuietHost()
        let recorder = LinkRecorder()
        let surface = mount(GhosttySurface())
        surface.delegate = recorder
        _ = surface.startExternal(TerminalSurfaceConfig(machine: "air"), host: host)
        try requireStarted(surface)
        let osc8 = GHOSTTY_ACTION_OPEN_URL_KIND_OSC8

        #expect(open("/Users/drew/a.md", in: surface))
        #expect(open("file:///Users/drew/b.md", in: surface))
        #expect(open("/Users/drew/Tool.app", in: surface))
        #expect(open("/Users/drew/c.md", in: surface, kind: osc8))
        #expect(open("/Users/drew/Tool.app", in: surface, kind: osc8))
        #expect(open("x-custom://do", in: surface, kind: osc8))
        #expect(open("https://example.com", in: surface))
        #expect(recorder.links.isEmpty && recorder.held.isEmpty && recorder.pages.isEmpty)

        await withCheckedContinuation { turn in DispatchQueue.main.async { turn.resume() } }
        let page = try #require(URL(string: "https://example.com"))
        #expect(recorder.pages == [RemoteWebLink(url: page, machine: "air")])
        #expect(
            recorder.links == [
                RemoteFileLink(path: "/Users/drew/a.md", machine: "air"),
                RemoteFileLink(path: "/Users/drew/b.md", machine: "air"),
                RemoteFileLink(path: "/Users/drew/Tool.app", machine: "air"),
            ])
        #expect(
            recorder.held == [
                .remoteFileNeedsConfirmation(RemoteFileLink(path: "/Users/drew/c.md", machine: "air")),
                .refused(target: "/Users/drew/Tool.app", reason: .runsCode),
                .needsConfirmation(try #require(URL(string: "x-custom://do"))),
            ])
        withExtendedLifetime(host) {}
    }
}
