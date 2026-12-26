import AppKit

final class InlineRenameField: NSTextField, NSTextFieldDelegate, ThemeReapplying {
    private let placeholder: String
    private let initialTitle: String
    private var onFinish: ((String?, Bool) -> Void)?

    init(
        title: String, placeholder: String, font: NSFont?, alignment: NSTextAlignment,
        onFinish: @escaping (String?, Bool) -> Void
    ) {
        self.placeholder = placeholder
        initialTitle = title
        self.onFinish = onFinish
        super.init(frame: .zero)
        isBordered = false
        isEditable = true
        wantsLayer = true
        layer?.cornerRadius = ChromeMetrics.Radius.control
        drawsBackground = false
        focusRingType = .none
        stringValue = title
        self.font = font
        self.alignment = alignment
        makeSingleLine()
        delegate = self
        setAccessibilityLabel("Name")
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func focus() {
        guard window?.makeFirstResponder(self) == true else { return finish(nil, refocus: false) }
        currentEditor()?.selectAll(nil)
    }

    func cancel() { finish(nil, refocus: false) }

    func reapplyTheme() {
        let chrome = Theme.current.chrome
        FieldChrome.apply(to: self, isFocused: true)
        textColor = chrome.ink(.normal)
        placeholderAttributedString = NSAttributedString(
            string: placeholder, attributes: [.foregroundColor: chrome.ink(.muted)])
        applyThemedEditor()
    }

    private func finish(_ name: String?, refocus: Bool) {
        let callback = onFinish
        onFinish = nil
        callback?(name, refocus)
    }

    func controlTextDidEndEditing(_ notification: Notification) { cancel() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            if !KeyboardFocus.isKeyRepeating {
                let title = textView.string
                finish(title == initialTitle ? nil : title, refocus: true)
            }
        case #selector(NSResponder.cancelOperation(_:)):
            finish(nil, refocus: true)
        default:
            return false
        }
        return true
    }
}
