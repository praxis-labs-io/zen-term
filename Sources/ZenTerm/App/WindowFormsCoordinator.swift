import AppKit
import TerminalKit
import WorktreeKit
@MainActor
final class WindowFormsCoordinator {
    private unowned let owner: WindowController
    private(set) var pendingModal = PendingModal()
    init(owner: WindowController) {
        self.owner = owner
    }
    func cancelPendingModal() {
        pendingModal.kind = nil
    }
    func openNewToolForm() {
        openToolFloatForm(editing: nil, returnTo: toolFormReturnForNewTool())
    }
    var closingModalKind: ModalKind?
    // Kept beside the card so a form replacing another inherits its way back.
    private var toolFormReturn: ToolFormReturn?
    private(set) var confirmCard: ConfirmCard?
    private var confirmOnCancel: (() -> Void)?
    private(set) var confirmScope = ConfirmScope.showing
    var isConfirmOpen: Bool { confirmCard != nil }
    // Built after the off-main read rather than presented empty, which would flash as it resized.
    func toggleRepoPicker() {
        if owner.modal?.kind == .repoPicker || pendingModal.kind == .repoPicker {
            owner.closeModal()
            return
        }
        pendingModal.kind = .repoPicker
        ConfigLoader.loadWorkspaces { [weak self, weak owner] workspaces in
            guard let self, let owner, self.pendingModal.kind == .repoPicker else { return }
            self.pendingModal.kind = nil
            let picker = RepoPickerOverlay(
                entries: workspaces,
                open: owner.runningWorkspaces(),
                elsewhere: owner.openWorkspacesElsewhere?() ?? [],
                current: owner.activeWorkspaceID,
                removals: owner.worktreeRemovals,
                openState: { [weak owner] path in owner?.workspaceOpenState(at: path) ?? .closed },
                onChoose: { [weak owner] ws, origin in owner?.workspacesCoordinator.openWorkspace(ws, origin: origin) },
                onSwitch: { [weak owner] id in
                    owner?.closeModal()
                    owner?.activate(id)
                },
                onReveal: { [weak owner] window, id in
                    guard owner?.revealWorkspaceElsewhere?(window, id) == true else { return false }
                    owner?.closeModal()
                    return true
                },
                onAddWorkspace: { [weak self] in self?.openAddWorkspaceForm() },
                onNewWorkspace: { [weak owner] in owner?.workspacesCoordinator.newWorkspace(named: $0) },
                machines: owner.listMachines?() ?? [], newerLayout: owner.newerLayoutMachines?() ?? [],
                loadMachineWorkspaces: { [weak owner] machine, done in
                    MachineWorkspaces.configured(
                        on: machine, among: owner?.listMachines?() ?? [], through: owner?.terminalServer
                    ) { done($0 ?? []) }
                },
                onOpenOnMachine: { [weak owner] in owner?.workspacesCoordinator.openWorkspace(on: $0, config: $1) },
                onCreateWorktree: { [weak self] in self?.createWorktreeFromPicker() },
                onRemoveWorktree: { [weak self] in self?.removeSelectedWorktreeInPicker() },
                onRename: { [weak owner] id in
                    owner?.closeModal()
                    owner?.openRenameWorkspace(id)
                },
                onClose: { [weak owner] id in
                    owner?.closeModal()
                    owner?.requestCloseWorkspace(id: id)
                },
                onDismiss: { [weak owner] in owner?.closeModal() }
            )
            owner.presentModal(picker, kind: .repoPicker)
        }
    }
    func toggleCommandPalette() {
        if owner.modal?.kind == .commandPalette {
            owner.closeModal()
            return
        }
        let palette = CommandPaletteOverlay(
            commands: { [weak owner] in owner.map(CommandCatalog.commands(for:)) ?? [] },
            folder: owner.sessionCWD, local: owner.activeWorkspaceIsLocal, capturer: owner.keybindCapturer,
            onRun: { [weak self] action in self?.runPaletteAction(action) },
            onShortcutFailed: { [weak owner] in owner?.showToast($0) },
            onDismiss: { [weak owner] in owner?.closeModal() }
        )
        owner.presentModal(palette, kind: .commandPalette)
    }
    func toggleAgentPicker() {
        if owner.modal?.kind == .agentPicker {
            owner.closeModal()
            return
        }
        let picker = AgentPickerOverlay(
            items: owner.agentItems(), machines: owner.machineNames, onScreen: owner.shownSurface,
            onFocus: { [weak owner] surface in
                owner?.closeModal()
                owner?.jumpToAgent(surface)
            },
            onClose: { [weak owner] surface in
                guard let picker = owner?.modal?.overlay as? AgentPickerOverlay else { return }
                owner?.controlCoordinator.requestClose(agent: surface, over: picker)
            },
            onDismiss: { [weak owner] in owner?.closeModal() }
        )
        owner.presentModal(picker, kind: .agentPicker)
    }
    private func openAddWorkspaceForm() {
        openWorkspaceForm(editing: nil, returningTo: { [weak owner] in owner?.closeModal() })
    }
    private func createWorktreeFromPicker() {
        guard let picker = owner.modal?.overlay as? RepoPickerOverlay, let target = picker.createTarget
        else { return }
        owner.closeModal()
        presentNewWorktree(
            target, onCancel: { [weak self] in self?.reopenRepoPicker() },
            afterEdit: { [weak self] in self?.reopenRepoPicker() })
    }
    func createWorktreeFromSidebar(_ row: SidebarRowID) {
        switch row {
        case .workspace(let id):
            guard let workspace = owner.workspace(id: id) else { return }
            presentNewWorktree(forEntryAt: workspace.folder, named: workspace.name)
        case .ghost(_, machine: _?): return
        case .ghost(let path, machine: nil):
            guard let parent = owner.workspacesCoordinator.ghostParent(at: path) else { return }
            presentNewWorktree(forEntryAt: parent.path, named: parent.title)
        }
    }
    // Reads the entry fresh, so the card copies what the file says now.
    private func presentNewWorktree(forEntryAt folder: URL, named name: String) {
        owner.closeModal()
        pendingModal.kind = .worktreeForm
        let path = folder.standardizedFileURL.path
        ConfigLoader.loadWorkspaces { [weak self, weak owner] entries in
            guard let self, let owner, self.pendingModal.kind == .worktreeForm else { return }
            guard let entry = entries.first(where: { $0.path.standardizedFileURL.path == path }) else {
                self.pendingModal.kind = nil
                owner.toasts.show(WorktreeToasts.newWorktreeMissing(name: name))
                return
            }
            self.presentNewWorktree(
                RepoPickerOverlay.CreateTarget(workspace: entry, repo: entry.path),
                onCancel: { [weak owner] in owner?.closeModal() },
                afterEdit: { [weak self] in self?.presentNewWorktree(forEntryAt: entry.path, named: entry.title) },
                afterSave: { [weak self] saved in self?.presentNewWorktree(forEntryAt: saved.path, named: saved.title) }
            )
        }
    }
    private func presentNewWorktree(
        _ target: RepoPickerOverlay.CreateTarget, onCancel: @escaping () -> Void,
        afterEdit: @escaping () -> Void, afterSave: ((Workspace) -> Void)? = nil
    ) {
        pendingModal.kind = .worktreeForm
        pendingModal.read = GitRepoStatus.createOptions(in: target.repo, on: .thisMac) {
            [weak self, weak owner] options in
            guard let self, let owner, self.pendingModal.kind == .worktreeForm else { return }
            self.pendingModal.kind = nil
            let form = NewWorktreeOverlay(
                workspace: target.workspace, options: options,
                onSubmit: { [weak self] request in
                    self?.createWorktree(request, from: target)
                },
                onCancel: onCancel,
                onDismiss: { [weak owner] in owner?.closeModal() },
                onEditWorkspace: { [weak self] in
                    self?.openWorkspaceForm(editing: target.workspace, returningTo: afterEdit, onSaved: afterSave)
                }
            )
            owner.presentModal(form, kind: .worktreeForm)
        }
    }
    private func createWorktree(
        _ request: WorktreeStore.Request, from target: RepoPickerOverlay.CreateTarget
    ) {
        let card = owner.modal?.overlay as? NewWorktreeOverlay
        card?.beginWork("Creating \(request.branch)")
        WorktreeCreation.start(
            request, from: target,
            onPhase: { [weak self, weak card] phase in
                guard let card, self?.isPresenting(card) == true else { return }
                card.setPhase(phase)
            },
            completion: { [weak self, weak owner, weak card] result in
                guard let self, let owner else { return }
                let stillUp = card.map(self.isPresenting) ?? false
                switch result {
                case .success(let created):
                    if stillUp { owner.closeModal() }
                    owner.workspacesCoordinator.openWorkspace(created.workspace, origin: created.origin)
                    self.reportCarry(created.carry)
                case .failure(let error):
                    if stillUp {
                        card?.failWork(error.localizedDescription)
                    } else {
                        owner.toasts.show(WorktreeToasts.createFailed(reason: error.localizedDescription))
                    }
                }
            })
    }
    private func isPresenting(_ card: NewWorktreeOverlay) -> Bool {
        (owner.modal?.overlay as? NewWorktreeOverlay) === card
    }
    private func reportCarry(_ report: CarryReport) {
        let lost = report.lost
        guard !lost.isEmpty else { return }
        let list = lost.map { "\($0.name) \($0.reason.explanation)" }.joined(separator: ", ")
        owner.toasts.show(WorktreeToasts.carryLost(list))
    }
    private func removeSelectedWorktreeInPicker() {
        guard let picker = owner.modal?.overlay as? RepoPickerOverlay else { return }
        if let removed = picker.selectedRemovedWorkspace { return closeRemovedWorkspace(removed) }
        guard let selection = picker.selectedWorktree else { return }
        let (worktree, parent) = selection
        let closes = owner.onClosedByRemovalAtPath?(worktree.path) ?? owner.closedByRemoval(atPath: worktree.path)
        DispatchQueue.global(qos: .userInitiated).async { [weak self, weak owner] in
            let carried = WorktreeCarry.carried(parent.carry, in: worktree.path, on: .thisMac)
            let state = WorktreeStore.state(worktree, on: .thisMac)
            DispatchQueue.main.async { [weak self, weak owner] in
                guard let self, let owner, owner.modal?.overlay === picker,
                    !owner.worktreeRemovals.isRemoving(worktree.path)
                else { return }
                let prompt = WorktreeRemovalMessage.prompt(
                    for: worktree, state: state, carried: carried, closes: closes)
                self.confirmRemoveWorktree(picker, worktree, from: parent, prompt: prompt)
            }
        }
    }
    private var otherWindowCloseToasts = ToastThrottle<Bool>()
    private func closeRemovedWorkspace(_ running: RunningWorkspace) {
        guard running.window == owner.windowID, let id = running.id else {
            guard otherWindowCloseToasts.allows() else { return }
            owner.toasts.show(WorktreeToasts.openInAnotherWindow(name: running.removedWorktreeName ?? running.name))
            return
        }
        owner.closeModal()
        owner.requestCloseWorkspace(id: id)
    }
    private func confirmRemoveWorktree(
        _ picker: RepoPickerOverlay, _ worktree: Worktree, from parent: Workspace, prompt: ConfirmPrompt
    ) {
        let name = worktree.name
        picker.presentConfirm(prompt) { [weak self] in
            self?.beginWorktreeRemoval(worktree, from: parent, named: name)
        }
    }
    private func beginWorktreeRemoval(_ worktree: Worktree, from parent: Workspace, named name: String) {
        owner.worktreeRemovals.remove(worktree, in: parent.path) { [weak owner] error in
            guard let owner, let error else { return }
            owner.toasts.show(WorktreeToasts.removeFailed(name: name, reason: error.localizedDescription))
        }
    }
    // The Help menu opens the report form in Settings and keeps its draft there.
    func openReportIssue() {
        if isConfirmOpen { return }
        if let overlay = owner.modal?.overlay as? SettingsOverlay {
            guard !overlay.isShowingOverlaidCard else { return }
            overlay.show(landing: .support)
            return
        }
        if owner.modal != nil { owner.closeModal() }
        openSettings(landing: .support)
    }
    func openSettings(landing: SettingsLanding = .top, focusingMachine focus: String? = nil) {
        if let settings = owner.modal?.overlay as? SettingsOverlay {
            if landing != .top {
                settings.show(landing: landing)
            } else {
                settings.cancel()
            }
            return
        }
        let supportSection = SettingsSupportSection(
            report: .current(),
            onOpenURL: { [weak owner] url in
                guard NSWorkspace.shared.open(url) else { return "Couldn't open your browser." }
                owner?.closeModal()
                return nil
            },
            onExportDiagnostics: { [weak owner] in owner?.exportDiagnostics() })
        let toolsSection = SettingsToolsSection()
        toolsSection.onEditFloat = { [weak self] float in self?.openToolFloatForm(editing: float) }
        toolsSection.onReorder = { [weak self] moved, delta, done in
            guard let self else { return done(false) }
            self.reorderToolFloats(moved, by: delta, completion: done)
        }
        let workspacesSection = SettingsWorkspacesSection()
        workspacesSection.onEditWorkspace = { [weak self] ws in self?.openWorkspaceForm(editing: ws) }
        workspacesSection.onReorder = { [weak self] moved, delta, done in
            ConfigLoader.write {
                try WorkspacesWriter.move(moved.title, by: delta, configRoot: $0)
            } completion: { result in
                if case .failure(let error) = result {
                    self?.owner.toasts.show(Self.reorderWorkspacesFailedToast(reason: error.localizedDescription))
                }
                done((try? result.get()) != nil)
            }
        }
        let machinesSection = SettingsMachinesSection(cards: machineCardHost()) { [weak owner] in
            owner?.listMachines?() ?? []
        }
        machinesSection.initialFocus = focus
        let sections: [SettingsSection] = [
            SettingsAppearanceSection(),
            SettingsGeneralSection(), SettingsAgentsSection(),
            SettingsTerminalSection(),
            SettingsKeybindsSection(capturer: owner.keybindCapturer),
            machinesSection,
            workspacesSection,
            toolsSection,
            supportSection,
        ]
        let overlay = SettingsOverlay(
            sections: sections,
            capturer: owner.keybindCapturer,
            initialSection: sections.firstIndex { $0.landing == landing } ?? 0,
            onClose: { [weak owner] in owner?.closeModal() }
        )
        overlay.onReportIssue = { [weak self] in self?.openReportIssue() }
        owner.presentModal(overlay, kind: .settings)
    }
    // Always opens, never toggles: someone acting on the toast wants the section.
    private func openSettings(for scope: ConfigDiagnostic.Scope) {
        reopenSettings(on: SettingsLanding(scope))
    }
    func showConfigDiagnosticsToast(_ content: ToastContent, landingScope: ConfigDiagnostic.Scope) {
        configDiagnosticsToast = owner.toasts.showDismissible(content) { [weak self] dismiss in
            Self.configDiagnosticsActions(
                dismiss: dismiss,
                openSettings: {
                    dismiss()
                    self?.openSettings(for: landingScope)
                })
        }
    }
    private weak var configDiagnosticsToast: ToastView?
    // With no server to add a machine, the toast still says what changed.
    func offerAddMachine(_ content: ToastContent) {
        let host = machineCardHost()
        owner.toasts.showDismissible(content) { dismiss in
            let addMachine = host.map { host in
                {
                    dismiss()
                    host.present(MachineCards.setup(running: nil, host: host))
                }
            }
            return Self.addMachineActions(dismiss: dismiss, add: addMachine)
        }
    }
    // Swift has no weak array element.
    private struct WeakToast {
        weak var value: ToastView?
    }
    private var conflictToasts: [(conflict: KeybindConflict, toast: WeakToast)] = []
    // Reconciles rather than rebuilds, so a card the user did not touch does not spring out and back.
    func showConflictToasts(_ conflicts: [KeybindConflict]) {
        var kept: [(conflict: KeybindConflict, toast: WeakToast)] = []
        for entry in conflictToasts {
            guard let toast = entry.toast.value else { continue }
            if conflicts.contains(entry.conflict) {
                kept.append(entry)
            } else {
                owner.toasts.dismiss(toast)
            }
        }
        conflictToasts = kept
        for conflict in conflicts where !kept.contains(where: { $0.conflict == conflict }) {
            weak var toast: ToastView?
            var isResolving = false
            let answer = { [weak owner] (resolve: (KeybindConflict, @escaping (Bool) -> Void) -> Void) in
                guard !isResolving else { return }
                isResolving = true
                resolve(conflict) { saved in
                    isResolving = false
                    if saved { toast.map { owner?.toasts.dismiss($0) } }
                }
            }
            let actions = Self.conflictActions(
                conflict, revert: { answer(KeybindConflictResolver.revert) },
                accept: { answer(KeybindConflictResolver.accept) })
            let shown = owner.toasts.showSticky(Self.conflictToast(conflict), actions: actions, showsClose: true)
            shown.onClose = { [weak owner] in toast.map { owner?.toasts.dismiss($0) } }
            toast = shown
            conflictToasts.append((conflict, WeakToast(value: shown)))
        }
    }
    func dismissConflictToasts() {
        for toast in conflictToasts.compactMap(\.toast.value) { owner.toasts.dismiss(toast) }
        conflictToasts = []
    }
    // Reads the existing presenter so retracting never constructs one.
    func dismissConfigDiagnosticsToast() {
        guard let toast = configDiagnosticsToast else { return }
        configDiagnosticsToast = nil
        owner.builtToasts?.dismiss(toast)
    }

