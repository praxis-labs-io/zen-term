import AppKit
import AppLog
import ControlProtocol
import PaneKit
import TabKit
import TerminalKit

@MainActor
final class WindowAttentionCoordinator {
    private unowned let owner: WindowController
    private var attentionCards: [TabID: ToastView] = [:]
    // A tab's notice answers one surface, which may be a drawer or a float, and stands whether or not its card shows.
    private var noticeSurfaces: [TabID: SurfaceID?] = [:]
    private var cardTitles: [TabID: () -> String] = [:]
    private let attention = AttentionStore()
    private let agents = AgentRoster()
    private let agentStates = AgentStateTracker(clock: WindowController.clock)
    private static let commandCompletionThreshold: TimeInterval = 10
    // The poll can see an agent exit before its result arrives, and only the result can tell a crash.
    private var exitsAwaitingResult: Set<SurfaceID> = []
    private var processBusy = BusyFallWatch()
    private var exitedProcesses: Set<SurfaceID> = []
    private var listedProcesses: [SurfaceID: ProcessIcon] = [:]
    // What each tab last showed, so the title poll re-renders when a program changes, not on every tick.
    private var tabProcesses: [TabID: ProcessIcon?] = [:]
    private var lastBusyDots = (false, false, false)

    private lazy var agentSetupToasts = AgentSetupToasts(
        toasts: { [weak owner] in owner?.toasts }, offer: { [weak owner] in owner?.agentSetupOffer })

    init(owner: WindowController) {
        self.owner = owner
    }

    func observeChanges() {
        attention.onChange = { [weak owner] in
            guard let owner else { return }
            owner.attentionCoordinator.renderAttention()
            owner.onWorkingAgentsChanged?()
        }
    }

    func register(_ surface: SurfaceID, tab: TabID?) {
        attention.register(surface, tab: tab)
    }

    func release(_ surfaces: [SurfaceID]) {
        for surface in surfaces {
            attention.release(surface)
            dropAgent(surface)
        }
        renderAgents()
    }

    func dropAgent(_ surface: SurfaceID) {
        agents.drop(surface)
        agentStates.drop(surface)
    }

    func dropTab(_ id: TabID) {
        clearAttention(id)
        attention.dropTab(id)
    }

    func windowWillClose() {
        AttentionCenter.shared.forget(windowID: owner.windowID)
    }

    func registeredTab(for surface: SurfaceID) -> TabID? { attention.tab(of: surface) }

    var workingAgents: Set<SurfaceID> { attention.working }

    func runsAgent(_ surface: SurfaceID) -> Bool { agents.live(surface) != nil }

    func agentListing(for surface: SurfaceID) -> ListResult.Agent? {
        agents.agents[surface].map { agent in
            let tone = AttentionTone(wait: attention.agentWait(of: surface), working: attention.isWorking(surface))
            return ListResult.agent(
                name: agent.name, state: ListResult.agentState(tone), report: agentStates.status(of: surface))
        }
    }

    var tabProcessesChanged: Bool {
        owner.activeTabIDs.contains { owner.controller($0)?.tabChip != tabProcesses[$0] ?? nil }
    }

    func refreshPolledAttention() {
        if listedProcesses.contains(where: { id, shown in terminalSurface(id).map(ProcessIcon.running(in:)) != shown })
        {
            renderAgents()
        }
        if busyDots() != lastBusyDots { renderDock() }
        trackAgentExits()
    }

    func refreshCards() {
        for (id, card) in attentionCards {
            cardTitles[id].map { card.setTitle($0()) }
            card.refreshShortcuts()
        }
    }

    func windowDidBecomeKey() {
        answerPanesInView()
        answerFocusedAgent()
    }

    private func attentionTitle(of id: TabID) -> String {
        guard owner.workspaces.count > 1, let workspace = owner.workspace(of: id) else { return owner.title(of: id) }
        return "\(workspace.name): \(owner.title(of: id))"
    }

    // A hidden Scratch can ask for input while a different tab is active.
    func floatNotified(
        surface: SurfaceID?, _ notification: TerminalNotification, from spec: ToolFloat, owner tabOwner: TabID?
    ) {
        DispatchQueue.main.async { [weak owner] in
            guard let owner else { return }
            let coordinator = owner.attentionCoordinator
            let activeID = owner.activeWorkspace.activeID ?? Self.untabbedCardSlot
            let message = notification.body.isEmpty ? notification.title : notification.body
            let target = tabOwner.flatMap { owner.workspace(of: $0) == nil ? nil : $0 } ?? activeID
            let address = coordinator.floatCardAddress(spec, owner: tabOwner, target: target)
            coordinator.land(
                notification, from: surface, on: target, seen: coordinator.isFloatShown(spec, surface),
                address: address,
                message: message)
        }
    }

    func agentNotified(surface: SurfaceID?, id: TabID, notification: TerminalNotification) {
        DispatchQueue.main.async { [weak owner] in
            guard let owner, owner.workspace(of: id) != nil else { return }
            let coordinator = owner.attentionCoordinator
            let message = notification.body.isEmpty ? notification.title : notification.body
            coordinator.land(
                notification, from: surface, on: id, seen: coordinator.isSeen(surface, in: id),
                address: coordinator.paneCardAddress(surface, in: id), message: message)
        }
    }

