import AppKit

final class NumberStepper: NSView, ThemeReapplying {
    enum HeldPress { case inside, outside, ended }

    private var number: StepperValue
    private let clock: MainClock
    private let heldPress: (IconButton) -> HeldPress
    let minus: IconButton
    let plus: IconButton
    private let unitLabel: NSTextField
    private var stopRepeat: MainClock.Cancel?
    private var valid = true
    private let fieldWidthConstraint: NSLayoutConstraint
    let field: FieldBox
    var onChange: ((Double) -> Void)?
    var onTypedChange: ((Double) -> Void)?
    var onInvalid: ((String) -> Void)?
    var onExitToNav: (() -> Void)?
    var value: Double { number.value }
    var isEnabled = true {
        didSet {
            if !isEnabled { endRepeating() }
            field.field.isEnabled = isEnabled
            setAccessibilityEnabled(isEnabled)
            updateControls()
        }
    }

    init(
        range: ClosedRange<Double>, step: Double, unit: String, value: Double,
        accessibilityLabel: String = "Value", clock: MainClock = TimerClock(),
        heldPress: @escaping (IconButton) -> HeldPress = { NumberStepper.heldPress(on: $0) }
    ) {
        self.clock = clock
        self.heldPress = heldPress
        number = StepperValue(range: range, step: step, value: value)
        unitLabel = NSTextField(labelWithString: unit)
        let field = FieldBox(placeholder: "", suffix: unitLabel)
        self.field = field
        fieldWidthConstraint = field.widthAnchor.constraint(equalToConstant: ChromeMetrics.ControlWidth.stepperValue)
        minus = IconButton(symbol: "minus", accessibilityLabel: "Decrease \(accessibilityLabel)", restInk: .muted) {}
        plus = IconButton(symbol: "plus", accessibilityLabel: "Increase \(accessibilityLabel)", restInk: .muted) {}
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityElement(true)
        setAccessibilityRole(.incrementor)
        setAccessibilityLabel(accessibilityLabel)
        field.field.setAccessibilityLabel(accessibilityLabel)
        field.field.alignment = .right
        field.field.font = ChromeType.font(.body, face: .digits)
        field.field.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        fieldWidthConstraint.isActive = true
        field.onChange = { [weak self] in self?.typedValueChanged() }
        field.onPlainArrowLeft = { [weak self] in
            guard let self, self.isEnabled, self.valid else { return false }
            if self.advance(-1) { return true }
            guard let onExitToNav = self.onExitToNav else { return false }
            onExitToNav()
            return true
        }
        field.onPlainArrowRight = { [weak self] in
            guard let self, self.isEnabled, self.valid else { return false }
            return self.advance(1)
        }
        field.onArrowLeft = { [weak self] in self?.onExitToNav?() }
        field.setText(number.text)

        minus.onClick = { [weak self] in self?.advance(-1) }
        plus.onClick = { [weak self] in self?.advance(1) }
        minus.onPress = { [weak self] in self?.beginRepeating(-1) }
        plus.onPress = { [weak self] in self?.beginRepeating(1) }
        minus.onRelease = { [weak self] in self?.endRepeating() }
        plus.onRelease = { [weak self] in self?.endRepeating() }

        unitLabel.font = ChromeType.font(.caption)
        reapplyTheme()
        let stack = NSStackView(views: [minus, field, plus])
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
        updateControls()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func reapplyTheme() {
        unitLabel.textColor = Theme.current.chrome.ink(isEnabled ? .muted : .faint)
    }

    func setValue(_ value: Double) {
        number = StepperValue(range: number.range, step: number.step, value: value)
        valid = true
        field.setText(number.text)
        updateControls()
    }

    override func accessibilityValue() -> Any? { NSNumber(value: value) }
    override func accessibilityPerformIncrement() -> Bool { advance(1) }
    override func accessibilityPerformDecrement() -> Bool { advance(-1) }

    @discardableResult
    private func advance(_ direction: Int) -> Bool {
        guard isEnabled, valid, number.advance(direction) else { return false }
        field.setText(number.text)
        updateControls()
        onChange?(value)
        return true
    }

    private func typedValueChanged() {
        if let event = NSApp.currentEvent, event.type == .keyDown,
            event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
            let key = event.characters, key == "+" || key == "-"
        {
            field.setText(number.text)
            valid = true
            if !advance(key == "+" ? 1 : -1) { updateControls() }
            return
        }
        let text = field.text
        valid = number.type(text)
        updateControls()
        if valid { (onTypedChange ?? onChange)?(value) } else { onInvalid?(text) }
    }

    private func beginRepeating(_ direction: Int) {
        endRepeating()
        scheduleRepeat(direction, after: NSEvent.keyRepeatDelay)
    }

    private func scheduleRepeat(_ direction: Int, after delay: TimeInterval) {
        stopRepeat = clock.schedule(after: delay) { [weak self] in self?.repeatStep(direction) }
    }

    private func repeatStep(_ direction: Int) {
        switch heldPress(direction < 0 ? minus : plus) {
        case .inside: guard advance(direction), stopRepeat != nil else { return endRepeating() }
        case .outside: break
        case .ended: return endRepeating()
        }
        scheduleRepeat(direction, after: NSEvent.keyRepeatInterval)
    }

    static func heldPress(on button: IconButton) -> HeldPress {
        guard button.window?.isKeyWindow == true, !button.isHiddenOrHasHiddenAncestor,
            NSEvent.pressedMouseButtons & 1 != 0
        else { return .ended }
        return button.pointerIsInside ? .inside : .outside
    }

    private func endRepeating() {
        stopRepeat?()
        stopRepeat = nil
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { endRepeating() }
        super.viewWillMove(toWindow: newWindow)
    }

    static func fieldWidth(textWidth: CGFloat, suffixWidth: CGFloat) -> CGFloat {
        let contentWidth =
            textWidth + suffixWidth + ChromeMetrics.Spacing.s2
            + ChromeMetrics.Spacing.s4
            + (ChromeMetrics.Spacing.s6 * 2)
        return min(
            max(ChromeMetrics.ControlWidth.stepperValue, ceil(contentWidth)),
            ChromeMetrics.ControlWidth.stepperMax)
    }

    private func updateControls() {
        minus.isEnabled = isEnabled && valid && value > number.range.lowerBound
        plus.isEnabled = isEnabled && valid && value < number.range.upperBound
        let textWidth = (field.text as NSString).size(
            withAttributes: [.font: field.field.font ?? ChromeType.font(.body)]).width
        fieldWidthConstraint.constant = Self.fieldWidth(
            textWidth: textWidth,
            suffixWidth: unitLabel.intrinsicContentSize.width)
        setAccessibilityValueDescription("\(field.text) \(unitLabel.stringValue)")
        reapplyTheme()
    }

    #if DEBUG
        func forceFocusForGallery() { field.forceFocusForGallery() }
    #endif
}
