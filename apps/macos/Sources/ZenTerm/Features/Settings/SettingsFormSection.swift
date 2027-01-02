import AppKit
import ZenTermCore

class SettingsFormSection: ResettableSettingsSection {
    var landing: SettingsLanding { .top }
    var rows: [SettingsRowDescription] { [] }
    var footerHint: String? { nil }
    private(set) var footer: ModalActionBar?
    var onExitToNav: (() -> Void)?
    var onReset: ((ConfirmPrompt, @escaping (Bool) -> Void, NSView) -> Void)?

    private weak var resetAllButton: AppButton?
    private weak var resetAllMessage: ResetFlashLabel?
    private weak var footerHintLabel: NSTextField?
    private var renderedRows: [LayoutRow] = []
    private var stops: [NSView] = []
    private var unavailableFocusStops: Set<ObjectIdentifier> = []
    private var controlForKey: [String: NSView] = [:]
    private var scalarKeys: [String] = []
    private var refreshers: [() -> Void] = []
    private var integerKeys: Set<String> = []
    private var stepperWrites = StepperWriteGeneration()
    private var invalidStepperKeys: Set<String> = []

    private var pendingApply: (() -> Void)?
    private var applyTimer: DispatchWorkItem?
    private let applyDelay: TimeInterval = 0.18

    private var rowsStack: NSStackView?
    private var groupStack: NSStackView?
    private var lastGroup: NSView?
    private var groupTitles: [String] = []

    func makeDetailView() -> NSView {
        renderedRows = []
        stops = []
        unavailableFocusStops = []
        controlForKey = [:]
        scalarKeys = []
        refreshers = []
        integerKeys = []
        invalidStepperKeys = []
        lastGroup = nil
        groupTitles = []

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = ChromeMetrics.Spacing.s10
        stack.translatesAutoresizingMaskIntoConstraints = false
        rowsStack = stack
        groupStack = nil

        populate()

        let resetAllButton = AppButton(title: "Reset \(navTitle)", variant: .muted)
        let resetAllMessage = ResetFlashLabel()
        self.resetAllButton = resetAllButton
        self.resetAllMessage = resetAllMessage
        resetAllButton.isKeyboardFocusable = true
        resetAllButton.onArrowUp = { [weak self] in self?.moveFocus(-1) }
        resetAllButton.onArrowLeft = { [weak self] in self?.onExitToNav?() }
        resetAllButton.onTab = { [weak self] in self?.moveTab(1) }
        resetAllButton.onBacktab = { [weak self] in self?.moveTab(-1) }
        resetAllButton.onTap = { [weak self] in self?.resetAll() }
        let hint = footerHint.map { SettingsDetail.rowLabel($0, role: .caption, ink: .muted) }
        footerHintLabel = hint
        resetAllMessage.onVisibilityChange = { [weak hint] visible in hint?.isHidden = visible }
        footer = ModalActionBar(leading: [resetAllButton], trailing: [hint, resetAllMessage].compactMap { $0 })
        stops.append(resetAllButton)

        let scroll = SettingsDetail.scroll(for: stack, outset: SettingsDetail.listOutset)
        refreshRows()
        return scroll
    }

    func detailStops() -> [NSView] { stops.filter { isAvailableFocusStop($0) } }

    func setFocusStopAvailable(_ view: NSView, _ available: Bool) {
        if available {
            unavailableFocusStops.remove(ObjectIdentifier(view))
        } else {
            unavailableFocusStops.insert(ObjectIdentifier(view))
        }
    }

    func reapplyTheme() {
        footerHintLabel?.textColor = Theme.current.chrome.ink(.muted)
    }

    func populate() {}

    func addGroup(_ title: String, resettable: Bool = true, preview: NSView? = nil, _ build: () -> Void) {
        guard let stack = rowsStack else { return }
        if resettable { groupTitles.append(title) }
        let group = SettingsGroup(title: title, preview: preview)
        if let preview { refreshers.append { [weak preview] in preview?.needsDisplay = true } }
        stack.addArrangedSubview(group)
        group.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        if let lastGroup { stack.setCustomSpacing(SettingsDetail.groupGap, after: lastGroup) }
        groupStack = group.contentStack
        build()
        groupStack = nil
        lastGroup = group
    }