    private func land(
        _ notification: TerminalNotification, from surface: SurfaceID?, on id: TabID, seen: Bool, address: CardAddress,
        message: String
    ) {
        guard isFromAgent(surface, notification) else {
            return landNonAgentNotification(on: id, surface: surface, seen: seen, address: address, message: message)
        }
        switch notificationKind(surface, notification) {
        case .stateless:
            noteStatelessNotification(surface, notification, on: id, address: address, message: message)
        case .ask:
            landAsk(notification, from: surface, on: id, seen: seen, address: address, message: message)
        case .idlePrompt:
            landIdlePrompt(notification, from: surface, on: id, seen: seen, address: address, message: message)
        }
    }

    // Progress already caught the turn end, so the prompt only carries the banner a missed turn end still owes.
    private func landIdlePrompt(
        _ notification: TerminalNotification, from surface: SurfaceID?, on id: TabID, seen: Bool, address: CardAddress,
        message: String
    ) {
        guard let surface, agentStates.reportsProgress(surface) else {
            return landAsk(notification, from: surface, on: id, seen: seen, address: address, message: message)
        }
        if attention.agentWait(of: surface) == .turnEnd { pushBanner(for: id, address: address, message: message) }
    }

    private func landAsk(
        _ notification: TerminalNotification, from surface: SurfaceID?, on id: TabID, seen: Bool, address: CardAddress,
        message: String
    ) {
        pushBanner(for: id, address: address, message: message)
        surface.map { attention.ask($0, seen: seen) }
        surface.map { agentSignalled($0, name: notification.title, message: message) }
        renderAgents()
        guard !seen else { return }
        presentAttentionCard(.waiting, for: id, address: address, message: message, surface: surface)
    }

    private struct CardAddress {
        let title: () -> String
        let titleTail: String?
        let destination: CardDestination?
    }

    private func floatCardAddress(_ spec: ToolFloat, owner tabOwner: TabID?, target: TabID) -> CardAddress {
        CardAddress(
            title: { [weak self] in tabOwner == nil ? spec.title : self?.attentionTitle(of: target) ?? spec.title },
            titleTail: tabOwner == nil ? nil : ": \(spec.title)",
            destination: CardDestination(
                shortcut: { CommandCatalog.spec(for: .toggleToolFloat(spec.id)).shortcut },
                open: { [weak owner] in
                    guard let owner else { return }
                    tabOwner.map { owner.reveal($0) }
                    if owner.floats.activeID != spec.id { owner.handle(.toggleToolFloat(spec.id)) }
                }))
    }

    private func paneCardAddress(_ surface: SurfaceID?, in id: TabID) -> CardAddress {
        let edge = drawerEdge(of: surface, in: id)
        return CardAddress(
            title: { [weak self] in self?.attentionTitle(of: id) ?? "" }, titleTail: drawerTail(edge),
            destination: edge.map { drawerDestination($0, in: id) } ?? floatPaneDestination(surface, in: id))
    }

    // Bringing a float pane's tab forward leaves the float hidden, so Switch shows it.
    private func floatPaneDestination(_ surface: SurfaceID?, in id: TabID) -> CardDestination? {
        guard let surface, owner.controller(id)?.isFloatPane(surface) == true else { return nil }
        return CardDestination(
            shortcut: { [weak self] in self?.switchShortcut(for: id) ?? "" },
            open: { [weak owner] in owner?.focus(surface, in: id) })
    }

    private func cardAddress(of surface: SurfaceID, in id: TabID) -> CardAddress {
        guard let float = owner.floats.float(of: surface) else { return paneCardAddress(surface, in: id) }
        return floatCardAddress(float.spec, owner: float.tab, target: id)
    }

    private func pushBanner(for id: TabID, address: CardAddress, message: String) {
        guard
            AgentNotifier.shouldPushNotification(
                appActive: NSApp.isActive, enabled: GeneralConfig.current.agentNotifications)
        else { return }
        AgentNotifier.shared.notify(
            .tab(windowID: owner.windowID, tabID: id), title: address.title() + (address.titleTail ?? ""), body: message
        )
    }

    private func isFloatShown(_ spec: ToolFloat, _ surface: SurfaceID?) -> Bool {
        owner.floats.activeID == spec.id && owner.floats.surfaceID(spec.id) == surface
            && WindowController.isPresent(owner.window)
    }

    private func isFromAgent(_ surface: SurfaceID?, _ notification: TerminalNotification) -> Bool {
        guard let surface, agents.live(surface) == nil else { return true }
        return AgentRoster.agentName(notifying: notification.title, listed: GeneralConfig.current.listedAgents) != nil
    }

    private func notificationKind(
        _ surface: SurfaceID?, _ notification: TerminalNotification
    ) -> AgentRules.NotificationKind {
        let listed = surface.flatMap { agents.live($0)?.name }
        let name = listed ?? (notification.title.isEmpty ? nil : notification.title)
        let reportsStatus = surface.map { agentStates.status(of: $0) != nil } ?? false
        return AgentRules.notificationKind(body: notification.body, agentName: name, reportsStatus: reportsStatus)
    }

    // Its state already moved, so it carries only words a row lacks and the banner an unseen turn end still owes.
    private func noteStatelessNotification(
        _ surface: SurfaceID?, _ notification: TerminalNotification, on id: TabID, address: CardAddress,
        message: String
    ) {
        guard let surface else { return }
        identifyAgent(surface, name: notification.title.isEmpty ? nil : notification.title, source: .signal)
        if !notification.body.isEmpty, agentStates.status(of: surface) == nil {
            agents.setMessage(surface, notification.body)
        }
        if attention.agentWait(of: surface) == .turnEnd { pushBanner(for: id, address: address, message: message) }
        renderAgents()
    }