    private enum ToolFormReturn { case settings, none }

    private func toolFormReturnForNewTool() -> ToolFormReturn {
        switch closingModalKind {
        case .settings: return .settings
        case .toolFloatForm: return toolFormReturn ?? .none
        default: return .none
        }
    }

    // `existingIDs` holds the built-ins because the parser refuses a line claiming one.
    private func openToolFloatForm(editing float: ToolFloat?, returnTo: ToolFormReturn = .settings) {
        if leaveSettings(through: { [weak self] in
            self?.openToolFloatForm(editing: float, returnTo: returnTo)
        }) {
            return
        }
        owner.closeModal()
        let existingIDs = Set(GeneralConfig.current.floats.map(\.id))
            .subtracting(float.map { [$0.id] } ?? [])
            .union(ToolFloat.builtInIDs)
        let originalID = float?.id
        let form = ToolFloatFormOverlay(
            editing: float,
            existingIDs: existingIDs,
            capturer: owner.keybindCapturer,
            onSubmit: { built, done in
                let removals: Set<String> = (originalID.map { $0 != built.id ? [$0] : [] }) ?? []
                AppConfig.write {
                    try ConfigWriter.apply(
                        edits: FavoriteCommands.renamingFloat(originalID, to: built.id),
                        floatUpserts: [built], floatRemovals: removals, configRoot: $0)
                } completion: { result in
                    done(result.failureMessage("Couldn't save \(built.id) to ZenTerm's config"))
                }
            },
            onSaved: { [weak self] in self?.finishToolFloatForm(returnTo) },
            onCancel: { [weak self] in self?.finishToolFloatForm(returnTo) },
            onDismiss: { [weak self, weak owner] in
                self?.toolFormReturn = nil
                owner?.closeModal()
            },
            onDelete: float.map { existing in
                { done in
                    AppConfig.write {
                        try ConfigWriter.apply(floatRemovals: [existing.id], configRoot: $0)
                    } completion: {
                        done($0.failureMessage("Couldn't delete \(existing.id) from ZenTerm's config"))
                    }
                }
            },
            onDeleted: { [weak self] in self?.finishToolFloatForm(returnTo) }
        )
        toolFormReturn = returnTo
        owner.presentModal(form, kind: .toolFloatForm)
    }

