import Foundation
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct UpdateDialogContentTests {
    private typealias Content = UpdateDialogContent

    private let link = URL(string: "https://zenterm.io/releases#v9.9.9")

    private func release(notes: [ReleaseNote] = ["Find keeps its place"], isCritical: Bool = false)
        -> AppUpdate.Release
    {
        AppUpdate.Release(version: "9.9.9", notes: notes, notesURL: link, isCritical: isCritical)
    }

    @Test func eachPhase_hasItsOwnFooter() {
        let release = release()

        #expect(Content(.available(release))?.actions == [.skip, .later, .update])
        #expect(Content(.ready(release))?.footer == .actions([.later, .relaunch]))
        #expect(
            Content(.failed(release))?.footer == .actions([.later, .retry], failure: "Couldn't Download Update"))
        let working: [AppUpdate.Status] = [
            .downloading(release, fraction: 0.4), .preparing(release, fraction: 0.4), .retrying(release),
        ]
        for status in working { #expect(Content(status)?.actions == [], "work leaves nothing to answer") }
        #expect(Content(.upToDate) == nil)
        #expect(Content(.couldNotCheck) == nil)
        #expect(Content(nil) == nil)
    }

    @Test func aSecurityUpdate_cannotBeSkipped() {
        let content = Content(.available(release(isCritical: true)))

        #expect(content?.actions == [.later, .update])
        #expect(content?.release.heading == .highlights(version: "9.9.9", title: "Security Update"))
    }

    @Test func thePercent_showsOnlyForADownloadOfKnownLength() {
        func percent(_ status: AppUpdate.Status) -> String? {
            guard case .progress(let progress) = Content(status)?.footer else { return nil }
            return progress.percent
        }

        #expect(percent(.downloading(release(), fraction: 0.456)) == "46%")
        #expect(percent(.downloading(release(), fraction: nil)) == "")
        #expect(percent(.preparing(release(), fraction: 0.5)) == "", "a second percentage reads as a restart")
    }

    @Test func aReleaseWithNoNotes_leadsWithItsVersion_andKeepsItsLinkAndActions() {
        let content = Content(.available(release(notes: [])))

        #expect(content?.release.heading == .plain("ZenTerm 9.9.9 Available"))
        #expect(content?.release.link == link)
        #expect(content?.actions == [.skip, .later, .update])
        #expect(
            Content(.available(release(notes: [], isCritical: true)))?.release.heading
                == .highlights(version: "9.9.9", title: "Security Update"))
    }

    @Test func anUnknownRelease_guessesNoVersionNotesOrLink() {
        let content = Content(.downloading(nil, fraction: 0.4))

        #expect(content?.release.heading == .plain("ZenTerm Update"))
        #expect(content?.release.notes == [])
        #expect(content?.release.link == nil)
    }

    @Test func progress_changesTheFooterAlone() {
        let offered = Content(.available(release()))

        #expect(Content(.downloading(release(), fraction: 0.4))?.release == offered?.release)
        #expect(Content(.ready(release()))?.release == offered?.release)
    }
}
