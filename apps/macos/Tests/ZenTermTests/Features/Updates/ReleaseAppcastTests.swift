import Foundation
import Sparkle
import Testing
import ZenTermTestSupport

@testable import ZenTerm

// Reads the appcast bin/release-appcast generates. bin/tests/release-appcast.mjs fails when the fixture is out of date.
@Suite(.leakChecked)
@MainActor
struct ReleaseAppcastTests {
    private func publishedItem() throws -> SUAppcastItem {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let fixture = root.appendingPathComponent("bin/tests/fixtures/appcast.xml")
        return try SparkleFeedReader.item(in: String(contentsOf: fixture, encoding: .utf8))
    }

    // The bullet parser in 2.1.0 and earlier, which those installs keep running.
    private func installedClientBullets(_ description: String?) -> [String] {
        (description ?? "")
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .compactMap { line -> String? in
                guard line.hasPrefix("- ") || line.hasPrefix("* ") else { return nil }
                return String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            }
            .filter { !$0.isEmpty }
            .prefix(6)
            .map { $0 }
    }

    @Test func theReader_getsTheAuthoredHighlightsAndTheVersionsPage() throws {
        let item = try publishedItem()
        let release = ReleaseFeed.release(from: item)

        #expect(release.version == "2.1.0")
        #expect(item.releaseNotesURL?.absoluteString == "https://zenterm.io/releases#v2.1.0")
        #expect(release.notesURL == item.releaseNotesURL)
        #expect(
            release.notes == [
                .highlight(
                    title: "Work on Linux over SSH",
                    sentence: "Open a Linux machine's workspaces, panes and agents in this window.", mark: .server),
                .highlight(
                    title: "Open pages beside your terminal",
                    sentence: "Keep a site, a local dev server or a file in a pane, drawer or float.", mark: .globe),
                .highlight(
                    title: "Make the palette yours",
                    sentence: "Favorite commands and change their shortcuts in the command palette.", mark: .terminal),
            ])
    }

    @Test func anInstalledClient_getsPlainBullets() throws {
        #expect(
            installedClientBullets(try publishedItem().itemDescription) == [
                "Work on Linux over SSH: Open a Linux machine's workspaces, panes and agents in this window.",
                "Open pages beside your terminal: "
                    + "Keep a site, a local dev server or a file in a pane, drawer or float.",
                "Make the palette yours: Favorite commands and change their shortcuts in the command palette.",
            ])
    }

    @Test func theDownload_isTheVersionsOwnSignedFile() throws {
        let item = try publishedItem()

        #expect(item.versionString == "1452")
        #expect(item.minimumSystemVersion == "15.0")
        #expect(
            item.fileURL?.absoluteString
                == "https://github.com/praxis-labs-io/zen-term/releases/download/v2.1.0/ZenTerm-2.1.0-arm64.dmg")
        #expect(item.contentLength == 75_296_248)
        let enclosure = item.propertiesDictionary["enclosure"] as? [String: Any]
        #expect(enclosure?["sparkle:edSignature"] as? String == "Zml4dHVyZQ==")
    }
}
