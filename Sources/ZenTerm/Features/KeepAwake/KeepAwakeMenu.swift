import AppKit

// One window's Keep Awake surfaces: the footer indicator, its popover, and the collapsed sidebar's dot.
final class KeepAwakeMenu {
    private let keepAwake: KeepAwake
    private let controls: KeepAwakeControls
    private let indicator: KeepAwakeIndicator
    private let clock: MainClock
    private let onRefused: (KeepAwake.Refusal) -> Void
    private let onActivityChanged: (IconButton.Activity?) -> Void
    private lazy var popover: ListPopover = {
        let popover = ListPopover(anchor: indicator, anchorToggles: true)
        popover.onSelfClose = { [weak self] in self?.didClose() }
        return popover
    }()
    private var form: PopoverForm?
    private var toggle: ToggleSwitch?
    private var scope: SegmentedControl?
    private var observer: NSObjectProtocol?
    var onOpenChanged: (Bool) -> Void = { _ in }
    private var cancelTick: MainClock.Cancel?

    init(
        keepAwake: KeepAwake, indicator: KeepAwakeIndicator, clock: MainClock,
        onRefused: @escaping (KeepAwake.Refusal) -> Void,
        onActivityChanged: @escaping (IconButton.Activity?) -> Void
    ) {
        self.keepAwake = keepAwake
        controls = KeepAwakeControls(keepAwake: keepAwake)
        self.indicator = indicator
        self.clock = clock
        self.onRefused = onRefused
        self.onActivityChanged = onActivityChanged
        indicator.onClick = { [weak self] in self?.togglePopover() }
        observer = NotificationCenter.default.addObserver(
            forName: .keepAwakeDidChange, object: keepAwake, queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    func shutdown() {
        onOpenChanged = { _ in }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        cancelTick?()
        cancelTick = nil
        close()
    }

    var isOpen: Bool { popover.isOpen }

    func togglePopover() {
        guard !popover.isOpen else { return close() }
        let toggle = ToggleSwitch(isOn: controls.isOn) { [weak self] in self?.flip($0) }
        let scope = SegmentedControl(options: KeepAwakeControls.displayOptions, fillsWidth: true) { [weak self] in
            self?.chooseDisplay($0)
        }
        let form = PopoverForm(
            header: PopoverForm.Header(symbol: KeepAwakeIndicator.cupSymbol, title: "Keep Awake", control: toggle),
            status: controls.status(now: clock.now),
            sections: [PopoverForm.Section(caption: "Keep awake", control: scope)],
            checklistCaption: "Until", rows: controls.rows
        ) { [weak self] in self?.choose($0) }
        self.toggle = toggle
        self.scope = scope
        self.form = form
        syncControls()
        popover.open(content: form)
        guard popover.isOpen else { return didClose() }
        if let row = controls.openingHighlight { form.highlightedRow = row }
        form.takeFocus()
        indicator.isActive = true
        onOpenChanged(true)
    }

    var formForTesting: PopoverForm? { form }
    var toggleForTesting: ToggleSwitch? { toggle }
    var scopeForTesting: SegmentedControl? { scope }

    func close() {
        popover.close()
        didClose()
    }

    private func didClose() {
        let wasOpen = form != nil && indicator.isActive
        form = nil
        toggle = nil
        scope = nil
        indicator.isActive = false
        if wasOpen { onOpenChanged(false) }
    }

    private func flip(_ on: Bool) {
        if let refusal = controls.flip(on) { onRefused(refusal) }
        refresh()
    }

    private func choose(_ index: Int) {
        if let refusal = controls.choose(index) { onRefused(refusal) }
        refresh()
    }

    private func chooseDisplay(_ selection: Int) {
        controls.chooseDisplay(selection)
        refresh()
    }

    private func refresh() {
        let now = clock.now
        let hold = keepAwake.hold
        let isOn = keepAwake.isOn
        let isBatteryLow = isOn && KeepAwakeSummary.isBatteryLow(keepAwake.battery, stop: keepAwake.batteryStop)
        let detail =
            hold.map { KeepAwakeSummary.footerDetail(hold: $0, activeCount: keepAwake.activeCount, now: now) }
            ?? KeepAwakeSummary.paneDetail(count: keepAwake.paneHolds.count)
        indicator.render(
            KeepAwakeIndicator.Content(
                isOn: isOn, keepsDisplayOn: keepAwake.holdsDisplay, detail: detail, isBatteryLow: isBatteryLow))
        onActivityChanged(isOn ? isBatteryLow ? .warning : .live : nil)
        scheduleTick(hold: hold, now: now)
        guard let form, popover.isOpen else { return }
        syncControls()
        form.render(status: controls.status(now: now), rows: controls.rows, in: popover)
    }

    private func scheduleTick(hold: KeepAwake.Hold?, now: Date) {
        cancelTick?()
        cancelTick = nil
        guard let hold, let delay = KeepAwakeSummary.nextChange(hold: hold, now: now) else { return }
        cancelTick = clock.schedule(after: delay) { [weak self] in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    private func syncControls() {
        toggle?.setOn(controls.isOn)
        scope?.setSelection(controls.displaySelection)
        form?.setHeaderAccented(controls.isOn)
    }
}
