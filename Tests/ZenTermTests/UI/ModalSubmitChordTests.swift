import AppKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
struct ModalSubmitChordTests {
    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    @Test func everyFormsPrimaryButton_ownsTheSubmitChord() throws {
        let forms: [(ModalOverlay & NSView, primary: String)] = [
            (SubmitForms.reportIssue(), "Open on GitHub"),
            (SubmitForms.newWorktree(), "Create Worktree"),
            (SubmitForms.toolFloat(), "Save"),
            (SubmitForms.addMachine(), "Add"),
            (SubmitForms.workspace(), "Add Workspace"),
            (SubmitForms.machine(), "Save"),
        ]
        for (form, title) in forms {
            let name = "\(type(of: form))"
            let primary = try #require(
                descendants(of: form).compactMap { $0 as? AppButton }.first { $0.title == title }, "\(name)")
            #expect(primary.keyEquivalent == "\r", "\(name)")
            #expect(primary.keyEquivalentModifierMask == .command, "\(name)")
            #expect(form.owns(ModalShell.submitChord), "\(name)")
        }
    }
}
