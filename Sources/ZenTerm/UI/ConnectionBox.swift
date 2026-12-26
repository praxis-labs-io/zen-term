import AppKit

// A filled box for one connection: its state word, its address in mono, one action, and a line that is never empty.
final class ConnectionBox: NSView, ThemeReapplying {
    let action = AppButton(title: "", variant: .muted)
    private let message = FormMessageLine()
    private let row = NSStackView()
    private let stack = NSStackView()
    private weak var promptActions: ModalActionBar?
    private let innerWidthOffset = -2 * ChromeMetrics.Spacing.controlInset
    private weak var prompt: NSView?
    private let wordLabel = NSTextField(labelWithString: "")
    private let addressLabel = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = ChromeMetrics.Radius.control

        wordLabel.font = ChromeType.font(.small, weight: .semibold)
        addressLabel.font = ChromeType.font(.small, face: .mono)
        addressLabel.lineBreakMode = .byTruncatingMiddle
        addressLabel.isSelectable = true
        for label in [wordLabel, addressLabel] {
            label.maximumNumberOfLines = 1
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let labels = NSStackView(views: [wordLabel, addressLabel])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = ChromeMetrics.Spacing.s2
        action.sitsOnFill = true
        action.isKeyboardFocusable = true
        message.wantsLayer = true
        action.setContentCompressionResistancePriority(.required, for: .horizontal)
        action.setContentHuggingPriority(.required, for: .horizontal)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        row.addArrangedSubview(labels)
        row.addArrangedSubview(spacer)
        row.addArrangedSubview(action)
        row.detachesHiddenViews = true
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = ChromeMetrics.Spacing.s8

        stack.addArrangedSubview(row)
        stack.addArrangedSubview(message)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = ChromeMetrics.Spacing.s8
        stack.detachesHiddenViews = true
        stack.edgeInsets = NSEdgeInsets(
            top: ChromeMetrics.Spacing.controlInset, left: ChromeMetrics.Spacing.controlInset,
            bottom: ChromeMetrics.Spacing.controlInset, right: ChromeMetrics.Spacing.controlInset)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        for view in [row, message] {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: innerWidthOffset).isActive = true
        }
        reapplyTheme()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func setPrompt(_ view: NSView?, actions: ModalActionBar? = nil) {
        promptActions?.removeFromSuperview()
        promptActions = actions
        if let actions {
            actions.detachesHiddenViews = true
            actions.setContentCompressionResistancePriority(.required, for: .horizontal)
            row.addArrangedSubview(actions)
        }
        prompt?.removeFromSuperview()
        prompt = view
        action.isHidden = view != nil
        message.isHidden = view != nil
        guard let view else { return }
        stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: innerWidthOffset).isActive = true
    }

    var word: String { wordLabel.stringValue }
    var address: String { addressLabel.stringValue }
    var line: String? { message.message }
    var lineTone: FormErrorLabel.Tone { message.tone }
    var isWorking: Bool { message.isWorking }

    // The line dissolves to new text, and the box never resizes for it unless the text wraps.
    func show(word: String, address: String, line: String, tone: FormErrorLabel.Tone, working: Bool) {
        wordLabel.stringValue = word
        addressLabel.stringValue = address
        addressLabel.toolTip = address
        guard line != message.message || tone != message.tone || working != message.isWorking else { return }
        if let layer = message.layer, !message.isHidden { Motion.crossfade(layer) }
        if working { message.showProgress(line) } else { message.show(line, tone: tone) }
    }

    func reapplyTheme() {
        let chrome = Theme.current.chrome
        layer?.backgroundColor = chrome.fill(.rest).cgColor
        wordLabel.textColor = chrome.ink(.normal)
        addressLabel.textColor = chrome.ink(.muted)
        action.reapplyTheme()
        message.reapplyTheme()
    }
}
