import AppKit

// A wrapping bulleted line whose wrapped lines hang at the text, not under the bullet.
final class BulletLabel: NSTextField {
    static let marker = "\u{2022}  "

    init(_ text: String, font: NSFont, color: NSColor) {
        super.init(frame: .zero)
        isEditable = false
        isSelectable = false
        isBordered = false
        drawsBackground = false
        lineBreakMode = .byWordWrapping
        maximumNumberOfLines = 0
        translatesAutoresizingMaskIntoConstraints = false
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.headIndent = (Self.marker as NSString).size(withAttributes: [.font: font]).width
        attributedStringValue = NSAttributedString(
            string: Self.marker + text,
            attributes: [.font: font, .foregroundColor: color, .paragraphStyle: paragraph])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
