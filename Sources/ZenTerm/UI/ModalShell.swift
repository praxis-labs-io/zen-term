import AppKit

// Full-bleed so its backdrop swallows clicks on whatever is underneath.
class ModalShell: NSView, ThemeReapplying {
    static let submitChord = Chord(command: true, key: "⏎")

    enum Placement {
        case centered
        // Where the card would center at `fullHeight`, so a list that filters grows and shrinks from the bottom only.
        case pinnedTop(fullHeight: CGFloat)
        // As wide as its host and from its top, for a card laid out in a page rather than over a window.
        case filling
    }

    private static let fillFraction: CGFloat = 0.92

    let card = CardView()
    // Set by a modal that dims the whole window behind it, sidebar and footer included.
    let dimsWindow: Bool
    private let onCancel: () -> Void
    private let onDismiss: (() -> Void)?
    private var gate = DismissGate()
    private let placement: Placement
    private var preferredWidth: NSLayoutConstraint?
    private var pinnedTop: NSLayoutConstraint?
    private var pinnedBottom: NSLayoutConstraint?
    private(set) lazy var confirm = ConfirmSlot(over: self)

    var isDismissing: Bool { gate.isDismissing }
    // Declared on the class: a protocol-extension default would bind statically in `performKeyEquivalent`.
    var isShowingOverlaidCard: Bool { confirm.isShowing }
    var isBusy: Bool { false }
    var hasUnsavedChanges: Bool { false }

    init(
        width: CGFloat, placement: Placement = .centered, dimsWindow: Bool = false, onCancel: @escaping () -> Void,
        onDismiss: (() -> Void)? = nil
    ) {
        self.dimsWindow = dimsWindow
        self.onCancel = onCancel
        self.onDismiss = onDismiss
        self.placement = placement
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        let backdrop = BackdropView(onClick: { [weak self] in self?.dismiss() })
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        addSubview(backdrop)

        CardChrome.apply(to: card)
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)

        let cardWidth = card.widthAnchor.constraint(equalToConstant: width)
        cardWidth.priority = .defaultHigh
        preferredWidth = cardWidth
        NSLayoutConstraint.activate([
            backdrop.leadingAnchor.constraint(equalTo: leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: trailingAnchor),
            backdrop.topAnchor.constraint(equalTo: topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: bottomAnchor),

            card.centerXAnchor.constraint(equalTo: centerXAnchor),
        ])
        if case .filling = placement {
            card.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        } else {
            NSLayoutConstraint.activate([
                cardWidth, card.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: Self.fillFraction),
            ])
        }
        switch placement {
        case .centered:
            NSLayoutConstraint.activate([
                card.centerYAnchor.constraint(equalTo: centerYAnchor),
                card.heightAnchor.constraint(lessThanOrEqualTo: heightAnchor, multiplier: Self.fillFraction),
            ])
        case .pinnedTop:
            let top = card.topAnchor.constraint(equalTo: topAnchor)
            let bottom = card.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor)
            pinnedTop = top
            pinnedBottom = bottom
            NSLayoutConstraint.activate([top, bottom])
        case .filling:
            NSLayoutConstraint.activate([
                card.topAnchor.constraint(equalTo: topAnchor),
                card.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
            ])
        }
    }

    override func layout() {
        if case .pinnedTop(let fullHeight) = placement { placePinnedCard(fullHeight: fullHeight) }
        super.layout()
    }

    // The margin a centered card keeps at its height cap, so a short window clamps both placements alike.
    private func placePinnedCard(fullHeight: CGFloat) {
        let margin = bounds.height * (1 - Self.fillFraction) / 2
        let top = max((bounds.height - fullHeight) / 2, margin)
        if pinnedTop?.constant != top { pinnedTop?.constant = top }
        if pinnedBottom?.constant != -margin { pinnedBottom?.constant = -margin }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // For a card laid out in a page: below the window's own size, so a narrow window narrows it instead of growing.
    func yieldWidthToWindow() {
        preferredWidth?.priority = .dragThatCannotResizeWindow
    }

    // A closing or quitting window keeps its modal in place, so work a modal started stops on the teardown itself.
    func windowWillTearDown() {}

    static func submitButton(title: String) -> AppButton {
        AppButton(
            title: title, variant: .primary, keyEquivalent: "\r", keyEquivalentModifierMask: .command)
    }

    func embed(_ content: NSView) {
        content.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            content.topAnchor.constraint(equalTo: card.topAnchor),
            content.bottomAnchor.constraint(equalTo: card.bottomAnchor),
        ])
    }

    func focus(_ view: NSView?) {
        guard let view else { return }
        window?.makeFirstResponder(view)
    }

    func cancel() { leave(through: onCancel) }

    func dismiss() { leave(through: onDismiss ?? onCancel) }

    // The Cancel button is an explicit choice, so it never asks about unsaved changes.
    func cancelDiscardingChanges() {
        guard !isDismissing, !isBusy else { return }
        onCancel()
    }

    func leave(through exit: @escaping () -> Void) {
        guard !isDismissing, !isBusy, !confirm.isShowing else { return }
        guard hasUnsavedChanges else { return exit() }
        let returnFocus = focusedView
        let selection = (window?.firstResponder as? NSTextView)?.selectedRange()
        confirm.present(
            ConfirmCard(
                .unsavedChanges,
                onCancel: { [weak self, weak returnFocus] in
                    self?.confirm.dismiss { self?.refocus(returnFocus, selecting: selection) }
                },
                onConfirm: { [weak self] in self?.confirm.dismiss(then: exit) }))
    }

    func refocus(_ view: NSView?, selecting selection: NSRange?) {
        guard let view, view.window === window, !view.isHiddenOrHasHiddenAncestor, view.acceptsFirstResponder else {
            (self as? ModalOverlay)?.focusInitialResponder()
            return
        }
        focus(view)
        guard let selection, let editor = window?.firstResponder as? NSTextView else { return }
        editor.setSelectedRange(selection)
    }

    // Focusing a field selects its text, so the next key would replace what the person is typing.
    static func keepingKeyboard(in card: ModalShell?, through change: () -> Void) {
        guard let card else { return change() }
        let held = card.focusedView.flatMap { $0.isDescendant(of: card) ? $0 : nil }
        let selection = held == nil ? nil : (card.window?.firstResponder as? NSTextView)?.selectedRange()
        change()
        guard !card.isDismissing, card.focusedView?.isDescendant(of: card) != true else { return }
        card.refocus(held, selecting: selection)
    }

    var focusedView: NSView? {
        let responder = window?.firstResponder
        if let editor = responder as? NSTextView, let field = editor.delegate as? NSTextField { return field }
        return responder as? NSView
    }

    func animateIn() {
        superview?.layoutSubtreeIfNeeded()
        Motion.springScaleFade(card, appearing: true)
    }

    func animateOut(completion: @escaping () -> Void) {
        guard gate.begin() else { return }
        Motion.springScaleFade(card, appearing: false, completion: completion)
    }

    func reapplyTheme() {
        CardChrome.reapplyTheme(to: card)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        isDismissing ? nil : super.hitTest(point)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if !isShowingOverlaidCard,
            ModalEscape.handle(event, in: window, dismissing: isDismissing, close: { self.cancel() })
        {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