    private func landNonAgentNotification(
        on id: TabID, surface: SurfaceID?, seen: Bool, address: CardAddress, message: String
    ) {
        guard !seen, attention.state(tab: id) != .waiting else { return }
        surface.map { attention.record($0, .completed, seen: false) }
        presentAttentionCard(.completed(.positive), for: id, address: address, message: message, surface: surface)
        renderAttention()
    }

    private func raiseAskCard(_ surface: SurfaceID, in id: TabID, message: String) {
        let address = cardAddress(of: surface, in: id)
        pushBanner(for: id, address: address, message: message)
        presentAttentionCard(.waiting, for: id, address: address, message: message, surface: surface)
    }

    private func finishTurn(_ surface: SurfaceID) {
        guard let tab = tab(of: surface) else { return }
        attention.endTurn(surface, seen: isSeen(surface, in: tab))
        guard attention.agentWait(of: surface) == .turnEnd, !askOutranksTurnEnd(in: tab) else { return }
        presentAttentionCard(
            .waiting, for: tab, address: cardAddress(of: surface, in: tab), message: Self.turnEndMessage,
            surface: surface)
    }

    // A tab shows one card, and a finished turn is never worth more than a question whose card is up or off.
    private func askOutranksTurnEnd(in tab: TabID) -> Bool {
        guard let surface = noticeSurfaces[tab] ?? nil, attention.agentWait(of: surface) == .ask else { return false }
        return attentionCards[tab] != nil || GeneralConfig.current.attentionToast == .off
    }

    static let turnEndMessage = "Finished its turn."

    func commandFinished(surface: SurfaceID?, id: TabID, result: TerminalCommandResult) {
        DispatchQueue.main.async { [weak owner] in
            guard let owner, owner.workspace(of: id) != nil else { return }
            let coordinator = owner.attentionCoordinator
            if let surface, coordinator.isProcessPane(surface) { coordinator.processFinished(surface) }
            let crashedAgent = surface.map { coordinator.agentExited($0, in: id, result: result) } ?? false
            guard !crashedAgent, !coordinator.isSeen(surface, in: id),
                result.duration >= Self.commandCompletionThreshold,
                coordinator.attention.state(tab: id) != .waiting
            else { return }

            surface.map { coordinator.attention.record($0, .completed, seen: false) }
            coordinator.presentAttentionCard(
                .completed(result.exitCode.map { $0 == 0 ? .positive : .warning } ?? .positive), for: id,
                address: coordinator.paneCardAddress(surface, in: id), message: CommandResultMessage.text(for: result),
                surface: surface)
            coordinator.renderAttention()
        }
    }

    // Only `indeterminate` means working: a determinate report is a real progress bar, not an agent turn.
    func progressChanged(surface: SurfaceID, progress: TerminalProgress?) {
        DispatchQueue.main.async { [weak owner] in
            guard let owner else { return }
            let coordinator = owner.attentionCoordinator
            if progress?.state == .indeterminate, !coordinator.attention.isWorking(surface) {
                coordinator.agentSignalled(surface, name: "", message: nil)
            }
            guard coordinator.agents.contains(surface) else { return }
            coordinator.agentStates.noteProgress(AgentRules.progressRegion(progress), of: surface)
            coordinator.deriveAgentState(surface)
        }
    }

    func titleChanged(surface: SurfaceID, title: String) {
        DispatchQueue.main.async { [weak owner] in
            guard let owner else { return }
            let coordinator = owner.attentionCoordinator
            let previous = coordinator.agentStates.title(of: surface)
            coordinator.agentStates.noteTitle(title, of: surface)
            let detected = AgentRules.agentName(matching: title, for: coordinator.agents.agents[surface])
            if let detected {
                coordinator.identifyAgent(surface, name: detected, source: .signal)
            }
            guard coordinator.agents.contains(surface) else {
                if coordinator.listedProcesses[surface] != nil { coordinator.renderAgents() }
                return
            }
            if coordinator.attention.agentWait(of: surface) != nil, coordinator.agentStates.status(of: surface) == nil,
                AgentRules.isClaudeResuming(
                    from: previous, to: title, agentName: coordinator.agents.agents[surface]?.name)
            {
                coordinator.answerAgent(surface)
            }
            guard !coordinator.deriveAgentState(surface) else { return }
            if coordinator.agentStates.state(of: surface) == .working { coordinator.noteTitleMessage(surface) }
            let name = coordinator.agents.agents[surface]?.name
            if detected != nil
                || AgentRules.taskTitle(fromPane: title, agentName: name)
                    != AgentRules.taskTitle(fromPane: previous, agentName: name)
            {
                coordinator.renderAgents()
            }
        }
    }

    // The tail is the live tool name, so it moves many times inside one turn the state never leaves.
    private func noteTitleMessage(_ surface: SurfaceID) {
        guard attention.agentWait(of: surface) == nil, agentStates.status(of: surface) == nil,
            let message = AgentRules.message(
                fromTitle: agentStates.title(of: surface), agentName: agents.agents[surface]?.name),
            agents.agents[surface]?.message != message
        else { return }
        agents.setMessage(surface, message)
        renderAgents()
    }

