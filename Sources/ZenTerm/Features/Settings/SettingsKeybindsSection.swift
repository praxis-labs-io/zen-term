import AppKit
import ZenTermCore

final class SettingsKeybindsSection: ResettableSettingsSection {
    var landing: SettingsLanding { .shortcuts }
    var rows: [SettingsRowDescription] { Self.rowDescriptions }
    static let rowDescriptions: [SettingsRowDescription] = groups.flatMap { group, actions in
        actions.map {
            .init(name: CommandCatalog.title(for: $0), group: group, focusKey: String(describing: $0))
        }
    }
    private(set) var footer: ModalActionBar?
    var onExitToNav: (() -> Void)?
    var onReset: ((ConfirmPrompt, @escaping (Bool) -> Void, NSView) -> Void)?

    static let groups: [(String, [KeyAction])] = [
        ("Panes", .commands(.splitHorizontal, .splitVertical, .splitBestFit, .closePane, .toggleFocusMode, .dockFloat)),
        ("Pages", PagePlacement.allCases.map { .command($0.command) } + .commands(.editAddress)),
        (
            "Scrollback",
            .commands(
                .toggleScrollMode, .scrollToTop, .scrollToBottom, .scrollPageUp, .scrollPageDown,
                .jumpToPreviousPrompt, .jumpToNextPrompt, .scrollToSelection)
        ),
        ("Find", .commands(.toggleSearch, .searchSelection, .searchNext, .searchPrevious)),
        (
            "Screen",
            .commands(.clearScreen, .pasteSelection, .writeScreenFile, .writeScreenFileCopy, .writeScreenFileOpen)
        ),
        ("Navigation", .commands(.navLeft, .navDown, .navUp, .navRight, .prevPane, .nextPane)),
        ("Resize", .commands(.resizeLeft, .resizeDown, .resizeUp, .resizeRight)),
        (
            "Layout",
            PaneRearrangement.allCases.map { .command($0.command) }
                + .commands(
                    .movePaneTo, .movePaneToNewTab, .movePaneToBottomDrawer, .movePaneToRightDrawer,
                    .movePaneToScratch, .movePaneToLayout, .movePaneToFloat)
        ),
        ("Machines", .commands(.prevMachine, .nextMachine) + (0...9).map { .selectMachine($0) }),
        (
            "Workspaces",
            .commands(
                .toggleWorkspacePicker, .newWorkspace, .createWorktree, .removeWorktree, .prevWorkspace,
                .nextWorkspace)
                + (1...9).map { .selectWorkspace($0) }
                + .commands(
                    .moveWorkspaceUp, .moveWorkspaceDown, .renameWorkspace, .closeWorkspace, .nextWaitingAgent,
                    .toggleAgentPicker)
        ),
        (
            "Tabs",
            .commands(
                .newTab, .newWindow, .prevTab, .nextTab, .moveTabLeft, .moveTabRight, .moveTabTo, .renameTab,
                .closeTab)
                + (1...9).map { .selectTab($0) }
        ),
        (
            "Window",
            .commands(
                .toggleSidebar, .focusSidebar, .peekSidebar, .fillScreen, .closeWindow, .dismissToast,
                .dismissAllToasts)
        ),
        ("Drawers", .commands(.toggleBottomDrawer, .toggleRightDrawer)),
        (
            "Keep Awake",
            .commands(
                .keepAwake, .keepAwakeOff, .keepAwakeUntilAgentsFinish, .keepAwakeForOneHour, .keepAwakeDisplay)
        ),
        (
            "Surfaces & Tools",
            [.toggleFloat(ToolFloat.scratch.id)] + .commands(.toggleCommandPalette, .newToolFloat, .openSettings)
        ),
    ]

    private let recorder: ShortcutRecorder
    private var desired = KeymapOverrides()
    private var renderedRows: [KeybindRow] = []
    private weak var resetAllButton: AppButton?
    private weak var detailScroll: NSScrollView?
    private weak var capturingRow: KeybindRow?
    private weak var resetAllMessage: ResetFlashLabel?
    private var configObserver: NSObjectProtocol?
    private var scrollObserver: NSObjectProtocol?
    private var voiceOverObserver: NSKeyValueObservation?

    init(capturer: KeybindCapturing?) {
        recorder = ShortcutRecorder(capturer: capturer)
        configObserver = NotificationCenter.default.addObserver(
            forName: .configDidChange, object: nil, queue: .main
        ) { [weak self] note in
            let change = ConfigChange.from(note)
            guard change.contains(.keymap) || change.contains(.diagnostics) else { return }
            MainActor.assumeIsolated { self?.refreshFromConfig() }
        }
    }

    isolated deinit {
        if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
        if let configObserver { NotificationCenter.default.removeObserver(configObserver) }
    }

    /// Waits for an open recording: closing one refreshes the rows.
    private func refreshFromConfig() {
        guard !renderedRows.isEmpty, capturingRow == nil else { return }
        reloadRows()
    }

    /// Updates in place, since a rebuild would tear down a capture armed in another window.
    private func reloadRows() {
        desired = KeymapOverrides(config: .current)
        refreshRows()
    }

