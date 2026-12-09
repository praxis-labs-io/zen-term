import AppKit

// Rebuilds its own string on a theme swap because a color baked into an attributed run never recolors.
final class SectionCaption: NSTextField, ThemeReapplying {
    var text: String {
        didSet { if text != oldValue { reapplyTheme() } }
    }
    private let isRequired: Bool
    var isFaint = false {
        didSet { if isFaint != oldValue { reapplyTheme() } }
    }

    init(_ text: String, required: Bool = false) {
        self.text = text
        self.isRequired = required
        super.init(frame: .zero)
        isEditable = false
        isSelectable = false
        isBordered = false
        drawsBackground = false
        translatesAutoresizingMaskIntoConstraints = false
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func reapplyTheme() {
        attributedStringValue = NSAttributedString(
            string: isRequired ? text + " ✳" : text,
            attributes: [
                .font: ChromeType.sectionLabel, .foregroundColor: Theme.current.chrome.ink(isFaint ? .faint : .muted),
            ])
    }
}
