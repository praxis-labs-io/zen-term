import AppKit
import Testing

@testable import ZenTerm

@MainActor
@Suite(.leakChecked)
struct ModalKeyboardTests {
    private final class Card: ModalShell, ModalOverlay {
        let name = NSTextField()
        let action = AppButton(title: "Reconnect", variant: .muted)
        var holder: NSView?
        var focused: [NSView] = []

        init() {
            super.init(width: 100, onCancel: {})
            action.isKeyboardFocusable = true
            card.addSubview(name)
            card.addSubview(action)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override var focusedView: NSView? { holder }
        func focusInitialResponder() { focus(name) }
        override func focus(_ view: NSView?) {
            guard let view else { return }
            holder = view
            focused.append(view)
        }
    }

    @Test func aChangeBehindTheCard_neverRefocusesTheFieldBeingTypedIn() {
        let card = Card()
        card.holder = card.name

        ModalShell.keepingKeyboard(in: card) {}

        #expect(card.focused.isEmpty)
    }

    @Test func aChangeThatTakesTheKeyboard_givesItBackToWhatHeldIt() {
        let card = Card()
        card.holder = card.action

        ModalShell.keepingKeyboard(in: card) { card.holder = nil }

        #expect(card.focused == [card.action])
    }

    @Test func aButtonDisabledSinceItWasFocused_leavesTheKeyboardToTheCard() {
        let card = Card()
        card.refocus(card.action, selecting: nil)
        #expect(card.focused == [card.action])

        card.action.isEnabled = false
        card.refocus(card.action, selecting: nil)

        #expect(card.focused == [card.action, card.name])
    }
}