    func programStatusChanged(surface: SurfaceID, status: TerminalProgramStatus?) {
        DispatchQueue.main.async { [weak owner] in
            guard let owner else { return }
            let coordinator = owner.attentionCoordinator
            guard coordinator.agents.agents[surface]?.hasExited != true else { return }
            if let status {
                let name = status.app.map(AgentKey.listed)
                coordinator.identifyAgent(surface, name: name, source: .status)
            }
            guard coordinator.agents.contains(surface) else { return }
            let previous = coordinator.agentStates.status(of: surface)
            coordinator.agentStates.noteStatus(status, of: surface)
            let moved = coordinator.deriveAgentState(surface)
            if let status { coordinator.agents.setMessage(surface, status.message) }
            let step = AgentStatusStep(previous: previous, status: status)
            if !moved, step.asksAgain { coordinator.raiseAsk(surface) }
            coordinator.renderAgents()
        }
    }

    @discardableResult
    private func deriveAgentState(_ surface: SurfaceID) -> Bool {
        guard let agent = agents.agents[surface] else { return false }
        let outcome = AgentStateEngine.evaluate(
            AgentRules.rules(for: agent.name), title: agentStates.title(of: surface),
            progress: agentStates.progress(of: surface), status: agentStates.status(of: surface))
        let wasHolding = agentStates.isHoldingIdle(surface)
        let wasBlocked = agentStates.state(of: surface) == .blocked
        guard let next = agentStates.publish(surface, outcome) else {
            if !wasHolding {
                agentStates.onIdleHoldEnd(of: surface) { [weak owner] in
                    owner?.attentionCoordinator.deriveAgentState(surface)
                }
            }
            return false
        }
        Log.info("agent \(agent.name ?? AgentRoster.unnamed): \(outcome.label)", category: .workspace)
        if attention.agentWait(of: surface) != nil, wasBlocked || (next == .working && AgentKey.of(agent.name) != nil) {
            answerAgent(surface)
        }
        applyDerived(next, to: surface)
        return true
    }

    private func applyDerived(_ state: AgentSignalState, to surface: SurfaceID) {
        switch state {
        case .working:
            if attention.agentWait(of: surface) != .ask { takeDownNotice(of: surface) }
            attention.setWorking(surface, true)
            noteTitleMessage(surface)
        case .idle:
            let endedTurn = attention.isWorking(surface)
            if endedTurn { answerAgent(surface) }
            attention.setWorking(surface, false)
            if attention.agentWait(of: surface) == nil { agents.setMessage(surface, nil) }
            if endedTurn, agents.agents[surface]?.name != nil { finishTurn(surface) }
        case .blocked:
            attention.setWorking(surface, false)
            raiseAsk(surface)
        }
        renderAgents()
    }

    private func raiseAsk(_ surface: SurfaceID) {
        guard let tab = tab(of: surface) else { return }
        let seen = isSeen(surface, in: tab)
        attention.ask(surface, seen: seen)
        let status = agentStates.status(of: surface)
        let message = AgentAsk.message(status, title: agentStates.title(of: surface))
        let address = cardAddress(of: surface, in: tab)
        pushBanner(for: tab, address: address, message: message)
        guard !seen else { return }
        presentAttentionCard(.waiting, for: tab, address: address, message: message, surface: surface)
    }

    // A window float belongs to no tab, so it asks from whichever tab is showing it.
    private func tab(of surface: SurfaceID) -> TabID? {
        attention.tab(of: surface)
            ?? (owner.floats.float(of: surface) != nil ? owner.activeWorkspace.activeID ?? Self.untabbedCardSlot : nil)
    }

    // Never minted: a float asking while its workspace has no active tab still needs a key for its card.
    private static let untabbedCardSlot = TabID(0)

    // A card whose Switch opens something other than a tab, with that thing's own shortcut.
    private struct CardDestination {
        let shortcut: () -> String
        let open: () -> Void
    }

    private enum AttentionCard {
        case waiting
        case completed(ToastVariant)
    }

    private func presentAttentionCard(
        _ card: AttentionCard, for id: TabID, address: CardAddress, message: String, surface: SurfaceID?
    ) {
        let title = address.title
        let titleTail = address.titleTail
        let content: ToastContent
        let dismissal: GeneralConfig.ToastDismissal
        switch card {
        case .waiting:
            content = Self.waitingCardToast(title: title(), titleTail: titleTail, message: message)
            dismissal = GeneralConfig.current.attentionToast
        case .completed(let variant):
            content = Self.completedCardToast(variant, title: title(), titleTail: titleTail, message: message)
            dismissal = GeneralConfig.current.completionToast
        }
        noticeSurfaces.updateValue(surface, forKey: id)
        guard dismissal != .off else { return }
        if let old = attentionCards[id] { owner.toasts.dismiss(old) }
        let destination =
            address.destination
            ?? CardDestination(
                shortcut: { [weak self] in self?.switchShortcut(for: id) ?? "" },
                open: { [weak owner] in owner?.reveal(id) })
        let actions = Self.attentionCardActions(
            shortcut: destination.shortcut, dismiss: { [weak self] in self?.answer(id, surface: surface) },
            open: destination.open)
        attentionCards[id] = mountAttentionToast(
            for: id, surface: surface, content: content, title: title, actions: actions,
            autoDismiss: dismissal == .auto)
    }

    private func drawerEdge(of surface: SurfaceID?, in id: TabID) -> DrawerEdge? {
        guard let surface, let drawers = owner.controller(id)?.drawerSurfaceIDs else { return nil }
        if surface == drawers.right { return .right }
        if surface == drawers.bottom { return .bottom }
        return nil
    }