    private func finishToolFloatForm(_ returnTo: ToolFormReturn) {
        toolFormReturn = nil
        switch returnTo {
        case .settings: reopenSettings(on: .tools)
        case .none: owner.closeModal()
        }
    }

    private func reorderToolFloats(_ moved: String, by delta: Int, completion: @escaping (Bool) -> Void) {
        AppConfig.write {
            var floats = GeneralConfig.current.floats
            guard let from = floats.firstIndex(where: { $0.id == moved }),
                floats.indices.contains(from + delta)
            else { return { _ in } }
            floats.swapAt(from, from + delta)
            let reordered = floats
            return { try ConfigWriter.applyFloatOrder(reordered, configRoot: $0) }
        } completion: { [weak self] result in
            if case .failure(let error) = result {
                self?.owner.toasts.show(Self.reorderToolFloatsFailedToast(reason: error.localizedDescription))
                completion(false)
            } else {
                completion(true)
            }
        }
    }

    private func machineCardHost() -> MachineCards.Host? {
        guard let actions = owner.machineActions?() ?? nil else { return nil }
        return MachineCards.Host(
            actions: actions, machines: { [weak owner] in owner?.listMachines?() ?? [] },
            present: { [weak owner] card in
                guard let owner else { return }
                if let settings = owner.modal?.overlay as? SettingsOverlay {
                    settings.leave {
                        owner.closeModal()
                        owner.presentModal(card, kind: .machineForm)
                    }
                    return
                }
                owner.closeModal()
                owner.presentModal(card, kind: .machineForm)
            },
            close: { [weak owner] in owner?.closeModal() }, showToast: { [weak owner] in owner?.showToast($0) },
            openSettings: { [weak self] focus in self?.reopenSettings(on: .machines, focusingMachine: focus) })
    }

