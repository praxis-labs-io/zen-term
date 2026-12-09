import AppKit

// A form's one message line, led by a spinner while the form works.
final class FormMessageLine: NSStackView, ThemeReapplying {
    private let spinner = Spinner()
    private let label = FormErrorLabel()

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        orientation = .horizontal
        alignment = .centerY
        spacing = ChromeMetrics.Spacing.s6
        detachesHiddenViews = true
        spinner.isHidden = true
        addArrangedSubview(spinner)
        addArrangedSubview(label)
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    var message: String? { isHidden ? nil : label.stringValue }
    var tone: FormErrorLabel.Tone { label.tone }
    var isWorking: Bool { spinner.isSpinning }

    func showProgress(_ message: String) {
        setSpinning(true)
        label.show(message, tone: .muted)
        isHidden = false
    }

    func show(_ message: String, tone: FormErrorLabel.Tone = .destructive) {
        setSpinning(false)
        label.show(message, tone: tone)
        isHidden = false
    }

    func clear() {
        setSpinning(false)
        label.clear()
        isHidden = true
    }

    func reapplyTheme() {
        label.reapplyTheme()
        spinner.reapplyTheme()
    }

    private func setSpinning(_ spinning: Bool) {
        spinner.isSpinning = spinning
        spinner.isHidden = !spinning
    }
}
