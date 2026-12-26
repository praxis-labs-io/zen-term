import Foundation
import Testing
import ZenTermTestSupport

@testable import TerminalKit

@Suite(.leakChecked, .serialized)
@MainActor
struct TerminalLinkTests {
    private static let folder = URL(fileURLWithPath: "/work/app")

    private final class Recorder: TerminalSurfaceDelegate {
        var held: [HeldLink] = []
        func surface(_ s: TerminalSurface, heldLink link: HeldLink) { held.append(link) }
    }

    private func link(_ text: String, isShown: Bool = true, machine: String? = nil) -> TerminalLink {
        TerminalLink(text, isShown: isShown, machine: machine, folder: Self.folder)
    }

    @Test(arguments: [true, false])
    func aWebLinkOpensAsAPage(isShown: Bool) {
        let web = link("https://example.com/a", isShown: isShown)
        #expect(web.webPage?.absoluteString == "https://example.com/a")
        #expect(web.file == nil)
    }

    @Test func aPathReadsFromThePanesFolder() {
        #expect(link("src/a.swift").file?.path == "/work/app/src/a.swift")
        #expect(link("../b.md").file?.path == "/work/b.md")
        #expect(link("/etc/hosts").file?.path == "/etc/hosts")
        #expect(link("src/a.swift").webPage == nil)
    }

    @Test func aFileOnAnotherMachineIsNoFileHere() {
        #expect(link("src/a.swift", machine: "air").file == nil)
        #expect(link("file:///etc/hosts", machine: "air").file == nil)
        #expect(link("http://localhost:3000", machine: "air").machine == "air")
    }

    @Test(arguments: ["https://exa\u{200B}mple.com", "/tmp/a\u{202E}txt.command"])
    func aLinkWithHiddenCharactersThatIsNotReadOnScreenIsOnlyCopied(_ text: String) {
        let hidden = link(text, isShown: false)
        #expect(hidden.webPage == nil)
        #expect(hidden.file == nil)
        #expect(hidden.text == text)
    }

    @Test(arguments: ["zen-unknown-scheme://run", "tel:123"])
    func openingALinkAProgramChoseWaitsForThePerson(_ text: String) throws {
        let recorder = Recorder()
        let surface = RecordingSurface()
        surface.delegate = recorder
        link(text).open(from: surface)
        #expect(recorder.held == [.needsConfirmation(try #require(URL(string: text)))])
    }
}