    private func reopenSettings(on landing: SettingsLanding, focusingMachine focus: String? = nil) {
        owner.closeModal()
        openSettings(landing: landing, focusingMachine: focus)
    }

    private func openWorkspaceForm(
        editing workspace: Workspace?, returningTo done: (() -> Void)? = nil,
        onSaved: ((Workspace) -> Void)? = nil
    ) {
        if leaveSettings(through: { [weak self] in
            self?.openWorkspaceForm(editing: workspace, returningTo: done, onSaved: onSaved)
        }) {
            return
        }
        let done = done ?? { [weak self] in self?.reopenSettings(on: .workspaces) }
        owner.closeModal()
        pendingModal.kind = .workspaceForm
        ConfigLoader.loadWorkspaces { [weak self, weak owner] workspaces in
            guard let self, let owner, self.pendingModal.kind == .workspaceForm else { return }
            self.pendingModal.kind = nil
            let existingTitles = Set(workspaces.map(\.title))
                .subtracting(workspace.map { [$0.title] } ?? [])
            let originalTitle = workspace?.title
            let form = WorkspaceFormOverlay(
                editing: workspace,
                existingTitles: existingTitles,
                onSubmit: { built, complete in
                    ConfigLoader.write { root in
                        if let originalTitle {
                            try WorkspacesWriter.update(built, originalTitle: originalTitle, configRoot: root)
                        } else {
                            try WorkspacesWriter.append(built, configRoot: root)
                        }
                    } completion: {
                        complete($0.failureMessage("Couldn't write the workspaces file"))
                    }
                },
                onSaved: { [weak owner] built in
                    if originalTitle == nil {
                        owner?.closeModal()
                        owner?.workspacesCoordinator.openWorkspace(built)
                    } else if let onSaved {
                        onSaved(built)
                    } else {
                        done()
                    }
                },
                onCancel: done,
                onDismiss: { [weak owner] in owner?.closeModal() },
                onDelete: workspace.map { existing in
                    { complete in
                        ConfigLoader.write {
                            try WorkspacesWriter.remove(title: existing.title, configRoot: $0)
                        } completion: {
                            complete($0.failureMessage("Couldn't write the workspaces file"))
                        }
                    }
                },
                onDeleted: done
            )
            owner.presentModal(form, kind: .workspaceForm)
        }
    }