    // The part of a card's title naming the drawer that asked, after its tab's name.
    private func drawerTail(_ edge: DrawerEdge?) -> String? {
        edge.map { $0 == .right ? ": right drawer" : ": bottom drawer" }
    }

    // Switch on a drawer's card opens the drawer, in its own tab: selecting a tab you are already in does nothing.
    private func drawerDestination(_ edge: DrawerEdge, in id: TabID) -> CardDestination {
        let chord: KeyInterceptor.ReservedChord = edge == .right ? .toggleRightDrawer : .toggleBottomDrawer
        return CardDestination(
            shortcut: { CommandCatalog.spec(for: chord).shortcut },
            open: { [weak owner] in
                guard let owner else { return }
                owner.reveal(id)
                let overlay = owner.controller(id)?.overlayState
                let isOpen = edge == .right ? overlay?.isRightOpen : overlay?.isBottomOpen
                if isOpen != true { owner.handle(chord) }
            })
    }

    // Layout is not enough: a pane you can see in a window you are not in has not been seen.
    private func isSeen(_ surface: SurfaceID?, in id: TabID) -> Bool {
        if let surface, let float = owner.floats.float(of: surface) { return isFloatShown(float.spec, surface) }
        return isOnScreen(surface, in: id) && WindowController.isPresent(owner.window)
    }

    // A surface is on screen while its tab is active and, for a drawer, the drawer is open.
    private func isOnScreen(_ surface: SurfaceID?, in id: TabID) -> Bool {
        guard id == owner.activeWorkspace.activeID else { return false }
        guard let surface else { return true }
        if owner.floats.shownPaneSurface == surface { return true }
        return owner.controller(id)?.isOnScreen(surface) ?? true
    }

    private var presentFocusedSurface: SurfaceID? {
        WindowController.isPresent(owner.window) ? focusedSurface : nil
    }

    private var focusedSurface: SurfaceID? {
        guard owner.modal == nil, !owner.sidebar.hasFocus else { return nil }
        return shownSurface
    }

    var shownSurface: SurfaceID? {
        if let float = owner.floats.activeID { return owner.floats.surfaceID(float) }
        if let pane = owner.floats.shownPaneSurface { return pane }
        return owner.activeController?.focusedSurfaceID
    }

    // Coming on screen answers the toast, the tab and a finished turn, never an ask: looking is not answering.
    func answerFocusedAgent() {
        if let surface = presentFocusedSurface {
            attention.markSeen(surface)
        }
        renderAttention()
    }

    // Runs on every keystroke the chrome passed on, which includes ones the find field takes before the pane.
    func keyReachedFocus() {
        guard !owner.search.isEditing, let surface = presentFocusedSurface, takesKeys(surface) else { return }
        answerTypedAgent()
    }

    // A key the chrome passed on can still land in a card, field or button of the window instead of the pane.
    private func takesKeys(_ surface: SurfaceID) -> Bool {
        guard let view = terminalSurface(surface)?.view, let responder = owner.window.firstResponder as? NSView else {
            return false
        }
        return responder.isDescendant(of: view)
    }

    private func answerTypedAgent() {
        guard !owner.search.isEditing, let surface = presentFocusedSurface,
            attention.agentWait(of: surface) != nil, !awaitsSignalAnswer(surface)
        else { return }
        answerAgent(surface)
    }

    // An arrow key at a prompt sends nothing, so an agent that signals its own answer is never answered by a key.
    private func awaitsSignalAnswer(_ surface: SurfaceID) -> Bool {
        guard let agent = agents.live(surface), attention.agentWait(of: surface) == .ask else { return false }
        if agentStates.status(of: surface) != nil { return true }
        let key = AgentKey.of(agent.name)
        return key == "gemini" ? agentStates.state(of: surface) == .blocked : key != nil
    }

    // The row takes its tone from the store and its words from the roster, so both clear here or the row lies.
    private func answerAgent(_ surface: SurfaceID) {
        if attention.agentWait(of: surface) != nil { agents.setMessage(surface, nil) }
        attention.answerAgent(surface)
    }

    // Drawers and floats can report a launch before the window can find the surface.
    func programLaunched(_ surface: SurfaceID, _ command: String) {
        let listed = GeneralConfig.current.listedAgents
        guard let name = AgentRoster.agentName(launching: command, listed: listed) else { return }
        agents.identify(surface, name: name, source: .launch)
        renderAgents()
        DispatchQueue.main.async { [weak self] in self?.offerAgentSetup(surface) }
    }

    private func identifyAgent(_ surface: SurfaceID, name: String?, source: AgentRoster.Source) {
        if agents.identify(surface, name: name, source: source) { offerAgentSetup(surface) }
    }

    func offerAgentSetup(_ id: SurfaceID) {
        owner.agentSetupOffer?.identified(
            agents.live(id)?.name, profile: owner.agentSetupProfile(for: terminalSurface(id))
        ) { [weak self] in self?.agentSetupToasts.showStartup($1, for: $0) }
    }

    private func agentSignalled(_ surface: SurfaceID, name: String, message: String?) {
        identifyAgent(surface, name: name.isEmpty ? nil : name, source: .signal)
        agents.setMessage(surface, message)
    }

