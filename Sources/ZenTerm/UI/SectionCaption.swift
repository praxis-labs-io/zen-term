import AppKit

// Rebuilds its own string on a theme swap because a color baked into an attributed run never recolors.
final class SectionCaption: NSTextField, ThemeReapplying {
    var text: String {
        didSet { if text != oldValue { reapplyTheme() } }
    }
    private let isRequired: Bool
    // A state word after the caption, such as an offline machine's Not Connected. Both then read faint.
    var stateWord: String? {
        didSet { if stateWord != oldValue { reapplyTheme() } }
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
        let ink = Theme.current.chrome.ink(stateWord == nil ? .muted : .faint)
        let caption = NSMutableAttributedString(
            string: isRequired ? text + " ✳" : text,
            attributes: [.font: ChromeType.sectionLabel, .foregroundColor: ink])
        if let stateWord {
            caption.append(
                NSAttributedString(
                    string: " ", attributes: [.font: ChromeType.sectionLabel, .kern: ChromeMetrics.Spacing.s4]))
            caption.append(
                NSAttributedString(
                    string: stateWord, attributes: [.font: ChromeType.sectionLabel, .foregroundColor: ink]))
        }
        attributedStringValue = caption
    }
}