    private func reopenRepoPicker() {
        owner.closeModal()
        toggleRepoPicker()
    }

    func runPaletteAction(_ action: PaletteCommand.Action) {
        switch action {
        case .chord(let chord): runCommand(chord)
        case .openPage(let address, let placement):
            owner.closeModal()
            owner.openPage(address, at: placement)
        case .editToolFloat(let float): openToolFloatForm(editing: float, returnTo: .none)
        case .setFavorite(let command, let isFavorite):
            FavoriteCommands.save(command, isFavorite: isFavorite) { [weak owner] in owner?.showToast($0) }
        case .addMachine, .machine:
            guard let host = machineCardHost() else { return }
            MachineCards.run(action.machine, host: host)
        }
    }

    private func runCommand(_ chord: ReservedChord) {
        owner.closeModal()
        owner.handle(chord)
    }

    func presentConfirm(
        _ prompt: ConfirmPrompt, scope: ConfirmScope = .showing, onConfirm: @escaping () -> Void,
        onCancel: (() -> Void)? = nil
    ) {
        cancelConfirm()
        owner.prepareForConfirm()
        confirmOnCancel = onCancel
        confirmScope = scope
        let card = ConfirmCard(
            prompt, onCancel: { [weak self] in self?.cancelConfirm() },
            onConfirm: { [weak self] in
                guard self?.confirmCard != nil else { return }
                self?.tearDownConfirm()
                onConfirm()
            })
        confirmCard = card
        owner.mountConfirm(card)
    }