    // Only a named agent's crash asks; any other exit lands as a command finishing.
    private func agentExited(_ surface: SurfaceID, in id: TabID, result: TerminalCommandResult) -> Bool {
        guard let agent = agents.agents[surface] else { return false }
        let message = CommandResultMessage.text(for: result)
        exitsAwaitingResult.remove(surface)
        agents.markExited(surface, message: message)
        let crashed = agent.name != nil && CommandResultMessage.isCrash(result)
        if crashed {
            let seen = isSeen(surface, in: id)
            takeDownTurnEndNotice(of: surface)
            attention.endCrashedAgent(surface, seen: seen)
            agentStates.drop(surface)
            if !seen { raiseAskCard(surface, in: id, message: message) }
        } else {
            endAgent(surface)
        }
        renderAgents()
        owner.closeFloatsOutlivingTheirAgents()
        return crashed
    }

    private func endAgent(_ surface: SurfaceID) {
        takeDownTurnEndNotice(of: surface)
        attention.endAgent(surface)
        agentStates.drop(surface)
    }

    private func takeDownTurnEndNotice(of surface: SurfaceID) {
        if attention.agentWait(of: surface) == .turnEnd { takeDownNotice(of: surface) }
    }

    private func trackAgentExits() {
        let before = agents.agents
        let settling = exitsAwaitingResult
        exitsAwaitingResult = []
        for id in settling { endAgent(id) }
        for (id, agent) in before {
            agents.trackBusy(id, terminalSurface(id)?.isBusy ?? false)
            if !agent.hasExited, agents.agents[id]?.hasExited == true { exitsAwaitingResult.insert(id) }
            if agentStates.isHoldingIdle(id) { deriveAgentState(id) }
        }
        let processesExited = trackProcessExits()
        if !settling.isEmpty || agents.agents != before || processesExited { renderAgents() }
        if !exitsAwaitingResult.isEmpty { owner.closeFloatsOutlivingTheirAgents() }
    }

    // Unlisted too: a pane with no agent above it can gain one later, and must not return as live.
    private func isProcessPane(_ surface: SurfaceID) -> Bool {
        agents.agents[surface] == nil && panesBySurface()[surface]?.record.parent != nil
    }

    private func processFinished(_ surface: SurfaceID) {
        exitedProcesses.insert(surface)
        renderAgents()
    }

    private func trackProcessExits() -> Bool {
        let parented = panesBySurface().values.filter { $0.record.parent != nil }
        let ids = Set(parented.map(\.surfaceID))
        processBusy.keep(only: ids)
        exitedProcesses.formIntersection(ids)
        let fell = parented.filter {
            agents.agents[$0.surfaceID] == nil && processBusy.fell($0.surfaceID, isBusy: $0.surface.isBusy)
        }
        exitedProcesses.formUnion(fell.map(\.surfaceID))
        return !fell.isEmpty
    }

    private func terminalSurface(_ id: SurfaceID) -> TerminalSurface? {
        for workspace in owner.workspaces {
            for tab in workspace.tabIDs {
                if let surface = workspace.controller(tab)?.surface(id) { return surface }
            }
        }
        return owner.floats.surface(id)
    }

    func renderAgents() {
        for (id, agent) in agents.agents
        where agent.hasExited && !exitsAwaitingResult.contains(id) && attention.agentWait(of: id) == nil
            && !attention.isWorking(id)
        {
            agents.drop(id)
            agentStates.drop(id)
            exitedProcesses.insert(id)
        }
        let items = agentItems()
        listedProcesses = Dictionary(uniqueKeysWithValues: items.filter { !$0.showsState }.map { ($0.id, $0.process) })
        owner.sidebar.renderAgents(items)
        owner.sidebar.markShownAgent(shownSurface)
        (owner.modal?.overlay as? AgentPickerOverlay)?.show(items, machines: owner.sidebar.machineNames)
        renderTabChips(agents: items)
    }

    func agentItems() -> [SidebarAgentItem] {
        let panes = panesBySurface()
        let agentRows = agents.agents.compactMap { id, agent -> AgentFamilies.Member? in
            guard let place = agentPlace(id) else { return nil }
            let wait = attention.agentWait(of: id)
            let state = AttentionTone(wait: wait, working: attention.isWorking(id))
            let message = wait == .turnEnd ? Self.turnEndMessage : agent.message
            let paneTitle =
                agent.hasExited ? nil : AgentRules.taskTitle(fromPane: agentStates.title(of: id), agentName: agent.name)
            let title = agentStates.status(of: id)?.title ?? paneTitle ?? agent.name ?? AgentRoster.unnamed
            let name = agent.name.flatMap { $0.isEmpty ? nil : $0 }
            let process = name.map(ProcessIcon.forAgent) ?? .unknownAgent
            let label = SidebarAgentItem.agentLabel(name: name, title: title, process: process)
            var item = SidebarAgentItem(
                id: id, state: state, summary: title,
                detail: place.name, message: message)
            item.process = process
            item.place = place.listed
            item.offlineState = place.offlineState
            item.agentLabel = label
            let pane = panes[id]
            item.canClose = pane.map { $0.drawer == nil } ?? false
            return AgentFamilies.Member(
                item: item, since: attention.agentSince(of: id), position: place.position, token: pane?.token,
                parent: pane?.record.parent, isAgent: true)
        }
        let processRows = panes.values.compactMap { pane -> AgentFamilies.Member? in
            guard pane.record.parent != nil, agents.agents[pane.surfaceID] == nil,
                pane.location == .float || !exitedProcesses.contains(pane.surfaceID),
                let place = agentPlace(pane.surfaceID)
            else { return nil }
            let title =
                pane.record.name ?? (pane.surface.title.isEmpty ? SidebarAgentItem.unnamedProcess : pane.surface.title)
            var item = SidebarAgentItem(
                id: pane.surfaceID, state: .idle, summary: title, detail: place.name, message: nil)
            item.process = ProcessIcon.running(in: pane.surface)
            item.place = place.listed
            item.offlineState = place.offlineState
            item.canClose = pane.drawer == nil
            return AgentFamilies.Member(
                item: item, since: nil, position: place.position, token: pane.token, parent: pane.record.parent,
                isAgent: false)
        }
        let parents = Dictionary(
            panes.values.compactMap { pane in pane.record.parent.map { (pane.token, $0) } },
            uniquingKeysWith: { first, _ in first })
        return AgentFamilies.arrange(agentRows + processRows, parents: parents)
    }

