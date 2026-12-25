import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
final class SettingsSupportSectionTests {
    private static let report = SystemReport(
        appVersion: "0.3.0", build: "1234", osVersion: "15.5 (24F74)", architecture: "arm64")

    @Test func draftTrimsFieldsAndBuildsPrefilledIssue() throws {
        let draft = SettingsSupportDraft(
            title: "  Split closes the pane  ", whatHappened: " It closed the whole pane. ")
        let issue = try #require(draft.issue(report: Self.report))
        #expect(issue.title == "Split closes the pane")
        #expect(issue.whatHappened == "It closed the whole pane.")
        #expect(issue.body.contains(Self.report.plainText))
    }

    @Test func emptyDraftRefusesSubmission() {
        #expect(SettingsSupportDraft(title: "", whatHappened: "details").issue(report: Self.report) == nil)
        #expect(SettingsSupportDraft(title: "title", whatHappened: " \n ").issue(report: Self.report) == nil)
    }

    @Test func dirtyDraftTracksChangesAcrossSettingsPages() {
        let opening = SettingsSupportDraft(title: "", whatHappened: "")
        let typed = SettingsSupportDraft(title: "title", whatHappened: "details")
        #expect(typed != opening)
        #expect(typed == typed)
    }

    @Test func supportPageProvidesScrollableContentAndTwoActions() throws {
        let section = SettingsSupportSection(report: Self.report, onOpenURL: { _ in nil }, onExportDiagnostics: {})
        #expect(section.landing == .support)
        #expect(section.makeDetailView() is NSScrollView)
        #expect(try #require(section.footer).arrangedSubviews.count == 3)
    }
}