    // Navigation never cancels a confirm about the whole window, since an agent can navigate it unseen.
    func cancelConfirm(navigating: Bool = false) {
        guard confirmCard != nil, !(navigating && confirmScope == .window) else { return }
        let onCancel = confirmOnCancel
        tearDownConfirm()
        onCancel?()
    }

    private func tearDownConfirm() {
        guard let card = confirmCard else { return }
        confirmCard = nil
        confirmOnCancel = nil
        confirmScope = .showing
        owner.unmountConfirm(card)
    }

    func refreshOpenPicker() {
        (owner.modal?.overlay as? RepoPickerOverlay)?.refreshOpen(
            owner.runningWorkspaces(), elsewhere: owner.openWorkspacesElsewhere?() ?? [],
            current: owner.activeWorkspaceID)
    }

    // Tabs close only once the folder is gone, or the last one takes the window and its progress picker with it.
    func worktreeRemovalsChanged(_ change: WorktreeRemovalTracker.Change) {
        if case .removed(let path, let closer) = change { owner.closeTabs(atPath: path, by: closer) }
        guard let picker = owner.modal?.overlay as? RepoPickerOverlay else { return }
        switch change {
        case .began: picker.refreshRemovalState()
        case .removed(let path, _):
            picker.dropWorktree(at: path, open: owner.runningWorkspaces())
            picker.relistWorktrees()
        case .failed:
            picker.refreshRemovalState()
            picker.relistWorktrees()
        }
    }