    private func panesBySurface() -> [SurfaceID: PaneHandle] {
        var panes: [SurfaceID: PaneHandle] = [:]
        for workspace in owner.workspaces {
            for tab in workspace.tabIDs {
                for pane in workspace.controller(tab)?.paneHandles ?? [] {
                    panes[pane.surfaceID] = pane
                }
            }
        }
        return panes
    }

    private func agentPlace(_ id: SurfaceID) -> AgentPlace? {
        if let float = owner.floats.float(of: id) {
            let tab = float.tab.flatMap { tab in owner.workspace(of: tab).map { (tab, $0) } }
            guard let (tab, workspace) = tab else { return AgentPlace(name: float.spec.title, position: [Int.max]) }
            return AgentPlace(workspace, position: place(of: tab, in: workspace) + [Int.max], gate: owner.offline)
        }
        for workspace in owner.workspaces {
            for tab in workspace.tabIDs {
                guard let index = workspace.controller(tab)?.surfaceIDs.firstIndex(of: id) else { continue }
                return AgentPlace(workspace, position: place(of: tab, in: workspace) + [index], gate: owner.offline)
            }
        }
        return nil
    }

    private func place(of tab: TabID, in workspace: WorkspaceController) -> [Int] {
        [owner.order.position(of: workspace.id) ?? 0, workspace.tabIDs.firstIndex(of: tab) ?? 0]
    }

    // Steps from where you are rather than tracking a cursor, so answering or a new wait cannot strand the cycle.
    func jumpToNextWaitingAgent() {
        let waiting = agentItems().filter(\.state.isWaiting)
        guard !waiting.isEmpty else { return toastNothingWaiting() }
        let current = waiting.firstIndex { $0.id == focusedSurface }
        let next = waiting[((current ?? -1) + 1) % waiting.count]
        Log.info("jump to waiting agent", category: .workspace)
        jumpToAgent(next.id)
    }

    private func toastNothingWaiting() {
        let elsewhere = AttentionCenter.shared.blockedCount(excluding: owner.windowID) > 0
        owner.toasts.show(Self.nothingWaitingToast(elsewhere: elsewhere))
    }

    func toggleAgentRow(_ surface: SurfaceID) {
        if owner.floats.shownPaneSurface == surface { return owner.floats.hidePane(surface) }
        jumpToAgent(surface)
    }

    func jumpToAgent(_ surface: SurfaceID) {
        if let float = owner.floats.float(of: surface) {
            float.tab.map { owner.reveal($0) }
            owner.forms.cancelPendingModal()
            owner.floats.reveal(surface)
        } else if let tab = attention.tab(of: surface) {
            owner.focus(surface, in: tab)
        }
        answerFocusedAgent()
    }

    func surfaceShown(_ surface: SurfaceID) {
        attention.markSeen(surface)
        answerFocusedAgent()
        takeDownNotice(of: surface)
    }

    // A window float belongs to no tab, so clearing the tab alone would miss it.
    private func answer(_ id: TabID, surface: SurfaceID?) {
        surface.map { attention.markSeen($0) }
        clearAttention(id)
    }

    private func mountAttentionToast(
        for id: TabID, surface: SurfaceID? = nil, content: ToastContent, title: @escaping () -> String,
        actions: [ToastAction], autoDismiss: Bool
    ) -> ToastView {
        let toast = owner.toasts.showSticky(content, actions: actions, autoDismiss: autoDismiss)
        cardTitles[id] = title
        toast.onClose = { [weak self] in self?.answer(id, surface: surface) }
        toast.onDismissed = { [weak self, weak toast] in
            guard let self, let toast, self.attentionCards[id] === toast else { return }
            self.attentionCards[id] = nil
            self.cardTitles[id] = nil
        }
        return toast
    }

    private func clearAttention(_ id: TabID) {
        attention.markSeen(tab: id)
        takeDownNotice(id)
    }

    // Answers what the tab shows on arrival; a closed drawer or Scratch keeps its ask and card.
    func visit(_ id: TabID) {
        attention.visit(id) { isOnScreen($0, in: id) }
        answerFocusedAgent()
        if isOnScreen(noticeSurfaces[id] ?? nil, in: id) { takeDownNotice(id) }
    }

    private func takeDownNotice(of surface: SurfaceID) {
        guard let id = noticeSurfaces.first(where: { $0.value == surface })?.key else { return }
        takeDownNotice(id)
    }

    private func takeDownNotice(_ id: TabID) {
        noticeSurfaces[id] = nil
        cardTitles[id] = nil
        if let toast = attentionCards.removeValue(forKey: id) { owner.toasts.dismiss(toast) }
        AgentNotifier.shared.clear(.tab(windowID: owner.windowID, tabID: id))
    }