    func makeDetailView() -> NSView {
        desired = KeymapOverrides(config: .current)
        renderedRows = []

        let rowsStack = NSStackView()
        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = SettingsDetail.rowGap
        rowsStack.translatesAutoresizingMaskIntoConstraints = false

        var previous: NSView?
        for (category, actions) in Self.groups {
            let group = SettingsGroup(title: category)
            rowsStack.addArrangedSubview(group)
            group.widthAnchor.constraint(equalTo: rowsStack.widthAnchor).isActive = true
            if let previous { rowsStack.setCustomSpacing(SettingsDetail.groupGap, after: previous) }
            for action in actions {
                let row = KeybindRow(action: action)
                renderedRows.append(row)
                group.contentStack.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: group.contentStack.widthAnchor).isActive = true
                previous = group
            }
        }

        let resetAllButton = AppButton(title: "Reset \(navTitle)", variant: .muted)
        let resetAllMessage = ResetFlashLabel()
        self.resetAllButton = resetAllButton
        self.resetAllMessage = resetAllMessage
        resetAllButton.isKeyboardFocusable = true
        resetAllButton.onArrowUp = { [weak self, weak resetAllButton] in
            guard let self, let resetAllButton else { return }
            self.moveFocus(from: resetAllButton, delta: -1)
        }
        resetAllButton.onArrowLeft = { [weak self] in self?.onExitToNav?() }
        resetAllButton.onTab = { [weak self, weak resetAllButton] in
            guard let self, let resetAllButton else { return }
            self.moveTab(from: resetAllButton, delta: 1)
        }
        resetAllButton.onBacktab = { [weak self, weak resetAllButton] in
            guard let self, let resetAllButton else { return }
            self.moveTab(from: resetAllButton, delta: -1)
        }
        resetAllButton.onTap = { [weak self] in self?.resetAll() }
        footer = ModalActionBar(leading: [resetAllButton], trailing: [resetAllMessage])

