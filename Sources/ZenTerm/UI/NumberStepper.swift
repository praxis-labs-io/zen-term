import AppKit

final class NumberStepper: NSView, NSTextFieldDelegate {
    let allowedRange: ClosedRange<Double>
    let step: Double
    let unit: String
    private(set) var value: Double

    var onChange: ((Double) -> Void)?
    var onInvalid: ((String) -> Void)?
    var onArrowLeft: (() -> Void)?
    var onArrowRight: (() -> Void)?
    var onTab: (() -> Void)?
    var onBacktab: (() -> Void)?
    var isEnabled = true {
        didSet {
            field.field.isEnabled = isEnabled
            setAccessibilityEnabled(isEnabled)
            updateButtonStates()
        }
    }

    private let field: FieldBox
    private let minus: IconButton
    private let plus: IconButton
    private var repeatTimer: Timer?
    private var repeatDirection = 0

    init(
        range: ClosedRange<Double>, step: Double, unit: String, value: Double,
        accessibilityLabel: String = "Value"
    ) {
        precondition(range.lowerBound <= range.upperBound)
        precondition(step > 0)
        allowedRange = range
        self.step = step
        self.unit = unit
        self.value = min(max(value, range.lowerBound), range.upperBound)
        field = FieldBox(placeholder: "")
        minus = IconButton(
            symbol: "minus", accessibilityLabel: "Decrease \(unit)",
            restsFilled: false,
            restInk: .muted
        ) {}
        plus = IconButton(
            symbol: "plus", accessibilityLabel: "Increase \(unit)",
            restsFilled: false,
            restInk: .muted
        ) {}
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        field.field.setAccessibilityLabel(accessibilityLabel)
        field.field.alignment = .right
        field.field.font = ChromeType.font(.body, face: .digits)
        field.widthAnchor.constraint(equalToConstant: ChromeMetrics.ControlWidth.number).isActive = true
        field.onChange = { [weak self] in self?.typedValueChanged() }
        field.onEndEditing = { [weak self] in self?.validateCurrentText() }
        field.onArrowUp = { [weak self] in self?.step(by: 1) }
        field.onArrowDown = { [weak self] in self?.step(by: -1) }
        field.onArrowLeft = { [weak self] in self?.onArrowLeft?() }
        field.onArrowRight = { [weak self] in self?.onArrowRight?() }
        field.onTab = { [weak self] in self?.onTab?() }
        field.onBacktab = { [weak self] in self?.onBacktab?() }
        field.setText(formatted(self.value))

        minus.onClick = { [weak self] in self?.step(by: -1) }
        plus.onClick = { [weak self] in self?.step(by: 1) }
        minus.onPress = { [weak self] in self?.beginRepeating(direction: -1) }
        plus.onPress = { [weak self] in self?.beginRepeating(direction: 1) }
        minus.onRelease = { [weak self] in self?.endRepeating() }
        plus.onRelease = { [weak self] in self?.endRepeating() }

        let unitLabel = NSTextField(labelWithString: unit)
        unitLabel.font = ChromeType.font(.body)
        unitLabel.textColor = Theme.current.chrome.ink(.muted)
        unitLabel.setAccessibilityElement(true)
        unitLabel.setAccessibilityLabel(unit)
        let stack = NSStackView(views: [minus, field, unitLabel, plus])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = ChromeMetrics.Spacing.s4
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: ChromeMetrics.Height.control),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        updateButtonStates()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func setText(_ text: String) {
        field.setText(text)
        typedValueChanged()
    }

    func step(by direction: Int) {
        guard direction != 0 else { return }
        let next = min(max(value + (step * Double(direction)), allowedRange.lowerBound), allowedRange.upperBound)
        guard next != value else { return }
        value = next
        field.setText(formatted(next))
        onChange?(next)
        updateButtonStates()
    }

    private func typedValueChanged() {
        let text = field.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let typed = Double(text), allowedRange.contains(typed) else {
            onInvalid?(text)
            updateButtonStates()
            return
        }
        value = typed
        onChange?(typed)
        updateButtonStates()
    }

    private func validateCurrentText() {
        typedValueChanged()
    }

    private func beginRepeating(direction: Int) {
        endRepeating()
        repeatDirection = direction
        repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.step(by: direction)
            self.repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
                self?.step(by: direction)
            }
        }
    }

    private func endRepeating() {
        repeatTimer?.invalidate()
        repeatTimer = nil
        repeatDirection = 0
    }

    private func updateButtonStates() {
        let text = field.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let valid = Double(text).map(allowedRange.contains) ?? false
        minus.isEnabled = isEnabled && valid && value > allowedRange.lowerBound
        plus.isEnabled = isEnabled && valid && value < allowedRange.upperBound
    }

    #if DEBUG
        func forceFocusForGallery() { field.forceFocusForGallery() }
    #endif

    private func formatted(_ number: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 6
        return formatter.string(from: NSNumber(value: number)) ?? String(number)
    }

    deinit { repeatTimer?.invalidate() }
}