    func renderAttention() {
        owner.renderTabBar()
        renderDock()
        publishAttention()
    }

    private func publishAttention() {
        guard !owner.didTearDown else { return }
        AttentionCenter.shared.update(windowID: owner.windowID, blockedCount: attention.blockedCount)
    }

    // A tab shows what its agents' rows show, so it reads the same items, after their rows.
    private func renderTabChips(agents: [SidebarAgentItem]) {
        let tones = Dictionary(grouping: agents) { attention.tab(of: $0.id) }.mapValues { Set($0.map(\.state)) }
        tabProcesses = Dictionary(uniqueKeysWithValues: owner.activeTabIDs.map { ($0, owner.controller($0)?.tabChip) })
        let items = owner.activeTabIDs.enumerated().map { i, id in
            TabBarItem(
                id: id, index: i + 1,
                title: owner.title(of: id),
                isActive: id == owner.activeWorkspace.activeID,
                indicator: TabChip.Indicator(tones[id] ?? []),
                process: tabProcesses[id] ?? nil)
        }
        owner.tabBar.render(items)
    }

    // An agent by its own name, since some run under a runtime (`gemini` is `node`); anything else by its program.
    func program(_ surfaceID: SurfaceID, _ surface: TerminalSurface) -> PaneIdentity.Running {
        if let agent = agents.agents[surfaceID], !agent.hasExited, let name = agent.name {
            return PaneIdentity.Running(process: ProcessIcon.forAgent(name), name: name)
        }
        return PaneIdentity.running(in: surface)
    }

    private func switchShortcut(for id: TabID) -> String {
        guard let workspace = owner.workspace(of: id) else { return "" }
        guard workspace === owner.activeWorkspace else {
            guard workspace.activeID == id,
                let number = owner.order.position(of: workspace.id).map({ $0 + 1 }), number <= 9
            else { return "" }
            return CommandCatalog.spec(for: .selectWorkspace(number)).shortcut
        }
        guard let index = workspace.tabIDs.firstIndex(of: id).map({ $0 + 1 }), index <= 9 else { return "" }
        return CommandCatalog.spec(for: .selectTab(index)).shortcut
    }

    func renderDock() {
        let overlay = owner.activeController?.overlayState ?? OverlayState()
        owner.dock.setHiddenButtons(GeneralConfig.current.hiddenToolbarButtons)
        owner.dock.render(
            overlay: overlay, floatID: owner.floats.activeID,
            tab: owner.activeWorkspace.activeID,
            isLiveInBackground: owner.floats.isLiveInBackground, isFloatBusy: owner.floats.isBusy,
            drawerAttention: drawerAttention, floatAttention: floatAttention)
        lastBusyDots = busyDots()
        owner.sidebar.setOpenModal(
            palette: owner.modal?.kind == .commandPalette, settings: owner.modal?.kind == .settings)
    }

    func floatAttention(_ id: String) -> SurfaceAttention {
        owner.floats.surfaceID(id).map(attention.state(of:)) ?? .idle
    }

    private func drawerAttention(_ edge: DrawerEdge) -> SurfaceAttention {
        guard let ids = owner.activeController?.drawerSurfaceIDs else { return .idle }
        guard let id = edge == .bottom ? ids.bottom : ids.right else { return .idle }
        return attention.state(of: id)
    }

    private func busyDots() -> (Bool, Bool, Bool) {
        let overlay = owner.activeController?.overlayState
        return (
            overlay?.bottomBusy ?? false, overlay?.rightBusy ?? false,
            owner.floats.isBusy(ToolFloat.scratch.id)
        )
    }

    // Coming back looks at every pane in view, not only the focused one.
    private func answerPanesInView() {
        guard WindowController.isPresent(owner.window) else { return }
        if let active = owner.activeWorkspace.activeID { attention.visit(active) { isSeen($0, in: active) } }
        for surface in agents.agents.keys where attention.agentWait(of: surface) == .turnEnd {
            guard let tab = tab(of: surface), isSeen(surface, in: tab) else { continue }
            attention.markSeen(surface)
        }
        for (id, surface) in noticeSurfaces where isSeen(surface, in: id) {
            surface.map { attention.markSeen($0) }
            takeDownNotice(id)
        }
    }

    static func nothingWaitingToast(elsewhere: Bool) -> ToastContent {
        ToastContent(
            variant: .info,
            title: elsewhere ? "Waiting in Another Window" : "Nothing Is Waiting",
            message: elsewhere
                ? "An agent is waiting in another window."
                : "No agent in this window is asking for you.\nThe sidebar lists the ones that are.")
    }

    static func waitingCardToast(title: String, titleTail: String?, message: String) -> ToastContent {
        ToastContent(variant: .info, title: title, titleTail: titleTail, message: message, icon: "bell.fill")
    }

    static func completedCardToast(
        _ variant: ToastVariant, title: String, titleTail: String?, message: String
    ) -> ToastContent {
        ToastContent(variant: variant, title: title, titleTail: titleTail, message: message)
    }

    static func attentionCardActions(
        shortcut: @escaping () -> String, dismiss: @escaping () -> Void, open: @escaping () -> Void
    ) -> [ToastAction] {
        [
            ToastAction(title: "Dismiss", kind: .cancel, run: dismiss),
            ToastAction(title: "Switch", kind: .primary, shortcut: shortcut, run: open),
        ]
    }
}