    func addNumericRow(
        key: String, caption: String, blurb: String?, range: ClosedRange<CGFloat>,
        read: @escaping (GeneralConfig) -> CGFloat, width: CGFloat = 64, integer: Bool = false
    ) {
        scalarKeys.append(key)
        if integer { integerKeys.insert(key) }
        let box = FieldBox(placeholder: LayoutFormat.number(read(GeneralConfig.builtIn)))
        box.field.alignment = .right
        box.setText(fieldText(for: read))
        box.onChange = { [weak self, weak box] in
            guard let self, let box else { return }
            let text = box.text.trimmingCharacters(in: .whitespaces)
            if text.isEmpty {
                self.rowFor(key)?.showMessage(nil)
                self.applyTimer?.cancel()
                self.pendingApply = { [weak self, weak box] in
                    guard let self, let box else { return }
                    self.commitNumeric(key: key, range: range, box: box)
                }
                return
            }
            let isValid = LayoutFormat.parseNumber(text, in: range) != nil
            self.rowFor(key)?.showMessage(isValid ? nil : self.rangeMessage(range))
            if isValid {
                self.scheduleApply { [weak self, weak box] in
                    guard let self, let box else { return }
                    self.commitNumeric(key: key, range: range, box: box)
                }
            } else {
                self.applyTimer?.cancel()
            }
        }
        box.onEndEditing = { [weak self] in self?.flushApply() }
        addRow(
            key: key, caption: caption, description: blurb.map { "\($0), \(rangeText(range))" } ?? rangeText(range),
            control: box, focusStop: box.field, width: width,
            refresh: { [weak self, weak box] in
                guard let self, let box, box.field.currentEditor() == nil else { return }
                box.setText(self.fieldText(for: read))
            })
    }

    func addStepperRow(
        key: String, caption: String, blurb: String?, step: Double, unit: SettingsUnit,
        read readSetting: @escaping (GeneralConfig) -> Double, integer: Bool = false, accessibilityLabel: String? = nil
    ) {
        scalarKeys.append(key)
        let read = { (config: GeneralConfig) in unit.shown(readSetting(config)) }
        let range = unit.shown(ConfigRange.of(key))
        let stepper = NumberStepper(
            range: range, step: step, unit: unit.symbol, value: read(GeneralConfig.current),
            accessibilityLabel: accessibilityLabel ?? caption)
        let commit: (Double) -> Void = { [weak self, weak stepper] value in
            guard let self, let stepper else { return }
            guard !integer || SettingsNumberConversion.isWhole(value) else {
                stepper.setValue(read(GeneralConfig.current))
                self.rowFor(key)?.showMessage("Enter a whole number.")
                return
            }
            let generation = self.stepperWrites.begin(key)
            self.invalidStepperKeys.remove(key)
            self.rowFor(key)?.showMessage(nil)
            self.write(
                key, LayoutFormat.number(CGFloat(unit.written(value))), row: key,
                onSuccess: { [weak self] in _ = self?.stepperWrites.settle(key, generation: generation) },
                onFailure: { [weak self] in
                    guard let self, self.stepperWrites.settle(key, generation: generation) else { return false }
                    self.invalidStepperKeys.insert(key)
                    return true
                })
        }
        stepper.onChange = commit
        stepper.onTypedChange = { [weak self] value in
            self?.stepperWrites.type(value, for: key)
            self?.scheduleApply { [weak self] in
                guard let draft = self?.stepperWrites.takeDraft(for: key) else { return }
                commit(draft)
            }
        }
        stepper.field.onEndEditing = { [weak self, weak stepper] in
            guard let self, let stepper else { return }
            self.flushApply()
            if stepper.field.text.trimmingCharacters(in: .whitespaces).isEmpty {
                let generation = self.stepperWrites.begin(key)
                self.writeOrRemove(
                    key, nil, row: key,
                    onSuccess: { [weak self] in _ = self?.stepperWrites.settle(key, generation: generation) },
                    onFailure: { [weak self] in
                        self?.stepperWrites.settle(key, generation: generation) ?? false
                    })
            } else if self.invalidStepperKeys.remove(key) != nil {
                stepper.setValue(read(GeneralConfig.current))
                self.rowFor(key)?.showMessage(nil)
            }
        }
        stepper.onInvalid = { [weak self] _ in
            self?.stepperWrites.invalidate(key)
            self?.invalidStepperKeys.insert(key)
            let message = self?.rangeMessage(CGFloat(range.lowerBound)...CGFloat(range.upperBound))
            self?.rowFor(key)?.showMessage(message ?? "Enter a valid number.")
        }
        addRow(
            key: key, caption: caption, description: blurb, control: stepper,
            focusStop: stepper.field.field, width: nil,
            refresh: { [weak self, weak stepper] in
                guard let self, let stepper, stepper.field.field.currentEditor() == nil else { return }
                let current = read(GeneralConfig.current)
                guard !self.stepperWrites.isPending(key) else { return }
                stepper.setValue(current)
            })
    }

