import AppKit

class ConfigFormOverlay: ModalShell {
    typealias WriteCompletion = (String?) -> Void

    private var isSaving = false
    private(set) var isTearingDown = false

    override var isBusy: Bool { isSaving }
    override var acceptsFirstResponder: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return isSaving && hit != nil ? self : hit
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        isSaving || super.performKeyEquivalent(with: event)
    }

    override func windowWillTearDown() {
        isTearingDown = true
        super.windowWillTearDown()
    }

    func save(
        disabling buttons: [AppButton], errorLabel: FormErrorLabel, onFailure: @escaping () -> Void,
        onSuccess: @escaping () -> Void, write: (@escaping WriteCompletion) -> Void
    ) {
        guard !isBusy, !isDismissing, !isTearingDown else { return }
        isSaving = true
        focus(self)
        for button in buttons { button.isEnabled = false }
        errorLabel.clear()
        write { [weak self] failure in
            guard let self, !self.isDismissing, !self.isTearingDown else { return }
            self.isSaving = false
            for button in buttons { button.isEnabled = true }
            if let failure {
                errorLabel.show(failure)
                onFailure()
            } else {
                onSuccess()
            }
        }
    }
}
