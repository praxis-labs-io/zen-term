import Foundation
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
final class SettingsSupportSectionTests {
    private static let report = SystemReport(
        appVersion: "0.3.0", build: "1234", osVersion: "15.5 (24F74)", architecture: "arm64")

    @Test func draftTrimsFieldsAndBuildsPrefilledIssue() throws {
        let draft = SettingsSupportDraft(title: "  Split closes the pane  ", whatHappened: " It closed the pane. ")
        let issue = try #require(draft.issue(report: Self.report))
        #expect(issue.title == "Split closes the pane")
        #expect(issue.whatHappened == "It closed the pane.")
        #expect(issue.body.contains(Self.report.plainText))
    }

    @Test func emptyDraftRefusesSubmission() {
        #expect(SettingsSupportDraft(title: "", whatHappened: "details").issue(report: Self.report) == nil)
        #expect(SettingsSupportDraft(title: "title", whatHappened: " \n ").issue(report: Self.report) == nil)
    }

    @Test func actionsOpenThePrefilledURL_andKeepFailureForTheCaller() throws {
        var opened: [URL] = []
        let actions = SettingsSupportActions(
            openURL: { url in
                opened.append(url)
                return "Browser unavailable"
            },
            export: {})
        let failure = actions.submit(
            draft: SettingsSupportDraft(title: "Title", whatHappened: "Details"),
            report: Self.report)
        #expect(failure == "Browser unavailable")
        #expect(opened.count == 1)
        let components = URLComponents(
            url: try #require(opened.first), resolvingAgainstBaseURL: false)
        #expect(
            components?.queryItems?.contains {
                $0.name == "title" && $0.value == "Title"
            } == true)
    }

    @Test func actionsRefuseSubmitAndExportAfterDismissal() {
        var opened = 0
        var exported = 0
        let actions = SettingsSupportActions(
            openURL: { _ in
                opened += 1
                return nil
            },
            export: { exported += 1 })
        actions.isDismissing = true
        #expect(
            actions.submit(
                draft: SettingsSupportDraft(title: "Title", whatHappened: "Details"), report: Self.report) == nil)
        actions.exportDiagnostics()
        #expect(opened == 0)
        #expect(exported == 0)
    }
}