    func addSegmentedRow(
        key: String, caption: String, blurb: String?, options: [String],
        read: @escaping (GeneralConfig) -> Int, token: @escaping (Int) -> String,
        keeping: @escaping (GeneralConfig) -> [String: String] = { _ in [:] }
    ) {
        scalarKeys.append(key)
        let segmented = SegmentedControl(options: options, selectedIndex: read(GeneralConfig.current)) {
            [weak self] index in
            let value = token(index)
            let kept = keeping(GeneralConfig.current).mapValues { current -> ConfigWriter.ScalarEdit in
                { $0 ?? current }
            }
            self?.persist(
                { try ConfigWriter.apply(scalars: [key: value], edits: kept, configRoot: $0) }, reportKey: key)
        }
        addRow(
            key: key, caption: caption, description: blurb, control: segmented, focusStop: segmented,
            width: nil,
            refresh: { [weak segmented] in segmented?.setSelection(read(GeneralConfig.current)) })
    }

    func addToggleRow(
        key: String, caption: String, blurb: String?, read: @escaping (GeneralConfig) -> Bool,
        enabled: @escaping (GeneralConfig) -> Bool = { _ in true },
        token: @escaping (Bool) -> String = { LayoutFormat.boolToken($0) }
    ) {
        scalarKeys.append(key)
        let toggle = ToggleSwitch(isOn: read(GeneralConfig.current)) { [weak self] on in
            self?.writeOrRemove(key, token(on), row: key)
        }
        toggle.setAccessibilityLabel(caption)
        toggle.isEnabled = enabled(GeneralConfig.current)
        addRow(
            key: key, caption: caption, description: blurb, control: toggle, focusStop: toggle, width: nil,
            refresh: { [weak toggle] in
                toggle?.isEnabled = enabled(GeneralConfig.current)
                toggle?.setOn(read(GeneralConfig.current))
            })
    }

    func addTextRow(
        key: String, caption: String, blurb: String?, placeholder: String,
        read: @escaping (GeneralConfig) -> String, width: CGFloat = 200
    ) {
        scalarKeys.append(key)
        let box = FieldBox(placeholder: placeholder)
        box.setText(read(GeneralConfig.current))
        box.onChange = { [weak self, weak box] in
            guard let self, let box else { return }
            self.scheduleApply { [weak self, weak box] in
                guard let self, let box else { return }
                let text = box.text.trimmingCharacters(in: .whitespaces)
                self.writeOrRemove(key, text.isEmpty ? nil : text, row: key)
            }
        }
        box.onEndEditing = { [weak self] in self?.flushApply() }
        addRow(
            key: key, caption: caption, description: blurb, control: box, focusStop: box.field,
            width: width,
            refresh: { [weak box] in
                guard let box, box.field.currentEditor() == nil else { return }
                box.setText(read(GeneralConfig.current))
            })
    }

    /// Opt-in: theme and accent rows resolve keys through their catalogs, and registering them would widen Reset-all.
    func registerScalarKey(_ key: String) {
        scalarKeys.append(key)
    }

    func addCustomRow(
        key: String, caption: String, description: String?, control: NSView, focusStop: NSView,
        width: CGFloat?, refresh: @escaping () -> Void, leading: NSView? = nil
    ) {
        addRow(
            key: key, caption: caption, description: description, control: control, focusStop: focusStop,
            width: width, refresh: refresh, leading: leading)
    }

