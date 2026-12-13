import AppKit
import ServerTestSupport
import Testing
import ZenTermTestSupport

@testable import ServerKit
@testable import TerminalKit

// What a pane started through `TerminalServer` shows and reports before and as its terminal attaches.
@MainActor
@Suite(.leakChecked, .serialized, ServedSurfaceSuite.prerequisites, .testServer)
final class TerminalServerStartTests: ServedSurfaceSuite {
    @Test func outputFromBeforeTheAttachReachesTheScrollback() async throws {
        let (surface, _) = try await served("seq 1 300; printf 'zen-%s\\n' started; exec sleep 100")
        await waitUntil("the program's last line", timeout: Self.serverTimeout) {
            surface.text(lastLines: 400)?.contains("zen-started") == true
        }

        let lines = (surface.text(lastLines: 400) ?? "").split(separator: "\n").map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        #expect(lines.contains("1"), "the first lines never reached the scrollback")
    }

    @Test func aPromptDrawnBeforeThePaneFirstResizes_staysOnScreen() async throws {
        let prompt = "printf '\\r\\033]133;A\\007zen-prompt \\033]133;B\\007'"
        let resized = "printf '\\033]2;zen-resized\\007'"
        let titles = TitleSpy()
        let (surface, _) = try await served(
            "trap \"\(prompt); \(resized)\" WINCH; \(prompt); "
                + "[ \"$(stty size | cut -d' ' -f2)\" != 80 ] && \(resized); while :; do sleep 1 & wait; done",
            delegate: titles)
        await waitUntil("the program to redraw its prompt at the pane's size", timeout: Self.serverTimeout) {
            titles.titles.contains("zen-resized")
        }

        #expect(surface.activeScreenText?.contains("zen-prompt") == true, "the pane's own resize cleared the prompt")
    }

    @Test func aPaneTheAppStarts_isLabeledWithItsServersCore_soItsNumberIsThisMacsOnly() async throws {
        let server = terminalServer()
        let surface = mountedSurface(delegate: nil)
        var startedAddress: String?
        server.start(
            surface, TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", "exec sleep 100"]),
            labels: ["owner": tag, ServerLabel.pane: "5"],
            onStart: {
                #expect(surface.isStarted)
                startedAddress = server.address(of: surface)
            })
        #expect(startedAddress == nil)
        await waitUntil("the pane's terminal", timeout: Self.serverTimeout) { startedAddress != nil }

        let terminal = try await connection.terminal(try #require(startedAddress))
        #expect(server.coreID != nil)
        #expect(terminal.labels[ServerLabel.startedBy] == server.coreID)
    }

    @Test func aChildNamingItsParentPane_isThatTerminalsChild_andNotesItLikeAnySibling() async throws {
        let server = terminalServer()
        var changes = 0
        server.onAddressesChanged = { changes += 1 }
        let parentSurface = mountedSurface(delegate: nil)
        let agent = #"stty -echo; printf '\033]7501;state=idle\033\\'; exec cat"#
        server.start(
            parentSurface,
            TerminalSurfaceConfig(command: "/bin/sh", args: ["-c", agent], workingDirectory: root.scratch),
            labels: ["owner": tag, ServerLabel.pane: "901"])
        await waitUntil("the parent to learn its terminal's address", timeout: Self.serverTimeout) {
            server.address(of: parentSurface) != nil
        }
        #expect(changes > 0, "the address arrived without a signal")
        let parent = try #require(server.address(of: parentSurface))
        await waitUntil("the parent's status report", timeout: Self.serverTimeout) {
            server.programStatuses[parent] != nil
        }

        server.start(
            mountedSurface(delegate: nil),
            TerminalSurfaceConfig(
                command: "/bin/sh", args: ["-c", "exit 4"], workingDirectory: root.scratch, restartsWhenLost: false),
            labels: ["owner": tag, ServerLabel.parent: "901"])
        var child: ServerTerminal?
        await waitUntil("the child to end", timeout: Self.serverTimeout) {
            child = try await self.connection.terminals(
                labels: [ServerLabel.parent: parent], includingFinished: true
            ).first { !$0.isLive }
            return child != nil
        }
        var sibling = TerminalRunRequest(argv: ["/bin/sh", "-c", "exit 3"], cwd: root.scratch.path)
        sibling.setParent(parent)
        _ = try await connection.run(sibling)
        let notes = { (parentSurface.grid.map(self.screen) ?? []).filter { $0.contains("exited with code") } }
        await waitUntil("both children's notes", timeout: Self.serverTimeout) {
            notes().contains { $0.contains("code 3") } && notes().contains { $0.contains("code 4") }
        }

        #expect(child?.parent == parent)
        #expect(notes().count == 2, Comment(rawValue: notes().joined(separator: "\n")))
    }
}

private final class TitleSpy: TerminalSurfaceDelegate {
    var titles: [String] = []

    func surface(_ s: TerminalSurface, titleDidChange title: String) { titles.append(title) }
}
