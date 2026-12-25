import AppKit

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

    static let groups: [(String, [ReservedChord])] = [
        ("Panes", [.splitHorizontal, .splitVertical, .closePane, .toggleZoom, .dockFloat]),
        ("Pages", PagePlacement.allCases.map { .newPage($0) }),
        (
            "Scrollback",
            [
                .toggleScrollMode, .scrollToTop, .scrollToBottom, .scrollPageUp, .scrollPageDown,
                .jumpToPreviousPrompt, .jumpToNextPrompt, .scrollToSelection,
            ]
        ),
        ("Find", [.toggleSearch, .searchSelection, .findNext, .findPrevious]),
        (
            "Screen",
            [
                .clearScreen, .pasteSelection, .writeScreenFile, .copyScreenFilePath,
                .openScreenFile,
            ]
        ),
        ("Navigation", [.navLeft, .navDown, .navUp, .navRight, .prevPane, .nextPane]),
        ("Resize", [.resizeLeft, .resizeDown, .resizeUp, .resizeRight]),
        (
            "Layout",
            PaneRearrangement.allCases.map { .rearrangePanes($0) } + [.movePaneTo, .movePaneToNewTab]
                + DrawerEdge.allCases.map { .movePaneToDrawer($0) } + [
                    .movePaneToScratch, .movePaneToLayout, .movePaneToFloat,
                ]
        ),
        (
            "Workspaces",
            [.toggleRepoPicker, .newWorkspace, .createWorktree, .removeWorktree, .prevWorkspace, .nextWorkspace]
                + (1...9).map { .selectWorkspace($0) } + [
                    .moveWorkspaceUp, .moveWorkspaceDown, .renameWorkspace, .closeWorkspace, .nextWaitingAgent,
                    .toggleAgentPicker,
                ]
        ),
        (
            "Tabs",
            [
                .newTab, .newWindow, .prevTab, .nextTab, .moveTabLeft, .moveTabRight, .moveTabTo, .renameTab,
                .closeTab,
            ]
                + (1...9).map { .selectTab($0) }
        ),
        (
            "Window",
            [.toggleSidebar, .focusSidebar, .peekSidebar, .fillScreen, .closeWindow, .dismissToast, .dismissAllToasts]
        ),
        ("Drawers", [.toggleBottomDrawer, .toggleRightDrawer]),
        (
            "Keep Awake",
            [.keepAwake, .turnOffKeepAwake, .keepAwakeUntilAgentsFinish, .keepAwakeForOneHour, .keepAwakeWithDisplay]
        ),
        (
            "Surfaces & Tools",
            [
                .toggleToolFloat(ToolFloat.scratch.id), .toggleCommandPalette, .newTool, .openSettings,
            ]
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
                let row = KeybindRow(action: action, title: CommandCatalog.title(for: action))
                row.chip.onActivate = { [weak self, weak row] in row.map { self?.beginCapture(for: $0) } }
                row.chip.onRemove = { [weak self, weak row] in row.map { self?.remove($0) } }
                row.chip.onArrowUp = { [weak self, weak row] in row.map { self?.moveFocus(from: $0.chip, delta: -1) } }
                row.chip.onArrowDown = { [weak self, weak row] in row.map { self?.moveFocus(from: $0.chip, delta: 1) } }
                row.chip.onTab = { [weak self, weak row] in row.map { self?.moveTab(from: $0.chip, delta: 1) } }
                row.chip.onBacktab = { [weak self, weak row] in row.map { self?.moveTab(from: $0.chip, delta: -1) } }
                row.chip.onExitToNav = { [weak self] in self?.onExitToNav?() }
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

        let scroll = SettingsDetail.scroll(for: rowsStack)
        detailScroll = scroll
        refreshRows()
        return scroll
    }

    func detailStops() -> [NSView] { renderedRows.map(\.chip) + [resetAllButton].compactMap { $0 } }

    func sectionWillHide() { recorder.end() }

    private func beginCapture(for row: KeybindRow) {
        guard !recorder.isSaving else { return }
        guard recorder.isAvailable else {
            row.showMessage(ShortcutCapture.unavailableMessage)
            return
        }
        recorder.end()
        row.showMessage(nil)
        row.setCapturing(true)
        capturingRow = row
        recorder.begin(
            over: detailScroll?.superview, near: row.chip, action: row.action,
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
        (row ?? renderedRows.first)?.showMessage(failure.message, kind: .failure)
    }

    private func showSavedRows() {
        for row in renderedRows where row.messageKind == .failure { row.showMessage(nil) }
        reloadRows()
    }

    /// Runs after `showSavedRows`, whose row refresh would clear the message.
    private func reportDisplacement(
        _ displaced: ShortcutWriter.Displacement, to winner: ReservedChord
    ) {
        guard let ownerRow = renderedRows.first(where: { $0.action == displaced.owner }) else { return }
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
        let diagnostics = GeneralConfig.current.configDiagnostics
        for row in renderedRows {
            row.render(currentShortcut: displayedChord(for: row.action)?.displayGlyph ?? "")
            guard row.messageKind != .failure else { continue }
            let diagnostic = diagnostics.first { $0.scope == .keybind(row.action) }
            row.showMessage(
                diagnostic?.message, kind: (diagnostic?.isChordConflict ?? false) ? .explanation : .diagnostic)
        }
    }

    private func displayedChord(for action: ReservedChord) -> Chord? {
        Chord.displayed(action, in: desired.binds)
    }

    private func moveFocus(from view: NSView, delta: Int) {
        let stops = detailStops()
        guard let anchor = stops.firstIndex(where: { $0 === view }) else { return }
        SettingsDetail.moveFocus(stops: stops, from: anchor, delta: delta) { [renderedRows] target in
            renderedRows.first { $0.chip === target } ?? target
        }
    }

    private func moveTab(from view: NSView, delta: Int) {
        let stops = detailStops()
        guard let anchor = stops.firstIndex(where: { $0 === view }) else { return }
        if delta < 0, anchor == 0 {
            onExitToNav?()
            return
        }
        SettingsDetail.moveFocus(stops: stops, from: anchor, delta: delta, wrap: true) { [renderedRows] target in
            renderedRows.first { $0.chip === target } ?? target
        }
    }
}