    private func addRow(
        key: String, caption: String, description: String?, control: NSView, focusStop: NSView,
        width: CGFloat?, refresh: @escaping () -> Void, leading: NSView? = nil
    ) {
        guard let stack = groupStack ?? rowsStack else { return }
        let row = LayoutRow(
            caption: caption, description: description, control: control, controlWidth: width,
            minimumControlHeight: ChromeMetrics.Height.settingsRow, leading: leading)
        wireControlKeyboard(control)
        renderedRows.append(row)
        stops.append(focusStop)
        controlForKey[key] = control
        refreshers.append(refresh)
        stack.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    private func wireControlKeyboard(_ control: NSView) {
        switch control {
        case let box as FieldBox:
            box.onArrowUp = { [weak self] in self?.moveFocus(-1) }
            box.onArrowDown = { [weak self] in self?.moveFocus(1) }
            box.onArrowLeft = { [weak self] in self?.onExitToNav?() }
            box.onTab = { [weak self] in self?.moveTab(1) }
            box.onBacktab = { [weak self] in self?.moveTab(-1) }
        case let stepper as NumberStepper:
            stepper.field.onArrowUp = { [weak self] in self?.moveFocus(-1) }
            stepper.field.onArrowDown = { [weak self] in self?.moveFocus(1) }
            stepper.onExitToNav = { [weak self] in self?.onExitToNav?() }
            stepper.field.onTab = { [weak self] in self?.moveTab(1) }
            stepper.field.onBacktab = { [weak self] in self?.moveTab(-1) }
        case let seg as SegmentedControl:
            seg.onArrowUp = { [weak self] in self?.moveFocus(-1) }
            seg.onArrowDown = { [weak self] in self?.moveFocus(1) }
            seg.onArrowLeft = { [weak self] in self?.onExitToNav?() }
            seg.onTab = { [weak self] in self?.moveTab(1) }
            seg.onBacktab = { [weak self] in self?.moveTab(-1) }
        case let toggle as ToggleSwitch:
            toggle.onArrowUp = { [weak self] in self?.moveFocus(-1) }
            toggle.onArrowDown = { [weak self] in self?.moveFocus(1) }
            toggle.onArrowLeft = { [weak self] in self?.onExitToNav?() }
            toggle.onTab = { [weak self] in self?.moveTab(1) }
            toggle.onBacktab = { [weak self] in self?.moveTab(-1) }
        case let picker as PickerAnchor:
            picker.onArrowUp = { [weak self] in self?.moveFocus(-1) }
            picker.onArrowDown = { [weak self] in self?.moveFocus(1) }
            picker.onArrowLeft = { [weak self] in self?.onExitToNav?() }
            picker.onTab = { [weak self] in self?.moveTab(1) }
            picker.onBacktab = { [weak self] in self?.moveTab(-1) }
        case let dropdown as Dropdown:
            dropdown.onArrowUp = { [weak self] in self?.moveFocus(-1) }
            dropdown.onArrowDown = { [weak self] in self?.moveFocus(1) }
            dropdown.onArrowLeft = { [weak self] in self?.onExitToNav?() }
            dropdown.onTab = { [weak self] in self?.moveTab(1) }
            dropdown.onBacktab = { [weak self] in self?.moveTab(-1) }
        case let button as AppButton:
            button.onArrowUp = { [weak self] in self?.moveFocus(-1) }
            button.onArrowDown = { [weak self] in self?.moveFocus(1) }
            button.onArrowLeft = { [weak self] in self?.onExitToNav?() }
            button.onTab = { [weak self] in self?.moveTab(1) }
            button.onBacktab = { [weak self] in self?.moveTab(-1) }
        case let list as CheckboxDropdown:
            list.onArrowUp = { [weak self] in self?.moveFocus(-1) }
            list.onArrowDown = { [weak self] in self?.moveFocus(1) }
            list.onArrowLeft = { [weak self] in self?.onExitToNav?() }
            list.onTab = { [weak self] in self?.moveTab(1) }
            list.onBacktab = { [weak self] in self?.moveTab(-1) }
        default:
            break
        }
    }

    private func commitNumeric(key: String, range: ClosedRange<CGFloat>, box: FieldBox) {
        let text = box.text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else {
            writeOrRemove(key, nil, row: key)
            return
        }
        guard var value = LayoutFormat.parseNumber(text, in: range) else { return }
        if integerKeys.contains(key) { value = value.rounded() }
        write(key, LayoutFormat.number(value), row: key)
    }

    func write(
        _ key: String, _ value: String, row: String,
        onSuccess: (() -> Void)? = nil, onFailure: (() -> Bool)? = nil
    ) {
        persist(
            { try ConfigWriter.apply(scalars: [key: value], configRoot: $0) }, reportKey: row,
            onSuccess: onSuccess, onFailure: onFailure)
    }
    func writeOrRemove(
        _ key: String, _ value: String?, row: String,
        onSuccess: (() -> Void)? = nil, onFailure: (() -> Bool)? = nil
    ) {
        if let value {
            write(key, value, row: row, onSuccess: onSuccess, onFailure: onFailure)
        } else {
            persist(
                { try ConfigWriter.apply(removals: [key], configRoot: $0) }, reportKey: row,
                onSuccess: onSuccess, onFailure: onFailure)
        }
    }
    private func resetAll() {
        guard let resetAllButton else { return }
        let plan = SettingsResetPlan(keys: Set(scalarKeys))
        let prompt = SettingsResetPrompt.forPage(landing, groups: groupTitles)
        onReset?(
            prompt,
            { [weak self] confirmed in
                plan.resolve(confirmed: confirmed) { keys in
                    self?.persist(
                        { try ConfigWriter.apply(removals: keys, configRoot: $0) }, reportKey: nil,
                        onSuccess: { [weak self] in self?.resetAllMessage?.flash("Defaults restored.") })
                }
            }, resetAllButton)
    }

    private final func persist(
        _ write: @escaping @Sendable (URL) throws -> Void, reportKey: String?, onSuccess: (() -> Void)? = nil,
        onFailure: (() -> Bool)? = nil
    ) {
        AppConfig.write(write) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success:
                onSuccess?()
                self.refreshRows()
            case .failure(let error):
                guard onFailure?() ?? true else { return }
                for refresher in self.refreshers { refresher() }
                (reportKey.flatMap(self.rowFor) ?? self.renderedRows.first)?.showMessage(
                    "Couldn't write config: \(error.localizedDescription)")
            }
        }
    }

    /// Skips a row showing a `.failure`: an unrelated write does not resolve what the user just did.
    private func refreshRows() {
        for refresher in refreshers { refresher() }
        let diagnostics = LoadedConfig.current.diagnostics
        for key in scalarKeys {
            guard let row = rowFor(key), row.messageKind != .failure else { continue }
            row.showMessage(diagnostics.first { $0.scope == .setting(key: key) }?.message, kind: .diagnostic)
        }
    }

    private func scheduleApply(_ block: @escaping () -> Void) {
        pendingApply = block
        applyTimer?.cancel()
        let token = DispatchWorkItem { [weak self] in self?.runPending() }
        applyTimer = token
        DispatchQueue.main.asyncAfter(deadline: .now() + applyDelay, execute: token)
    }

    private func flushApply() {
        applyTimer?.cancel()
        runPending()
    }

    private func runPending() {
        applyTimer = nil
        let block = pendingApply
        pendingApply = nil
        block?()
    }

    private func fieldText(for read: (GeneralConfig) -> CGFloat) -> String {
        let current = read(GeneralConfig.current)
        return current != read(GeneralConfig.builtIn) ? LayoutFormat.number(current) : ""
    }

    private func rangeMessage(_ range: ClosedRange<CGFloat>) -> String {
        "Enter a number in \(rangeText(range))."
    }

    private func rangeText(_ range: ClosedRange<CGFloat>) -> String {
        "\(LayoutFormat.number(range.lowerBound))–\(LayoutFormat.number(range.upperBound))"
    }

    private func moveFocus(_ delta: Int) {
        let visible = stops.filter { isAvailableFocusStop($0) }
        let window = stops.first?.window
        let anchor = focusAnchor(in: stops, visible: visible, delta: delta, window: window)
        SettingsDetail.moveFocus(stops: visible, from: anchor, delta: delta) { [renderedRows] target in
            renderedRows.first { target.isDescendant(of: $0) } ?? target
        }
    }

    private func moveTab(_ delta: Int) {
        let visible = stops.filter { isAvailableFocusStop($0) }
        let window = stops.first?.window
        let anchor = focusAnchor(in: stops, visible: visible, delta: delta, window: window)
        if delta < 0, anchor == 0 {
            onExitToNav?()
            return
        }
        SettingsDetail.moveFocus(stops: visible, from: anchor, delta: delta, wrap: true) { [renderedRows] target in
            renderedRows.first { target.isDescendant(of: $0) } ?? target
        }
    }

    private func isAvailableFocusStop(_ view: NSView) -> Bool {
        !view.isHidden && !unavailableFocusStops.contains(ObjectIdentifier(view))
            && view.acceptsFirstResponder
    }

    static func focusAnchorIndex(available: [Bool], current: Int, delta: Int) -> Int? {
        guard available.indices.contains(current) else { return nil }
        let before = available[..<current].filter { $0 }.count
        return delta > 0 ? before - 1 : before
    }

    private func focusAnchor(in all: [NSView], visible: [NSView], delta: Int, window: NSWindow?) -> Int? {
        if let anchor = visible.firstIndex(where: { KeyboardFocus.isFocused($0, in: window) }) { return anchor }
        guard let current = all.firstIndex(where: { KeyboardFocus.isFocused($0, in: window) }) else { return nil }
        return Self.focusAnchorIndex(
            available: all.map(isAvailableFocusStop), current: current, delta: delta)
    }

    func focusRow(_ row: SettingsRowDescription) {
        guard let target = rowFor(row.focusKey) ?? row.settingKey.flatMap(rowFor) else { return }
        if let stop = detailStops().first(where: { $0.isDescendant(of: target) }) {
            stop.window?.makeFirstResponder(stop)
        }
        KeyboardFocus.reveal(target, among: renderedRows)
    }

    func rowFor(_ key: String) -> LayoutRow? {
        guard let control = controlForKey[key] else { return nil }
        return renderedRows.first { control.isDescendant(of: $0) }
    }
}
