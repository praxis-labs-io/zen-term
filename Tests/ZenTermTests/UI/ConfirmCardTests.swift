import AppKit
import Testing
import WorktreeKit
import ZenTermTestSupport

@testable import ZenTerm

@Suite(.leakChecked)
@MainActor
final class ConfirmCardTests {
    private var confirmed = 0
    private var cancelled = 0
    private let host = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 400))

    @Test func theTitleAndTheConsequenceAreOnScreen() {
        let card = mount(message: "feature/one has 3 uncommitted files.")

        let text = visibleText(in: card)
        #expect(text.contains("Remove Worktree"), "\(text)")
        #expect(text.contains("feature/one has 3 uncommitted files."), "\(text)")
    }

    @Test func theCancelButtonCancels() throws {
        let card = mount()

        try #require(button(in: card, title: "Cancel")).onTap()

        #expect(cancelled == 1)
        #expect(confirmed == 0)
    }

    @Test func clickingTheBackdropCancels() throws {
        let card = mount()

        try #require(descendants(of: card).compactMap { $0 as? BackdropView }.first).mouseDown(with: NSEvent())

        #expect(cancelled == 1)
        #expect(confirmed == 0)
    }

    @Test func theChecklist_readsInOrder_withEachListUnderItsItem() {
        let card = mount(
            .checklist([
                .init(
                    mark: .lost,
                    text: [.init(text: "Removing feature/one loses 2 uncommitted files", tone: .ink(.muted))],
                    rows: [entry("Sources/", "App.swift", status: "~"), entry("", "notes.md", status: "?")]),
                .init(mark: .info, text: [.init(text: "Closes 1 tab", tone: .ink(.muted))], rows: []),
                .init(mark: .kept, text: [.init(text: "Branch and commits preserved", tone: .ink(.muted))], rows: []),
            ]))

        #expect(
            visibleText(in: card).filter { !$0.isEmpty } == [
                "Remove Worktree", "Removing feature/one loses 2 uncommitted files", "Sources/App.swift", "~",
                "notes.md", "?", "Closes 1 tab", "Branch and commits preserved", "Cancel", "Remove",
            ])
        let icons = descendants(of: card).compactMap { $0 as? NSImageView }
        #expect(icons.count == 3)
        #expect(icons.allSatisfy { $0.image != nil }, "every mark resolves to a symbol")
    }

    @Test func aPlainMessage_hasNoChecklist() {
        let card = mount()

        #expect(!descendants(of: card).contains { $0 is ConfirmCardChecklist })
        #expect(!descendants(of: card).contains { $0 is ConfirmCardList })
    }

    private func mount(message: String = "feature/one has nothing uncommitted.") -> ConfirmCard {
        mount(.message(message))
    }

    private func mount(_ body: ConfirmPrompt.Body) -> ConfirmCard {
        let card = ConfirmCard(
            ConfirmPrompt(title: "Remove Worktree", body: body, confirmLabel: "Remove"),
            onCancel: { [weak self] in self?.cancelled += 1 },
            onConfirm: { [weak self] in self?.confirmed += 1 })
        host.addSubview(card)
        card.frame = host.bounds
        host.layoutSubtreeIfNeeded()
        return card
    }

    private func entry(_ folder: String, _ file: String, status: String) -> ConfirmCardList.Row {
        .entry(
            path: [.init(text: folder, tone: .ink(.muted)), .init(text: file, tone: .ink(.subtle))],
            status: [status.map { .init(text: String($0), tone: .role(\.warning)) }])
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func button(in card: NSView, title: String) -> AppButton? {
        descendants(of: card).compactMap { $0 as? AppButton }.first { $0.title == title }
    }

    private func visibleText(in card: NSView) -> [String] {
        descendants(of: card)
            .filter { !$0.isHiddenOrHasHiddenAncestor }
            .compactMap { view in
                switch view {
                case let button as AppButton: return button.title
                case let label as NSTextField where !label.isEditable: return label.stringValue
                default: return nil
                }
            }
    }
}
