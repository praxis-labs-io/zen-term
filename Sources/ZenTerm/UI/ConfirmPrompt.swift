// The words on a `ConfirmCard`, kept apart from it so the app and the gallery raise the same copy.
struct ConfirmPrompt {
    enum Body {
        case message(String)
        case checklist([ConfirmCardChecklist.Item])
        case shortcuts([ShortcutChange])
    }

    // A close is answered with Return; a delete cannot be undone, so Return there answers nothing.
    enum Start {
        case onConfirm
        case unfocused
    }

    let title: String
    let body: Body
    var cancelLabel = "Cancel"
    // For a Cancel button that is an answer of its own. Escape and a click outside still only close the card.
    var onCancelButton: (() -> Void)?
    let confirmLabel: String
    var start = Start.unfocused
    var confirmVariant = AppButton.Variant.destructive

    static let unsavedChanges = ConfirmPrompt(
        title: "Unsaved Changes", body: .message("Closing now discards your changes."),
        cancelLabel: "Keep Editing", confirmLabel: "Discard Changes")
}