        let scroll = SettingsDetail.scroll(for: rowsStack, outset: SettingsDetail.listOutset)
        detailScroll = scroll
        let initialCount = Int(ceil(ChromeMetrics.Modal.settingsHeight / ChromeMetrics.Height.settingsRow))
        let count = NSWorkspace.shared.isVoiceOverEnabled ? renderedRows.count : initialCount
        for row in renderedRows.prefix(count) { prepare(row) }
        for row in renderedRows.dropFirst(count) where hasDiagnostic(row) { prepare(row) }
        voiceOverObserver = NSWorkspace.shared.observe(\.isVoiceOverEnabled) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, NSWorkspace.shared.isVoiceOverEnabled else { return }
                for row in self.renderedRows { self.prepare(row) }
            }
        }
        scroll.contentView.postsBoundsChangedNotifications = true
        scrollObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.prepareViewport() }
        }
        return scroll
    }

    func detailStops() -> [NSView] { renderedRows.compactMap(\.chip) + [resetAllButton].compactMap { $0 } }

    func focusRow(_ row: SettingsRowDescription) {
        guard let index = renderedRows.firstIndex(where: { String(describing: $0.action) == row.focusKey }) else {
            return
        }
        let target = renderedRows[index]
        prepare(target)
        guard let chip = target.chip else { return }
        windowForSettingsFocus?.makeFirstResponder(chip)
        KeyboardFocus.reveal(target, among: detailStops())
    }

    private var windowForSettingsFocus: NSWindow? { detailScroll?.window }

    func sectionWillHide() {
        if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
        scrollObserver = nil
        voiceOverObserver = nil
        recorder.end()
        renderedRows = []
    }

    private func prepareViewport() {
        guard let scroll = detailScroll, let document = scroll.documentView else { return }
        let viewport = scroll.documentVisibleRect.insetBy(dx: 0, dy: -ChromeMetrics.Height.settingsRow)
        for row in renderedRows where row.chip == nil && viewport.intersects(row.convert(row.bounds, to: document)) {
            prepare(row)
        }
    }

    private func prepare(_ row: KeybindRow) {
        guard row.chip == nil else { return }
        let chip = KeybindChip()
        row.install(chip)
        chip.onActivate = { [weak self, weak row] in row.map { self?.beginCapture(for: $0) } }
        chip.onRemove = { [weak self, weak row] in row.map { self?.remove($0) } }
        chip.onArrowUp = { [weak self, weak chip] in chip.map { self?.moveFocus(from: $0, delta: -1) } }
        chip.onArrowDown = { [weak self, weak chip] in chip.map { self?.moveFocus(from: $0, delta: 1) } }
        chip.onTab = { [weak self, weak chip] in chip.map { self?.moveTab(from: $0, delta: 1) } }
        chip.onBacktab = { [weak self, weak chip] in chip.map { self?.moveTab(from: $0, delta: -1) } }
        chip.onExitToNav = { [weak self] in self?.onExitToNav?() }
        refresh(row)
    }

    private func beginCapture(for row: KeybindRow) {
        guard !recorder.isSaving, let chip = row.chip else { return }
        guard recorder.isAvailable else {
            row.showMessage(ShortcutCapture.unavailableMessage)
            return
        }
        recorder.end()
        row.showMessage(nil)
        row.setCapturing(true)
        capturingRow = row
        recorder.begin(
            over: detailScroll?.superview, near: chip, action: row.action,
            onSaved: { [weak self, weak row] edit, displaced in
                self?.didSave(edit, displaced: displaced, on: row)
            },
            onFailedAfterClose: { [weak self, weak row] in self?.didFail($0, on: row) },
            onClose: { [weak self, weak row] in
                row?.setCapturing(false)
                self?.capturingRow = nil
                self?.refreshFromConfig()
            })
    }

    private func remove(_ row: KeybindRow) {
        recorder.save(.clear, to: row.action) { [weak self, weak row] result in
            switch result {
            case .success(let displaced): self?.didSave(.clear, displaced: displaced, on: row)
            case .failure(let failure): self?.didFail(failure, on: row)
            }
        }
    }

    private func resetAll() {
        guard let resetAllButton else { return }
        let prompt = SettingsResetPrompt.forPage(landing, groups: Self.groups.map(\.0))
        onReset?(
            prompt,
            { [weak self] confirmed in
                guard confirmed else { return }
                self?.recorder.resetAll { [weak self] result in
                    guard let self else { return }
                    switch result {
                    case .success:
                        self.showSavedRows()
                        self.resetAllMessage?.flash("Defaults restored.")
                    case .failure(let failure): self.didFail(failure, on: self.renderedRows.last)
                    }
                }
            }, resetAllButton)
    }

    private func didSave(
        _ edit: ShortcutWriter.Edit, displaced: ShortcutWriter.Displacement?, on row: KeybindRow?
    ) {
        showSavedRows()
        guard let row else { return }
        if let displaced { reportDisplacement(displaced, to: row.action) }
        if case .bind = edit { return }
        if case .take = edit { return }
        row.focusChip()
    }

    private func didFail(_ failure: ShortcutWriter.Failure, on row: KeybindRow?) {
        reloadRows()
        guard let target = row ?? renderedRows.first else { return }
        prepare(target)
        target.showMessage(failure.message, kind: .failure)
    }

    private func showSavedRows() {
        for row in renderedRows where row.messageKind == .failure { row.showMessage(nil) }
        reloadRows()
    }

    /// Runs after `showSavedRows`, whose row refresh would clear the message.
    private func reportDisplacement(
        _ displaced: ShortcutWriter.Displacement, to winner: KeyAction
    ) {
        guard let ownerRow = renderedRows.first(where: { $0.action == displaced.owner }) else { return }
        prepare(ownerRow)
        let lost = displaced.chord.displayGlyph
        let winnerTitle = CommandCatalog.title(for: winner)
        let landed = displayedChord(for: displaced.owner)?.displayGlyph
        ownerRow.showMessage(
            landed.map { "\(lost) went back to \(winnerTitle). This is \($0) now." }
                ?? "\(lost) went back to \(winnerTitle).",
            kind: .notice)
    }

    /// Leaves `.failure` messages alone: a refresh doesn't resolve a write that failed.
    private func refreshRows() {
        for row in renderedRows {
            if row.chip != nil {
                refresh(row)
            } else if hasDiagnostic(row) {
                prepare(row)
            }
        }
    }

    private func hasDiagnostic(_ row: KeybindRow) -> Bool {
        GeneralConfig.current.configDiagnostics.contains { $0.scope == .keybind(row.action) }
    }

    private func refresh(_ row: KeybindRow) {
        row.render(currentShortcut: displayedChord(for: row.action)?.displayGlyph ?? "")
        guard row.messageKind != .failure else { return }
        let diagnostic = GeneralConfig.current.configDiagnostics.first { $0.scope == .keybind(row.action) }
        row.showMessage(
            diagnostic?.message, kind: (diagnostic?.isChordConflict ?? false) ? .explanation : .diagnostic)
    }

    private func displayedChord(for action: KeyAction) -> Chord? {
        Chord.displayed(action, in: desired.binds)
    }

    private func moveFocus(from view: NSView, delta: Int, wrap: Bool = false) {
        let index = view === resetAllButton ? renderedRows.count : renderedRows.firstIndex { $0.chip === view }
        guard let index else { return }
        if wrap, delta < 0, index == 0 {
            onExitToNav?()
            return
        }
        if let next = KeyboardFocus.step(from: index, delta: delta, count: renderedRows.count + 1, wrap: wrap),
            renderedRows.indices.contains(next)
        {
            prepare(renderedRows[next])
        }
        let stops = detailStops()
        guard let anchor = stops.firstIndex(where: { $0 === view }) else { return }
        SettingsDetail.moveFocus(stops: stops, from: anchor, delta: delta, wrap: wrap) { [renderedRows] target in
            renderedRows.first { $0.chip === target } ?? target
        }
    }

    private func moveTab(from view: NSView, delta: Int) {
        moveFocus(from: view, delta: delta, wrap: true)
    }
}
