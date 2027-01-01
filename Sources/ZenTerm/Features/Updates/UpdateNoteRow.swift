import AppKit
import ZenTermCore

// One release note: a mark beside a title and its sentence, or an older feed's bullet as it was written.
final class UpdateNoteRow: NSView, ThemeReapplying {
    private let note: ReleaseNote
    private var content: NSView?

    init(_ note: ReleaseNote) {
        self.note = note
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func reapplyTheme() {
        content?.removeFromSuperview()
        let view = makeContent(Theme.current.chrome)
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        NSLayoutConstraint.activate([
            view.leadingAnchor.constraint(equalTo: leadingAnchor),
            view.trailingAnchor.constraint(equalTo: trailingAnchor),
            view.topAnchor.constraint(equalTo: topAnchor),
            view.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        content = view
    }

    private func makeContent(_ chrome: ChromeTheme) -> NSView {
        switch note {
        case .plain(let text):
            return BulletLabel(text, font: ChromeType.font(.body), color: chrome.ink(.subtle))
        case .highlight(let title, let sentence, let mark):
            return highlight(title: title, sentence: sentence, mark: mark, chrome)
        }
    }

    private func highlight(title: String, sentence: String, mark: ReleaseNote.Mark, _ chrome: ChromeTheme) -> NSView {
        let glyph = GlyphView()
        let image = BrandMark.image(mark.rawValue)
        image?.size = NSSize(width: ChromeMetrics.Icon.slot, height: ChromeMetrics.Icon.slot)
        glyph.image = image
        glyph.contentTintColor = chrome.ink(.subtle)
        glyph.setAccessibilityElement(false)
        let text = NSStackView(views: [
            label(title, weight: .semibold, color: chrome.ink(.normal)),
            label(sentence, weight: .regular, color: chrome.ink(.subtle)),
        ])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = ChromeMetrics.Spacing.s2
        let row = NSView()
        for view in [glyph, text] {
            view.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(view)
        }
        NSLayoutConstraint.activate([
            glyph.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            glyph.topAnchor.constraint(equalTo: row.topAnchor),
            glyph.widthAnchor.constraint(equalToConstant: ChromeMetrics.Icon.slot),
            glyph.heightAnchor.constraint(equalToConstant: ChromeMetrics.Icon.slot),
            text.leadingAnchor.constraint(equalTo: glyph.trailingAnchor, constant: ChromeMetrics.Spacing.s12),
            text.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            text.topAnchor.constraint(equalTo: row.topAnchor),
            text.bottomAnchor.constraint(equalTo: row.bottomAnchor),
        ])
        return row
    }

    private func label(_ text: String, weight: ChromeType.Weight, color: NSColor) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.isSelectable = false
        label.font = ChromeType.font(.body, weight: weight)
        label.textColor = color
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }
}