    static func reorderToolFloatsFailedToast(reason: String) -> ToastContent {
        ToastContent(
            variant: .warning, title: "Couldn't Reorder Tool Floats",
            message: "Failed to update the config file: \(reason)")
    }

    static func reorderWorkspacesFailedToast(reason: String) -> ToastContent {
        ToastContent(
            variant: .warning, title: "Couldn't Reorder Workspaces",
            message: "Failed to update the workspaces file: \(reason)")
    }

    static func configDiagnosticsActions(
        dismiss: @escaping () -> Void, openSettings: @escaping () -> Void
    ) -> [ToastAction] {
        [
            ToastAction(title: "Dismiss", kind: .cancel, run: dismiss),
            ToastAction(title: "Open Settings", kind: .primary, run: openSettings),
        ]
    }

    static func addMachineActions(dismiss: @escaping () -> Void, add: (() -> Void)?) -> [ToastAction] {
        [ToastAction(title: "Dismiss", kind: .cancel, run: dismiss)]
            + (add.map { [ToastAction(title: "Add Machine", kind: .primary, run: $0)] } ?? [])
    }

    static func conflictToast(_ conflict: KeybindConflict) -> ToastContent {
        ToastContent(variant: .warning, title: conflict.headline, message: conflict.message)
    }

    static func conflictActions(
        _ conflict: KeybindConflict, revert: @escaping () -> Void, accept: @escaping () -> Void
    ) -> [ToastAction] {
        var actions: [ToastAction] = []
        if conflict.isRevertable { actions.append(ToastAction(title: "Revert", kind: .cancel, run: revert)) }
        if conflict.isAcceptable { actions.append(ToastAction(title: "Accept", kind: .primary, run: accept)) }
        return actions
    }
}

extension Result where Failure == Error {
    fileprivate func failureMessage(_ context: String) -> String? {
        if case .failure(let error) = self { return "\(context): \(error.localizedDescription)" }
        return nil
    }
}

extension WindowFormsCoordinator {
    fileprivate func leaveSettings(through continuation: @escaping () -> Void) -> Bool {
        guard let settings = owner.modal?.overlay as? SettingsOverlay else { return false }
        settings.leave {
            self.owner.closeModal()
            continuation()
        }
        return true
    }
}
