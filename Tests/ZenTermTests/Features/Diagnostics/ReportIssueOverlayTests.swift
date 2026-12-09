import AppKit
import Testing
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked, .reducedMotion)
@MainActor
final class ReportIssueOverlayTests {
    private static let sampleReport = SystemReport(
        appVersion: "0.3.0", build: "1234", osVersion: "15.5 (24F74)", architecture: "arm64")

    private var opened: [URL] = []
    private var openFailure: String?
    private var exported = 0
    private var cancelled = 0
    private let host = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 640))
    private lazy var overlay = mount()

    private func mount() -> ReportIssueOverlay {
        let overlay = ReportIssueOverlay(
            report: Self.sampleReport,
            onOpenURL: { [unowned self] in
                opened.append($0)
                return openFailure
            },
            onExportDiagnostics: { [unowned self] in exported += 1 },
            onCancel: { [unowned self] in cancelled += 1 })
        host.addSubview(overlay)
        overlay.frame = host.bounds
        return overlay
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func titleField() throws -> FieldBox {
        try #require(
            descendants(of: overlay).compactMap { $0 as? FieldBox }.first { $0.placeholder == "A short summary" })
    }

    private func whatHappened() throws -> TextAreaBox {
        try #require(descendants(of: overlay).compactMap { $0 as? TextAreaBox }.first)
    }

    private func button(_ title: String) throws -> AppButton {
        try #require(descendants(of: overlay).compactMap { $0 as? AppButton }.first { $0.title == title })
    }

    private func fillBothFields() throws {
        try titleField().setText("Split closes the pane")
        try whatHappened().setText("It closed the whole pane when I hit cmd-d")
    }

    private func query(_ url: URL, _ name: String) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
    }

    @Test func environmentBlock_showsTheInjectedReport() {
        let shown = descendants(of: overlay)
            .compactMap { $0 as? NSTextField }
            .contains { $0.stringValue == Self.sampleReport.plainText }
        #expect(shown, "the environment being sent is shown verbatim in the card")
    }

    @Test func openOnGitHub_withBothFieldsFilled_opensThePrefilledIssue() throws {
        try fillBothFields()

        try button("Open on GitHub").onTap()

        #expect(opened.count == 1)
        let url = try #require(opened.first)
        #expect(
            URLComponents(url: url, resolvingAgainstBaseURL: false)?.path == "/praxis-labs-io/zen-term/issues/new")
        #expect(query(url, "title") == "Split closes the pane")
        #expect(
            query(url, "body")
                == IssueReport(
                    title: "Split closes the pane",
                    whatHappened: "It closed the whole pane when I hit cmd-d",
                    report: Self.sampleReport
                ).body)
    }

    @Test func aBrowserThatWontOpen_showsInline_andEditingClearsIt() throws {
        openFailure = "Couldn't open your browser."
        try fillBothFields()

        try button("Open on GitHub").onTap()

        let label = try #require(
            descendants(of: overlay).compactMap { $0 as? FormErrorLabel }.first { $0.stringValue == openFailure })
        #expect(!label.isHidden)
        let field = try titleField()
        let edited = try #require(field.onChange)
        edited()
        #expect(label.isHidden)
    }

    @Test func commandReturnWhileDismissing_doesNotOpen() throws {
        try fillBothFields()
        overlay.animateOut {}

        _ = host.performKeyEquivalent(with: try TypedKey.chord("\r", .command, keyCode: 36).event())

        #expect(opened.isEmpty)
    }

    @Test func exportDiagnostics_firesCallbackAndLeavesTheCardUp() throws {
        try button("Export Diagnostics…").onTap()

        #expect(exported == 1)
        #expect(opened.isEmpty, "exporting doesn't open the issue")
        #expect(cancelled == 0, "exporting leaves the card up")
    }

    @Test func exportWhileDismissing_doesNotExport() throws {
        let export = try button("Export Diagnostics…")
        overlay.animateOut {}

        export.onTap()

        #expect(exported == 0)
    }
}
